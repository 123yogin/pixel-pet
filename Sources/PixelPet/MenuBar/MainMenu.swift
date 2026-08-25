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
/// Deliberately minimal. There is no File, Edit or Window menu because there are no
/// documents, no text fields and no windows in the ordinary sense: the pet lives in a
/// borderless non-activating panel. An empty File menu is worse than no File menu.
@MainActor
enum MainMenu {

    /// Build and install it. Call before the app finishes launching.
    static func install(appName: String) {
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

        NSApp.mainMenu = main
    }
}
