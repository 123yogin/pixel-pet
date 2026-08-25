import AppKit
import Testing

@testable import PixelPetKit

/// `PowerPolicy` is the one place that answers "should we be doing any work?", so
/// these tests are about the decision table and nothing else. Every input is driven
/// through the public setters: posting real `NSWorkspace` or distributed
/// notifications would make the suite depend on the machine running it — a laptop
/// on battery, a CI box under thermal pressure, or a locked screen would each
/// quietly change what an assertion means.
///
/// Every policy here is built with `observeSystem: false` for the same reason: it
/// seeds the system inputs to their benign values instead of reading whatever this
/// Mac happens to be doing.
@Suite struct PowerPolicyTests {

    /// A box, so a test can flip a value *after* `init` and prove the policy went
    /// back to ask rather than answering from a copy it took at launch.
    private final class Flag {
        var value: Bool
        init(_ value: Bool) { self.value = value }
    }

    // MARK: - Occlusion

    @Test @MainActor func occludedWindowStopsAllWork() {
        let policy = PowerPolicy(reduceMotion: { false }, observeSystem: false)
        #expect(policy.shouldAnimate)

        policy.windowOcclusionChanged(visible: false)
        #expect(policy.shouldAnimate == false)

        policy.windowOcclusionChanged(visible: true)
        #expect(policy.shouldAnimate)
    }

    @Test @MainActor func occlusionOutranksIdleness() {
        // Both inputs quiet the pet, but they mean different things: idle says "do
        // less", occluded says "do nothing". A caller must never have to combine them
        // itself to find that out.
        let policy = PowerPolicy(reduceMotion: { false }, observeSystem: false)
        policy.petIsIdle = true
        policy.windowOcclusionChanged(visible: false)

        #expect(policy.shouldAnimate == false)
    }

    @Test func occlusionStateIsABitfieldNotAnEnum() {
        // The bug this guards against: `state == .visible` is false the moment AppKit
        // sets any other bit alongside `.visible`, and the app then halts while the
        // pet is in plain sight. `contains` is the only correct test.
        let visibleOnly = NSWindow.OcclusionState.visible
        let visiblePlusSomethingElse = NSWindow.OcclusionState(
            rawValue: NSWindow.OcclusionState.visible.rawValue | (1 << 4)
        )

        #expect(PowerPolicy.isVisible(visibleOnly))
        #expect(PowerPolicy.isVisible(visiblePlusSomethingElse))
        // Named explicitly so a regression to `==` reports as *this* bug: the
        // equality that looks right is false for the very same state.
        #expect(visiblePlusSomethingElse != visibleOnly)

        #expect(PowerPolicy.isVisible(NSWindow.OcclusionState(rawValue: 0)) == false)
    }

    @Test @MainActor func occlusionStateDrivesTheDecision() {
        let policy = PowerPolicy(reduceMotion: { false }, observeSystem: false)

        policy.windowOcclusionChanged(NSWindow.OcclusionState(rawValue: 0))
        #expect(policy.shouldAnimate == false)

        // Visible with extra bits set still counts as visible.
        policy.windowOcclusionChanged(
            NSWindow.OcclusionState(rawValue: NSWindow.OcclusionState.visible.rawValue | (1 << 4))
        )
        #expect(policy.shouldAnimate)
    }

    // MARK: - Frame rate

    @Test @MainActor func activeBandIsNeverPinnedToSixty() {
        // A pet locked to 60 next to 120 Hz system UI on a ProMotion display is the
        // most visible "cheap app" tell there is.
        let policy = PowerPolicy(reduceMotion: { false }, observeSystem: false)
        #expect(policy.preferredFrameRate == 30...120)
        #expect(policy.frameRateRequest.preferred == 120)
    }

    @Test @MainActor func idlePetDropsToTheThrottledBand() {
        let policy = PowerPolicy(reduceMotion: { false }, observeSystem: false)
        policy.petIsIdle = true

        #expect(policy.preferredFrameRate == 5...15)
        // The preferred rate is the reason the range alone isn't enough: 8 is not a
        // function of 5 and 15.
        #expect(policy.frameRateRequest.preferred == 8)

        policy.petIsIdle = false
        #expect(policy.preferredFrameRate == 30...120)
    }

    @Test func halvingKeepsTheRangeWellFormed() {
        // Low power and thermal pressure compound, so the arithmetic has to survive
        // being applied twice to an already-small band without inverting it.
        let idle = PowerPolicy.idle
        let once = idle.halved()
        let twice = once.halved()

        #expect(once.minimum <= once.maximum)
        #expect(twice.minimum <= twice.maximum)
        #expect(twice.minimum >= 1)
        #expect(twice.maximum >= 1)
        #expect(once.range.contains(once.preferred))
        #expect(twice.range.contains(twice.preferred))
    }

    @Test func requestClampsPreferredIntoItsOwnRange() {
        let nonsense = FrameRateRequest(minimum: 60, maximum: 10, preferred: 200)
        #expect(nonsense.range.contains(nonsense.preferred))
        #expect(nonsense.minimum <= nonsense.maximum)
    }

    // MARK: - Reduce Motion

    @Test @MainActor func reduceMotionIsReadLiveNotCapturedAtInit() {
        // "Requires a restart to notice" is a documented bug pattern that has shipped
        // in real browsers. The setting can change while we run, and a moving desktop
        // overlay is exactly the category it exists for.
        let flag = Flag(false)
        let policy = PowerPolicy(reduceMotion: { flag.value }, observeSystem: false)
        #expect(policy.reduceMotion == false)

        flag.value = true
        #expect(policy.reduceMotion)

        flag.value = false
        #expect(policy.reduceMotion == false)
    }

    @Test @MainActor func reduceMotionDoesNotByItselfHaltWork() {
        // Reduce Motion is an instruction about *how* to move, not whether to run.
        // Behaviour decides what to do with it; the policy only reports it.
        let policy = PowerPolicy(reduceMotion: { true }, observeSystem: false)
        #expect(policy.reduceMotion)
        #expect(policy.shouldAnimate)
    }

    // MARK: - Change notification

    @Test @MainActor func onChangeFiresOnDecisionChangesOnly() {
        let policy = PowerPolicy(reduceMotion: { false }, observeSystem: false)
        var changes = 0
        policy.onChange = { changes += 1 }

        // Setting an input to the value it already holds is not a change — otherwise
        // a redundant occlusion notification would tear down and rebuild the display
        // link for nothing.
        policy.windowOcclusionChanged(visible: true)
        #expect(changes == 0)

        policy.windowOcclusionChanged(visible: false)
        #expect(changes == 1)

        policy.windowOcclusionChanged(visible: false)
        #expect(changes == 1)

        policy.petIsIdle = true
        #expect(changes == 2)
    }

    // MARK: - Fixture

    @Test func fixedPowerStateReportsExactlyWhatItWasGiven() {
        let halted = FixedPowerState(shouldAnimate: false, reduceMotion: true)
        #expect(halted.shouldAnimate == false)
        #expect(halted.reduceMotion)

        let throttled = FixedPowerState(frameRateRequest: PowerPolicy.idle)
        #expect(throttled.shouldAnimate)
        #expect(throttled.preferredFrameRate == 5...15)
        #expect(throttled.frameRateRequest.preferred == 8)

        // The default is the active band, so a test that doesn't care about power
        // reads as "power is not the subject here".
        #expect(FixedPowerState().preferredFrameRate == 30...120)
    }
}
