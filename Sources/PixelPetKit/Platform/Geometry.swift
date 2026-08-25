import CoreGraphics

/// The one and only Quartz↔AppKit coordinate conversion in the codebase.
///
/// Quartz (`CGWindowListCopyWindowInfo`, `CGEvent`) measures y **downward** from
/// the top-left of the zero screen. AppKit measures y **upward** from that same
/// screen's bottom-left. Both are global across every attached display, so the
/// flip needs exactly one reference height — and picking the wrong screen for it
/// is silently correct on a laptop and silently wrong the moment a second display
/// appears. Concentrating the arithmetic here is what makes that bug fixable once.
///
/// Deliberately AppKit-free: `ScreenInfo` carries everything the math needs, so
/// every case below is reachable from a test with no windows and no displays.
public enum Geometry {

    // MARK: - The flip

    /// AppKit y of the global coordinate origin — the top edge of the screen that
    /// both coordinate spaces are anchored to.
    ///
    /// That screen is the one whose `frame.origin` is exactly `(0, 0)`: the screen
    /// carrying the menu bar. It is *not* `NSScreen.main`, which merely holds the
    /// key window and therefore changes as the user clicks between displays.
    ///
    /// The fallback exists because a caller can hand us a fixture or a stale
    /// snapshot taken mid-reconfiguration in which no screen sits at the origin.
    /// The greatest `maxY` is then the best available guess at the top of the
    /// desktop, and — unlike `screens[0]` — it does not depend on array order,
    /// which is the exact property this whole type exists to stop trusting.
    static func flipReferenceY(in screens: [ScreenInfo]) -> CGFloat? {
        if let origin = screens.first(where: { $0.frame.origin == .zero }) {
            return origin.frame.maxY
        }
        return screens.map(\.frame.maxY).max()
    }

    /// Quartz rect (origin top-left, y down) → AppKit rect (origin bottom-left, y up).
    ///
    /// With no screens there is no reference to flip against; returning the rect
    /// unchanged keeps callers from having to unwrap on a path that cannot happen
    /// while a window is on screen.
    public static func appKitRect(fromQuartz rect: CGRect, screens: [ScreenInfo]) -> CGRect {
        guard let referenceY = flipReferenceY(in: screens) else { return rect }
        return CGRect(
            x: rect.origin.x,
            y: referenceY - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    /// AppKit rect → Quartz rect. The flip is its own inverse, so this round-trips
    /// exactly rather than approximately.
    public static func quartzRect(fromAppKit rect: CGRect, screens: [ScreenInfo]) -> CGRect {
        guard let referenceY = flipReferenceY(in: screens) else { return rect }
        return CGRect(
            x: rect.origin.x,
            y: referenceY - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    /// Scalar form of the flip, for turning a window's Quartz top edge into a
    /// ledge's AppKit y.
    ///
    /// `height` defaults to zero because a ledge is a line, not a box: the flip of
    /// a zero-height rect is just `reference - y`. Pass a real height only when you
    /// want the AppKit *bottom* edge of a Quartz box.
    public static func appKitY(fromQuartzY y: CGFloat, height: CGFloat = 0, screens: [ScreenInfo]) -> CGFloat {
        guard let referenceY = flipReferenceY(in: screens) else { return y }
        return referenceY - y - height
    }

    // MARK: - Which display

    /// The screen a point falls on, in AppKit coordinates.
    ///
    /// The pet spends most of its life on a screen that is not the focused one, so
    /// this is never a shortcut for `NSScreen.main`. `CGRect.contains` is half-open
    /// on the max edges, which is what we want: a point on the seam between two
    /// abutting displays resolves to exactly one of them instead of both.
    public static func screen(containing point: CGPoint, in screens: [ScreenInfo]) -> ScreenInfo? {
        screens.first { $0.frame.contains(point) }
    }

    /// The screen that owns a rect, by greatest intersection area — the pet
    /// straddles two displays every time it walks across a seam, and "owns" has to
    /// mean something stable while it does.
    ///
    /// `nil` means the rect overlaps no screen at all. That is not a defensive
    /// nicety: it is precisely the state after a display is unplugged, and the
    /// caller is expected to `clamp` into a surviving screen rather than treat it
    /// as impossible.
    public static func screen(bestFor rect: CGRect, in screens: [ScreenInfo]) -> ScreenInfo? {
        var best: ScreenInfo?
        var bestArea: CGFloat = 0
        for screen in screens {
            let overlap = screen.frame.intersection(rect)
            guard !overlap.isNull else { continue }
            let area = overlap.width * overlap.height
            // Strict `>` keeps the first screen on an exact tie, so a pet parked
            // symmetrically on a seam doesn't oscillate between displays frame to frame.
            if area > bestArea {
                bestArea = area
                best = screen
            }
        }
        return best
    }

    // MARK: - Snapping

    /// Snap to whole device pixels — multiples of `1 / backingScaleFactor`.
    ///
    /// A sprite drawn at a fractional device-pixel offset gets resampled by the
    /// compositor, and pixel art resampled by even a third of a pixel shimmers
    /// along every hard edge while it moves. On a 2× display the grid is 0.5 pt; on
    /// a 1× external it is 1 pt, which is why this takes the screen rather than a
    /// constant — the pet crosses between the two mid-walk.
    public static func devicePixelSnapped(_ point: CGPoint, on screen: ScreenInfo) -> CGPoint {
        let scale = screen.backingScaleFactor
        guard scale > 0 else { return point }   // a zero scale is a corrupt snapshot, not a 1× screen
        return CGPoint(
            x: (point.x * scale).rounded() / scale,
            y: (point.y * scale).rounded() / scale
        )
    }

    /// Snap to whole *sprite*-pixel increments, where one sprite pixel is
    /// `cellSize` points on screen.
    ///
    /// Two reasons, and the second is the load-bearing one:
    ///
    /// 1. Stepped locomotion is authentic to the medium. Sprites in the era this
    ///    borrows from moved in whole-pixel jumps because there was no other
    ///    option, and the resulting slight staccato is a large part of why pixel
    ///    art reads as pixel art rather than as a small smooth cartoon.
    /// 2. It guarantees the sprite never re-rasterizes at a different subpixel
    ///    phase. Device-pixel snapping alone still lets a 4 pt cell land on
    ///    fractional *sprite*-pixel boundaries, so each cell's edge falls
    ///    differently frame to frame and the whole figure crawls. Quantising to
    ///    the cell grid means every frame is the same rasterization, translated.
    public static func spritePixelSnapped(_ point: CGPoint, cellSize: CGFloat) -> CGPoint {
        guard cellSize > 0 else { return point }
        return CGPoint(
            x: (point.x / cellSize).rounded() * cellSize,
            y: (point.y / cellSize).rounded() * cellSize
        )
    }

    // MARK: - Containment

    /// Slide `rect` until it lies inside `bounds`, preserving its size.
    ///
    /// Used when a display disconnects and the pet is left at coordinates that map
    /// to no screen. Size is never reduced — a squashed pet is a worse failure than
    /// an overhanging one — so a rect larger than `bounds` simply pins to the
    /// bounds origin and hangs off the far edge.
    public static func clamp(_ rect: CGRect, into bounds: CGRect) -> CGRect {
        let maxOriginX = max(bounds.minX, bounds.maxX - rect.width)
        let maxOriginY = max(bounds.minY, bounds.maxY - rect.height)
        return CGRect(
            x: min(max(rect.minX, bounds.minX), maxOriginX),
            y: min(max(rect.minY, bounds.minY), maxOriginY),
            width: rect.width,
            height: rect.height
        )
    }
}
