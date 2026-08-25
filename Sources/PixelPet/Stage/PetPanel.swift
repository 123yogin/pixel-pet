import AppKit
import PixelPetKit

/// The window the pet lives in.
///
/// ## The layer moves every frame; the window moves rarely
///
/// v1 called `setFrame` on this panel on every physics tick — 30 window-geometry
/// changes a second, each an IPC round trip to the window server, and since Sonoma
/// each one also synchronised to vsync. The panel is now roughly three sprite widths
/// across and the sprite is a `CALayer` inside it, so ordinary motion is a matrix
/// update the render server applies on its own. The window only moves when the pet
/// approaches its edge, a few times per walk rather than a hundred times.
/// docs/ARCHITECTURE.md §6, docs/PLATFORM.md §2.
///
/// An oversized transparent window is only safe because of `HitMask`: `StageView`
/// returns `nil` from `hitTest` everywhere the current frame is transparent, so the
/// empty three-quarters of the panel passes clicks through to whatever is beneath.
/// Without that, this change would have put an invisible 288 pt dead zone on the
/// user's desktop.
@MainActor
public final class PetPanel: NSPanel {

    /// Panel side as a multiple of the sprite. Three is the smallest value that lets
    /// a full walk step happen without a window move at either end; larger wastes
    /// backing store, and the store is what makes the full-screen-window approach
    /// untenable in the first place (~95 MB per display).
    private static let panelScale: CGFloat = 3

    /// How close the sprite may get to the panel edge before the panel recentres, as
    /// a fraction of the sprite side. At 0.5 the pet is half a body from the edge —
    /// far enough that the recentre is never visible as a clip.
    private static let recentreMargin: CGFloat = 0.5

    private let engine: PetEngine
    private let petMenu: PetMenu
    private let stage: StageView
    private let petLayer = PetLayer()

    private var initialDragOffset: CGPoint = .zero
    private var isDraggingWindow = false

    /// What the layer was last given, so a tick that changes nothing costs nothing.
    private var lastRendered: (skin: PetSkin, state: PetState, frame: Int, blink: Bool)?

    public init(engine: PetEngine) {
        self.engine = engine
        self.petMenu = PetMenu(engine: engine)

        let sprite = engine.petSize
        let side = sprite * Self.panelScale
        self.stage = StageView(frame: NSRect(x: 0, y: 0, width: side, height: side))

        super.init(
            contentRect: NSRect(x: engine.position.x, y: engine.position.y, width: side, height: side),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        level = .floating
        // `.canJoinAllApplications` is the modern flag: `.fullScreenAuxiliary` only
        // ever covered *our own* fullscreen window, so v1's pet vanished the moment
        // any other app went fullscreen. `.stationary` keeps the pet still during
        // Mission Control's zoom, and `.ignoresCycle` keeps it out of ⌘`.
        // docs/PLATFORM.md §3.
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .stationary, .ignoresCycle]
        isMovableByWindowBackground = false
        hidesOnDeactivate = false

        petLayer.setSize(sprite)
        stage.renderedSide = sprite
        stage.layer?.addSublayer(petLayer.layer)
        contentView = stage

        wireStage()
        centrePanel(on: engine.position)
        render()
    }

    override public var canBecomeKey: Bool { false }
    override public var canBecomeMain: Bool { false }

    /// The view the display link is attached to. The link follows this view across
    /// displays and suspends itself when the view is off-screen, which is a large part
    /// of why the macOS 14 API was worth the deployment bump (ADR-0002).
    public var displayLinkTarget: NSView { stage }

    // MARK: - Per-frame update

    /// Push the engine's current state into the layer. Called once per display link
    /// tick, after `PetEngine.tick(dt:)`.
    public func render() {
        let key = (engine.skin, engine.state, engine.frameIndex, engine.isBlinking)

        if lastRendered == nil || lastRendered! != key {
            lastRendered = key
            if let frame = SpriteRenderer.shared.frame(
                skin: key.0,
                state: key.1,
                frame: key.2,
                blink: key.3
            ) {
                let cell = engine.petSize / CGFloat(frame.gridSide)
                petLayer.setSprite(frame.sprite, cellSize: cell)
                petLayer.setShadow(frame.shadow)
                stage.hitMask = HitMask(opaqueCells: frame.opaqueCells, side: frame.gridSide)

                // The shadow shrinks toward the contact point when the pet is
                // genuinely airborne, and is hidden outright while it is being
                // dragged — a shadow under a pet held in mid-air implies a floor
                // directly beneath the cursor, which there isn't.
                switch key.1 {
                case .dragged:            petLayer.setShadowScale(0)
                case .falling:            petLayer.setShadowScale(0.6)
                default:                  petLayer.setShadowScale(1)
                }
            }
        }

        // Position is updated every tick regardless: the sprite can be unchanged
        // while the body is still moving.
        if !isDraggingWindow {
            recentrePanelIfNeeded()
        }
        placeLayer()
    }

    private func placeLayer() {
        let originInPanel = CGPoint(
            x: engine.position.x - frame.minX,
            y: engine.position.y - frame.minY
        )
        petLayer.move(to: originInPanel, backingScale: screen?.backingScaleFactor ?? 2)
        // `StageView` measures its hit mask from the sprite's origin, so the two must
        // be written together or the clickable region trails the sprite.
        stage.spriteOrigin = originInPanel
    }

    // MARK: - Panel placement

    private func centrePanel(on petOrigin: CGPoint) {
        let inset = engine.petSize * (Self.panelScale - 1) / 2
        setFrameOrigin(CGPoint(x: petOrigin.x - inset, y: petOrigin.y - inset))
    }

    /// Move the window only when the sprite is nearing its edge.
    private func recentrePanelIfNeeded() {
        let sprite = engine.petSize
        let margin = sprite * Self.recentreMargin
        let originInPanel = CGPoint(
            x: engine.position.x - frame.minX,
            y: engine.position.y - frame.minY
        )

        let needsMove = originInPanel.x < margin
            || originInPanel.y < margin
            || originInPanel.x + sprite > frame.width - margin
            || originInPanel.y + sprite > frame.height - margin

        guard needsMove else { return }
        centrePanel(on: engine.position)
    }

    // MARK: - Input

    private func wireStage() {
        stage.onClick = { [weak self] in
            self?.engine.triggerHappy()
        }

        stage.onRightClick = { [weak self] event in
            guard let self else { return }
            // No visibility toggle in this menu: hiding the pet from the pet's own
            // menu would remove the only surface that could bring it back.
            NSMenu.popUpContextMenu(self.petMenu.build(), with: event, for: self.stage)
        }

        stage.onDragBegan = { [weak self] pointInView in
            guard let self else { return }
            self.isDraggingWindow = true
            self.engine.state = .dragged
            // Offset from the sprite's own origin, not the window's — the window is
            // three times the sprite and its origin is nowhere near the cursor.
            self.initialDragOffset = CGPoint(
                x: pointInView.x - (self.engine.position.x - self.frame.minX),
                y: pointInView.y - (self.engine.position.y - self.frame.minY)
            )
        }

        stage.onDragged = { [weak self] pointInView in
            guard let self, self.isDraggingWindow else { return }
            let inPanel = CGPoint(
                x: pointInView.x - self.initialDragOffset.x,
                y: pointInView.y - self.initialDragOffset.y
            )
            self.engine.position = CGPoint(
                x: self.frame.minX + inPanel.x,
                y: self.frame.minY + inPanel.y
            )
            // Recentre while dragging too, or the pet would hit the panel edge and
            // stop following the cursor.
            self.centrePanel(on: self.engine.position)
            self.placeLayer()
        }

        stage.onDragEnded = { [weak self] _ in
            guard let self, self.isDraggingWindow else { return }
            self.isDraggingWindow = false

            if self.engine.staysWherePut {
                // This release *is* the placement: the height the user let go at
                // becomes the pet's floor from now on.
                self.engine.anchorToCurrentPosition()
                self.engine.state = .idle
            } else {
                // Hand back to physics rather than to `.idle`: the pet was probably
                // released in mid-air, and gravity should take it from here.
                self.engine.state = .falling
            }
        }
    }
}
