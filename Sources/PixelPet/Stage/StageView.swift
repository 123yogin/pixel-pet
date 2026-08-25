import AppKit
import PixelPetKit
import QuartzCore

/// The layer-hosting view the pet lives in — the replacement for v1's
/// `NSHostingView`.
///
/// Dropping SwiftUI here is not a style preference. **SwiftUI hit testing is
/// shape-based, not pixel-based**, so a `Color.clear` background still eats every
/// click that lands inside its frame. That single fact is why the v1 pet's
/// invisible bounding box swallowed clicks on whatever was underneath it, and no
/// amount of window configuration fixes it from the outside. A plain layer-hosting
/// `NSView` removes the problem at the source: `hitTest(_:)` below consults the
/// sprite's alpha mask and returns `nil` everywhere the pet isn't.
///
/// ## The trap: never assign `ignoresMouseEvents = false`
///
/// AppKit already performs per-pixel transparency hit testing on borderless,
/// non-opaque windows — clicks on transparent pixels pass through, clicks on
/// opaque pixels hit the window, sprite-shaped click-through for free. But
/// explicitly assigning `ignoresMouseEvents` its own default value of `false`
/// **disables** that behaviour and makes the entire window rect swallow clicks.
/// The property is only ever safe to write as `true`. When the deterministic path
/// in docs/PLATFORM.md §3 flips it back off after a hover, it is restoring a value
/// it itself set — the panel must never write `false` as part of setup.
///
/// See docs/PLATFORM.md §3.
@MainActor
public final class StageView: NSView {

    /// A couple of points of forgiveness on the silhouette. Justified in
    /// `HitMask.contains` — at 48 pt the pet's limbs are two or three points wide,
    /// and a strict test asks the user to hit a moving hairline. Two points is
    /// enough to make ears and tails grabbable and small enough that the
    /// click-through boundary still visually coincides with the pet.
    private static let hitSlop: CGFloat = 2

    /// Pointer travel, in points, beyond which a mouse-down/up pair is a drag
    /// rather than a click. Below the system's own drag threshold would fire spurious
    /// clicks at the end of a drag; well above it would make the pet feel unresponsive.
    private static let dragThreshold: CGFloat = 3

    // MARK: - Hit shape

    /// Alpha coverage of the sprite frame currently on screen. `nil` means "no mask
    /// yet" and the view behaves as a plain rect — only true for the frame or two
    /// between construction and the first render.
    public var hitMask: HitMask?

    /// On-screen size of the sprite box, in points. The mask is resolution
    /// independent; this is what maps it onto the screen.
    public var renderedSide: CGFloat = 0

    /// Origin of the sprite box within this view, in view coordinates.
    ///
    /// Not redundant with `renderedSide`: the panel is deliberately ~4× the sprite
    /// bounds and moves rarely, while the pet's layer slides around *inside* it
    /// (docs/PLATFORM.md §2). So the mask's coordinate space is the layer's box, not
    /// the view's, and hit testing has to subtract the offset. Whoever calls
    /// `PetLayer.move(to:backingScale:)` must write the same value here.
    public var spriteOrigin: CGPoint = .zero

    // MARK: - Callbacks

    public var onClick: (() -> Void)?
    public var onRightClick: ((NSEvent) -> Void)?

    /// Manual drag callbacks, in view coordinates. Points are the pointer location,
    /// not the pet's origin; the engine owns the offset because it also owns the
    /// throw velocity when the drag ends.
    public var onDragBegan: ((CGPoint) -> Void)?
    public var onDragged: ((CGPoint) -> Void)?
    public var onDragEnded: ((CGPoint) -> Void)?

    /// Hover transitions, for the pet's attention behaviour. Fired from the tracking
    /// area, so they need `.activeAlways` to arrive at all — see `updateTrackingAreas()`.
    public var onHoverChanged: ((Bool) -> Void)?
    public var onMouseMoved: ((CGPoint) -> Void)?

    /// Hand dragging to WindowServer instead of running it through the callbacks.
    ///
    /// `window.performDrag(with:)` is perfectly smooth and costs us nothing — the
    /// window server moves the window itself, with no per-event round trip through
    /// our process, which is strictly better than v1's manual `setFrameOrigin` in
    /// `mouseDragged`. It is off by default only because the pet's drag has to feed
    /// the physics (the pet gets *thrown* when released), and a system drag never
    /// tells us where it went. Turn it on for a "just move the window" mode.
    public var usesSystemWindowDrag: Bool = false

    // MARK: - Drag state

    private var mouseDownLocation: CGPoint?
    private var isDragging = false
    private var trackingArea: NSTrackingArea?

    // MARK: - Lifecycle

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        // Layer-*hosting*, not layer-backed: we assign the layer ourselves and then
        // set `wantsLayer`, in that order. The order is the whole distinction —
        // setting `wantsLayer` first makes AppKit create a layer it owns and draws
        // into, and our sublayers would then be fighting its `drawRect` output.
        // Hosting means the layer tree is ours and AppKit never draws into it.
        let hostLayer = CALayer()
        hostLayer.isOpaque = false
        // The precondition for AppKit's free per-pixel click-through is a genuinely
        // transparent backing store, so the host layer must never paint a colour —
        // not even a clear one via `backgroundColor`.
        hostLayer.backgroundColor = nil
        self.layer = hostLayer
        self.wantsLayer = true

        // Nothing here draws in `draw(_:)`, so redrawing on every geometry change is
        // pure waste — it would re-create the backing store each time the panel moves.
        // `.onSetNeedsDisplay` also matters for the Sonoma click-through regression,
        // which is triggered by repeated `setNeedsDisplay:` on a transparent window.
        self.layerContentsRedrawPolicy = .onSetNeedsDisplay

        // Sonoma changed the default: `NSView` no longer clips to its bounds. The
        // pet layer is deliberately allowed to approach the panel edge before the
        // panel moves, so without an explicit value the sprite would render *outside*
        // the window's frame — where the window server does not composite it, giving
        // a pet that clips half away at an invisible boundary. Explicit either way;
        // `clipsToBounds` back-deploys to 10.9.
        self.clipsToBounds = true

        // Decorative overlay: VoiceOver must not announce a mystery window, and there
        // is nothing here to navigate to.
        //
        // The corollary is a hard rule, not a nicety: **every pet action must also
        // exist in the menu-bar menu**, because that menu is the accessible path for
        // users who cannot click a decorative overlay. Adding an interaction here
        // that has no `NSStatusItem` equivalent strands them. docs/PLATFORM.md §7.
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("StageView is created in code; there is no nib.")
    }

    /// Unflipped, so view coordinates match Core Animation's and the `HitMask`
    /// query's y-up convention. One orientation through the whole stage means the
    /// flip lives in exactly one place (`HitMask.isOpaque`), not scattered.
    public override var isFlipped: Bool { false }

    /// The panel never becomes key, so the first click on the pet would otherwise be
    /// consumed activating a window that refuses to activate — the user would have
    /// to click twice, every time.
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Dragging is explicit, through `mouseDragged` below. Letting AppKit move the
    /// window on background drags would bypass the physics handoff entirely.
    public override var mouseDownCanMoveWindow: Bool { false }

    // MARK: - Hit testing

    /// Return `nil` anywhere the pet is not solid — this is what makes clicks pass
    /// through to the app underneath.
    ///
    /// `point` arrives in the *superview's* coordinate space, per `NSView` contract;
    /// converting it is the step that is easy to skip and produces an offset hit
    /// shape that looks like a mask bug.
    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        guard let mask = hitMask else { return hit }
        let local = convert(point, from: superview)
        return containsPet(local, in: mask) ? hit : nil
    }

    /// Is this view-space point over an opaque cell of the current frame?
    ///
    /// Exposed because the deterministic input path in docs/PLATFORM.md §3 runs the
    /// same test from a global `.mouseMoved` monitor — global mouse monitors need no
    /// Accessibility permission — to decide when to flip the panel's
    /// `ignoresMouseEvents` to `true`. Same mask, same answer, one implementation.
    public func containsPet(_ pointInView: CGPoint) -> Bool {
        guard let mask = hitMask else { return false }
        return containsPet(pointInView, in: mask)
    }

    private func containsPet(_ pointInView: CGPoint, in mask: HitMask) -> Bool {
        let inLayer = CGPoint(x: pointInView.x - spriteOrigin.x, y: pointInView.y - spriteOrigin.y)
        return mask.contains(inLayer, renderedSide: renderedSide, slop: Self.hitSlop)
    }

    // MARK: - Tracking

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }

        // `.activeAlways` is mandatory. The default `.activeInKeyWindow` never fires
        // for a non-key overlay panel, and ours can never become key by design
        // (`.nonactivatingPanel`, so clicking the pet doesn't steal focus). With the
        // default, hover and cursor updates simply never arrive and the bug presents
        // as "tracking areas don't work" rather than as a configuration mistake.
        //
        // `.inVisibleRect` ties the area to the visible rect automatically, so this
        // method does not have to recompute a rect that changes every time the panel
        // moves — the passed rect is ignored.
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    public override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    public override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    public override func mouseMoved(with event: NSEvent) {
        onMouseMoved?(convert(event.locationInWindow, from: nil))
    }

    /// More reliable than `addCursorRect(_:cursor:)` for a non-activating panel:
    /// cursor rects are rebuilt through `resetCursorRects`, which AppKit invalidates
    /// on window-activation boundaries a panel that never activates does not cross.
    /// The tracking area's `.cursorUpdate` gets us the event directly.
    public override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    // MARK: - Mouse

    public override func mouseDown(with event: NSEvent) {
        mouseDownLocation = convert(event.locationInWindow, from: nil)
        isDragging = false
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownLocation else { return }
        let current = convert(event.locationInWindow, from: nil)

        if !isDragging {
            guard hypot(current.x - start.x, current.y - start.y) >= Self.dragThreshold else { return }
            isDragging = true

            // Hand the whole gesture to WindowServer if nothing needs the positions.
            // `performDrag` runs its own event loop and does not return until the
            // drag ends, so this must be the last thing done for this event.
            if usesSystemWindowDrag {
                mouseDownLocation = nil
                isDragging = false
                window?.performDrag(with: event)
                return
            }
            onDragBegan?(start)
        }
        onDragged?(current)
    }

    public override func mouseUp(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        defer {
            mouseDownLocation = nil
            isDragging = false
        }
        if isDragging {
            onDragEnded?(location)
        } else if mouseDownLocation != nil {
            onClick?()
        }
    }

    public override func rightMouseDown(with event: NSEvent) {
        // Handled here rather than by returning a `menu(for:)` so the caller can
        // build the menu against live engine state — the item titles are worded per
        // species and the perch item's enablement depends on what windows exist.
        onRightClick?(event)
    }
}
