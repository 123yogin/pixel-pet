import Foundation
import Testing
@testable import PixelPetKit

// The rarity claims in docs/BEHAVIOR.md §4 are the kind that quietly stop being
// true. "About weekly" is only checkable by simulating a week, and a week is
// only reproducible because the director takes a seed instead of calling
// `Int.random`.

private let week: TimeInterval = 7 * 24 * 60 * 60

/// Runs the director forward and hands back everything it produced.
/// `step` is coarse on purpose — the cadence is measured in tens of seconds, so
/// two-second granularity costs nothing and makes a simulated week cheap.
private func simulate(
    _ director: inout IdleDirector,
    seconds: TimeInterval,
    step: TimeInterval = 2,
    canAct: Bool = true
) -> [IdleBreak] {
    var breaks: [IdleBreak] = []
    var elapsed: TimeInterval = 0
    while elapsed < seconds {
        if let idleBreak = director.advance(by: step, canAct: canAct) { breaks.append(idleBreak) }
        elapsed += step
    }
    return breaks
}

// MARK: - Cadence

@Test func firesWithinTheDeclaredCadence() {
    var director = IdleDirector(species: .cat, seed: 7)
    var elapsed: TimeInterval = 0
    var firstFire: TimeInterval?

    while elapsed < 120, firstFire == nil {
        elapsed += 0.5
        if director.advance(by: 0.5, canAct: true) != nil { firstFire = elapsed }
    }

    #expect(firstFire != nil)
    // BEHAVIOR.md §4: common tier is every 20–90 s. v1's 8–16 s was too eager —
    // at that rate a "moment" is wallpaper.
    #expect((firstFire ?? 0) >= 20)
    #expect((firstFire ?? .infinity) <= 90.5)
}

@Test func neverFiresWhileThePetIsBusy() {
    var director = IdleDirector(species: .cat, seed: 99)
    // An hour of being dragged, falling, or under orders.
    let breaks = simulate(&director, seconds: 3600, step: 0.5, canAct: false)
    #expect(breaks.isEmpty)

    // …and the break that came due while it was busy is still waiting, rather
    // than having been silently skipped for another minute.
    #expect(director.advance(by: 0.5, canAct: true) != nil)
}

@Test func neverFiresWithinTwoSecondsOfAStateTransition() {
    var director = IdleDirector(species: .cat, seed: 3)
    // Wind past the due time with the pet busy, so a break is definitely pending.
    _ = simulate(&director, seconds: 120, step: 1, canAct: false)

    director.noteStateTransition()
    for _ in 0..<3 {
        #expect(director.advance(by: 0.5, canAct: true) == nil, "fired on top of an arrival")
    }
    // 2 s later it is welcome.
    #expect(director.advance(by: 0.6, canAct: true) != nil)
}

// MARK: - Determinism

@Test func theSameSeedProducesTheSameSequence() {
    var a = IdleDirector(species: .octopus, seed: 0xDEC0DE)
    var b = IdleDirector(species: .octopus, seed: 0xDEC0DE)

    let first = simulate(&a, seconds: 3600)
    let second = simulate(&b, seconds: 3600)

    #expect(first.isEmpty == false)
    #expect(first == second)
}

@Test func differentSeedsDiverge() {
    var a = IdleDirector(species: .octopus, seed: 1)
    var b = IdleDirector(species: .octopus, seed: 2)
    #expect(simulate(&a, seconds: 3600) != simulate(&b, seconds: 3600))
}

// MARK: - Selection

@Test func cooldownPreventsImmediateRepeats() {
    var director = IdleDirector(species: .cat, seed: 11)
    let breaks = simulate(&director, seconds: 3600 * 6)
    #expect(breaks.count > 100)

    // The pet does not groom four times in a row — nor twice.
    for (previous, next) in zip(breaks, breaks.dropFirst()) {
        #expect(previous.state != next.state, "repeated \(previous.state) back to back")
    }
}

@Test func selectionIsWeightedNotUniform() {
    var director = IdleDirector(species: .cat, seed: 21)
    let breaks = simulate(&director, seconds: week / 4).filter { $0.tier == .common }
    #expect(breaks.count > 500)

    var counts: [PetState: Int] = [:]
    for idleBreak in breaks { counts[idleBreak.state, default: 0] += 1 }

    // A flat distribution is why v1 never surprises anyone. The small, cheap
    // movements should dominate what you actually see.
    let small = counts[.idle] ?? 0
    let big = counts[.playing] ?? 0
    #expect(small > big, "distribution is flat: idle \(small) vs playing \(big)")
    #expect(counts.keys.allSatisfy { PetSpecies.cat.idleBehaviours.contains($0) })
}

@Test func onlySpeciesAppropriateBehavioursAreChosen() {
    for species in PetSpecies.allCases {
        var director = IdleDirector(species: species, seed: 5)
        let breaks = simulate(&director, seconds: 3600 * 12)
        for idleBreak in breaks where idleBreak.tier == .common {
            #expect(
                species.idleBehaviours.contains(idleBreak.state),
                "\(species) was made to do \(idleBreak.state)"
            )
        }
    }
}

// MARK: - Rarity

@Test func rarityGradientHoldsOverASimulatedWeek() {
    // Four independent weeks, so a single lucky seed can't carry the claim.
    let seeds: [UInt64] = [1, 2, 3, 4]
    var common = 0, uncommon = 0, rare = 0

    for seed in seeds {
        var director = IdleDirector(species: .cat, seed: seed)
        for idleBreak in simulate(&director, seconds: week) {
            switch idleBreak.tier {
            case .common: common += 1
            case .uncommon: uncommon += 1
            case .rare: rare += 1
            }
        }
    }

    let weeks = Double(seeds.count)
    let commonPerWeek = Double(common) / weeks
    let uncommonPerWeek = Double(uncommon) / weeks
    let rarePerWeek = Double(rare) / weeks

    // Every 20–90 s over a week ≈ 11,000 moments.
    #expect(commonPerWeek > 8_000 && commonPerWeek < 14_000, "common: \(commonPerWeek)/week")
    // "~Daily" — seven a week, give or take the Poisson noise of four samples.
    #expect(uncommonPerWeek > 2 && uncommonPerWeek < 18, "uncommon: \(uncommonPerWeek)/week")
    // "~Weekly". The one people screenshot.
    #expect(rarePerWeek > 0.2 && rarePerWeek < 4, "rare: \(rarePerWeek)/week")
    #expect(commonPerWeek > uncommonPerWeek)
    #expect(uncommonPerWeek > rarePerWeek)
}

@Test func rareBehavioursNeverFireWhileThePetIsHidden() {
    var director = IdleDirector(species: .octopus, seed: 8)
    // A once-a-week moment played behind a fullscreen window is a moment wasted.
    director.isVisible = false
    let breaks = simulate(&director, seconds: week * 2)

    #expect(breaks.isEmpty == false)
    #expect(breaks.contains { $0.tier == .rare } == false)
}
