import AppKit
import PixelPetKit

@MainActor
public final class MenuBarManager {
    private var statusItem: NSStatusItem?
    private var engine: PetEngine
    private var petPanel: PetPanel
    private let menu: PetMenu

    public init(engine: PetEngine, petPanel: PetPanel) {
        self.engine = engine
        self.petPanel = petPanel
        var toggle: (() -> Void)?
        var visible: (() -> Bool)?
        self.menu = PetMenu(
            engine: engine,
            toggleVisibility: { toggle?() },
            isPetVisible: { visible?() ?? true }
        )
        // Assigned after `self` exists; the closures above are only called from menu
        // handling, which cannot run before init returns.
        toggle = { [weak self] in self?.toggleVisibility() }
        visible = { [weak self] in self?.petPanel.isVisible ?? false }
        setupMenuBar()
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem?.button {
            button.title = "\u{1F43E}"
            button.toolTip = "Pixel Pet"
        }

        // Built once and refreshed by `PetMenu`'s delegate on each open.
        statusItem?.menu = menu.build()
    }

    private func toggleVisibility() {
        if petPanel.isVisible {
            petPanel.orderOut(nil)
        } else {
            petPanel.makeKeyAndOrderFront(nil)
        }
    }
}
