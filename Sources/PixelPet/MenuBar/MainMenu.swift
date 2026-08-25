import AppKit

/// The menu bar strip a Dock app is expected to have.
///
/// v1 and v2-so-far ran as an `.accessory` app — no Dock tile, no ⌘-Tab entry — so
/// there was nothing to put a menu bar on and `NSApp.mainMenu` was left nil. With a
/// Dock tile the app becomes `.regular`, and a `.regular` app with no main menu gets
/// a bare strip containing only the Apple menu: no application menu, no Quit item,
/// and **⌘Q does nothing**, because the key equivalent has no menu item to route to.
/// That is the actual reason this file exists — not decoration.
///
/// Deliberately minimal. There is no File menu and no Window menu: there are no
/// documents, and the only ordinary windows are Settings and the welcome window, both
/// of which are single and modeless. An empty File menu is worse than no File menu.
///
/// There *is* an Edit menu, and it is not decoration. `NSTextField` gets ⌘X/⌘C/⌘V/⌘A
/// by having those key equivalents routed to it from a menu — with no Edit menu the
/// shortcuts are simply dead, and the pet-name field in Settings and in the welcome
/// window is a field a user will paste into.
@MainActor
enum MainMenu {

    /// Build and install it. Call before the app finishes launching.
    ///
    /// - Parameters:
    ///   - settingsTarget: who receives `settingsAction`. Passed in rather than
    ///     left to `nil`-targeted first-responder dispatch: the pet's panel
    ///     refuses to become key, so on a launch where no ordinary window is open
    ///     there is no responder chain for `⌘,` to travel down and the item would
    ///     be permanently greyed out.
    static func install(appName: String, settingsTarget: AnyObject, settingsAction: Selector) {
        let main = NSMenu()

        // The application menu. Its *title* is ignored by AppKit — the system uses the
        // bundle name — but the first submenu is always treated as the app menu, so
        // this has to be added first.
        let appItem = NSMenuItem()
        let appMenu = NSMenu()

        appMenu.addItem(
            withTitle: "About \(appName)",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())

        // Third position, after About and its separator, is where macOS has put
        // this item since it was called Preferences, and `⌘,` is the systemwide
        // shortcut for it — a Mac user who cannot find Settings tries this before
        // anything else. Titled with an ellipsis because it opens a window.
        let settings = appMenu.addItem(
            withTitle: "Settings\u{2026}",
            action: settingsAction,
            keyEquivalent: ","
        )
        settings.target = settingsTarget
        appMenu.addItem(.separator())

        // ⌘H and ⌘⌥H are free from AppKit and mean the right thing here: the pet
        // disappears, the app keeps running. Same effect as the menu bar's "Hide Pet".
        appMenu.addItem(
            withTitle: "Hide \(appName)",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        let hideOthers = appMenu.addItem(
            withTitle: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(
            withTitle: "Show All",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())

        appMenu.addItem(
            withTitle: "Quit \(appName)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )

        appItem.submenu = appMenu
        main.addItem(appItem)

        main.addItem(editMenuItem())

        NSApp.mainMenu = main
    }

    /// Undo through Select All, all `nil`-targeted so they dispatch to whatever
    /// text field is currently editing. Nothing app-specific belongs here.
    private static func editMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Edit")

        menu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = menu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())

        menu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        menu.addItem(.separator())

        // Declared rather than left to AppKit's own insertion, so the two land in a
        // known place with the standard shortcut. AppKit still adds a copy of each
        // every time a text field starts editing — it made five of "Emoji & Symbols"
        // over one run — but every copy after the first arrives `isHidden`, so exactly
        // one of each is ever on screen. Nothing to clean up; worth writing down,
        // because the item list looks alarming in a debugger.
        menu.addItem(
            withTitle: "Start Dictation\u{2026}",
            action: Selector(("startDictation:")),
            keyEquivalent: ""
        )
        let emoji = menu.addItem(
            withTitle: "Emoji & Symbols",
            action: Selector(("orderFrontCharacterPalette:")),
            keyEquivalent: " "
        )
        emoji.keyEquivalentModifierMask = [.command, .control]

        item.title = "Edit"
        item.submenu = menu
        return item
    }
}
