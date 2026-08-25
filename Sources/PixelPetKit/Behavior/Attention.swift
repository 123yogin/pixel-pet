import CoreGraphics
import Foundation

// Where the pet is looking.
//
// This is the highest impact-to-effort feature in the app, and the reason is in
// the animacy-perception literature rather than in taste: the strongest cue that
// a simple shape is *alive* is self-propulsion combined with spatiotemporal
// contingency — the thing reacting to you, promptly. Gaze is the cheapest
// possible expression of contingency. It costs two pixels.
//
// See docs/BEHAVIOR.md §1–§2.

public struct Attention: @unchecked Sendable {

    // `Clock` is a plain protocol and not refined as `Sendable`, so the
    // synthesised conformance can't be had. Instances live on the main actor
    // alongside the display link; the unchecked conformance records that rather
    // than pretending the clock is thread-safe.

    // MARK: - Deterministic randomness

    /// SplitMix64, so the idle-drift target is reproducible under test. A twin of
    /// `IdleDirector.SeededGenerator`; kept separate so each file owns its own
    /// determinism and neither has to reach across the module for it.
    public struct SeededGenerator: RandomNumberGenerator, Sendable {
        private var state: UInt64
        public init(seed: UInt64) { self.state = seed }
        public mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    // MARK: - The latency budget
    //
    // Contingency has a time window, and it is narrow. The effect breaks down
    // past roughly **140 ms** of delay — past that point "it noticed me"
    // collapses into "it's animating on a timer", and the entire illusion the
    // feature exists to create is gone. The budget is therefore set well inside
    // that ceiling, at **100 ms** from cursor movement to a changed offset.
    //
    // Three consequences, and all three are load-bearing:
    //
    //  1. Gaze is computed on *every* tick, from the display link — never on a
    //     decimated sub-clock. A 4× decimation of a 60 Hz tick is 67 ms of
    //     latency spent on nothing.
    //  2. Gaze is **not** smoothed through the spring that eases body position.
    //     Eyes snap; bodies ease. A spring here would spend the entire budget on
    //     its own settling time.
    //  3. The nine gaze-varied sprites are pre-warmed in the cache, so a look
    //     never waits on rasterisation (RENDERING.md's job, noted here because
    //     this is where the number comes from).
    //
    // `AttentionTests.gazeRespondsWithin100ms()` exists so this cannot quietly
    // rot into a timer.

    /// The design budget. Callers may assert against it; nothing here sleeps.
    public static let latencyBudget: TimeInterval = 0.100
    /// The point at which the perceptual effect is known to fail. Documented so
    /// nobody "optimises" the budget upward without meeting this number.
    public static let contingencyBreakdown: TimeInterval = 0.140

    // MARK: - Tuning

    /// Past this angle from the body's facing direction the eyes alone can't sell
    /// it any more and the head-turn pose engages.
    private let headTurnDegrees: CGFloat = 35
    /// How far the head itself can cover. Beyond this the eyes go back to work,
    /// expressing only the residual — a look back over the shoulder.
    private let headYawLimitDegrees: CGFloat = 60
    /// Cursor this close to a sleeping pet wakes it. BEHAVIOR.md §3.
    private let wakeRadius: CGFloat = 120
    /// Constant staring is unnerving. Looking away and back is what makes it read
    /// as attention rather than as a lock. BEHAVIOR.md §2.
    private let cursorIdleBeforeDrift: TimeInterval = 8
    /// How long each drifted-to point holds before the eyes wander again.
    private let driftHold: ClosedRange<TimeInterval> = 2.5...6.0
    /// Drift stays in the pet's own neighbourhood — a creature looking at nothing
    /// in particular, not scanning the room.
    private let driftRadius: CGFloat = 140
    /// Cursor inside this is effectively on the pet; keep the eyes centred rather
    /// than letting them chatter between offsets.
    private let deadZone: CGFloat = 6
    /// A direction component past this quantises to a whole pixel. ~20°, which
    /// puts the three-by-three offsets on roughly even angular slices.
    private let quantiseThreshold: CGFloat = 0.35
    /// Movement below this is noise, not a cursor move.
    private let cursorMoveEpsilon: CGFloat = 0.5

    // MARK: - Observable state

    /// The most recent offset. Same value `update` returned.
    public private(set) var offset: GazeOffset = .centered

    /// Wall-clock stamp of the last *change* in gaze. With `lastCursorMoveTime`
    /// this is the latency budget, measurable in production, not just in a test.
    public private(set) var lastGazeChangeTime: TimeInterval
    public private(set) var lastCursorMoveTime: TimeInterval

    /// True while the eyes are off wandering because the cursor went still.
    public private(set) var isDrifting: Bool = false

    /// Set when a sleeping pet has been approached. The caller turns this into
    /// the startle — `BehaviorMachine.noteStimulus()` — and clears it with
    /// `takeWakeStartle()`. A flag rather than a callback so `update` stays a
    /// pure per-tick function.
    public private(set) var wantsWakeStartle: Bool = false

    /// Which way the body is pointing, from the last walk. Head-turn angles are
    /// measured from here, not from the screen's x axis.
    public private(set) var facing: CGFloat = 1

    /// Set by the idle director during a "glance around" break, so a walking pet
    /// can look somewhere other than straight ahead for a moment.
    public var isGlancing: Bool = false

    // MARK: - Internals

    private let clock: Clock
    private var rng: SeededGenerator
    private var lastCursor: CGPoint?
    private var cursorIdleSeconds: TimeInterval = 0
    private var driftTarget: CGPoint?
    private var driftHoldRemaining: TimeInterval = 0

    public init(clock: Clock, seed: UInt64 = 0x5EED_1234_ABCD_0001) {
        self.clock = clock
        self.rng = SeededGenerator(seed: seed)
        self.lastGazeChangeTime = clock.now
        self.lastCursorMoveTime = clock.now
    }

    // MARK: - Per-tick

    /// Compute this tick's gaze. Cheap enough to call from the display link,
    /// which is the whole point — see the latency note above.
    @discardableResult
    public mutating func update(
        cursor: CGPoint,
        petCenter: CGPoint,
        state: PetState,
        dt: TimeInterval
    ) -> GazeOffset {
        let moved = cursorMoved(to: cursor)
        if moved {
            cursorIdleSeconds = 0
            lastCursorMoveTime = clock.now
            // The instant the cursor moves, the eyes come back. Drift is what the
            // pet does in your absence, not something it has to finish.
            driftTarget = nil
            driftHoldRemaining = 0
            isDrifting = false
        } else {
            cursorIdleSeconds += max(0, dt)
        }
        lastCursor = cursor

        let next = gaze(cursor: cursor, petCenter: petCenter, state: state, cursorMoved: moved, dt: dt)

        if next != offset {
            offset = next
            lastGazeChangeTime = clock.now
        }
        return next
    }

    /// Consume the wake-startle request, if there is one.
    public mutating func takeWakeStartle() -> Bool {
        defer { wantsWakeStartle = false }
        return wantsWakeStartle
    }

    private mutating func cursorMoved(to cursor: CGPoint) -> Bool {
        guard let last = lastCursor else { return false }
        return hypot(cursor.x - last.x, cursor.y - last.y) > cursorMoveEpsilon
    }

    // MARK: - Per-state behaviour (BEHAVIOR.md §2)

    private mutating func gaze(
        cursor: CGPoint,
        petCenter: CGPoint,
        state: PetState,
        cursorMoved moved: Bool,
        dt: TimeInterval
    ) -> GazeOffset {
        switch state {
        case .sleeping:
            // No tracking at all — a sleeping animal that follows you with its
            // eyes is a horror-film beat. Proximity wakes it instead.
            if moved, hypot(cursor.x - petCenter.x, cursor.y - petCenter.y) < wakeRadius {
                wantsWakeStartle = true
            }
            return .centered

        case .dragged, .falling:
            // The pet has other concerns.
            return .centered

        case .walkingLeft, .walkingRight:
            facing = (state == .walkingRight) ? 1 : -1
            // You look where you are going. The exception is a glance break,
            // which is the whole reason that break is interesting.
            guard isGlancing else {
                return GazeOffset(dx: Int(facing), dy: 0, headTurned: false)
            }
            return track(cursor: cursor, petCenter: petCenter, dt: dt)

        case .idle, .sitting:
            // Drowsy rides on `.sitting` (see BehaviorMachine) and tracks the
            // same way — heavy-lidded, but still watching.
            return track(cursor: cursor, petCenter: petCenter, dt: dt)

        case .stretch, .groom, .playing, .eating, .happy, .landing:
            // One-shot animations own the eyes for their duration; overriding
            // them mid-pose is what makes hand-animated frames look broken.
            return .centered
        }
    }

    // MARK: - Tracking

    private mutating func track(cursor: CGPoint, petCenter: CGPoint, dt: TimeInterval) -> GazeOffset {
        let target = lookTarget(cursor: cursor, petCenter: petCenter, dt: dt)

        let vx = target.x - petCenter.x
        let vy = target.y - petCenter.y
        let length = hypot(vx, vy)
        guard length > deadZone else { return .centered }

        let nx = vx / length
        let ny = vy / length

        // Angle between the body's facing ray and the look ray.
        let alignment = max(-1, min(1, nx * facing))
        let offAxis = acos(alignment) * 180 / .pi

        var eyeX = nx
        var headTurned = false

        if offAxis > headTurnDegrees {
            headTurned = true
            // The head yaws toward the target and the eyes re-centre against the
            // new pose — which is exactly why they go to zero here. Only what the
            // head *cannot* reach is left for them to express.
            let residual = offAxis - min(offAxis, headYawLimitDegrees)
            eyeX = residual > 0 ? (nx == 0 ? 0 : (nx < 0 ? -1 : 1)) : 0
        }

        return GazeOffset(dx: quantise(eyeX), dy: quantise(ny), headTurned: headTurned)
    }

    /// The cursor, or — once it has been still too long — somewhere else.
    private mutating func lookTarget(cursor: CGPoint, petCenter: CGPoint, dt: TimeInterval) -> CGPoint {
        guard cursorIdleSeconds > cursorIdleBeforeDrift else {
            isDrifting = false
            return cursor
        }

        isDrifting = true
        driftHoldRemaining -= max(0, dt)

        if driftTarget == nil || driftHoldRemaining <= 0 {
            // Somewhere nearby and off to one side, not a re-roll around the
            // cursor: the pet has stopped attending to you, which is the point.
            let angle = CGFloat.random(in: 0..<(2 * .pi), using: &rng)
            let distance = CGFloat.random(in: (driftRadius * 0.4)...driftRadius, using: &rng)
            driftTarget = CGPoint(
                x: petCenter.x + cos(angle) * distance,
                y: petCenter.y + sin(angle) * distance
            )
            driftHoldRemaining = TimeInterval.random(in: driftHold, using: &rng)
        }

        return driftTarget ?? cursor
    }

    private func quantise(_ component: CGFloat) -> Int {
        if component > quantiseThreshold { return 1 }
        if component < -quantiseThreshold { return -1 }
        return 0
    }
}
