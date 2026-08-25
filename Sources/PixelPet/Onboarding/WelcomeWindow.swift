import AppKit
import PixelPetKit
import SwiftUI

/// First run.
///
/// The defining problem this window exists to solve: the user double-clicks
/// Pixel Pet and **nothing they were looking for appears**. There is a Dock tile
/// now — the app is `.regular`, not `LSUIElement` — but the tile is not where any
/// of the controls are, and the pet itself spawns at the bottom edge of the
/// desktop, or behind a full-screen editor, where a first-time user does not
/// think to look. An app whose only visible sign of life is in a place you
/// haven't looked yet is indistinguishable from one that failed to launch.
///
/// One window, shown once. Three jobs and no others:
///
/// 1. **Point at the menu bar** — and pulse the *real* status item while it's on
///    screen, so the user's eye lands on the actual thing rather than a picture
///    of it.
/// 2. **Ask for the pet's name**, prefilled. Four seconds of typing converts "an
///    app" into "my pet", and it is the cheapest possible fix for the exact
///    failure that killed Clippy: he never learned anyone's name.
/// 3. **Get out of the way.** Skip is always visible. No account, no email
///    capture, no tour carousel, nothing gated behind finishing.
@MainActor
public final class WelcomeWindowController: NSWindowController, NSWindowDelegate {
    private static var current: WelcomeWindowController?

    private let prefs: Preferences
    private let onPulseStatusItem: () -> Void
    private let onFinish: (String) -> Void

    /// `finish` closes the window, and closing the window calls `finish`. One of the
    /// two has to stop, and this is it.
    private var hasFinished = false

    /// Shows the welcome window the first time and never again.
    ///
    /// - Parameters:
    ///   - onPulseStatusItem: hook the `AppDelegate` wires to
    ///     `StatusIcon.pulse()`. The window calls it when it appears and again if
    ///     the user asks to be shown where the pet lives.
    ///   - onFinish: the chosen name, once the user is done.
    @discardableResult
    public static func showIfNeeded(
        prefs: Preferences = .shared,
        onPulseStatusItem: @escaping () -> Void,
        onFinish: @escaping (String) -> Void
    ) -> WelcomeWindowController? {
        guard !prefs.hasSeenWelcome else { return nil }
        return show(prefs: prefs, onPulseStatusItem: onPulseStatusItem, onFinish: onFinish)
    }

    /// Unconditional, for a "Show Welcome Window" command or for testing.
    @discardableResult
    public static func show(
        prefs: Preferences = .shared,
        onPulseStatusItem: @escaping () -> Void,
        onFinish: @escaping (String) -> Void
    ) -> WelcomeWindowController {
        if let existing = current {
            existing.showWindow(nil)
            return existing
        }
        let controller = WelcomeWindowController(
            prefs: prefs,
            onPulseStatusItem: onPulseStatusItem,
            onFinish: onFinish
        )
        current = controller
        controller.showWindow(nil)
        return controller
    }

    private init(
        prefs: Preferences,
        onPulseStatusItem: @escaping () -> Void,
        onFinish: @escaping (String) -> Void
    ) {
        self.prefs = prefs
        self.onPulseStatusItem = onPulseStatusItem
        self.onFinish = onFinish

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 420),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        // A window built with `initWithContentRect:` releases *itself* when it closes.
        // With an `NSWindowController` holding the only other reference that is one
        // release too many: closing the window deallocates it under the controller and
        // the app segfaults inside `performClose:`. The controller owns the window;
        // the window does not own itself.
        window.isReleasedWhenClosed = false
        window.title = "Welcome to Pixel Pet"
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isOpaque = true
        window.backgroundColor = .windowBackgroundColor

        super.init(window: window)

        window.delegate = self

        let root = WelcomeView(
            initialName: prefs.resolvedPetName,
            skin: PetSkin(rawValue: prefs.skin) ?? .orangeCat,
            iconStyle: prefs.menuBarIconStyle,
            onPulse: { [weak self] in self?.onPulseStatusItem() },
            onDone: { [weak self] name in self?.finish(withName: name) },
            onSkip: { [weak self] in self?.finish(withName: nil) }
        )

        let hosting = NSHostingController(rootView: root)
        // Same trap as the Settings window: without an explicit content size a
        // hosting controller can resolve to zero height and the window opens
        // invisibly.
        hosting.preferredContentSize = NSSize(width: 600, height: 420)
        // And having stated the size once, the controller must not keep pushing
        // SwiftUI's own measurements at the window as well. Left at its default
        // `[.preferredContentSize]` the two feed each other constraint
        // invalidations until AppKit kills the app — "the window has been marked as
        // needing another Update Constraints in Window pass, but it has already had
        // more … passes than there are views in the window" — which it did, on the
        // close, every time.
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 600, height: 420))

        positionUnderTheMenuBar()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override public func showWindow(_ sender: Any?) {
        NSApp.activate(ignoringOtherApps: true)
        super.showWindow(sender)
        // The live pulse fires with the window, not before it — the point is
        // that the user is looking at the copy that says "up here" at the moment
        // the real icon moves.
        onPulseStatusItem()
    }

    /// Sits high on the main display so the arrow in the illustration points at
    /// roughly where the status item actually is, rather than at the middle of
    /// nothing.
    private func positionUnderTheMenuBar() {
        guard let window, let screen = NSScreen.main else { return }
        // `visibleFrame` already excludes the menu bar, so this works on a
        // notched Mac without ever asking how tall the bar is.
        let visible = screen.visibleFrame
        let size = window.frame.size
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.maxY - size.height - 24
        )
        window.setFrameOrigin(origin)
    }

    /// The title-bar close button is Skip, not "ask me again". This window promises to
    /// appear once; a red X that quietly re-armed it would make onboarding the first
    /// promise the app breaks, and the user who dismissed it that way is the one least
    /// interested in seeing it twice.
    public func windowWillClose(_ notification: Notification) {
        commit(name: nil)
    }

    /// Skip and Start: record the answer, then take the window away. `close()` calls
    /// straight back into `windowWillClose`, where `commit` has already run and does
    /// nothing.
    private func finish(withName name: String?) {
        commit(name: name)
        close()
    }

    private func commit(name: String?) {
        guard !hasFinished else { return }
        hasFinished = true

        if let name {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                prefs.petName = trimmed
            }
        }
        // Set the flag on the way out whether they named the pet or skipped —
        // skipping is a complete answer, not a deferral, and re-asking would
        // make Skip a lie.
        prefs.hasSeenWelcome = true
        onFinish(prefs.resolvedPetName)

        // The static reference is the only thing keeping this controller alive, and
        // `commit` can be running from inside `windowWillClose` — mid-close, with the
        // window still holding this object as its delegate. Releasing it there
        // deallocates the delegate AppKit is in the middle of calling and the close
        // finishes with a segfault; the hop lets the close complete first. The closure
        // holding `self` is the point, not a leak.
        DispatchQueue.main.async {
            if WelcomeWindowController.current === self {
                WelcomeWindowController.current = nil
            }
        }
    }
}

// MARK: - Content

@MainActor
private struct WelcomeView: View {
    let skin: PetSkin
    let iconStyle: MenuBarIconStyle
    let onPulse: () -> Void
    let onDone: (String) -> Void
    let onSkip: () -> Void

    @State private var name: String
    @FocusState private var nameFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        initialName: String,
        skin: PetSkin,
        iconStyle: MenuBarIconStyle,
        onPulse: @escaping () -> Void,
        onDone: @escaping (String) -> Void,
        onSkip: @escaping () -> Void
    ) {
        self.skin = skin
        self.iconStyle = iconStyle
        self.onPulse = onPulse
        self.onDone = onDone
        self.onSkip = onSkip
        _name = State(initialValue: initialName)
    }

    private var petName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Preferences.defaultPetName : trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MenuBarPointer(iconStyle: iconStyle, skin: skin)
                .frame(height: 148)
                .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 8) {
                // Platform-correct noun: "menu bar". Never "system tray".
                Text("\(petName) lives up here.")
                    .font(.system(size: 22, weight: .semibold))

                Text("Click the paw in your menu bar any time — that's where every command lives. Your pet walks the desktop on its own and perches on the top edge of your windows.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 32)

            Divider()
                .padding(.horizontal, 32)
                .padding(.vertical, 18)

            VStack(alignment: .leading, spacing: 6) {
                Text("What would you like to call your pet?")
                    .font(.system(size: 13, weight: .medium))

                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
                    .focused($nameFocused)
                    .onSubmit { onDone(name) }

                Text("You can change this later in Settings.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 32)

            Spacer(minLength: 12)

            HStack(spacing: 12) {
                // Always visible, never buried, never a greyed-out "maybe later".
                Button("Skip", action: onSkip)
                    .keyboardShortcut(.cancelAction)

                Button("Show Me the Paw") {
                    onPulse()
                }

                Spacer()

                Button("Start") {
                    onDone(name)
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 24)
        }
        .frame(width: 600, height: 420)
        .onAppear {
            // Focus the name field, but only after the window is on screen, so
            // the field doesn't steal the first keystroke of a still-animating
            // window.
            nameFocused = true
        }
    }
}

// MARK: - The illustration

/// A stylised menu bar with the app's **actual** glyph highlighted, and an arrow
/// running from the copy up to it. The glyph comes from `StatusIcon` rather than
/// being redrawn here — a hand-made approximation in the onboarding is a picture
/// that drifts away from the real icon the first time the real icon changes.
@MainActor
private struct MenuBarPointer: View {
    let iconStyle: MenuBarIconStyle
    let skin: PetSkin

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var highlighted = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 0) {
                menuBarStrip
                arrow
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your pet's icon appears in the menu bar at the top right of the screen.")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.spring(duration: 0.5, bounce: 0.3).delay(0.35)) {
                highlighted = true
            }
        }
    }

    private var menuBarStrip: some View {
        HStack(spacing: 10) {
            // Anonymous neighbours: enough to read as "a menu bar", not enough
            // to look like we're impersonating anyone's actual status items.
            ForEach(0..<4, id: \.self) { index in
                Capsule()
                    .fill(Color.secondary.opacity(0.22))
                    .frame(width: index == 0 ? 26 : 18, height: 8)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.accentColor.opacity(highlighted ? 0.20 : 0))
                    .frame(width: 26, height: 22)

                Image(nsImage: StatusIcon.glyphImage(style: iconStyle, awake: true))
                    .renderingMode(.template)
                    .interpolation(.none)
                    .foregroundStyle(.primary)
                    .scaleEffect(highlighted ? 1.0 : 0.85)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.secondary.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
        )
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// Curves up and to the right, ending just under the highlighted glyph.
    private var arrow: some View {
        Canvas { context, size in
            var path = Path()
            let start = CGPoint(x: size.width * 0.30, y: size.height - 8)
            let end = CGPoint(x: size.width - 30, y: 10)
            path.move(to: start)
            path.addCurve(
                to: end,
                control1: CGPoint(x: size.width * 0.55, y: size.height),
                control2: CGPoint(x: size.width - 30, y: size.height * 0.75)
            )

            context.stroke(
                path,
                with: .color(.secondary.opacity(0.55)),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [5, 5])
            )

            var head = Path()
            head.move(to: CGPoint(x: end.x - 6, y: end.y + 9))
            head.addLine(to: end)
            head.addLine(to: CGPoint(x: end.x + 7, y: end.y + 7))
            context.stroke(
                head,
                with: .color(.secondary.opacity(0.55)),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(height: 62)
    }
}
