import AppKit
import QuartzCore

/// The app's only clock for motion.
///
/// ## Why the v1 timer had to go
///
/// `PetEngine.startTimers()` drove physics from `Timer.publish(every: 0.03)`. Four
/// separate things are wrong with that, and they compound:
///
/// 1. **33.3 ms divides into no refresh rate.** 60 Hz is 16.67 ms, 120 Hz is
///    8.33 ms. A 30 ms tick beats against both — the pet holds for two refreshes,
///    then two, then one. The average is fine; the irregularity is what reads as
///    "cheap".
/// 2. **`Timer` is a run-loop timer, not vsync-locked.** macOS deliberately
///    coalesces timers to save power, which lays jitter on top of the beat.
/// 3. **Sonoma synchronizes window modifications to vsync.** Every `setFrame` now
///    effectively waits for the next refresh, which amplifies (1) rather than
///    smoothing it — and `NSDisableScreenUpdates` / `CATransaction` no longer
///    suppress that the way they did before 14.
/// 4. **A fixed `dt = 0.03` against a variable real interval drifts.** The pet's
///    speed becomes a function of system load, and position accumulates error for
///    as long as the app is running.
///
/// ## What replaces it
///
/// `NSView.displayLink(target:selector:)` (macOS 14+, and the reason v2 drops
/// macOS 13 — see docs/adr/0002). The link is asked of the **view**, not the window
/// or the screen, because that is the most specific element available and it buys
/// three things: the returned `CADisplayLink` follows the view across displays,
/// adapts to whatever refresh rate each display runs at, and **suspends itself
/// whenever the view isn't on a display**. That last one is a free energy fix a
/// `Timer` can never provide, and it's half the reason for this change — the
/// perched-window poll in `WindowObserver` stops with it, for free.
///
/// See docs/PLATFORM.md §1.
@MainActor
public final class DisplayLinkDriver {

    /// Real elapsed seconds since the previous frame, derived from
    /// `targetTimestamp`. Callers are expected to feed this into a fixed-step
    /// accumulator rather than integrating it directly.
    public var onTick: ((TimeInterval) -> Void)?

    private let power: any PowerState
    /// Weak: the view owns its place in the view hierarchy, and a driver that keeps
    /// a dead stage alive would keep asking a detached view for frames.
    private weak var view: NSView?
    private var link: CADisplayLink?

    /// The previous frame's `targetTimestamp`. `nil` means the next tick only seeds
    /// it — there is no honest `dt` for the first frame, and inventing one
    /// (`1/60`, say) is how a hitch gets baked into every launch.
    private var lastTargetTimestamp: CFTimeInterval?

    /// What we last handed CoreAnimation, so an unchanged power decision doesn't
    /// rewrite the property every frame.
    private var appliedRate: FrameRateRequest?

    public init(power: any PowerState) {
        self.power = power
    }

    deinit {
        // `CADisplayLink.invalidate()` is documented as callable from the thread
        // that added it to a run loop; the driver is main-actor isolated, so a
        // main-thread deinit is the only way this runs.
        MainActor.assumeIsolated {
            link?.invalidate()
            link = nil
        }
    }

    public var isRunning: Bool { link != nil }

    // MARK: - Lifecycle

    /// Point the driver at the view the pet is drawn in.
    ///
    /// Re-attaching while running rebuilds the link, because a `CADisplayLink` is
    /// bound to the view it was created from.
    public func attach(to view: NSView) {
        guard self.view !== view else { return }
        let wasRunning = isRunning
        stop()
        self.view = view
        if wasRunning { start() }
    }

    public func start() {
        guard link == nil, let view else { return }
        // Nothing to see: don't create the link at all. `powerStateDidChange()`
        // brings it back when there is.
        guard power.shouldAnimate else { return }

        let link = view.displayLink(target: self, selector: #selector(step(_:)))
        appliedRate = nil
        apply(rate: currentRate, to: link)
        // `.common` rather than `.default`: a run loop in a tracking mode — the user
        // holding open a menu, resizing a window, scrolling — would otherwise stop
        // delivering frames, and the pet would freeze exactly while the user is
        // looking at the screen.
        link.add(to: .main, forMode: .common)
        self.link = link
        lastTargetTimestamp = nil
    }

    /// Tear the link down. Not "pause": an invalidated link is zero work, whereas a
    /// paused one is still an object the system schedules around.
    public func stop() {
        link?.invalidate()
        link = nil
        lastTargetTimestamp = nil
        appliedRate = nil
    }

    /// Call when the `PowerState` says its answer changed — i.e. from
    /// `PowerPolicy.onChange`.
    ///
    /// A falling `shouldAnimate` **invalidates** rather than setting a "skip the
    /// work" flag. A link that keeps firing into a `guard` still wakes the CPU at
    /// display rate for as long as the screen is asleep, which is precisely the
    /// cost we set out to remove.
    public func powerStateDidChange() {
        guard power.shouldAnimate else {
            stop()
            return
        }
        if let link {
            apply(rate: currentRate, to: link)
        } else {
            start()
        }
    }

    // MARK: - Frame rate

    /// Never a hardcoded 60. The band comes from the power policy, and the
    /// preferred value inside it comes with it when the source knows one — an idle
    /// pet wants 8 inside 5...15, which no function of the endpoints would produce.
    private var currentRate: FrameRateRequest {
        if let requesting = power as? any FrameRateRequesting {
            return requesting.frameRateRequest
        }
        let range = power.preferredFrameRate
        return FrameRateRequest(minimum: range.lowerBound, maximum: range.upperBound, preferred: range.upperBound)
    }

    private func apply(rate: FrameRateRequest, to link: CADisplayLink) {
        guard rate != appliedRate else { return }
        appliedRate = rate
        // A *range* rather than a single rate is what lets CoreAnimation pick a
        // divisor of the display's actual refresh rate — 120, 60 or 40 on ProMotion,
        // 60 or 30 on a fixed 60 Hz panel — instead of us guessing and beating
        // against it the way the v1 timer did.
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: Float(rate.minimum),
            maximum: Float(rate.maximum),
            preferred: Float(rate.preferred)
        )
    }

    // MARK: - The tick

    @objc private func step(_ link: CADisplayLink) {
        // The policy can change between frames (occlusion, sleep, thermal). Checking
        // here as well as in `powerStateDidChange()` means a driver wired to a source
        // that never calls back still stops itself.
        guard power.shouldAnimate else {
            stop()
            return
        }

        apply(rate: currentRate, to: link)

        // `targetTimestamp`, never `timestamp`. `timestamp` is when the *last* frame
        // was shown; `targetTimestamp` is when the frame we are about to compute
        // *will* be shown. Integrating against the former puts the simulation
        // permanently one frame in the past — a constant offset that looks like input
        // lag and that no amount of tuning the physics will remove.
        let target = link.targetTimestamp

        guard let last = lastTargetTimestamp else {
            lastTargetTimestamp = target
            return
        }
        lastTargetTimestamp = target

        let dt = target - last
        // A non-positive interval means the clock was reset under us (waking from
        // sleep, a display switch). Skipping the frame costs nothing; feeding a
        // negative `dt` into an integrator runs the pet backwards.
        guard dt > 0 else { return }

        onTick?(dt)
    }
}
