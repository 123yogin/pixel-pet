import AppKit
import Combine
import PixelPetKit

/// Owns the status item: its glyph, its menu, and the one gesture that can take it
/// away.
@MainActor
public final class MenuBarManager {
    private let prefs: Preferences
    private var statusItem: NSStatusItem?
    private var icon: StatusIcon?
    private var engine: PetEngine
    private var petPanel: PetPanel
    private let menu: PetMenu
    private var subscriptions: Set<AnyCancellable> = []

    public init(
        engine: PetEngine,
        petPanel: PetPanel,
        prefs: Preferences = .shared,
        openSettings: @escaping () -> Void
    ) {
        self.engine = engine
        self.petPanel = petPanel
        self.prefs = prefs
        var toggle: (() -> Void)?
        var visible: (() -> Bool)?
        self.menu = PetMenu(
            engine: engine,
            toggleVisibility: { toggle?() },
            isPetVisible: { visible?() ?? true },
            openSettings: openSettings
        )
        // Assigned after `self` exists; the closures above are only called from menu
        // handling, which cannot run before init returns.
        toggle = { [weak self] in self?.toggleVisibility() }
        visible = { [weak self] in self?.petPanel.isVisible ?? false }
        setupMenuBar()
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item

        // A template image, never `button.title = "🐾"`. An emoji in the menu bar
        // cannot tint, cannot invert for a dark bar, cannot dim when the app is
        // inactive, and sits at a different optical weight from every system icon
        // beside it — see `StatusIcon` for the full list.
        let icon = StatusIcon(statusItem: item)
        icon.style = prefs.menuBarIconStyle
        icon.animatesOnStateChange = prefs.animateMenuBarIcon
        icon.onRemovedFromMenuBar = { [weak self] in
            // ⌘-dragging the item out is a real gesture and it is allowed, but it
            // removes the app's most visible surface. Bringing the pet forward is the
            // answer rather than re-inserting the item: it undoes nothing the user
            // asked for, and the pet's own right-click menu carries everything the
            // status menu did apart from Hide Pet. The Dock tile is the other way
            // back, which is why this is survivable at all now that the app is
            // `.regular`.
            guard let self else { return }
            self.prefs.showPet = true
            self.petPanel.orderFrontRegardless()
        }
        self.icon = icon

        // Built once and refreshed by `PetMenu`'s delegate on each open.
        item.menu = menu.build()

        // The two icon preferences are the icon's own business, so they are applied
        // here rather than routed through the `AppDelegate`.
        prefs.$menuBarIconStyle
            .sink { [weak self] style in self?.icon?.style = style }
            .store(in: &subscriptions)
        prefs.$animateMenuBarIcon
            .sink { [weak self] animates in self?.icon?.animatesOnStateChange = animates }
            .store(in: &subscriptions)
    }

    /// Two gentle beats on the real status item. The welcome window calls this so the
    /// user's eye lands on the actual glyph rather than on the picture of one in the
    /// window.
    public func pulse() {
        icon?.pulse()
    }

    /// Dims the glyph to 35% while the pet sleeps. Same silhouette, one variable — so
    /// the menu bar reports the pet's state without ever looking like a different app.
    public func setAwake(_ awake: Bool) {
        icon?.setAwake(awake)
    }

    /// The menu item writes the *preference*, not the panel, so hiding the pet from
    /// the menu and hiding it from Settings are one switch with one stored value
    /// instead of two that disagree after a relaunch. `AppDelegate` applies it.
    private func toggleVisibility() {
        prefs.showPet = !petPanel.isVisible
    }
}
