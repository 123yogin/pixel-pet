import Foundation

// Randomised intervals for the things that must never run on the animation
// grid: blinks, ear twitches, idle breaks.
//
// A blink every 4.00 s is a GIF. A blink every 2.7, then 5.9, then 3.4 s is an
// animal. Irregularity is the whole feature — docs/ANIMATION.md §3 and §4
// ("Secondary action ... all on clocks that never sync with the body").

/// SplitMix64. Small, fast, and — the point — reproducible.
///
/// `SystemRandomNumberGenerator` is deliberately not used anywhere in this file:
/// a cadence seeded by the system generator cannot be tested, and "the blink
/// timing regressed" is not a bug anyone would catch by eye. Seeding per pet
/// instance is what keeps two pets on screen from blinking in unison.
private struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        // Seed 0 is a perfectly fine SplitMix64 state — unlike xorshift, it has
        // no all-zeroes fixed point — so callers may pass whatever they like.
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in `[0, 1)`. The top 53 bits are the ones worth having.
    mutating func unit() -> Double {
        Double(next() >> 11) * 0x1p-53
    }

    mutating func interval(in range: ClosedRange<TimeInterval>) -> TimeInterval {
        range.lowerBound + unit() * (range.upperBound - range.lowerBound)
    }
}

/// Fires at a randomised interval drawn fresh each time.
///
/// Advance it with the same `dt` that drives `FrameClock`; it returns `true` on
/// exactly the tick it fires and `false` on every other.
public struct Cadence: Sendable {
    private let range: ClosedRange<TimeInterval>
    private var rng: SplitMix64
    private var interval: TimeInterval
    private var elapsed: TimeInterval

    public init(range: ClosedRange<TimeInterval>, seed: UInt64) {
        self.range = range
        var rng = SplitMix64(seed: seed)
        self.interval = rng.interval(in: range)
        self.rng = rng
        self.elapsed = 0
    }

    /// Seconds still to run before the next fire. Useful for a behaviour layer
    /// that wants to refuse an idle break it can see coming.
    public var timeUntilFire: TimeInterval { max(0, interval - elapsed) }

    @discardableResult
    public mutating func advance(by dt: TimeInterval) -> Bool {
        guard dt > 0 else { return false }
        elapsed += dt
        guard elapsed >= interval else { return false }

        let overshoot = elapsed - interval
        interval = rng.interval(in: range)
        // Carry the overshoot so the long-run rate stays honest across a normal
        // frame budget — but never bank a backlog. If the app was suspended for
        // half a minute, one wake gets one blink, not twelve in a row.
        elapsed = overshoot >= interval ? 0 : overshoot
        return true
    }

    /// Start the wait over with a freshly drawn interval.
    ///
    /// The generator is *not* re-seeded: a cadence that has been reset a dozen
    /// times must not replay the same dozen intervals, or a pet that gets
    /// interrupted a lot would visibly loop.
    public mutating func reset() {
        interval = rng.interval(in: range)
        elapsed = 0
    }
}

/// What the eyes look like at this instant.
public enum BlinkStage: Sendable, Equatable {
    case open
    case half
    case closed
}

/// The blink, exactly as specified in docs/ANIMATION.md §3.
///
/// Timing:
/// - fires on `random(2.5…6.5 s)` — long enough to feel unhurried, short enough
///   that a user who watches for ten seconds always sees one;
/// - the blink itself is 3 frames at **55 / 90 / 55 ms** — the lids travel fast
///   and the *closed* frame is the one that gets the hold, because a blink is
///   read from its shut moment, not from the lids moving;
/// - **14% of blinks are doubles**, the second landing 180 ms after the first
///   has finished. This is the single cheapest "alive" cue in the whole project:
///   a perfectly regular blink is the tell that gives away a machine.
///
/// A blink event is never more than two blinks. Three in a row does not read as
/// alive, it reads as a nervous tic — so the cap is structural here rather than
/// left to chance.
public struct BlinkCadence: Sendable {
    /// Frame holds, for a renderer that wants the sequence rather than the stage.
    public static let holdsMS = [55, 90, 55]
    /// 55 + 90 + 55.
    public static let blinkDuration: TimeInterval = 0.200
    /// Open-eyed gap between the two halves of a double blink. Measured from the
    /// *end* of the first blink — measuring from its start would overlap the
    /// 200 ms blink itself, and the two would smear into one long one.
    public static let doubleBlinkGap: TimeInterval = 0.180
    public static let intervalRange: ClosedRange<TimeInterval> = 2.5...6.5
    public static let doubleBlinkProbability = 0.14

    private enum Phase: Sendable {
        case waiting
        case blinking
        case gap
    }

    private var rng: SplitMix64
    private var phase: Phase = .waiting
    /// Time inside the current phase. Drives `stage` and the phase transitions.
    private var phaseElapsed: TimeInterval = 0
    /// Time since the current blink *event* began. The cadence is measured
    /// start-to-start, so "every 2.5…6.5 s" stays literally true whether the
    /// last event was a single blink or a 580 ms double.
    private var eventElapsed: TimeInterval = 0
    private var interval: TimeInterval
    private var blinksLeft = 0

    /// True while the event now playing is a double. Meaningless between events.
    public private(set) var isDoubleBlink = false

    public init(seed: UInt64) {
        var rng = SplitMix64(seed: seed)
        self.interval = rng.interval(in: Self.intervalRange)
        self.rng = rng
    }

    public var isBlinking: Bool { phase == .blinking }

    public var stage: BlinkStage {
        guard phase == .blinking else { return .open }
        // 55 ms of lids travelling, 90 ms shut, 55 ms travelling back.
        if phaseElapsed < 0.055 { return .half }
        if phaseElapsed < 0.145 { return .closed }
        return .half
    }

    /// Seconds until the next blink event begins.
    public var timeUntilBlink: TimeInterval { max(0, interval - eventElapsed) }

    /// Returns `true` on the tick a blink *starts* — including the second blink
    /// of a double, which is a separate blink as far as the renderer cares.
    @discardableResult
    public mutating func advance(by dt: TimeInterval) -> Bool {
        guard dt > 0 else { return false }

        // Same reasoning as FrameClock.catchUpLimit: a huge dt means the app was
        // away, not that the pet owes us four blinks. Come back with fresh eyes.
        if dt > FrameClock.catchUpLimit {
            reset()
            return false
        }

        phaseElapsed += dt
        eventElapsed += dt

        switch phase {
        case .waiting:
            guard eventElapsed >= interval else { return false }
            isDoubleBlink = rng.unit() < Self.doubleBlinkProbability
            // 1 or 2, never 3. A triple blink reads as a nervous tic rather than
            // as a living animal, so the cap is structural, not probabilistic.
            blinksLeft = (isDoubleBlink ? 2 : 1) - 1
            phase = .blinking
            phaseElapsed = 0
            eventElapsed = 0
            return true

        case .blinking:
            guard phaseElapsed >= Self.blinkDuration else { return false }
            if blinksLeft > 0 {
                phase = .gap
                phaseElapsed -= Self.blinkDuration
            } else {
                phase = .waiting
                interval = rng.interval(in: Self.intervalRange)
                phaseElapsed = 0
                // `eventElapsed` deliberately keeps running: the next blink is
                // due `interval` after this one *started*.
            }
            return false

        case .gap:
            guard phaseElapsed >= Self.doubleBlinkGap else { return false }
            phase = .blinking
            phaseElapsed -= Self.doubleBlinkGap
            blinksLeft -= 1
            return true
        }
    }

    /// Open the eyes and start waiting again. Called when the pet enters a state
    /// that owns the eyes — `sleeping`, or a one-shot transient (§5.2 guards).
    public mutating func reset() {
        phase = .waiting
        phaseElapsed = 0
        eventElapsed = 0
        blinksLeft = 0
        isDoubleBlink = false
        interval = rng.interval(in: Self.intervalRange)
    }
}
