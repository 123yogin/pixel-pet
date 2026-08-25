import AppKit
import Combine
import PixelPetKit

/// Wires the pieces together and owns the one clock.
///
/// The shape to preserve: **`DisplayLinkDriver` is the only thing in the app that
/// schedules work.** Everything else is advanced by it. v1 had four `Timer`s that
/// drifted against each other and could not be suspended coherently, so "is the app
/// doing anything right now?" had four answers. Now it has one, and `PowerPolicy`
/// owns it. docs/ARCHITECTURE.md §3.
///
/// The second shape: **`Preferences` is the only settings store.** The menu, the
/// status icon and the Settings window all read and write the same instance, so there
/// is no second copy to fall out of sync. What that instance does *not* do is reach
/// into the engine on its own — `applyPreferences()` below is the single place where a
/// stored value becomes running behaviour.
@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var engine: PetEngine!
    private var petPanel: PetPanel!
    private var menuBarManager: MenuBarManager!
    private var power: PowerPolicy!
    private var driver: DisplayLinkDriver!
    private var sound: SoundBoard!

    private let prefs = Preferences.shared
    private var prefsObserver: AnyCancellable?

    /// Created on first use and kept for the life of the app. Settings is modeless and
    /// single: a second window would be a second view of the same store, and the two
    /// title bars would immediately disagree about which pane is showing.
    private var settingsWindow: SettingsWindowController?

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
        MainMenu.install(
            appName: "Pixel Pet",
            settingsTarget: self,
            settingsAction: #selector(showSettings)
        )

        // Constructed before the engine, and that order is the whole point.
        //
        // `PetEngine.init` takes `power: any PowerState` defaulting to
        // `AlwaysOnPowerState()`, whose `reduceMotion` is permanently false. Building
        // the engine first and the policy eighteen lines later is exactly how the
        // Reduce Motion support shipped with eight passing tests and no effect on the
        // running app — the tests injected a policy, production silently did not.
        power = PowerPolicy()

        engine = PetEngine(power: power)
        petPanel = PetPanel(engine: engine)
        // Before the menu is built, not after: `PetMenu` reads the panel to decide
        // whether its item says "Hide Pet" or "Show Pet", and a menu built while the
        // panel is still un-ordered offers to show a pet that is already there.
        applyPetVisibility()

        menuBarManager = MenuBarManager(
            engine: engine,
            petPanel: petPanel,
            prefs: prefs,
            openSettings: { [weak self] in self?.showSettings() }
        )

        // Off by default, and pointedly not `NSSound.beep()`. v1 played the system
        // *alert* sound on landing, perching and every click — the sound macOS uses to
        // say "you did something wrong", fired by a cat sitting down.
        sound = SoundBoard(preferences: prefs)
        engine.onLanded = { [weak self] in self?.sound.play(.land) }
        engine.onPetted = { [weak self] in self?.sound.play(.pet) }

        // `@Published` fires from `willSet`, so the new value has not landed in the
        // property yet when a sink runs. Hopping to the next main-queue turn lets
        // every applier read committed state instead of guessing which one property
        // is mid-flight.
        prefsObserver = prefs.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.applyPreferences() }
        applyPreferences()

        // Rasterize this skin's frames up front. 208 frames of 32×32 is a few
        // milliseconds, and doing it lazily means the first walk cycle hitches while
        // the pet is already moving — the one moment the user is watching it.
        SpriteRenderer.shared.warm(skin: engine.skin)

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
            self.menuBarManager.setAwake(self.engine.state != .sleeping)
        }

        driver.attach(to: petPanel.displayLinkTarget)
        driver.start()

        // Last, and only on the very first launch. It has to come after the status
        // item exists, because the first thing it does is pulse it.
        WelcomeWindowController.showIfNeeded(
            prefs: prefs,
            onPulseStatusItem: { [weak self] in self?.menuBarManager.pulse() },
            // The name is stored by the window itself; nothing else has to happen on
            // finish. Naming the pet is the interaction, not a step in a setup flow —
            // there is no next screen and no state to advance.
            onFinish: { _ in }
        )
    }

    // MARK: - Preferences → running app

    /// The one place a stored preference becomes behaviour.
    ///
    /// Only the shell's own concerns are applied here. Anything owned by `PetEngine`
    /// is deliberately left for the merge that connects the two: the menu writes those
    /// properties on the engine directly, the engine persists them under the same
    /// defaults keys this store reads, and a second writer pushing stale copies back
    /// in would make the menu and the window fight each other.
    private func applyPreferences() {
        applyPetVisibility()
        sound.sync(with: prefs)

        applyEnginePreferences()
    }

    /// Push the Settings window's stored values onto the running engine.
    ///
    /// One direction only, and every write is guarded on inequality. That guard is
    /// what makes a second writer safe: the right-click menu sets these properties on
    /// the engine directly, the engine persists them to the same defaults keys this
    /// store reads, and `showSettings()` refreshes the store from the engine before
    /// the window appears. So the engine is the runtime source of truth and this is
    /// the editing surface — an unguarded push would let a stale copy from the store
    /// overwrite a change the menu had just made.
    private func applyEnginePreferences() {
        if let skin = PetSkin(rawValue: prefs.skin), engine.skin != skin {
            engine.skin = skin
            // Rasterize the new skin's frames before it is asked for one, or the first
            // walk cycle after a switch hitches while the pet is already moving.
            SpriteRenderer.shared.warm(skin: skin)
        }

        if engine.perchOnWindows != prefs.perchOnWindows {
            engine.perchOnWindows = prefs.perchOnWindows
        }
        if engine.staysWherePut != prefs.staysWherePut {
            engine.staysWherePut = prefs.staysWherePut
        }

        // No panel re-layout needed here: `PetPanel.render()` compares `engine.petSize`
        // against what it last rendered and re-lays itself out on the next frame, so
        // the panel, the layer, the hit mask and the sprite raster all follow from this
        // one assignment.
        let size = CGFloat(prefs.petSize)
        if engine.petSize != size { engine.petSize = size }

        let speed = CGFloat(prefs.walkSpeed)
        if engine.walkSpeed != speed { engine.walkSpeed = speed }
    }

    /// Ordering the panel in and out is the shell's own business — nothing else in the
    /// app touches it — so this is the one writer, and both the menu item and the
    /// Settings toggle reach it through `showPet` rather than moving the window
    /// themselves. Never `statusItem.isVisible`: see the note in `StatusIcon`.
    private func applyPetVisibility() {
        if prefs.showPet, !petPanel.isVisible {
            petPanel.orderFrontRegardless()
        } else if !prefs.showPet, petPanel.isVisible {
            petPanel.orderOut(nil)
        }
    }

    // MARK: - Settings

    /// Both doors land here: the menu-bar menu's item and the application menu's
    /// `⌘,`. Not the pet's right-click menu — see the note in `PetMenu`.
    @objc private func showSettings() {
        // Reflects the engine's live values back into the store *before the window
        // reads them*. The menu writes the engine, not the store, so without this the
        // window would open showing whatever was true when the app launched.
        if prefs.skin != engine.skin.rawValue { prefs.skin = engine.skin.rawValue }
        if prefs.perchOnWindows != engine.perchOnWindows { prefs.perchOnWindows = engine.perchOnWindows }
        if prefs.staysWherePut != engine.staysWherePut { prefs.staysWherePut = engine.staysWherePut }
        if prefs.showPet != petPanel.isVisible { prefs.showPet = petPanel.isVisible }

        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(
                actions: SettingsActions(
                    resetPosition: { [weak self] in self?.engine.resetToCenter() },
                    showAbout: { NSApp.orderFrontStandardAboutPanel(nil) },
                    // Sparkle is Phase 5. Passing `nil` leaves the row undrawn rather
                    // than drawing it dead — a permanently disabled control is a
                    // promise the app is not keeping.
                    checkForUpdates: nil
                )
            )
        }
        settingsWindow?.show()
    }

    /// Clicking the Dock tile (or the app in Finder) while it is already running shows
    /// the pet again. With a Dock tile this is the obvious gesture for "bring it
    /// back", and without this handler it would do nothing at all: the pet lives in a
    /// panel, which is not a window AppKit will un-minimise on the app's behalf.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Through the preference, so relaunching from Finder un-hides a pet that was
        // hidden rather than leaving the panel and the stored switch disagreeing.
        prefs.showPet = true
        petPanel.orderFrontRegardless()
        // The pulse is the acknowledgement: re-launching a running app must visibly do
        // something, and if the pet is off-screen behind a fullscreen window the menu
        // bar is the only place that something can happen.
        menuBarManager.pulse()
        return true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        driver.stop()
    }
}
