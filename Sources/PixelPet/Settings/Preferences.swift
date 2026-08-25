import AppKit
import Combine
import Foundation
import ServiceManagement

// MARK: - Menu bar icon style

/// Which glyph the status item draws.
///
/// `pixelPaw` is the destination: a 1-bit silhouette we draw ourselves, which is
/// the one art style that genuinely *benefits* from template rendering because
/// it is already 1-bit. `systemSymbol` is the fallback for anyone who would
/// rather have the stock SF Symbol — it is not the default, because a stock
/// pawprint is not the brand.
public enum MenuBarIconStyle: String, CaseIterable, Identifiable, Sendable {
    case pixelPaw
    case systemSymbol

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .pixelPaw: return "Pixel Paw"
        case .systemSymbol: return "System Pawprint"
        }
    }
}

// MARK: - Settings tabs

public enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general
    case pet
    case sound
    case about

    public var id: String { rawValue }

    /// Doubles as the window title — the Settings window is titled with the
    /// current pane, the same as System Settings and every well-behaved app.
    public var title: String {
        switch self {
        case .general: return "General"
        case .pet: return "Pet"
        case .sound: return "Sound"
        case .about: return "About"
        }
    }

    public var systemImage: String {
        switch self {
        // `gearshape` for General is always first; `gearshape.2` would mean
        // "Advanced" and would always be last. Don't swap them.
        case .general: return "gearshape"
        case .pet: return "pawprint"
        case .sound: return "speaker.wave.2"
        case .about: return "info.circle"
        }
    }
}

// MARK: - Preferences

/// UserDefaults-backed settings store. One instance, `Preferences.shared`, so a
/// change made in the Settings window is the same change the menu and the status
/// item see — there is no second copy to fall out of sync.
///
/// `ObservableObject` rather than `@Observable` on purpose: every property here
/// writes through to `UserDefaults` in `didSet`, and `didSet` on a stored
/// property is a load-bearing, well-understood pairing with `@Published`.
@MainActor
public final class Preferences: ObservableObject {
    public static let shared = Preferences()

    private let defaults: UserDefaults

    // MARK: Defaults keys
    //
    // Unprefixed, all of them, and that is deliberate in both directions.
    //
    // `PetSkin`, `PerchOnWindows` and `StaysWherePut` are the keys `PetEngine`
    // already persists, spelled exactly as it spells them. Renaming them would
    // silently reset every existing user's pet, perching and stay-put preference
    // on upgrade — the app would look broken to precisely the people who already
    // liked it.
    //
    // `PetSize` and `WalkSpeed` are new but follow the same rule read the other
    // way: the engine is the *other* reader of those two, and a store that
    // spells a setting differently from the engine is not one setting, it is two
    // that disagree. The remaining keys were never written by any reachable
    // build — every surface in this file was dead code until it was wired — so
    // there is no migration to preserve, and a `PixelPet.` prefix buys nothing
    // in a per-application defaults domain that is shared with nobody.
    private enum Key {
        static let skin = "PetSkin"                     // engine-shared — do not rename
        static let perchOnWindows = "PerchOnWindows"     // engine-shared — do not rename
        static let staysWherePut = "StaysWherePut"       // engine-shared — do not rename

        static let launchAtLogin = "LaunchAtLogin"
        static let showPet = "ShowPet"
        static let walkOverDock = "WalkOverDock"
        static let quietMode = "QuietMode"
        static let petName = "PetName"
        static let petSize = "PetSize"
        static let walkSpeed = "WalkSpeed"
        static let menuBarIconStyle = "MenuBarIconStyle"
        static let animateMenuBarIcon = "AnimateMenuBarIcon"
        static let soundEnabled = "SoundEnabled"
        static let soundVolume = "SoundVolume"
        static let hapticsEnabled = "HapticsEnabled"
        static let hasSeenWelcome = "HasSeenWelcome"
        static let lastSettingsTab = "LastSettingsTab"
    }

    /// The name we suggest before the user has picked one. A default that is
    /// already a real name is what makes the welcome window's name field a
    /// four-second interaction instead of a blank-page problem.
    public static let defaultPetName = "Whiskers"

    /// The only pet sizes offered, and the reason they are a fixed list rather
    /// than a range: the sprite is a 32×32 grid of index cells, and the renderer
    /// sizes one cell as `petSize / gridSide`. Anything that is not a whole
    /// multiple of 32 gives a fractional cell, so cell boundaries land on
    /// different device pixels as the layer translates and the pet shimmers the
    /// entire time it walks. These five are 2, 3, 4, 5 and 6 points per cell.
    ///
    /// This list is grid-dependent, not taste-dependent: if the sprite is
    /// regridded to 48×48 (ADR-0003) only 96 and 192 survive it.
    public static let petSizeChoices: [Double] = [64, 96, 128, 160, 192]

    /// Slowest and fastest walk offered, in points per second. Below roughly 60
    /// the feet cover more ground inside the walk cycle than the body covers
    /// across the desktop, so the pet reads as skating; above roughly 240 it
    /// crosses a 1440 pt display in six seconds, which reads as agitated rather
    /// than alive.
    public static let walkSpeedRange: ClosedRange<Double> = 60...240

    // MARK: General

    /// Mirror of the login-item state for display only. `SMAppService.status` is
    /// the source of truth and is re-read on every appearance — see
    /// `LaunchAtLogin`. Never trust this value for a decision.
    @Published public var launchAtLogin: Bool {
        didSet { defaults.set(launchAtLogin, forKey: Key.launchAtLogin) }
    }

    /// Hides the *pet*, never the status item. See the note in `StatusIcon`
    /// about `isVisible` losing the user's menu bar ordering.
    @Published public var showPet: Bool {
        didSet { defaults.set(showPet, forKey: Key.showPet) }
    }

    @Published public var perchOnWindows: Bool {
        didSet { defaults.set(perchOnWindows, forKey: Key.perchOnWindows) }
    }

    /// The other half of the pair `perchOnWindows` belongs to. With gravity off
    /// there is nothing to pull the pet down onto a window edge, so the UI
    /// disables perching while this is on rather than offering two switches that
    /// quietly cancel each other — the same rule `PetMenu` applies.
    @Published public var staysWherePut: Bool {
        didSet { defaults.set(staysWherePut, forKey: Key.staysWherePut) }
    }

    @Published public var walkOverDock: Bool {
        didSet { defaults.set(walkOverDock, forKey: Key.walkOverDock) }
    }

    /// Suppresses sound and proactive behaviour. Phrased positively in the UI as
    /// a thing you turn *on*, not as "Don't play sounds".
    @Published public var quietMode: Bool {
        didSet { defaults.set(quietMode, forKey: Key.quietMode) }
    }

    // MARK: Pet

    @Published public var petName: String {
        didSet {
            let trimmed = petName.trimmingCharacters(in: .whitespacesAndNewlines)
            // An empty name would leave the menu header blank, so an empty field
            // means "use the default" rather than "store nothing".
            defaults.set(trimmed.isEmpty ? Preferences.defaultPetName : trimmed, forKey: Key.petName)
        }
    }

    @Published public var skin: String {
        didSet { defaults.set(skin, forKey: Key.skin) }
    }

    /// Always one of `petSizeChoices`. Assigning anything else is a bug the
    /// picker cannot represent, so it is snapped rather than stored.
    @Published public var petSize: Double {
        didSet {
            let snapped = Preferences.nearestPetSize(to: petSize)
            guard snapped == petSize else {
                petSize = snapped
                return
            }
            defaults.set(petSize, forKey: Key.petSize)
        }
    }

    /// Points per second. The default is v1's speed restated in real units —
    /// `3.5` points per 0.03 s tick is 117 — and it is the number the engine
    /// still hardcodes, so anything else here would change how the pet moves the
    /// first time the store is consulted.
    @Published public var walkSpeed: Double {
        didSet {
            let clamped = min(max(walkSpeed, Preferences.walkSpeedRange.lowerBound),
                              Preferences.walkSpeedRange.upperBound)
            guard clamped == walkSpeed else {
                walkSpeed = clamped
                return
            }
            defaults.set(walkSpeed, forKey: Key.walkSpeed)
        }
    }

    @Published public var menuBarIconStyle: MenuBarIconStyle {
        didSet { defaults.set(menuBarIconStyle.rawValue, forKey: Key.menuBarIconStyle) }
    }

    /// On for state changes, never for idle. A permanently animating menu bar
    /// icon reads as a screensaver; this switch only controls the one-second
    /// settle after the pet wakes or falls asleep.
    @Published public var animateMenuBarIcon: Bool {
        didSet { defaults.set(animateMenuBarIcon, forKey: Key.animateMenuBarIcon) }
    }

    // MARK: Sound

    /// Default **off**. A desktop pet that makes noise on first launch without
    /// being asked is a pet that gets quit on first launch.
    @Published public var soundEnabled: Bool {
        didSet { defaults.set(soundEnabled, forKey: Key.soundEnabled) }
    }

    @Published public var soundVolume: Double {
        didSet { defaults.set(soundVolume, forKey: Key.soundVolume) }
    }

    @Published public var hapticsEnabled: Bool {
        didSet { defaults.set(hapticsEnabled, forKey: Key.hapticsEnabled) }
    }

    // MARK: First run and window state

    @Published public var hasSeenWelcome: Bool {
        didSet { defaults.set(hasSeenWelcome, forKey: Key.hasSeenWelcome) }
    }

    @Published public var lastSettingsTab: SettingsTab {
        didSet { defaults.set(lastSettingsTab.rawValue, forKey: Key.lastSettingsTab) }
    }

    // MARK: Init

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        // `object(forKey:)` before `bool(forKey:)` everywhere a default is
        // `true`: `bool(forKey:)` returns false for a missing key, which would
        // silently invert the intended default.
        func flag(_ key: String, default fallback: Bool) -> Bool {
            defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
        }

        launchAtLogin = flag(Key.launchAtLogin, default: false)
        showPet = flag(Key.showPet, default: true)
        perchOnWindows = flag(Key.perchOnWindows, default: true)
        staysWherePut = flag(Key.staysWherePut, default: false)
        walkOverDock = flag(Key.walkOverDock, default: false)
        quietMode = flag(Key.quietMode, default: false)

        let storedName = defaults.string(forKey: Key.petName)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        petName = (storedName?.isEmpty == false) ? storedName! : Preferences.defaultPetName

        skin = defaults.string(forKey: Key.skin) ?? "Orange Calico Neko"

        // Snapped on read, not just on write: a stored size from an older build
        // (or a hand-edited plist) that is not one of the choices would leave the
        // picker with nothing selected, which reads as a broken control.
        let storedSize = defaults.double(forKey: Key.petSize)
        petSize = Preferences.nearestPetSize(to: storedSize > 0 ? storedSize : 96)

        let storedSpeed = defaults.double(forKey: Key.walkSpeed)
        walkSpeed = storedSpeed > 0 ? storedSpeed : 117

        menuBarIconStyle = defaults.string(forKey: Key.menuBarIconStyle)
            .flatMap(MenuBarIconStyle.init(rawValue:)) ?? .pixelPaw
        animateMenuBarIcon = flag(Key.animateMenuBarIcon, default: true)

        soundEnabled = flag(Key.soundEnabled, default: false)
        let storedVolume = defaults.object(forKey: Key.soundVolume) as? Double
        soundVolume = storedVolume ?? 0.6
        hapticsEnabled = flag(Key.hapticsEnabled, default: true)

        hasSeenWelcome = flag(Key.hasSeenWelcome, default: false)
        lastSettingsTab = defaults.string(forKey: Key.lastSettingsTab)
            .flatMap(SettingsTab.init(rawValue:)) ?? .general
    }

    static func nearestPetSize(to size: Double) -> Double {
        petSizeChoices.min(by: { abs($0 - size) < abs($1 - size) }) ?? 96
    }

    /// The pet's display name, never empty.
    public var resolvedPetName: String {
        let trimmed = petName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Preferences.defaultPetName : trimmed
    }
}

// MARK: - Launch at login

/// `SMAppService.mainApp` wrapper.
///
/// The one thing that is easy to get wrong here: **only `.enabled` means on.**
/// When a user switches the item off in System Settings → General → Login Items,
/// the status the app reads back is `.notFound`, not `.notRegistered`. Code that
/// tests `status != .notRegistered` therefore shows the toggle as ON for a login
/// item the user has explicitly disabled, and the next `register()` call throws.
/// Map `.enabled` to on and *everything else* to off.
@MainActor
public enum LaunchAtLogin {
    /// Re-read on every appearance. Never cache this: the user can change it in
    /// System Settings while our window is open, and we get no notification.
    public static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// macOS is holding the request behind an approval prompt. The only useful
    /// thing we can do is take the user to the right pane.
    public static var requiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    /// Call **only** from an explicit user toggle. Registering on launch, or
    /// "helpfully" re-registering when the status looks wrong, is how apps end
    /// up fighting the user's own choice in System Settings.
    @discardableResult
    public static func set(_ enabled: Bool) -> Error? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            return error
        }
    }

    public static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
