import AppKit
import PixelPetKit

/// Wires the pieces together and owns the one clock.
///
/// The shape to preserve: **`DisplayLinkDriver` is the only thing in the app that
/// schedules work.** Everything else is advanced by it. v1 had four `Timer`s that
/// drifted against each other and could not be suspended coherently, so "is the app
/// doing anything right now?" had four answers. Now it has one, and `PowerPolicy`
/// owns it. docs/ARCHITECTURE.md §3.
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var engine: PetEngine!
    private var petPanel: PetPanel!
    private var menuBarManager: MenuBarManager!
    private var power: PowerPolicy!
    private var driver: DisplayLinkDriver!
    private var sound: SoundBoard!

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // `.regular`, not `.accessory`: a Dock tile is what makes this feel like an
        // app you launched rather than a background process. Right-click the tile to
        // quit, and it appears in ⌘-Tab.
        //
        // The pet itself is unaffected — it lives in a `.nonactivatingPanel` and still
        // never takes focus or blocks content, which is the actual non-negotiable
        // (CLAUDE.md item 4). The activation policy governs Dock and ⌘-Tab presence,
        // not whether the panel steals clicks.
        NSApp.setActivationPolicy(.regular)

        // A `.regular` app with no main menu gets a bare strip and a dead ⌘Q.
        MainMenu.install(appName: "Pixel Pet")

        engine = PetEngine()
        petPanel = PetPanel(engine: engine)
        petPanel.orderFrontRegardless()

        menuBarManager = MenuBarManager(engine: engine, petPanel: petPanel)

        // Off by default, and pointedly not `NSSound.beep()`. v1 played the system
        // *alert* sound on landing, perching and every click — the sound macOS uses to
        // say "you did something wrong", fired by a cat sitting down.
        sound = SoundBoard()
        engine.onLanded = { [weak self] in self?.sound.play(.land) }
        engine.onPetted = { [weak self] in self?.sound.play(.pet) }

        // Rasterize this skin's frames up front. 208 frames of 32×32 is a few
        // milliseconds, and doing it lazily means the first walk cycle hitches while
        // the pet is already moving — the one moment the user is watching it.
        SpriteRenderer.shared.warm(skin: engine.skin)

        power = PowerPolicy()
        driver = DisplayLinkDriver(power: power)

        // Occlusion is the big win: a pet behind a fullscreen window is doing no
        // work at all rather than animating into a surface nobody composites.
        power.observeOcclusion(of: petPanel)
        power.onChange = { [weak self] in
            self?.driver.powerStateDidChange()
        }

        driver.onTick = { [weak self] dt in
            guard let self else { return }
            self.engine.tick(dt: dt)
            self.petPanel.render()
            // Lets `PowerPolicy` drop to its throttled frame-rate band when the pet
            // is doing nothing that needs 120 Hz. A resting pet on a ProMotion
            // display is the common case, not the edge case.
            self.power.petIsIdle = !self.engine.state.isMoving
        }

        driver.attach(to: petPanel.displayLinkTarget)
        driver.start()
    }

    /// Clicking the Dock tile (or the app in Finder) while it is already running shows
    /// the pet again. With a Dock tile this is the obvious gesture for "bring it
    /// back", and without this handler it would do nothing at all — the app has no
    /// ordinary windows for AppKit to un-minimise.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        petPanel.orderFrontRegardless()
        return true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        driver.stop()
    }
}
