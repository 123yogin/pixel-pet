import AppKit
import PixelPetKit

/// The one menu, shared by the menu-bar item and the pet's right-click menu.
///
/// ## Why it is this short
///
/// The menu had fourteen items. Six of them commanded a pose — "Stretch & Yawn",
/// "Wash Paw & Face", "Chase the Yarn" — and four of those six were poses the idle
/// scheduler already picked on its own, so the menu was a remote control for
/// behaviour that was going to happen anyway. Two more steered the pet left and
/// right, which a drag already does. One was labelled "Follow Mouse Pointer" and
/// did not follow anything: it walked to the cursor once, sat down, and cleared its
/// own flag. One more, "Sit on Nearest Window", duplicated dragging the pet onto a
/// window with perching switched on. And a disabled row at the top restated the
/// pet's name, which the checkmark below it already showed.
///
/// What survives is the set that cannot be expressed any other way:
///
/// | Item | Why it stays |
/// | --- | --- |
/// | The two pets | The only genuine choice in the app |
/// | Hide Pet | Nothing else gets the pet off the screen without quitting |
/// | Stay Where I Put It | Turns gravity off, so the pet lives where you drop it |
/// | Perch on Window Edges | A real preference; some people want the desktop floor only |
/// | Reset Position | The escape hatch. A display unplug can leave the pet at coordinates that map to no screen |
/// | Settings… | Menu-bar menu only. The one door to everything this menu deliberately does not carry |
/// | Quit | Mandatory for an `.accessory` app with no Dock tile |
///
/// `Settings…` is the only item added since the cut, and it does not reopen the
/// argument: it *is* the cut. Every preference the menu no longer carries — size,
/// speed, sound, launch at login — lives behind one row instead of six, and the
/// ellipsis says it opens a window rather than doing something.
///
/// The rule behind the cut is V2-PLAN §4: *prefer the fix that removes work over the
/// fix that adds a setting.* A pet you have to operate is not a companion, and every
/// item removed here is behaviour the pet now does unprompted — see
/// `PetSpecies.wanderChance`, which exists precisely because the walk commands went
/// away and something had to make the pet cross the desktop on its own.
@MainActor
public final class PetMenu: NSObject, NSMenuDelegate {

    private let engine: PetEngine

    /// Supplied only by the menu-bar item. The pet's own right-click menu omits it:
    /// an item that hides the very thing you right-clicked, leaving no way to get it
    /// back from that menu, is a trap.
    private let toggleVisibility: (() -> Void)?
    private let isPetVisible: (() -> Bool)?

    /// Also menu-bar only, for a different reason than `toggleVisibility`.
    ///
    /// Settings belongs on the two surfaces a user reaches for when they want to
    /// *configure* an app — the menu-bar item and the application menu's `⌘,`. The
    /// pet's own right-click menu is a surface you arrive at by poking the animal,
    /// and a window opening on top of the desktop is not what poking an animal
    /// should do. It also cannot be reached at all while the pet is hidden, so it
    /// is the wrong home for the one door to everything else.
    private let openSettings: (() -> Void)?

    public init(
        engine: PetEngine,
        toggleVisibility: (() -> Void)? = nil,
        isPetVisible: (() -> Bool)? = nil,
        openSettings: (() -> Void)? = nil
    ) {
        self.engine = engine
        self.toggleVisibility = toggleVisibility
        self.isPetVisible = isPetVisible
        self.openSettings = openSettings
        super.init()
    }

    // MARK: - Building

    public func build() -> NSMenu {
        let menu = NSMenu(title: "Pixel Pet")
        menu.delegate = self

        // The pets, inline. A submenu for two entries is a click to reveal
        // information that fits on screen already.
        for skin in PetSkin.allCases {
            let item = NSMenuItem(
                title: skin.rawValue,
                action: #selector(selectSkin(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = skin.rawValue
            menu.addItem(item)
        }

        menu.addItem(.separator())

        if toggleVisibility != nil {
            let hide = NSMenuItem(title: "Hide Pet", action: #selector(toggleVisibilityAction), keyEquivalent: "")
            hide.target = self
            hide.identifier = Self.visibilityIdentifier
            menu.addItem(hide)
        }

        let stayPut = NSMenuItem(title: "Stay Where I Put It", action: #selector(toggleStayPut), keyEquivalent: "")
        stayPut.target = self
        stayPut.identifier = Self.stayPutIdentifier
        menu.addItem(stayPut)

        let perch = NSMenuItem(title: "Perch on Window Edges", action: #selector(togglePerch), keyEquivalent: "")
        perch.target = self
        perch.identifier = Self.perchIdentifier
        menu.addItem(perch)

        menu.addItem(.separator())

        let reset = NSMenuItem(title: "Reset Position", action: #selector(resetPosition), keyEquivalent: "")
        reset.target = self
        menu.addItem(reset)

        if openSettings != nil {
            // ⌘, alongside the title, matching the application menu's own item —
            // the shortcut is muscle memory and a user who learns it from one
            // menu should not find it missing from the other. It routes through
            // the main menu, which exists because the app is `.regular`.
            let settings = NSMenuItem(title: "Settings\u{2026}", action: #selector(openSettingsAction), keyEquivalent: ",")
            settings.target = self
            menu.addItem(settings)
        }

        menu.addItem(.separator())

        // ⌘Q only on the menu-bar menu. In a context menu a key equivalent is
        // decoration — there is no key window for it to route through.
        let quit = NSMenuItem(
            title: "Quit",
            action: #selector(quit),
            keyEquivalent: toggleVisibility != nil ? "q" : ""
        )
        quit.target = self
        menu.addItem(quit)

        refresh(menu)
        return menu
    }

    // MARK: - State

    private static let perchIdentifier = NSUserInterfaceItemIdentifier("perch")
    private static let stayPutIdentifier = NSUserInterfaceItemIdentifier("stayPut")
    private static let visibilityIdentifier = NSUserInterfaceItemIdentifier("visibility")

    /// The menu-bar menu is built once at launch, so every stateful item has to be
    /// re-read each time it opens rather than captured when it was created.
    public func menuNeedsUpdate(_ menu: NSMenu) {
        refresh(menu)
    }

    private func refresh(_ menu: NSMenu) {
        for item in menu.items {
            if let raw = item.representedObject as? String {
                item.state = (raw == engine.skin.rawValue) ? .on : .off
            }
            switch item.identifier {
            case Self.stayPutIdentifier:
                item.state = engine.staysWherePut ? .on : .off
            case Self.perchIdentifier:
                item.state = engine.perchOnWindows ? .on : .off
                // Greyed out rather than removed: landing on a window edge needs
                // something to pull the pet down onto it, so with gravity off this
                // setting cannot do anything. Disabling it says that; leaving it
                // clickable would offer two toggles that silently cancel each other.
                item.isEnabled = !engine.staysWherePut
            case Self.visibilityIdentifier:
                // The title states what the item will *do*, not what is true now —
                // a checkbox would be the other convention and this is a verb.
                item.title = (isPetVisible?() ?? true) ? "Hide Pet" : "Show Pet"
            default:
                break
            }
        }
    }

    // MARK: - Actions

    @objc private func selectSkin(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let skin = PetSkin(rawValue: raw) else { return }
        engine.skin = skin
    }

    @objc private func togglePerch() {
        engine.perchOnWindows.toggle()
    }

    @objc private func toggleStayPut() {
        engine.staysWherePut.toggle()
    }

    @objc private func toggleVisibilityAction() {
        toggleVisibility?()
    }

    @objc private func openSettingsAction() {
        openSettings?()
    }

    @objc private func resetPosition() {
        engine.resetToCenter()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}
