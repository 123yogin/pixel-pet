import AppKit
import PixelPetKit
import QuartzCore

/// The Core Animation rig the sprite actually lives in.
///
/// The split this type exists to enforce: **the layer moves every frame, the
/// window moves rarely.** v1 called `setFrame` on the panel on every physics tick
/// — 30 window-geometry changes a second, each one an IPC round trip to
/// WindowServer, and since Sonoma each one also synchronized to vsync. Moving a
/// layer instead is pure compositing: the render server already holds the sprite's
/// backing store, so a position change is a matrix update it applies on its own
/// without a round trip through our process. The panel then only has to move when
/// the pet nears the edge of it, a few times a second.
/// See docs/PLATFORM.md §2 and docs/RENDERING.md §2.3.
///
/// The rig is three layers deep because the contact shadow has to behave
/// differently from the body (docs/RENDERING.md §4 item 5): the body bobs with the
/// breath cycle, the shadow stays planted on the ground row and only *shrinks*
/// when the pet is genuinely airborne. A shadow that bobs along with the torso
/// reads as the whole animal sliding up and down a wall.
@MainActor
public final class PetLayer {

    /// The sprite grid is 48×48 (ADR-0003), so one sprite pixel is `side / 48`
    /// points on screen. Nothing here hardcodes it beyond the default `cellSize`,
    /// which `setSprite(_:cellSize:)` overwrites with the renderer's real value.
    private static let defaultGridSide: CGFloat = 48

    /// Root of the rig. Hand this to the layer-hosting `StageView`, or add it as a
    /// sublayer of one. Its `position` is the pet's origin in panel coordinates.
    public var layer: CALayer { root }

    /// The contact shadow, kept as its own layer so it can stay planted while the
    /// body bobs. Anchored at bottom-centre so scaling it shrinks it *toward the
    /// ground contact point* rather than lifting it off the floor.
    public let shadowLayer = CALayer()

    /// The sprite itself. Separate from `root` so the breath/bob offset is a
    /// translation inside the rig rather than a change to the pet's world position
    /// — the physics body owns world position, and nothing else may write it.
    public let bodyLayer = CALayer()

    private let root = CALayer()

    /// On-screen size of one sprite pixel, in points. Locomotion is quantised to
    /// this (see `move(to:backingScale:)`).
    private var cellSize: CGFloat

    /// Rendered side of the sprite box, in points. Kept so `setSprite` and
    /// `setShadow` can size their layers without the caller restating it.
    private var side: CGFloat = 0

    public init() {
        self.cellSize = 1

        // Nearest-neighbour on both filters, on every layer that carries pixel
        // content. Pixel art interpolated by even a fraction of a cell stops being
        // pixel art — the hard edges the whole idiom rests on get smeared into
        // gradients. `minification` matters as much as `magnification` because the
        // pet is drawn smaller than its rendered box during the squash frames.
        for pixelLayer in [shadowLayer, bodyLayer] {
            pixelLayer.magnificationFilter = .nearest
            pixelLayer.minificationFilter = .nearest
            // Edge antialiasing would soften the sprite's outer silhouette against
            // whatever is behind it, which is exactly the 1 px `ink` outline the art
            // depends on to read against an unknown wallpaper (docs/RENDERING.md §4).
            pixelLayer.allowsEdgeAntialiasing = false
            pixelLayer.isOpaque = false
            pixelLayer.contentsGravity = .resize
            // Belt-and-braces against implicit animation: an action lookup that finds
            // an explicit null never reaches CoreAnimation's default fade/move. The
            // CATransaction wrapping below is still the primary defence, because a
            // layer added to a hosted hierarchy can acquire actions from its delegate.
            pixelLayer.actions = Self.nullActions
        }

        // Origin-anchored: `position` then means the same thing as an `NSRect`
        // origin, which is what the physics body speaks. It also makes pixel
        // snapping meaningful — snapping a *centre* to the pixel grid leaves the
        // origin on a half-pixel whenever the sprite side is odd.
        root.anchorPoint = .zero
        bodyLayer.anchorPoint = .zero
        root.actions = Self.nullActions

        // Bottom-centre anchor: shrinking the shadow when the pet is airborne must
        // pull it in toward the point of contact, not lift it.
        shadowLayer.anchorPoint = CGPoint(x: 0.5, y: 0)

        root.addSublayer(shadowLayer)   // z 0 — under the body, always
        root.addSublayer(bodyLayer)     // z 1
    }

    // MARK: - Content

    /// Install a freshly rasterized sprite frame.
    ///
    /// `cellSize` is the on-screen size of one sprite pixel in points; it is what
    /// locomotion quantises to. Callers pass `renderedSide / 48`.
    public func setSprite(_ image: CGImage, cellSize: CGFloat) {
        self.cellSize = cellSize > 0 ? cellSize : 1
        withoutImplicitAnimation {
            // Contents changes are animated by default too — CoreAnimation
            // cross-fades the old image into the new one. For a sprite sheet that is
            // precisely wrong: every frame boundary would become a 0.25 s dissolve,
            // turning crisp 8-frame animation into mush.
            bodyLayer.contents = image
        }
    }

    /// Install the contact-shadow image. Pass `nil` to clear it (e.g. while the pet
    /// is perched on a window edge with no floor beneath it).
    public func setShadow(_ image: CGImage?) {
        withoutImplicitAnimation {
            shadowLayer.contents = image
        }
    }

    /// How much of the shadow remains. 1 = grounded, smaller = further off the
    /// ground. docs/RENDERING.md §4: the shadow does not move when the pet breathes,
    /// it shrinks when the pet is airborne.
    ///
    /// Prefer whole-cell steps (multiples of `1 / gridSide`) so the hard-edged pixel
    /// ellipse stays hard-edged; the `.nearest` filter keeps the edges from blurring
    /// either way, but a non-integer scale lets adjacent cells land at different
    /// physical sizes for a frame.
    public func setShadowScale(_ scale: CGFloat) {
        let clamped = max(0, scale)
        withoutImplicitAnimation {
            shadowLayer.transform = CATransform3DMakeScale(clamped, clamped, 1)
        }
    }

    // MARK: - Geometry

    /// Position within the panel's coordinate space, snapped to device pixels.
    ///
    /// Two snaps, in this order, and both matter:
    ///
    /// 1. **Sprite-pixel quantisation.** Stepped locomotion is authentic to the
    ///    medium — sprites in the era this borrows from moved in whole-pixel jumps
    ///    because there was no other option, and that slight staccato is a large
    ///    part of why pixel art reads as pixel art instead of as a small smooth
    ///    cartoon. It also guarantees the sprite never re-rasterizes at a different
    ///    subpixel phase: quantising to the cell grid means every frame is the same
    ///    rasterization, translated, instead of each cell's edge falling differently
    ///    frame to frame and the whole figure crawling.
    /// 2. **Device-pixel snapping**, because a `cellSize` that is not itself a whole
    ///    number of device pixels would otherwise leave the quantised result on a
    ///    fractional offset for the compositor to resample.
    public func move(to point: CGPoint, backingScale: CGFloat) {
        let stepped = Geometry.spritePixelSnapped(point, cellSize: cellSize)
        let snapped = Geometry.devicePixelSnapped(stepped, on: Self.snappingScreen(backingScale))

        // Disable implicit animations. Without this, Core Animation tweens the pet
        // between every pair of physics frames with its default 0.25 s ease — the
        // layer would lag a quarter second behind the simulation, and for a sprite
        // whose motion is deliberately stepped, interpolating between steps destroys
        // the exact quality step-quantisation was for.
        withoutImplicitAnimation {
            root.position = snapped
        }
    }

    /// Vertical breath/bob offset in points, applied to the body only.
    ///
    /// Deliberately not folded into `move(to:)`: the shadow must not follow it, and
    /// world position belongs to the physics body alone. Quantised to whole sprite
    /// pixels for the same reason locomotion is.
    public func setBodyBob(_ dy: CGFloat) {
        let stepped = Geometry.spritePixelSnapped(CGPoint(x: 0, y: dy), cellSize: cellSize)
        withoutImplicitAnimation {
            bodyLayer.position = CGPoint(x: 0, y: stepped.y)
        }
    }

    /// Rendered side of the sprite box, in points.
    ///
    /// Keep this an integer multiple of the grid side (48 → 96, 144, 192 …). A
    /// non-integer scale with nearest-neighbour gives adjacent cells different
    /// physical sizes, and as the sprite moves the cells change size — visible as
    /// shimmer along every edge. docs/RENDERING.md §2.3.
    public func setSize(_ side: CGFloat) {
        self.side = side
        let box = CGRect(x: 0, y: 0, width: side, height: side)
        withoutImplicitAnimation {
            root.bounds = box
            bodyLayer.bounds = box
            shadowLayer.bounds = box
            // Re-assert positions: `bounds` changes move an anchored layer's frame,
            // and the shadow's bottom-centre anchor has to stay pinned to the floor.
            shadowLayer.position = CGPoint(x: side / 2, y: 0)
        }
        // Keep the cell size consistent if the caller resizes without re-supplying a
        // sprite; `setSprite` overwrites it with the renderer's authoritative value.
        if cellSize <= 1, side > 0 {
            cellSize = side / Self.defaultGridSide
        }
    }

    // MARK: - Backing scale

    /// Reset `contentsScale` across the rig.
    ///
    /// Wire this to `NSWindow.didChangeBackingPropertiesNotification`. A layer keeps
    /// whatever `contentsScale` it was created with, so a pet that walks from a
    /// Retina display onto a 1× external keeps rendering its 2× backing store into a
    /// 1× surface — it comes out blurry, or double-size, depending on which way it
    /// crossed. There is no notification-free way to notice; the layer will not
    /// figure this out on its own. docs/PLATFORM.md §4.
    public func updateContentsScale(_ scale: CGFloat) {
        guard scale > 0 else { return }   // a zero scale is a torn snapshot, not a 1× screen
        withoutImplicitAnimation {
            root.contentsScale = scale
            bodyLayer.contentsScale = scale
            shadowLayer.contentsScale = scale
        }
    }

    // MARK: - Implicit animation

    /// Every mutation in this type runs inside one of these.
    ///
    /// `CATransaction.setDisableActions(true)` is the only reliable suppression:
    /// a layer that is not backing a view has no `NSView` to inherit AppKit's
    /// "actions are disabled outside an animation context" behaviour from, so its
    /// property changes *do* animate by default.
    private func withoutImplicitAnimation(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    /// Explicit null actions for the keys CoreAnimation animates by default.
    private static let nullActions: [String: any CAAction] = [
        "position": NSNull(),
        "bounds": NSNull(),
        "contents": NSNull(),
        "transform": NSNull(),
        "opacity": NSNull(),
        "hidden": NSNull(),
        "sublayers": NSNull()
    ]

    /// `Geometry.devicePixelSnapped` takes a `ScreenInfo` because on a real desk the
    /// grid is 0.5 pt on one display and 1 pt on the next, and the pet crosses
    /// between them mid-walk. Only `backingScaleFactor` is read, so a caller that
    /// already resolved the scale (from `NSWindow.backingScaleFactor`) supplies a
    /// stub rather than plumbing a whole display snapshot down to the layer. The
    /// arithmetic still lives in exactly one place, which is the point of `Geometry`.
    private static func snappingScreen(_ backingScale: CGFloat) -> ScreenInfo {
        ScreenInfo(id: 0, frame: .zero, visibleFrame: .zero, backingScaleFactor: backingScale)
    }
}
