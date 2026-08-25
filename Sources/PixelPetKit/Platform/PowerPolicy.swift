import AppKit

/// A frame-rate request: the range CoreAnimation may choose from, plus the point
/// inside it we actually want.
///
/// `PowerState.preferredFrameRate` carries only the range, which is enough for the
/// callers that just want to know "roughly how busy are we". It is *not* enough for
/// `CAFrameRateRange`, where the third value is what CoreAnimation aims for: an
/// idle pet's band is 5...15 but the target inside it is 8, and no function of the
/// two endpoints produces that. So the preferred rate travels alongside rather than
/// being reconstructed from the range — see `FrameRateRequesting`.
public struct FrameRateRequest: Equatable, Sendable {
    public let minimum: Int
    public let maximum: Int
    public let preferred: Int

    public init(minimum: Int, maximum: Int, preferred: Int) {
        // Clamped rather than asserted: every arithmetic path below (halving for low
        // power, halving again for heat) can walk these into nonsense, and a pet that
        // renders slowly is a much better failure than one that traps.
        let low = max(1, minimum)
        let high = max(low, maximum)
        self.minimum = low
        self.maximum = high
        self.preferred = min(max(preferred, low), high)
    }

    public var range: ClosedRange<Int> { minimum...maximum }

    /// Halve the ceiling and the target while leaving the floor alone. Used for low
    /// power mode and for thermal pressure, which can compound.
    func halved() -> FrameRateRequest {
        FrameRateRequest(
            minimum: min(minimum, max(1, maximum / 2)),
            maximum: max(1, maximum / 2),
            preferred: max(1, preferred / 2)
        )
    }
}

/// A `PowerState` that also knows where *inside* its range it wants to sit.
///
/// Split out so `DisplayLinkDriver` can ask for the full `CAFrameRateRange` triple
/// without `PowerState` — which behaviour and physics also code against — having to
/// grow a CoreAnimation-shaped requirement. Sources that don't implement this get
/// their range's upper bound as the preferred rate, which is the right answer for
/// everything except a deliberately throttled band.
public protocol FrameRateRequesting {
    var frameRateRequest: FrameRateRequest { get }
}

/// The one place that answers "should we be doing any work right now?".
///
/// Every input that can legitimately quiet the pet — occlusion, idleness, low power
/// mode, heat, sleep, the lock screen, the screensaver — lands here and nowhere
/// else. That is the entire point: v1 had the answer scattered across four timers
/// and an `isPaused` flag, so "did we actually stop everything?" had no single
/// answer and, predictably, the answer was no. With one decision point, stopping is
/// one thing to get right and one thing to test.
///
/// See docs/PLATFORM.md §5. Priority order is that section's order, and it is a
/// priority order rather than a list because the cheap wins sit at the top:
/// occlusion alone covers fullscreen games, display sleep, the lock screen, and
/// other Spaces.
@MainActor
public final class PowerPolicy: @MainActor PowerState, @MainActor FrameRateRequesting {

    // MARK: - Bands

    /// The unthrottled band. Deliberately not `60`: on a ProMotion display a pet
    /// pinned to 60 next to 120 Hz system UI is the single most visible "cheap app"
    /// tell there is, and on any display `maximum` is only a ceiling — CoreAnimation
    /// picks a divisor of the actual refresh rate.
    nonisolated static let active = FrameRateRequest(minimum: 30, maximum: 120, preferred: 120)

    /// A sleeping pet holds one frame for seconds at a time. Rendering that 120
    /// times a second is pure waste, and the difference is visible in the Energy
    /// tab, which is where users form their opinion of a cosmetic app.
    nonisolated static let idle = FrameRateRequest(minimum: 5, maximum: 15, preferred: 8)

    // MARK: - Inputs

    /// Assume visible until a window tells us otherwise. The alternative — start
    /// halted and wait for the first occlusion notification — leaves the pet frozen
    /// on launch, because AppKit only posts the notification on a *change*.
    private var windowVisible = true

    /// Set by the engine when the pet enters a long hold. Not inferred here: only
    /// behaviour knows the difference between "standing still" and "asleep".
    public var petIsIdle: Bool = false {
        didSet { if petIsIdle != oldValue { publish() } }
    }

    /// The pet's stage. Weak — the policy outlives no window, and a window kept
    /// alive by its occlusion observer would be a leak of the most literal kind.
    private weak var stageWindow: NSWindow?

    private var lowPowerMode = false
    private var thermalState: ProcessInfo.ThermalState = .nominal
    private var systemAsleep = false
    private var screensAsleep = false
    private var sessionActive = true
    private var screenLocked = false
    private var screensaverRunning = false

    /// Read through a closure, never cached, and never captured at init.
    ///
    /// `accessibilityDisplayShouldReduceMotion` can be toggled while we are running,
    /// and "requires a restart to notice" is a documented bug pattern that has
    /// shipped in real browsers. The notification below exists to tell *observers*
    /// that the answer changed; it is not what produces the answer.
    private let reduceMotionProvider: () -> Bool

    // MARK: - Output

    /// Fired when the decision changes — not when an input changes. Occlusion
    /// flapping between two invisible states, or thermal moving between two states
    /// that throttle identically, must not restart the display link.
    public var onChange: (() -> Void)?

    private var lastPublished: (shouldAnimate: Bool, rate: FrameRateRequest)

    /// Written during `init` on the main actor, read once in `deinit`, which cannot
    /// be main-actor isolated. There is no window in which the two can race.
    private nonisolated(unsafe) var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    // MARK: - Init

    /// - Parameters:
    ///   - reduceMotion: Live accessor for the Reduce Motion setting. Injectable so
    ///     a test can prove it is read live rather than latched at launch.
    ///   - observeSystem: When false, installs no observers and seeds every system
    ///     input to its benign value. Tests want the decision table, not the machine
    ///     they happen to be running on — a CI box under thermal pressure would
    ///     otherwise silently change what a frame-rate assertion means.
    public init(
        reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
        observeSystem: Bool = true
    ) {
        self.reduceMotionProvider = reduceMotion
        self.lastPublished = (true, Self.active)

        guard observeSystem else {
            lastPublished = (shouldAnimate, frameRateRequest)
            return
        }

        lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        thermalState = ProcessInfo.processInfo.thermalState
        installObservers()
        lastPublished = (shouldAnimate, frameRateRequest)
    }

    deinit {
        for entry in observers { entry.center.removeObserver(entry.token) }
    }

    // MARK: - PowerState

    /// False when there is nothing to see. Callers must do *no* work at all — not
    /// "skip the expensive part". Apple's Energy Efficiency Guide: *"if no part of
    /// the window is visible, your app should halt all work performed in that
    /// window."*
    public var shouldAnimate: Bool {
        windowVisible
            && !systemAsleep
            && !screensAsleep
            && !screenLocked
            && !screensaverRunning
            && sessionActive
    }

    public var reduceMotion: Bool { reduceMotionProvider() }

    public var preferredFrameRate: ClosedRange<Int> { frameRateRequest.range }

    public var frameRateRequest: FrameRateRequest {
        // Idle first: the throttled band is a floor on ambition, and everything
        // below only ever takes rates further down.
        var request = petIsIdle ? Self.idle : Self.active

        // Low power mode is a direct statement of user intent about battery. Halving
        // is enough — dropping to the idle band would make an awake pet stutter, and
        // a user who turned on Low Power Mode did not ask for a broken-looking pet.
        if lowPowerMode { request = request.halved() }

        switch thermalState {
        case .serious:
            request = request.halved()
        case .critical:
            // At critical the system is shedding load to avoid shutdown. A decorative
            // overlay yields completely rather than negotiating.
            request = Self.idle
        case .nominal, .fair:
            break
        @unknown default:
            break
        }

        return request
    }

    // MARK: - Occlusion

    /// `NSWindow.occlusionState` is an **option set, not an enum**. `state ==
    /// .visible` is the classic bug: it is false whenever AppKit sets any other bit
    /// alongside `.visible`, and the app then halts while the pet is in plain sight.
    /// Always `contains`.
    public nonisolated static func isVisible(_ state: NSWindow.OcclusionState) -> Bool {
        state.contains(.visible)
    }

    /// The highest-leverage single call in the whole app. One notification covers
    /// fullscreen games, display sleep, the lock screen, and other Spaces.
    public func windowOcclusionChanged(visible: Bool) {
        guard windowVisible != visible else { return }
        windowVisible = visible
        publish()
    }

    public func windowOcclusionChanged(_ state: NSWindow.OcclusionState) {
        windowOcclusionChanged(visible: Self.isVisible(state))
    }

    /// Track one specific window.
    ///
    /// Observing `didChangeOcclusionStateNotification` with a nil object would also
    /// hear about the status-item window and any settings panel, and the last one to
    /// speak would win. The pet's stage is the only window whose visibility means
    /// anything here.
    public func observeOcclusion(of window: NSWindow) {
        stageWindow = window
        windowOcclusionChanged(window.occlusionState)
        // The window is remembered rather than pulled out of the notification
        // because `Notification` is not `Sendable` — it can't cross from the
        // notification block into the main actor, and there is nothing in it we
        // don't already have.
        observe(NotificationCenter.default, NSWindow.didChangeOcclusionStateNotification, object: window) { policy in
            guard let window = policy.stageWindow else { return }
            policy.windowOcclusionChanged(window.occlusionState)
        }
    }

    // MARK: - System observation

    private func installObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()

        // Low power mode: user intent about battery, stated directly.
        observe(NotificationCenter.default, .NSProcessInfoPowerStateDidChange) { policy in
            policy.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
            policy.publish()
        }

        observe(NotificationCenter.default, ProcessInfo.thermalStateDidChangeNotification) { policy in
            policy.thermalState = ProcessInfo.processInfo.thermalState
            policy.publish()
        }

        // Sleep and wake. Note what is *not* here: no `ProcessInfo.beginActivity`,
        // and absolutely no `.idleSystemSleepDisabled`. This is exactly where the
        // temptation lands — "the pet should keep walking / shouldn't miss the wake"
        // — and it is exactly where it must be refused. A decorative pet has no
        // business defeating App Nap or holding a machine awake; an app that appears
        // under "Using Significant Energy" in the battery menu gets deleted, and
        // rightly so.
        observe(workspace, NSWorkspace.willSleepNotification) { policy in
            policy.systemAsleep = true
            policy.publish()
        }
        observe(workspace, NSWorkspace.didWakeNotification) { policy in
            policy.systemAsleep = false
            policy.publish()
        }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { policy in
            policy.screensAsleep = true
            policy.publish()
        }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { policy in
            policy.screensAsleep = false
            policy.publish()
        }
        // Fast user switching: our session is still running, but nobody is looking at it.
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { policy in
            policy.sessionActive = false
            policy.publish()
        }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { policy in
            policy.sessionActive = true
            policy.publish()
        }

        // Reduce Motion. Observed, never polled and never cached — see
        // `reduceMotionProvider`. All this does is tell downstream code to re-ask.
        observe(workspace, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification) { policy in
            policy.onChange?()
        }

        // Lock and screensaver. These four names are undocumented, but they are
        // stable across a decade of releases and universally used — every screen-lock
        // detector on the platform is built on them. Occlusion already covers most of
        // what they tell us, so they are belt-and-braces: the case they genuinely add
        // is muting sound, where being a few hundred milliseconds late is the
        // difference between charming and mortifying.
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { policy in
            policy.screenLocked = true
            policy.publish()
        }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { policy in
            policy.screenLocked = false
            policy.publish()
        }
        observe(distributed, Notification.Name("com.apple.screensaver.didstart")) { policy in
            policy.screensaverRunning = true
            policy.publish()
        }
        observe(distributed, Notification.Name("com.apple.screensaver.didstop")) { policy in
            policy.screensaverRunning = false
            policy.publish()
        }
    }

    private func observe(
        _ center: NotificationCenter,
        _ name: Notification.Name,
        object: Any? = nil,
        handler: @escaping @MainActor (PowerPolicy) -> Void
    ) {
        let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            // `queue: .main` gets us the main *thread*; hopping gets us the main
            // *actor*. One turn of the run loop is free next to anything these
            // notifications are reporting — and the `Notification` itself is left
            // behind rather than sent across, since it is not `Sendable` and every
            // handler here re-reads the authoritative value anyway.
            Task { @MainActor in
                guard let self else { return }
                handler(self)
            }
        }
        observers.append((center, token))
    }

    // MARK: - Publishing

    private func publish() {
        let now = (shouldAnimate: shouldAnimate, rate: frameRateRequest)
        guard now.shouldAnimate != lastPublished.shouldAnimate || now.rate != lastPublished.rate else { return }
        lastPublished = now
        onChange?()
    }
}

/// A `PowerState` that never changes its mind. For tests, previews, and any caller
/// that wants the decision table without the machine underneath it.
public struct FixedPowerState: PowerState, FrameRateRequesting, Sendable {
    public let shouldAnimate: Bool
    public let reduceMotion: Bool
    public let frameRateRequest: FrameRateRequest

    public init(
        shouldAnimate: Bool = true,
        reduceMotion: Bool = false,
        frameRateRequest: FrameRateRequest = FrameRateRequest(minimum: 30, maximum: 120, preferred: 120)
    ) {
        self.shouldAnimate = shouldAnimate
        self.reduceMotion = reduceMotion
        self.frameRateRequest = frameRateRequest
    }

    public var preferredFrameRate: ClosedRange<Int> { frameRateRequest.range }
}
