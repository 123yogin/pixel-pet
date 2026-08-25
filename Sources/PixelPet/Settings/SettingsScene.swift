import AppKit
import Combine
import PixelPetKit
import SwiftUI

// MARK: - Actions the settings window needs from the app

/// Things Settings can ask the app to do that aren't just "write a preference".
public struct SettingsActions {
    public var resetPosition: () -> Void
    public var showAbout: () -> Void
    /// Optional. Sparkle arrives in Phase 5; until then the row simply isn't
    /// drawn rather than being drawn dead. A permanently disabled control is a
    /// promise the app isn't keeping.
    public var checkForUpdates: (() -> Void)?

    public init(
        resetPosition: @escaping () -> Void = {},
        showAbout: @escaping () -> Void = {},
        checkForUpdates: (() -> Void)? = nil
    ) {
        self.resetPosition = resetPosition
        self.showAbout = showAbout
        self.checkForUpdates = checkForUpdates
    }
}

// MARK: - Scene

/// The SwiftUI `Settings` scene, for the day the app shell becomes a SwiftUI
/// `App`. Today `main.swift` is an AppKit entry point, so the window that
/// actually opens is `SettingsWindowController` below — both host the same
/// `SettingsRootView`, so there is one settings UI, not two.
public struct PixelPetSettingsScene: Scene {
    private let actions: SettingsActions

    public init(actions: SettingsActions = SettingsActions()) {
        self.actions = actions
    }

    public var body: some Scene {
        Settings {
            SettingsRootView(actions: actions)
        }
    }
}

// MARK: - Root

/// Rules this window follows, all from docs/DESIGN-SYSTEM.md §3:
///
/// - It is called **Settings**, not Preferences. Has been since macOS 13.
/// - **No Save, no Cancel, no OK.** Every change applies the instant it is made.
///   A settings window with buttons is a settings window that can be in a state
///   the app doesn't know about.
/// - Modeless, always. Never a sheet, never blocking.
/// - No vibrancy. Translucency behind a form makes 11 pt secondary text
///   unreadable over a busy desktop.
/// - Positive phrasing throughout: "Play sounds", never "Don't play sounds".
@MainActor
public struct SettingsRootView: View {
    @ObservedObject private var prefs = Preferences.shared
    @State private var selection: SettingsTab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let actions: SettingsActions

    public init(actions: SettingsActions = SettingsActions()) {
        self.actions = actions
        // Restores the last-viewed tab.
        _selection = State(initialValue: Preferences.shared.lastSettingsTab)
    }

    public var body: some View {
        TabView(selection: $selection) {
            GeneralPane(actions: actions)
                .tabItem { Label(SettingsTab.general.title, systemImage: SettingsTab.general.systemImage) }
                .tag(SettingsTab.general)

            PetPane(actions: actions)
                .tabItem { Label(SettingsTab.pet.title, systemImage: SettingsTab.pet.systemImage) }
                .tag(SettingsTab.pet)

            SoundPane()
                .tabItem { Label(SettingsTab.sound.title, systemImage: SettingsTab.sound.systemImage) }
                .tag(SettingsTab.sound)

            AboutPane(actions: actions)
                .tabItem { Label(SettingsTab.about.title, systemImage: SettingsTab.about.systemImage) }
                .tag(SettingsTab.about)
        }
        // ~520 pt wide, height follows content. Fixed width is what stops the
        // panes from resizing horizontally as well as vertically when switching.
        .frame(width: 520)
        // The pane-resize animation is skipped under Reduce Motion rather than
        // shortened — a fast resize is still a resize.
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: selection)
        .onChange(of: selection) { _, newValue in
            prefs.lastSettingsTab = newValue
        }
    }
}

// MARK: - Helper text

/// 11 pt, secondary label colour, directly beneath the control it explains.
/// Never a tooltip, never a popover — a setting that needs an explanation needs
/// it visible.
@MainActor
private struct HelperText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - General

@MainActor
private struct GeneralPane: View {
    @ObservedObject private var prefs = Preferences.shared
    let actions: SettingsActions

    /// Never cached. `SMAppService.status` can change while this window is open
    /// — the user can switch the item off in System Settings → General → Login
    /// Items and we get no notification — so it is re-read on every appearance.
    @State private var launchAtLoginOn = false
    @State private var loginItemNeedsApproval = false
    @State private var loginItemError: String?

    init(actions: SettingsActions) {
        self.actions = actions
    }

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(
                    get: { launchAtLoginOn },
                    set: { setLaunchAtLogin($0) }
                ))
                if loginItemNeedsApproval {
                    HelperText(text: "macOS is waiting for your approval in Login Items.")
                    Button("Open Login Items Settings") {
                        LaunchAtLogin.openLoginItemsSettings()
                    }
                } else if let loginItemError {
                    HelperText(text: loginItemError)
                }
            }

            Section {
                Toggle("Show pet on desktop", isOn: $prefs.showPet)
                // Says out loud what the switch does *not* do, because the
                // obvious guess is wrong and the consequence is alarming.
                HelperText(text: "Hides the pet. The paw stays in your menu bar.")

                Toggle("Stay where I put it", isOn: $prefs.staysWherePut)
                HelperText(text: "Gravity off. Drop the pet anywhere and that height becomes its floor.")

                Toggle("Perch on window edges", isOn: $prefs.perchOnWindows)
                    // Disabled rather than hidden, for the reason `PetMenu` gives:
                    // perching needs gravity to pull the pet down onto the edge, so
                    // with stay-put on this switch cannot do anything. Two toggles
                    // that silently cancel each other is the alternative.
                    .disabled(prefs.staysWherePut)
                HelperText(text: "The pet treats the top edge of any window as solid ground.")

                Toggle("Walk over the Dock", isOn: $prefs.walkOverDock)
            }

            Section {
                Toggle("Quiet Mode", isOn: $prefs.quietMode)
                HelperText(text: "Silences sounds and stops the pet doing anything you didn't ask for.")
            }

            if let checkForUpdates = actions.checkForUpdates {
                Section {
                    Button("Check for Updates\u{2026}", action: checkForUpdates)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refreshLoginItemStatus)
    }

    private func refreshLoginItemStatus() {
        // `.enabled` means on. Everything else — including `.notFound`, which is
        // what you get back after the user disables the item in System Settings
        // — means off. Testing against `.notRegistered` alone is the bug that
        // makes this toggle lie.
        launchAtLoginOn = LaunchAtLogin.isEnabled
        loginItemNeedsApproval = LaunchAtLogin.requiresApproval
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        // Registration happens here and nowhere else: only ever from an explicit
        // user toggle, never on launch and never as a "repair".
        if let error = LaunchAtLogin.set(enabled) {
            loginItemError = error.localizedDescription
        } else {
            loginItemError = nil
        }
        refreshLoginItemStatus()
        Preferences.shared.launchAtLogin = launchAtLoginOn
    }
}

// MARK: - Pet

@MainActor
private struct PetPane: View {
    @ObservedObject private var prefs = Preferences.shared
    let actions: SettingsActions

    init(actions: SettingsActions) {
        self.actions = actions
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $prefs.petName)
                // Not "shown at the top of the pet's menu": that header row was
                // removed on purpose (ADR-0008) because the checkmark beneath it
                // already said which pet you had.
                HelperText(text: "Used wherever the app refers to your pet, starting with the welcome window.")

                // Skin names only. No emoji here either — a picker row is an
                // AppKit control the moment SwiftUI renders it.
                Picker("Pet", selection: $prefs.skin) {
                    ForEach(PetSkin.allCases) { skin in
                        Text(skin.rawValue).tag(skin.rawValue)
                    }
                }
            }

            Section {
                // Five discrete sizes, not a slider, and the reason is the
                // renderer rather than restraint: the sprite is a 32-cell grid
                // and one cell has to be a whole number of points, or the cell
                // boundaries shift between device pixels as the pet walks and the
                // whole sprite shimmers. See `Preferences.petSizeChoices`.
                Picker("Size", selection: $prefs.petSize) {
                    ForEach(Preferences.petSizeChoices, id: \.self) { size in
                        Text("\(Int(size)) pt").tag(size)
                    }
                }
                HelperText(text: "Whole multiples of the sprite grid. Anything between them shimmers as the pet moves.")

                Slider(
                    value: $prefs.walkSpeed,
                    in: Preferences.walkSpeedRange,
                    // 1 pt/s steps: the slider is continuous in feel, and the
                    // helper text below is what actually reports the value.
                    step: 1
                ) {
                    Text("Walking speed")
                } minimumValueLabel: {
                    Text("Calm")
                } maximumValueLabel: {
                    Text("Brisk")
                }
                HelperText(text: "\(Int(prefs.walkSpeed)) points per second.")
            }

            Section {
                Picker("Menu bar icon", selection: $prefs.menuBarIconStyle) {
                    ForEach(MenuBarIconStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }

                Toggle("Animate the menu bar icon on state changes", isOn: $prefs.animateMenuBarIcon)
                HelperText(text: "A short pulse when the pet wakes or falls asleep. Never while idle.")
            }

            Section {
                Button("Reset Position", action: actions.resetPosition)
                HelperText(text: "Puts the pet back in the middle of the main display.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Sound

@MainActor
private struct SoundPane: View {
    @ObservedObject private var prefs = Preferences.shared

    var body: some View {
        Form {
            Section {
                // Positive phrasing. "Play sounds", never "Don't play sounds" —
                // a negated switch makes the user do a double negative in their
                // head every time they read it.
                Toggle("Play sounds", isOn: $prefs.soundEnabled)
                HelperText(text: "Short chirps when the pet lands or is petted. Off by default.")

                Slider(value: $prefs.soundVolume, in: 0...1) {
                    Text("Volume")
                }
                .disabled(!prefs.soundEnabled)
            }

            Section {
                Toggle("Haptic feedback", isOn: $prefs.hapticsEnabled)
                HelperText(text: "A light tap on Force Touch trackpads when the pet lands on a window edge.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - About

@MainActor
private struct AboutPane: View {
    let actions: SettingsActions

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "2.0"
        let build = info?["CFBundleVersion"] as? String ?? "dev"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        Form {
            Section {
                HStack(alignment: .top, spacing: 16) {
                    Image(nsImage: Self.appIcon)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: 128, height: 128)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Pixel Pet")
                            .font(.system(size: 20, weight: .semibold))
                        Text(version)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text("A pixel-art companion that walks your desktop and perches on your windows.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Requests no permissions. Makes no network connections.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
            }

            Section {
                // The standard panel gets most of this natively and looks better
                // than a bespoke half-styled window, so we offer it rather than
                // reimplementing it.
                Button("About Pixel Pet", action: actions.showAbout)
            }
        }
        .formStyle(.grouped)
    }

    /// The real app icon when there is a bundle, the pet itself when we're
    /// running straight out of `swift run`.
    private static var appIcon: NSImage {
        if let icon = NSApp.applicationIconImage, icon.size.width > 0 {
            return icon
        }
        let skin = PetSkin(rawValue: Preferences.shared.skin) ?? .orangeCat
        return PixelArtGenerator.shared.sprite(for: .idle, skin: skin, frameIndex: 0, size: 128)
    }
}

// MARK: - AppKit host

/// The window `⌘,` actually opens, because the app shell is `NSApplication`
/// rather than a SwiftUI `App`.
@MainActor
public final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private var titleObserver: AnyCancellable?

    public init(actions: SettingsActions = SettingsActions()) {
        let hosting = NSHostingController(rootView: SettingsRootView(actions: actions))

        // **Set this or the window silently fails to show.** A hosting
        // controller with no intrinsic size and no auto-layout constraints
        // resolves to a zero-height content view; the window opens, is invisible,
        // and the bug reads as "⌘, does nothing". This is the single most common
        // failure in this area.
        hosting.preferredContentSize = NSSize(width: 520, height: 460)

        let window = NSWindow(contentViewController: hosting)
        // Same trap as the welcome window: a programmatically created `NSWindow`
        // releases itself when it closes, which is one release too many when an
        // `NSWindowController` already owns it — the first click on the close button
        // would deallocate the window under this controller and crash inside
        // `performClose:`. It also has to survive closing in order to be reopened;
        // Settings is built once and shown again.
        window.isReleasedWhenClosed = false

        // Minimise and zoom stay in the mask so the traffic lights keep their
        // familiar shape — they are *disabled* below, not removed. Removing them
        // leaves a lopsided single button that looks like a rendering glitch.
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.title = Preferences.shared.lastSettingsTab.title
        window.setContentSize(NSSize(width: 520, height: 460))
        window.isRestorable = true

        // No vibrancy, no translucency. A settings form is content, not chrome.
        window.isOpaque = true
        window.backgroundColor = .windowBackgroundColor
        window.titlebarAppearsTransparent = false

        super.init(window: window)

        window.delegate = self
        window.standardWindowButton(.miniaturizeButton)?.isEnabled = false
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.center()

        // The window title tracks the current pane.
        titleObserver = Preferences.shared.$lastSettingsTab.sink { [weak window] tab in
            window?.title = tab.title
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// Modeless: brought forward, never run modally, never a sheet. Escape does
    /// not close it — this is a regular window, not transient UI, and a stray
    /// Escape while typing a pet name should not throw the window away.
    public func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
