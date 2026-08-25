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
    // `PetSkin` and `PerchOnWindows` are v1's keys, spelled exactly as
    // `PetEngine` spells them. They are NOT renamed to match the new scheme.
    // Renaming them would silently reset every existing user's pet and perching
    // preference on upgrade — the app would look broken to precisely the people
    // who already liked it. New keys get the `PixelPet.` prefix; these two keep
    // their historical spelling forever.
    private enum Key {
        static let skin = "PetSkin"                     // v1 — do not rename
        static let perchOnWindows = "PerchOnWindows"     // v1 — do not rename

        static let launchAtLogin = "PixelPet.LaunchAtLogin"
        static let showPet = "PixelPet.ShowPet"
        static let walkOverDock = "PixelPet.WalkOverDock"
        static let quietMode = "PixelPet.QuietMode"
        static let petName = "PixelPet.PetName"
        static let petSize = "PixelPet.PetSize"
        static let menuBarIconStyle = "PixelPet.MenuBarIconStyle"
        static let animateMenuBarIcon = "PixelPet.AnimateMenuBarIcon"
        static let soundEnabled = "PixelPet.SoundEnabled"
        static let soundVolume = "PixelPet.SoundVolume"
        static let hapticsEnabled = "PixelPet.HapticsEnabled"
        static let hasSeenWelcome = "PixelPet.HasSeenWelcome"
        static let lastSettingsTab = "PixelPet.LastSettingsTab"
    }

    /// The name we suggest before the user has picked one. A default that is
    /// already a real name is what makes the welcome window's name field a
    /// four-second interaction instead of a blank-page problem.
    public static let defaultPetName = "Whiskers"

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

    @Published public var petSize: Double {
        didSet { defaults.set(petSize, forKey: Key.petSize) }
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
        walkOverDock = flag(Key.walkOverDock, default: false)
        quietMode = flag(Key.quietMode, default: false)

        let storedName = defaults.string(forKey: Key.petName)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        petName = (storedName?.isEmpty == false) ? storedName! : Preferences.defaultPetName

        skin = defaults.string(forKey: Key.skin) ?? "Orange Calico Neko"

        let storedSize = defaults.double(forKey: Key.petSize)
        petSize = storedSize > 0 ? storedSize : 96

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
