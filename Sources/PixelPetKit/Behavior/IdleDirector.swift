import Foundation

// What the pet does when nobody is asking it to do anything.
//
// v1 picks uniformly from `PetSpecies.idleBehaviours` every 8–16 s. That is the
// right skeleton with two faults: the distribution is flat, so nothing is ever
// surprising, and the guard is thin enough that a break can land in the middle
// of a command.
//
// v2 keeps the skeleton and adds the rarity gradient from BEHAVIOR.md §4. What
// people screenshot is not the app, it is *a thing their pet did* — and a thing
// only counts if it doesn't happen every minute.
//
// Everything here runs off an injected seed, because "rare fires about weekly"
// is a claim you can only check by simulating a week.

/// How unlikely the moment you just saw was.
public enum RarityTier: Sendable, Hashable, CaseIterable {
    /// Every 20–90 s. Stretch, groom, sit, shift weight, glance around.
    case common
    /// Roughly daily. The pet doing something with a bit of personality.
    case uncommon
    /// Roughly weekly. The word-of-mouth tier: the capybara's yuzu bath, the
    /// octopus climbing the window edge. Never fires while the pet is hidden —
    /// a once-a-week moment behind a fullscreen window is a moment wasted.
    case rare
}

public struct IdleBreak: Sendable, Hashable {
    public let state: PetState
    public let tier: RarityTier

    public init(state: PetState, tier: RarityTier) {
        self.state = state
        self.tier = tier
    }
}

public struct IdleDirector: Sendable {

    // MARK: - Deterministic randomness

    /// SplitMix64. Small, fast, and — unlike `Int.random` — reproducible, which
    /// is the only reason the rarity claims in BEHAVIOR.md §4 are testable at
    /// all. Kept local to the behaviour layer; `Attention` carries its own twin
    /// rather than the two sharing a name across a module other agents are also
    /// writing into.
    public struct SeededGenerator: RandomNumberGenerator, Sendable {
        private var state: UInt64

        public init(seed: UInt64) {
            // Any seed is fine, including zero: SplitMix64 mixes the counter
            // rather than the state, so it has no weak-seed region.
            self.state = seed
        }

        public mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    // MARK: - Configuration

    public var species: PetSpecies

    /// Rare-tier behaviours require the pet to be on screen and un-occluded.
    /// BEHAVIOR.md §4. The caller keeps this current from the yielding rules.
    public var isVisible: Bool = true

    /// BEHAVIOR.md §4's common cadence. v1's 8–16 s was too eager — at that rate
    /// a "moment" is wallpaper.
    private let cadence: ClosedRange<TimeInterval> = 20...90

    /// Nothing fires within this long of a state change: a break landing on top
    /// of an arrival reads as a stutter, not as a decision.
    private let quietAfterTransition: TimeInterval = 2

    /// How long a behaviour stays suppressed after being played. Roughly three
    /// minutes, i.e. two to nine breaks — long enough that the pet doesn't groom
    /// four times in a row, short enough that a five-item repertoire doesn't
    /// deadlock.
    private let cooldown: TimeInterval = 180

    /// Mean seconds between common breaks, used to convert "about daily" and
    /// "about weekly" into per-break probabilities. Deriving them keeps the
    /// cadence and the rarity honest with each other: retune one and the other
    /// follows instead of silently drifting.
    private var meanInterval: TimeInterval { (cadence.lowerBound + cadence.upperBound) / 2 }
    private var uncommonProbability: Double { meanInterval / 86_400 }
    private var rareProbability: Double { meanInterval / 604_800 }

    // MARK: - Internals

    private var rng: SeededGenerator
    /// Simulated seconds since construction. Not a wall clock — the caller owns
    /// that, and the director only cares about intervals.
    private var now: TimeInterval = 0
    private var nextBreakAt: TimeInterval = 0
    private var secondsSinceTransition: TimeInterval = .greatestFiniteMagnitude
    private var lastPlayedAt: [PetState: TimeInterval] = [:]
    private var lastPlayed: PetState?

    public init(species: PetSpecies, seed: UInt64) {
        self.species = species
        self.rng = SeededGenerator(seed: seed)
        self.nextBreakAt = TimeInterval.random(in: cadence, using: &rng)
    }

    // MARK: - Driving

    /// Advance by real elapsed time.
    ///
    /// - Parameter canAct: false while the pet is dragged, falling, executing a
    ///   user command, or otherwise busy. The clock keeps running while this is
    ///   false — a break that came due mid-drag fires shortly after the pet is
    ///   put down, which is what "it was waiting to do that" looks like — but
    ///   nothing is ever returned.
    public mutating func advance(by dt: TimeInterval, canAct: Bool) -> IdleBreak? {
        guard dt > 0 else { return nil }
        now += dt
        secondsSinceTransition += dt

        guard canAct else { return nil }
        guard now >= nextBreakAt else { return nil }
        // BEHAVIOR.md §4: never within 2 s of a state transition. Checked *after*
        // the due check so a blocked break stays due rather than being skipped.
        guard secondsSinceTransition >= quietAfterTransition else { return nil }

        scheduleNext()

        let tier = rollTier()
        let state = pick(for: tier)
        lastPlayed = state
        lastPlayedAt[state] = now
        return IdleBreak(state: state, tier: tier)
    }

    /// Tell the director the pet just changed state, from whatever cause. Starts
    /// the two-second quiet period.
    public mutating func noteStateTransition() {
        secondsSinceTransition = 0
    }

    private mutating func scheduleNext() {
        nextBreakAt = now + TimeInterval.random(in: cadence, using: &rng)
    }

    // MARK: - Rarity

    private mutating func rollTier() -> RarityTier {
        let roll = Double.random(in: 0..<1, using: &rng)
        if roll < rareProbability {
            // Off-screen, the rare moment is spent for nothing. Bank it: hand
            // back a common break and let the roll come round again.
            return isVisible ? .rare : .common
        }
        if roll < rareProbability + uncommonProbability { return .uncommon }
        return .common
    }

    // MARK: - Selection

    /// Base weights, deliberately uneven. A flat distribution is why v1 never
    /// surprises anyone: the small, cheap movements should be most of what you
    /// see, so the bigger ones land when they do happen.
    ///
    /// (`.idle` here means the small stuff that has no state of its own yet —
    /// shift weight, ear flick, glance around. It re-enters `.idle` and the
    /// overlay clocks in ANIMATION.md §3 carry it.)
    private func baseWeight(_ state: PetState) -> Double {
        switch state {
        case .idle:     return 4
        case .sitting:  return 3
        case .groom:    return 3
        case .stretch:  return 2
        case .playing:  return 1
        case .eating:   return 1
        case .sleeping: return 1
        default:        return 1
        }
    }

    /// Weight after suppression. Two mechanisms, doing different jobs:
    /// the hard zero guarantees the pet never repeats itself back to back, and
    /// the ramp makes a recent behaviour merely *less likely* rather than
    /// banned, which is what reads as variety instead of as round-robin.
    private func weight(_ state: PetState) -> Double {
        guard state != lastPlayed else { return 0 }
        let base = baseWeight(state)
        guard let played = lastPlayedAt[state] else { return base }
        let age = now - played
        guard age < cooldown else { return base }
        return base * (age / cooldown)
    }

    private mutating func pick(for tier: RarityTier) -> PetState {
        switch tier {
        case .common:
            return weightedPick(from: species.idleBehaviours)

        case .uncommon:
            // BEHAVIOR.md §4's uncommon list (chase an invisible bug, roll over,
            // zoomies) has no `PetState` yet. Until the sprites exist, borrow the
            // most animated thing the species already does, so the tier is real
            // and testable rather than aspirational.
            let expressive = species.idleBehaviours.filter {
                $0 == .playing || $0 == .eating || $0 == .stretch || $0 == .sleeping
            }
            return weightedPick(from: expressive.isEmpty ? species.idleBehaviours : expressive)

        case .rare:
            // Likewise a placeholder: `.happy` is the only universally available
            // state with any spectacle to it. Phase 2 gives each species its own
            // rare state (the yuzu bath, the window drop) and this goes away.
            return .happy
        }
    }

    /// `PetSpecies.idleBehaviours` stays the source of truth for what an animal
    /// is willing to do — an octopus does not groom itself like a cat.
    private mutating func weightedPick(from candidates: [PetState]) -> PetState {
        guard !candidates.isEmpty else { return .idle }

        let weights = candidates.map(weight)
        let total = weights.reduce(0, +)

        // Everything is suppressed — a small repertoire that has just been worked
        // through. Fall back to whatever has been waiting longest, which is still
        // never the one just played.
        guard total > 0 else {
            let waiting = candidates.filter { $0 != lastPlayed }
            return waiting.min { (lastPlayedAt[$0] ?? -.infinity) < (lastPlayedAt[$1] ?? -.infinity) }
                ?? candidates[0]
        }

        var roll = Double.random(in: 0..<total, using: &rng)
        for (index, weight) in weights.enumerated() {
            roll -= weight
            if roll < 0 { return candidates[index] }
        }
        return candidates[candidates.count - 1]
    }
}
