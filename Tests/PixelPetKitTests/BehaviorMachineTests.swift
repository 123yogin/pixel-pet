import Foundation
import Testing
@testable import PixelPetKit

// One test per guard in docs/ANIMATION.md §5.2, named for the invariant it
// protects rather than for the method it calls — a failure should read as
// "transients interleaved again", not as "request returned true".
//
// Timings come from fixtures rather than from the real hold tables, so retuning
// a hold never breaks a guard test and a broken guard is never mistaken for a
// retune.

@MainActor
private enum Fixture {
    /// 200 ms for every observable pair, so "did it play the in-between" is a
    /// question with one answer.
    static let transitionSeconds: TimeInterval = 0.2
    /// 300 ms for every play-once state.
    static let transientSeconds: TimeInterval = 0.3

    static func machine(species: PetSpecies = .cat, clock: ManualClock = ManualClock()) -> BehaviorMachine {
        BehaviorMachine(
            species: species,
            clock: clock,
            sequenceLookup: { state, _ in
                BehaviorMachine.playsOnce(state)
                    ? FrameSequence(holds: [100, 100, 100], loops: false)
                    : FrameSequence(holds: [200, 150], loops: true)
            },
            transitionLookup: { _, _, _ in FrameSequence(holds: [100, 100], loops: false) }
        )
    }

    /// A machine with no in-betweens at all, for the cases where the transition
    /// is beside the point.
    static func snappyMachine() -> BehaviorMachine {
        BehaviorMachine(
            species: .cat,
            clock: ManualClock(),
            sequenceLookup: { state, _ in
                BehaviorMachine.playsOnce(state)
                    ? FrameSequence(holds: [100, 100, 100], loops: false)
                    : FrameSequence(holds: [200, 150], loops: true)
            },
            transitionLookup: { _, _, _ in nil }
        )
    }
}

// MARK: - Guards

@MainActor
@Test func idleBreakIsRefusedWhileDragged() {
    let machine = Fixture.machine()
    machine.forceDrag(true)
    machine.advance(by: 0.1)

    #expect(machine.state == .dragged)
    #expect(machine.request(.groom, reason: .idleBreak) == false)
    #expect(machine.state == .dragged)
}

@MainActor
@Test func idleBreakIsRefusedWhileFalling() {
    let machine = Fixture.snappyMachine()
    #expect(machine.request(.falling, reason: .physics))
    machine.advance(by: 0.1)

    #expect(machine.state == .falling)
    #expect(machine.request(.stretch, reason: .idleBreak) == false)
    #expect(machine.state == .falling)
}

@MainActor
@Test func idleBreakIsRefusedWhileAUserCommandIsOutstanding() {
    let machine = Fixture.machine()
    // The pet is standing still but still under orders — v1's
    // `targetPositionX != nil` case, and the one an idle break can actually spoil.
    machine.beginUserCommand()
    #expect(machine.state == .idle)
    #expect(machine.request(.groom, reason: .idleBreak) == false)

    machine.endUserCommand()
    #expect(machine.request(.groom, reason: .idleBreak))
}

@MainActor
@Test func transientsNeverInterleave() {
    let machine = Fixture.machine()
    #expect(machine.request(.playing, reason: .userCommand))
    machine.advance(by: Fixture.transitionSeconds + 0.01)
    #expect(machine.state == .playing)

    // Dropped, not queued: a groom cutting into a half-played chase is the tell.
    #expect(machine.request(.groom, reason: .userCommand) == false)
    #expect(machine.request(.stretch, reason: .idleBreak) == false)
    machine.advance(by: 0.05)
    #expect(machine.state == .playing)
}

@MainActor
@Test func everyTransientReturnsToIdle() {
    // All thirteen, iterated rather than hand-picked: a new `PetState` marked
    // transient without a way home would otherwise ship silently.
    #expect(PetState.allCases.count == 13)

    for state in PetState.allCases {
        let machine = Fixture.machine()
        machine.request(state, reason: .userCommand)
        let events = machine.advance(by: 20)

        if BehaviorMachine.playsOnce(state) {
            #expect(machine.state == .idle, "\(state) never returned to idle")
            #expect(events.contains(.finishedTransient(state)), "\(state) finished silently")
            #expect(machine.isUnderUserCommand == false, "\(state) left the order outstanding")
        } else {
            #expect(machine.state == state, "\(state) did not stay put")
        }
    }

    // `stretch` and `groom` are transients per ANIMATION.md §5 even though
    // `PetState.isTransient` doesn't say so yet; the machine must cover both.
    #expect(PetState.allCases.allSatisfy { !$0.isTransient || BehaviorMachine.playsOnce($0) })
    #expect(BehaviorMachine.playsOnce(.stretch))
    #expect(BehaviorMachine.playsOnce(.groom))
    #expect(PetState.allCases.filter(BehaviorMachine.playsOnce).count == 6)
}

@MainActor
@Test func perchingDisabledRefusesPhysicsDrivenTransitions() {
    let machine = Fixture.machine()
    machine.perchOnWindows = false

    #expect(machine.request(.falling, reason: .physics) == false)
    #expect(machine.request(.landing, reason: .physics) == false)
    #expect(machine.state == .idle)

    // Scoped to physics — the user can still ask for things.
    #expect(machine.request(.sitting, reason: .userCommand))

    machine.perchOnWindows = true
    #expect(machine.request(.falling, reason: .physics))
}

@MainActor
@Test func releasingADragWithPerchingOffLeavesThePetWhereItWasPut() {
    let machine = Fixture.machine()
    machine.perchOnWindows = false
    machine.forceDrag(true)
    machine.advance(by: 0.1)
    machine.forceDrag(false)

    // No ledges and no fall to a floor it isn't allowed to look for.
    #expect(machine.state == .idle)
}

@MainActor
@Test func transitionsPlayBeforeTheTargetStateIsEntered() {
    let machine = Fixture.machine()
    #expect(machine.request(.sitting, reason: .userCommand))

    // Accepted, but not arrived: snapping straight to the target loop is the #1
    // state-machine tell (ANIMATION.md §5.1).
    #expect(machine.isTransitioning)
    #expect(machine.state == .idle)

    let midway = machine.advance(by: Fixture.transitionSeconds / 2)
    #expect(midway.isEmpty)
    #expect(machine.state == .idle)
    #expect(machine.isTransitioning)

    let arrival = machine.advance(by: Fixture.transitionSeconds)
    #expect(arrival.contains(.entered(.sitting)))
    #expect(machine.state == .sitting)
    #expect(machine.isTransitioning == false)
}

@MainActor
@Test func aTransitionIsNotRetargetedMidway() {
    let machine = Fixture.machine()
    machine.request(.sitting, reason: .userCommand)
    machine.advance(by: Fixture.transitionSeconds / 2)

    #expect(machine.request(.stretch, reason: .userCommand) == false)
    machine.advance(by: Fixture.transitionSeconds)
    #expect(machine.state == .sitting)
}

@MainActor
@Test func dragOutranksEveryGuard() {
    let machine = Fixture.machine()
    machine.request(.playing, reason: .userCommand)
    machine.advance(by: 0.25)
    #expect(machine.state == .playing)

    // The pet is in the user's hand; nothing gets to refuse that.
    machine.forceDrag(true)
    #expect(machine.state == .dragged)
    #expect(machine.isTransitioning == false)
}

// MARK: - The sleep ladder

@MainActor
@Test func restLadderPassesThroughDrowsyBeforeSleeping() {
    let machine = Fixture.machine()

    let early = machine.advance(by: 89)
    #expect(machine.drowsiness == .awake)
    #expect(early.contains(.drowsinessChanged(.drowsy)) == false)

    // 90 s of nothing: tired, not asleep. The rung that makes the sleep read as
    // fatigue rather than as a switch.
    let sleepy = machine.advance(by: 2)
    #expect(machine.drowsiness == .drowsy)
    #expect(machine.isDrowsy)
    #expect(sleepy.contains(.drowsinessChanged(.drowsy)))

    machine.advance(by: 1)
    #expect(machine.state == .sitting, "the drowsy pose rides on .sitting until PetState gains a case")
    #expect(machine.drowsiness == .drowsy)

    machine.advance(by: 20)
    let asleep = machine.advance(by: 1)
    #expect(machine.state == .sleeping)
    #expect(machine.drowsiness == .asleep)
    #expect(asleep.contains(.drowsinessChanged(.asleep)))
}

@MainActor
@Test func stimulusStartlesASleepingPetBackToIdle() {
    let machine = Fixture.machine()
    machine.request(.sleeping, reason: .userCommand)
    machine.advance(by: 1)
    #expect(machine.state == .sleeping)

    machine.noteStimulus()
    #expect(machine.drowsiness == .awake)
    // Through the startle sequence, never straight to the idle loop.
    #expect(machine.isTransitioning)

    let woken = machine.advance(by: Fixture.transitionSeconds + 0.01)
    #expect(machine.state == .idle)
    #expect(woken.contains(.entered(.idle)))
}

@MainActor
@Test func aUserCommandKeepsThePetAwake() {
    let machine = Fixture.machine()
    machine.request(.walkingRight, reason: .userCommand)
    machine.advance(by: 0.25)

    machine.advance(by: 300)
    #expect(machine.drowsiness == .awake, "a walking pet does not doze off")
    #expect(machine.secondsAtRest == 0)
}

// MARK: - Against the real tables

@MainActor
@Test func theShippingConfigurationAlsoReturnsEveryTransientToIdle() {
    // Everything above runs on fixture timings so a retuned hold can never be
    // mistaken for a broken guard. This one runs on the actual hold tables,
    // because that is the configuration that ships — and a missing transition
    // entry or a `then:` pointing somewhere unexpected would only show here.
    for species in PetSpecies.allCases {
        for state in PetState.allCases where BehaviorMachine.playsOnce(state) {
            let machine = BehaviorMachine(species: species, clock: ManualClock())
            machine.request(state, reason: .userCommand)
            machine.advance(by: 30)
            #expect(machine.state == .idle, "\(species) got stuck in \(state)")
            #expect(machine.isTransitioning == false)
        }
    }
}

@MainActor
@Test func theShippingConfigurationWalksTheWholeSleepLadder() {
    let machine = BehaviorMachine(species: .cat, clock: ManualClock())
    // Two quiet minutes, ticked at 60 Hz the way the display link would.
    for _ in 0..<(120 * 60) { machine.advance(by: 1.0 / 60.0) }

    #expect(machine.state == .sleeping)
    #expect(machine.drowsiness == .asleep)

    machine.noteStimulus()
    for _ in 0..<60 { machine.advance(by: 1.0 / 60.0) }
    #expect(machine.state == .idle)
    #expect(machine.drowsiness == .awake)
}

// MARK: - Sound policy

@MainActor
@Test func onlyDirectActionsAndLandingAskForSound() {
    let machine = Fixture.machine()
    let petted = machine.advance(by: 0)
    #expect(petted.isEmpty)

    machine.request(.happy, reason: .userCommand)
    #expect(machine.advance(by: 0.25).contains(.wantsSound(.pet)))

    let quiet = Fixture.machine()
    quiet.request(.stretch, reason: .idleBreak)
    let events = quiet.advance(by: 0.25)
    #expect(events.contains { if case .wantsSound = $0 { return true } else { return false } } == false)
}
