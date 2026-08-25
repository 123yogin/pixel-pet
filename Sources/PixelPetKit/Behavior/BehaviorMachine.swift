import Foundation

// The state graph of docs/ANIMATION.md §5, lifted out of `PetEngine`.
//
// v1 changes state with `state = newState` plus a `DispatchQueue.asyncAfter`
// closure that reverts it later. That leaks a timer per call, snaps between
// animation loops (the #1 state-machine tell), and cannot be tested at all.
//
// Here every change goes through `request(_:reason:)`, which may refuse it, and
// every change plays its transition sequence *before* the target state is
// entered. Time comes in as `dt` from the display link, so a whole afternoon of
// pet behaviour runs in a millisecond under test.
//
// Nothing in this file may import AppKit.

// MARK: - Vocabulary

/// Who is asking for a state change. The guards in §5.2 are written in terms of
/// intent, not of the target state: `.sitting` requested by the user and
/// `.sitting` proposed by the idle director are answered differently.
public enum TransitionReason: Sendable, Hashable {
    /// A menu item, a click, a drag — something the user did on purpose.
    case userCommand
    /// The `IdleDirector` proposing a moment of life. The most polite caller;
    /// yields to everything.
    case idleBreak
    /// Gravity, ledges, landing. Outranks politeness, not the user.
    case physics
    /// Driven by where the cursor is — the wake-startle, chase, arrival.
    case attention
}

/// A sound the behaviour layer would *like* played. It never plays one itself:
/// mute, Quiet Mode, and the rate limits in DESIGN-SYSTEM.md §5 are the app's
/// policy, and this layer has no business knowing about them.
public enum BehaviorSound: Sendable, Hashable {
    /// Release of a held pet — a direct user action, always allowed.
    case pet
    /// Feeding — direct user action.
    case feed
    /// Touchdown. The one *proactive* event type the policy permits, and the
    /// caller still rate-limits it.
    case land
}

/// The sleep ladder's rungs. See the note on `BehaviorMachine.drowsiness` for
/// why this is not a `PetState`.
public enum DrowsyLevel: Sendable, Hashable {
    case awake
    case drowsy
    case asleep
}

/// What happened during an `advance`. The caller reacts; the machine never
/// reaches out.
public enum BehaviorEvent: Sendable, Hashable {
    /// The pet is now in this state, and its animation should start here.
    case entered(PetState)
    /// A play-once state finished. Always followed by a return to `.idle`.
    case finishedTransient(PetState)
    case wantsSound(BehaviorSound)
    /// The sleep ladder moved a rung. Carries what `PetState` cannot express.
    case drowsinessChanged(DrowsyLevel)
}

// MARK: - Machine

@MainActor
public final class BehaviorMachine {

    /// Where the looping/one-shot animation for a state comes from.
    public typealias SequenceLookup = (PetState, PetSpecies) -> FrameSequence?
    /// Where the in-between for an observed state pair comes from. `nil` means
    /// "no in-between exists for this pair" — see `beginTransition`.
    public typealias TransitionLookup = (PetState, PetState, PetSpecies) -> FrameSequence?

    // MARK: Observable state

    public private(set) var state: PetState = .idle

    /// True while an in-between is playing. The target state has *not* been
    /// entered yet; `state` still reports where the pet is coming from.
    public private(set) var isTransitioning: Bool = false

    /// The sequence the renderer should be playing right now — either the
    /// current state's loop or the in-between that is covering a change.
    public private(set) var currentSequence: FrameSequence?

    public var species: PetSpecies {
        didSet {
            guard species != oldValue else { return }
            // A capybara's idle is not a cat's idle; re-resolve in place rather
            // than making the sprite pop back to frame zero on a skin change.
            if !isTransitioning { currentSequence = sequenceLookup(state, species) }
        }
    }

    /// Ledge-driven state changes are off when the user has turned perching off.
    /// ANIMATION.md §5.2 — the setting must disable the behaviour, not just hide
    /// the ledges, or the pet still visibly reacts to windows it can't use.
    public var perchOnWindows: Bool = true

    /// True while a user order is still outstanding — v1's
    /// `targetPositionX != nil || isFollowingMouse`, which is the condition its
    /// idle scheduler already checked. Idle breaks stay out of the way of it.
    public private(set) var isUnderUserCommand: Bool = false

    // MARK: The drowsy problem
    //
    // BEHAVIOR.md §3 and ANIMATION.md §5 both want a `drowsy` rung between
    // sitting and sleeping: the pet gets tired *because* you stopped, and a
    // straight sit → sleep cut reads as a switch rather than as fatigue.
    //
    // `PetState` is owned by Core/PetState.swift and is not ours to edit during
    // this migration, so drowsiness lives here instead: the pet sits, and
    // `drowsiness == .drowsy` tells the renderer to use the half-lid, ears-back
    // pose of that same `.sitting` sprite. Everything else — the 90 s / 20 s
    // ladder, the startle out of sleep, the transitions — is already correct and
    // does not move when the state arrives.
    //
    // TODO(phase 2): add `case drowsy` to `PetState`, then delete this property
    // and let `.sitting → .drowsy → .sleeping` be three ordinary states. The
    // migration is mechanical: `drowsiness == .drowsy` becomes `state == .drowsy`,
    // and the two thresholds below become that state's dwell times.

    public private(set) var drowsiness: DrowsyLevel = .awake

    /// Convenience for the renderer: draw the half-lid `.sitting` pose.
    public var isDrowsy: Bool { drowsiness == .drowsy }

    /// States that play out and then hand back to `.idle`.
    ///
    /// `PetState.isTransient` covers `playing`, `eating`, `happy` and `landing`,
    /// but ANIMATION.md §5 also lists `stretch` and `groom` as auto-returning —
    /// and it is right to: v1 enters them and leaves the pet standing in a
    /// half-finished stretch until something else happens. `PetState` is not
    /// ours to edit during the migration, so the two are added here.
    ///
    /// TODO(phase 2): fold these into `PetState.isTransient` and delete this.
    public static func playsOnce(_ state: PetState) -> Bool {
        state.isTransient || state == .stretch || state == .groom
    }

    /// Uninterrupted seconds spent doing nothing. Drives the ladder.
    public private(set) var secondsAtRest: TimeInterval = 0

    /// Seconds since the pet last entered a state. The `IdleDirector` refuses to
    /// fire inside the first two of these (BEHAVIOR.md §4).
    public private(set) var secondsSinceLastTransition: TimeInterval = 0

    /// Wall-clock stamp of the last state entry, for callers correlating pet
    /// behaviour with input events. `dt` — not this — is what drives the machine;
    /// the clock only says *when*, so a caller never has to advance two things.
    public private(set) var lastTransitionTimestamp: TimeInterval

    // MARK: Tuning
    //
    // Every number here is from BEHAVIOR.md §3's timing table.

    /// No cursor activity for this long and the pet starts to fade.
    private let secondsBeforeDrowsy: TimeInterval = 90
    /// Drowsy holds this long before full sleep — long enough to read as a
    /// separate beat, short enough that you see it happen.
    private let secondsDrowsyBeforeSleep: TimeInterval = 20
    /// v1's dwell for a play-once state that loops forever on its own
    /// (`playing`, `eating`, `happy` all loop in the §3 hold table, so their
    /// length has to be decided here). Kept at v1's values for parity.
    private let defaultTransientDwell: TimeInterval = 3.0
    private let eatingDwell: TimeInterval = 4.0
    /// Belt and braces on the carry-over loop in `advance`: a pathological `dt`
    /// must not spin. Thirty-two phase completions is several minutes of pet.
    private let maxPhasesPerAdvance = 32

    // MARK: Internals

    private let clock: Clock
    private let sequenceLookup: SequenceLookup
    private let transitionLookup: TransitionLookup

    /// Seconds spent in the current phase — a transition, or a play-once state.
    private var phaseElapsed: TimeInterval = 0
    /// Length of the in-between currently playing.
    private var transitionDuration: TimeInterval = 0
    /// Where the in-between is heading. Non-nil exactly while transitioning.
    private var pendingTarget: PetState?
    private var pendingWasUserInitiated: Bool = false
    /// How long the current play-once state runs. Non-nil only for transients.
    private var transientDuration: TimeInterval?
    /// Events raised outside `advance` (by `request`, `forceDrag`,
    /// `noteStimulus`) wait here and surface on the next tick, so the caller has
    /// exactly one place to read them.
    private var pendingEvents: [BehaviorEvent] = []

    // MARK: Init

    /// - Parameters:
    ///   - sequenceLookup: defaults to the shared animation tables. Injectable so
    ///     the guards can be tested against fixture timings instead of against
    ///     whatever the hold tables happen to say this week.
    public init(
        species: PetSpecies,
        clock: Clock,
        sequenceLookup: @escaping SequenceLookup = { AnimationLibrary.sequence(for: $0, species: $1) },
        transitionLookup: @escaping TransitionLookup = { AnimationLibrary.transition(from: $0, to: $1, species: $2) }
    ) {
        self.species = species
        self.clock = clock
        self.sequenceLookup = sequenceLookup
        self.transitionLookup = transitionLookup
        self.lastTransitionTimestamp = clock.now
        self.currentSequence = sequenceLookup(.idle, species)
    }

    // MARK: - Advancing

    /// Advance by real elapsed time and report what happened.
    ///
    /// Long `dt`s are consumed in full rather than clamped: catch-up clamping is
    /// the *frame* clock's job (ANIMATION.md §2, "snap to the sequence start"),
    /// and dropping behaviour time here would silently stall the sleep ladder
    /// after a wake from sleep.
    @discardableResult
    public func advance(by dt: TimeInterval) -> [BehaviorEvent] {
        guard dt > 0 else { return drainEvents() }

        var remaining = dt
        var phases = 0

        while remaining > 0, phases < maxPhasesPerAdvance {
            guard let deadline = currentPhaseDeadline() else { break }

            if phaseElapsed + remaining < deadline {
                phaseElapsed += remaining
                remaining = 0
            } else {
                // Land exactly on the boundary and carry the rest into the next
                // phase, so a single 10 s tick walks the whole chain instead of
                // finishing one step and losing the remainder.
                remaining -= (deadline - phaseElapsed)
                phaseElapsed = deadline
                phases += 1
                completeCurrentPhase()
            }
        }

        secondsSinceLastTransition += dt
        accumulateRest(dt)

        return drainEvents()
    }

    /// The end of the current phase, or `nil` for a state that runs until
    /// something asks it to stop.
    private func currentPhaseDeadline() -> TimeInterval? {
        if isTransitioning { return transitionDuration }
        if Self.playsOnce(state) { return transientDuration }
        return nil
    }

    private func completeCurrentPhase() {
        if isTransitioning {
            let target = pendingTarget ?? .idle
            let userInitiated = pendingWasUserInitiated
            isTransitioning = false
            pendingTarget = nil
            pendingWasUserInitiated = false
            enter(target, userInitiated: userInitiated)
            return
        }

        // A play-once state finished. This is the invariant the whole design
        // rests on: a transient *always* hands back to `.idle`, whatever the
        // hold table's `then` happens to say, so no sequence data can strand
        // the pet in a one-shot pose.
        let finished = state
        pendingEvents.append(.finishedTransient(finished))
        transientDuration = nil
        beginTransition(to: .idle, userInitiated: false)
    }

    /// Rest states, for the sleep ladder. `.sleeping` counts: the pet is not
    /// getting *less* tired while asleep, and excluding it would reset the
    /// counter the moment the ladder paid off.
    private var isAtRest: Bool {
        guard !isUnderUserCommand else { return false }
        let restful: Set<PetState> = [.idle, .sitting, .sleeping]
        guard restful.contains(state) else { return false }
        // Mid-transition counts only if we are heading somewhere equally restful,
        // so idle → sitting doesn't reset the drowse every time the pet shifts.
        if let target = pendingTarget { return restful.contains(target) }
        return true
    }

    private func accumulateRest(_ dt: TimeInterval) {
        guard isAtRest else {
            secondsAtRest = 0
            return
        }
        secondsAtRest += dt

        switch drowsiness {
        case .awake where secondsAtRest >= secondsBeforeDrowsy:
            drowsiness = .drowsy
            pendingEvents.append(.drowsinessChanged(.drowsy))
            // The drowsy pose *is* the sitting pose with the eyes half-lidded,
            // so the pet sits down if it was still standing.
            if state != .sitting, !isTransitioning {
                beginTransition(to: .sitting, userInitiated: false)
            }

        case .drowsy where secondsAtRest >= secondsBeforeDrowsy + secondsDrowsyBeforeSleep:
            if state != .sleeping, !isTransitioning {
                beginTransition(to: .sleeping, userInitiated: false)
            }

        default:
            break
        }
    }

    // MARK: - Requesting

    /// Ask for a state change.
    ///
    /// - Returns: `false` when a guard refused it, and also when the pet is
    ///   already in the requested state — either way, nothing changed. Callers
    ///   are expected to shrug and try again later; the machine never queues.
    @discardableResult
    public func request(_ target: PetState, reason: TransitionReason) -> Bool {
        // Gravity and the user's hand are not subject to politeness. Everything
        // below this line is.
        let isPriority = (target == .falling || target == .dragged)

        // Perching off means the pet stays where it was put: no ledge, no fall,
        // no landing. ANIMATION.md §5.2.
        if reason == .physics, !perchOnWindows { return false }

        if target == state, !isTransitioning { return false }

        switch reason {
        case .idleBreak:
            // BEHAVIOR.md §4: never while dragged, falling, or under orders.
            if state == .dragged || state == .falling { return false }
            if isUnderUserCommand { return false }
            // v1's scheduler only wandered out of a resting pose, and it was
            // right to: interrupting a stretch with a groom looks like a glitch.
            if state != .idle && state != .sitting { return false }

        case .attention:
            if state == .dragged || state == .falling { return false }

        case .userCommand, .physics:
            break
        }

        // One transient at a time. Drop the newcomer rather than interleaving —
        // a half-played groom cutting into a stretch is the tell (ANIMATION.md §5.2).
        if !isPriority, Self.playsOnce(state), transientDuration != nil { return false }

        // An in-between plays out. Re-targeting mid-transition is the same snap
        // we are here to remove, one level up.
        if !isPriority, isTransitioning { return false }

        beginTransition(to: target, userInitiated: reason == .userCommand)
        return true
    }

    /// Direct manipulation. Bypasses every guard, because the pet is literally in
    /// the user's hand and no rule outranks that.
    public func forceDrag(_ dragging: Bool) {
        if dragging {
            guard state != .dragged else { return }
            cancelPhase()
            // No in-between: the sprite is following the mouse this frame, and
            // an anticipation pose while the user is already moving it reads as lag.
            enter(.dragged, userInitiated: true)
        } else {
            guard state == .dragged else { return }
            cancelPhase()
            isUnderUserCommand = false
            // With perching on, physics takes over and the pet falls to whatever
            // is beneath it. With perching off there is nothing to fall onto or
            // ride — the pet simply stays where it was put.
            enter(perchOnWindows ? .falling : .idle, userInitiated: false)
        }
    }

    /// The cursor moved nearby, or the user did something. Resets the sleep
    /// ladder and, if the pet was asleep, starts the startle back out of it.
    public func noteStimulus() {
        secondsAtRest = 0
        guard drowsiness != .awake else { return }

        let wasAsleep = (drowsiness == .asleep || state == .sleeping)
        drowsiness = .awake
        pendingEvents.append(.drowsinessChanged(.awake))

        // sleeping → idle has its own four-frame startle in the transition table:
        // ears snap up, then the head, then the body. Worth the extra frame —
        // ears-before-head is the specific cue that reads as "woken".
        if wasAsleep, state == .sleeping {
            cancelPhase()
            beginTransition(to: .idle, userInitiated: false)
        }
    }

    /// Mark a multi-tick order (walk to X, follow the cursor) as outstanding.
    /// Idle breaks stay out of the way until `endUserCommand()`.
    public func beginUserCommand() { isUnderUserCommand = true }

    public func endUserCommand() { isUnderUserCommand = false }

    // MARK: - Transitions

    /// Start the in-between for `state → target`, or enter directly when the
    /// pair has none.
    ///
    /// A missing entry is not a bug: ANIMATION.md §5.1 lists `any → falling` as
    /// deliberately immediate — gravity has no manners — and pairs the user can
    /// never observe don't need art. What is a bug is *snapping between two
    /// loops the user can see*, and that is exactly what a table entry prevents.
    private func beginTransition(to target: PetState, userInitiated: Bool) {
        let sequence = transitionLookup(state, target, species)

        guard let sequence, sequence.totalDurationMS > 0 else {
            enter(target, userInitiated: userInitiated)
            return
        }

        pendingTarget = target
        pendingWasUserInitiated = userInitiated
        isTransitioning = true
        transitionDuration = TimeInterval(sequence.totalDurationMS) / 1000
        currentSequence = sequence
        transientDuration = nil
        phaseElapsed = 0

        // A user order is outstanding from the moment it is accepted, not from
        // the moment the in-between finishes — otherwise an idle break can slip
        // in during the 130 ms of a sit.
        if userInitiated, Self.playsOnce(target) || target.isMoving {
            isUnderUserCommand = true
        }
    }

    private func enter(_ target: PetState, userInitiated: Bool) {
        state = target
        phaseElapsed = 0
        secondsSinceLastTransition = 0
        lastTransitionTimestamp = clock.now
        currentSequence = sequenceLookup(target, species)
        transientDuration = Self.playsOnce(target) ? dwell(for: target) : nil

        // The order is over once the pet is somewhere it can stay. A walk or a
        // play is still "being done"; a sit is done the moment it happens.
        isUnderUserCommand = userInitiated && (Self.playsOnce(target) || target.isMoving)

        switch target {
        case .sleeping:
            if drowsiness != .asleep {
                drowsiness = .asleep
                pendingEvents.append(.drowsinessChanged(.asleep))
            }
        case .dragged, .falling, .landing, .walkingLeft, .walkingRight, .playing, .happy:
            // Anything active means the pet is awake, whatever the counter said.
            if drowsiness != .awake {
                drowsiness = .awake
                pendingEvents.append(.drowsinessChanged(.awake))
            }
            secondsAtRest = 0
        default:
            break
        }

        pendingEvents.append(.entered(target))

        if let sound = sound(entering: target, userInitiated: userInitiated) {
            pendingEvents.append(.wantsSound(sound))
        }
    }

    /// Abandon whatever phase is running without emitting its completion — used
    /// only where something outranks the machine (a hand, a wake).
    private func cancelPhase() {
        isTransitioning = false
        pendingTarget = nil
        pendingWasUserInitiated = false
        transientDuration = nil
        phaseElapsed = 0
    }

    /// How long a play-once state holds the stage.
    private func dwell(for target: PetState) -> TimeInterval {
        // A non-looping sequence already knows its own length; trust it, so
        // retiming the art retimes the behaviour and the two can't drift apart.
        if let sequence = currentSequence, !sequence.loops, sequence.totalDurationMS > 0 {
            return TimeInterval(sequence.totalDurationMS) / 1000
        }
        // `playing`, `eating` and `happy` loop forever in the §3 hold table, so
        // their length is a behaviour decision. v1's values, kept for parity.
        return target == .eating ? eatingDwell : defaultTransientDwell
    }

    /// DESIGN-SYSTEM.md §5: direct user actions may sound; exactly one proactive
    /// event type may, rate-limited by the caller; nothing else ever does.
    private func sound(entering target: PetState, userInitiated: Bool) -> BehaviorSound? {
        switch target {
        case .happy where userInitiated: return .pet
        case .eating where userInitiated: return .feed
        case .landing: return .land
        default: return nil
        }
    }

    private func drainEvents() -> [BehaviorEvent] {
        defer { pendingEvents.removeAll(keepingCapacity: true) }
        return pendingEvents
    }
}
