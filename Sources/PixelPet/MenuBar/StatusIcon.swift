import AppKit
import QuartzCore

/// Posted when the user ⌘-drags the status item off the menu bar.
///
/// `NSStatusItem.behavior = .removalAllowed` is a real, silent exit: the app
/// keeps running with no visible affordance. Somebody has to notice, so the KVO
/// observer broadcasts it here rather than swallowing it.
public extension Notification.Name {
    static let pixelPetStatusItemRemoved = Notification.Name("PixelPetStatusItemRemoved")
}

/// The menu bar glyph.
///
/// v1 set `button.title = "🐾"`. That single line is the loudest amateur signal
/// the app emits, and not for taste reasons — an emoji in the menu bar:
///
/// - cannot tint, so it stays full-colour against a monochrome bar;
/// - cannot invert for a dark menu bar (or for the *one* dark menu bar on a
///   multi-monitor setup where the other display is light);
/// - cannot dim when the app is inactive;
/// - ignores Reduce Transparency and Increase Contrast entirely;
/// - renders in the colour emoji font at a fixed size, so it sits at a different
///   optical weight and a different baseline from every neighbouring system icon.
///
/// The fix for all six at once is a **template image**: alpha-only artwork that
/// the system tints itself, per display, per appearance, per active state. It is
/// also the only correct fix for multi-monitor setups where each display can be
/// running a different menu bar theme — there is no API to ask "what colour is
/// the menu bar on the display this button is currently drawn on", because you
/// are not supposed to need one.
@MainActor
public final class StatusIcon: NSObject {
    // MARK: Geometry
    //
    // The glyph is 16×16 pt inside a 22 pt working area. 22 is the *working
    // area*, not the bar height — the menu bar has been 24 pt since Big Sur and
    // notched Macs run anywhere from 27 to 43 pt. Hardcoding a bar height is how
    // an icon ends up visibly mis-centred on exactly the machines you don't own.
    // We never measure the bar; we hand AppKit a 16 pt image and let it centre.
    private static let glyphSide: CGFloat = 16

    /// Apple's convention for a disabled or inactive element. Built as opacity
    /// of a single black rather than a lighter grey, so the system's own tinting
    /// still applies on top of it.
    private static let asleepOpacity: CGFloat = 0.35

    private let statusItem: NSStatusItem
    private var removalObservation: NSKeyValueObservation?
    private var isAwake = true

    /// Animate the one-second settle when the pet wakes or falls asleep.
    ///
    /// Note what this does *not* control: there is no idle animation to turn
    /// off, because there is no idle animation. A permanently animating menu bar
    /// icon reads as a screensaver, burns CPU on a machine that is otherwise
    /// asleep, and is the single most common reason people uninstall menu bar
    /// toys. We animate on state change only, settle inside ~1 s, and then hold
    /// a static frame forever.
    public var animatesOnStateChange: Bool = true

    /// Which glyph to draw. Changing it redraws immediately.
    public var style: MenuBarIconStyle = .pixelPaw {
        didSet {
            guard style != oldValue else { return }
            refreshImage(animated: false)
        }
    }

    /// Called on the main actor when the user ⌘-drags the item out of the bar.
    public var onRemovedFromMenuBar: (() -> Void)?

    public init(statusItem: NSStatusItem) {
        self.statusItem = statusItem
        super.init()

        // A fixed glyph with no text: square length, so we never jitter the
        // width of everything to our left as state changes.
        statusItem.length = NSStatusItem.squareLength

        // Position survives relaunch. Without this the item reappears wherever
        // the system feels like putting it, which reads as the app forgetting
        // something the user deliberately arranged.
        statusItem.autosaveName = "PixelPetStatusItem"

        // ⌘-drag off the bar is a real macOS gesture and users expect it to
        // work. Allowing it costs nothing as long as somebody observes it.
        statusItem.behavior = .removalAllowed

        if let button = statusItem.button {
            // Clear v1's emoji title explicitly — a leftover title draws *beside*
            // the image rather than being replaced by it.
            button.title = ""
            button.imagePosition = .imageOnly
            button.toolTip = "Pixel Pet"
        }

        refreshImage(animated: false)
        observeRemoval()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(statusItemWasRemoved),
            name: .pixelPetStatusItemRemoved,
            object: nil
        )
    }

    deinit {
        // `removalObservation` and the notification observer both hold us
        // indirectly; invalidate rather than relying on deallocation order.
        removalObservation?.invalidate()
    }

    // MARK: - State

    /// Awake draws the glyph at full alpha; asleep draws the *same* glyph at 35%.
    /// Same silhouette, one variable — so the icon never looks like a different
    /// icon, only like the same pet with the lights off.
    public func setAwake(_ awake: Bool) {
        guard awake != isAwake else { return }
        isAwake = awake
        refreshImage(animated: animatesOnStateChange && !Self.prefersReducedMotion)
    }

    /// A one-time attention pulse: two gentle scale beats over ~0.6 s.
    ///
    /// Used by first run (so the user's eye goes to the *real* status item
    /// rather than a picture of one in the welcome window) and by
    /// `applicationShouldHandleReopen` — launching an already-running app from
    /// Finder or Spotlight must visibly do something, and if the pet is hidden
    /// behind a full-screen window the menu bar is the only place it can happen.
    public func pulse() {
        guard !Self.prefersReducedMotion else { return }
        guard let button = statusItem.button else { return }

        let layer = Self.prepareLayerForCentredScaling(button)
        let beat = CAKeyframeAnimation(keyPath: "transform.scale")
        beat.values = [1.0, 1.16, 1.0, 1.12, 1.0]
        beat.keyTimes = [0, 0.18, 0.40, 0.58, 1.0]
        beat.duration = 0.6
        beat.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer?.add(beat, forKey: "pixelPetPulse")
    }

    // MARK: - Drawing

    private func refreshImage(animated: Bool) {
        guard let button = statusItem.button else { return }

        if animated, let layer = Self.prepareLayerForCentredScaling(button) {
            // Crossfade the contents and let a shallow scale settle underneath
            // it. Both finish well inside a second, then nothing moves again.
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.28
            layer.add(fade, forKey: "pixelPetStateFade")

            let settle = CAKeyframeAnimation(keyPath: "transform.scale")
            settle.values = [1.0, isAwake ? 1.12 : 0.92, 1.0]
            settle.keyTimes = [0, 0.35, 1.0]
            settle.duration = 0.45
            settle.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(settle, forKey: "pixelPetStateSettle")
        }

        let image = Self.glyphImage(style: style, awake: isAwake)
        button.image = image

        // An unlabelled status item is a VoiceOver dead end: the user hears
        // "button" and has no way to find out whose button it is.
        button.image?.accessibilityDescription = "Pixel Pet"
        button.setAccessibilityLabel("Pixel Pet")
    }

    /// The glyph, as a template image, at the requested state.
    ///
    /// Public because the welcome window shows the *actual* glyph in its
    /// menu-bar illustration — drawing a second, hand-made approximation there
    /// is how the picture and the real thing drift apart.
    public static func glyphImage(style: MenuBarIconStyle, awake: Bool) -> NSImage {
        let alpha = awake ? 1.0 : asleepOpacity
        switch style {
        case .pixelPaw:
            return pixelPawImage(alpha: alpha)
        case .systemSymbol:
            return symbolImage(alpha: alpha)
        }
    }

    // MARK: 1-bit pixel artwork
    //
    // We ship no image files — every sprite in this app is drawn at runtime, and
    // the menu bar glyph is no exception. Pixel art is also the one style that
    // genuinely *benefits* from template rendering, because it is already 1-bit:
    // there is no anti-aliasing to lose and no colour to flatten.
    //
    // A 16×16 grid, one character per pixel. Row 0 is the top row, matching
    // NSBitmapImageRep's own top-left origin so the art reads the same in the
    // source as it does on screen.
    private static let pawGrid: [String] = [
        "................",
        ".....#....#.....",
        "....###..###....",
        ".#..###..###..#.",
        "###..#....#..###",
        "###..........###",
        ".#............#.",
        ".....######.....",
        "...##########...",
        "..############..",
        "..############..",
        "..############..",
        "..############..",
        "...##########...",
        ".....######.....",
        "................"
    ]

    private static func pixelPawImage(alpha: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: glyphSide, height: glyphSide))

        // Both 1× and 2× representations, each an exact integer multiple of the
        // grid. Never let the system interpolate pixel art up to Retina — that
        // is how a crisp 1-bit glyph turns into a grey smudge.
        for scale in [1, 2] {
            if let rep = pawRepresentation(scale: scale, alpha: alpha) {
                image.addRepresentation(rep)
            }
        }

        // The whole point. Alpha-only; the system supplies the colour.
        image.isTemplate = true
        image.accessibilityDescription = "Pixel Pet"
        return image
    }

    private static func pawRepresentation(scale: Int, alpha: CGFloat) -> NSBitmapImageRep? {
        let side = Int(glyphSide) * scale
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: side,
            pixelsHigh: side,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        // Declaring the *point* size is what marks this rep as 1× or 2×.
        rep.size = NSSize(width: glyphSide, height: glyphSide)

        guard let pixels = rep.bitmapData else { return nil }
        let bytesPerRow = rep.bytesPerRow
        memset(pixels, 0, bytesPerRow * side)

        // Shading is opacity of a single black, never a lighter grey: a grey
        // would survive template tinting as a *colour* and break in dark mode.
        let value = UInt8(max(0, min(255, (alpha * 255).rounded())))
        let hash = UInt8(ascii: "#")

        for row in 0..<Int(glyphSide) {
            let line = Array(pawGrid[row].utf8)
            guard line.count == Int(glyphSide) else { continue }
            for column in 0..<Int(glyphSide) where line[column] == hash {
                for dy in 0..<scale {
                    for dx in 0..<scale {
                        let y = row * scale + dy
                        let x = column * scale + dx
                        let offset = y * bytesPerRow + x * 4
                        // Premultiplied black: RGB stays 0, alpha carries the ink.
                        pixels[offset + 3] = value
                    }
                }
            }
        }

        return rep
    }

    /// SF Symbols is the fallback, not the destination — a stock pawprint is not
    /// the brand. Offered as a preference for people who want their menu bar
    /// visually uniform above all else.
    private static func symbolImage(alpha: CGFloat) -> NSImage {
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: "Pixel Pet")?
            .withSymbolConfiguration(configuration) else {
            return pixelPawImage(alpha: alpha)
        }

        guard alpha < 1 else {
            symbol.isTemplate = true
            return symbol
        }

        // Compose the dimmed variant ourselves; a template image carries no
        // opacity of its own, so 35% has to be baked into the alpha channel.
        let dimmed = NSImage(size: symbol.size)
        dimmed.lockFocus()
        symbol.draw(
            in: NSRect(origin: .zero, size: symbol.size),
            from: .zero,
            operation: .sourceOver,
            fraction: alpha
        )
        dimmed.unlockFocus()
        dimmed.isTemplate = true
        dimmed.accessibilityDescription = "Pixel Pet"
        return dimmed
    }

    // MARK: - Removal
    //
    // KNOWN BUG, DESIGN AROUND IT:
    //
    // Setting `statusItem.isVisible = false` and then back to `true` re-inserts
    // the item at the far left of the menu bar, discarding the position the user
    // arranged and that `autosaveName` was supposed to protect. There is no
    // supported way to put it back where it was.
    //
    // Therefore: **never build a hide/show toggle on `isVisible`.** The "Show pet
    // on desktop" setting hides the *pet* — the panel — and leaves the status
    // item exactly where it is. The status item is the app's only remaining
    // affordance when the pet is hidden; taking it away at the same time is how
    // an app becomes unquittable-looking. The only legitimate way for the item to
    // leave the bar is the user's own ⌘-drag, which we observe below.

    private func observeRemoval() {
        removalObservation = statusItem.observe(\.isVisible, options: [.new]) { _, change in
            guard change.newValue == false else { return }
            // Deliberately captures nothing: the observation block is not
            // main-actor isolated, so it hands off through a notification rather
            // than reaching back into `self`.
            NotificationCenter.default.post(name: .pixelPetStatusItemRemoved, object: nil)
        }
    }

    @objc private func statusItemWasRemoved() {
        onRemovedFromMenuBar?()
    }

    // MARK: - Helpers

    private static var prefersReducedMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// A layer-backed `NSView` gets an anchor point of (0, 0), so a naive scale
    /// animation grows out of the bottom-left corner instead of the centre.
    /// Re-centre the anchor and compensate the position once, before animating.
    @discardableResult
    private static func prepareLayerForCentredScaling(_ view: NSView) -> CALayer? {
        view.wantsLayer = true
        guard let layer = view.layer else { return nil }

        let centre = CGPoint(x: 0.5, y: 0.5)
        if layer.anchorPoint != centre {
            layer.anchorPoint = centre
            layer.position = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        }
        return layer
    }
}
