import Foundation
import Testing
@testable import PixelPetKit

@Suite struct FrameClockTests {

    /// Drives a clock the way the display link does — in many small steps —
    /// rather than in one big jump, so the catch-up clamp is not tripped by the
    /// test harness itself.
    private func run(
        _ clock: inout FrameClock,
        seconds: TimeInterval,
        step: TimeInterval = 0.01
    ) {
        var remaining = seconds
        while remaining > 0 {
            let dt = min(step, remaining)
            clock.advance(by: dt)
            remaining -= dt
        }
    }

    // MARK: - Hold sequencing

    /// idle is 380/160/300/160: frame boundaries at 380, 540, 840, 1000 ms.
    /// Sampled mid-frame so floating-point accumulation can never be the reason
    /// this fails.
    @Test func holdsEachFrameForItsOwnDuration() {
        var clock = FrameClock(AnimationLibrary.idle)
        #expect(clock.currentFrame == 0)

        run(&clock, seconds: 0.20)
        #expect(clock.currentFrame == 0)

        run(&clock, seconds: 0.25)   // t = 0.45
        #expect(clock.currentFrame == 1)

        run(&clock, seconds: 0.25)   // t = 0.70
        #expect(clock.currentFrame == 2)

        run(&clock, seconds: 0.20)   // t = 0.90
        #expect(clock.currentFrame == 3)
    }

    @Test func loopingSequenceWrapsToTheFirstFrame() {
        var clock = FrameClock(AnimationLibrary.idle)
        run(&clock, seconds: 1.20)   // one full 1000 ms cycle plus 200 ms
        #expect(clock.currentFrame == 0)
        #expect(clock.isFinished == false)
    }

    /// One dt may span several holds — a hitched tick must not make the
    /// animation run slow. dustPuff is 4 × 40 ms, so a single 130 ms step
    /// crosses three frame boundaries at once.
    @Test func oneLongTickCatchesUpAcrossSeveralFrames() {
        var clock = FrameClock(AnimationLibrary.dustPuff)
        clock.advance(by: 0.130)
        #expect(clock.currentFrame == 3)
    }

    // MARK: - The property that makes v2's motion story true

    /// The same wall-clock second must land on the same frame whether it arrived
    /// as 120 ticks or 60. A tick-counting clock (v1's `frameIndex + 1` per
    /// timer fire) would be at frame 120 % 8 vs 60 % 8 — literally twice the
    /// speed on a ProMotion display.
    ///
    /// `playing` is 700 ms per cycle, so one second lands 300 ms in — frame 3,
    /// comfortably clear of the 210 and 330 ms boundaries.
    @Test func animationSpeedIsIndependentOfTickRate() {
        var at120 = FrameClock(AnimationLibrary.playing)
        for _ in 0..<120 { at120.advance(by: 1.0 / 120.0) }

        var at60 = FrameClock(AnimationLibrary.playing)
        for _ in 0..<60 { at60.advance(by: 1.0 / 60.0) }

        var at90 = FrameClock(AnimationLibrary.playing)
        for _ in 0..<90 { at90.advance(by: 1.0 / 90.0) }

        #expect(at120.currentFrame == at60.currentFrame)
        #expect(at90.currentFrame == at60.currentFrame)
        #expect(at60.currentFrame == 3)
    }

    /// A dropped frame arrives as one double-length dt, and must land in exactly
    /// the same place as the two ticks it replaced.
    @Test func aDroppedFrameChangesNothing() {
        var smooth = FrameClock(AnimationLibrary.walk)
        for _ in 0..<30 { smooth.advance(by: 1.0 / 60.0) }

        var hitched = FrameClock(AnimationLibrary.walk)
        for _ in 0..<15 { hitched.advance(by: 2.0 / 60.0) }

        #expect(smooth.currentFrame == hitched.currentFrame)
    }

    // MARK: - Catch-up clamping

    /// 30 seconds of walk cycle is 39 loops — over 300 frames. Fast-forwarding
    /// through them would burn real work replaying frames nobody saw and land on
    /// an arbitrary pose; snapping to the start is both cheaper and truer.
    @Test func longDtSnapsInsteadOfFastForwarding() {
        var clock = FrameClock(AnimationLibrary.walk)
        run(&clock, seconds: 0.30)
        #expect(clock.currentFrame != 0)

        clock.advance(by: 30.0)
        #expect(clock.currentFrame == 0)
    }

    /// The sharper form of the same rule: a suspended app must not wake up to
    /// find its one-shot sequence already over and its handoff already due.
    @Test func longDtDoesNotSilentlyFinishAOneShot() {
        var clock = FrameClock(AnimationLibrary.stretch)
        clock.advance(by: 30.0)
        #expect(clock.isFinished == false)
        #expect(clock.currentFrame == 0)
        #expect(clock.handoff == nil)
    }

    // MARK: - Non-looping handoff

    @Test func nonLoopingSequenceStopsOnItsLastFrameAndHandsOff() {
        var clock = FrameClock(AnimationLibrary.landing)   // 60/85/110/150 → idle
        run(&clock, seconds: 0.30)
        #expect(clock.isFinished == false)

        run(&clock, seconds: 0.20)   // t = 0.50, past the 405 ms total
        #expect(clock.currentFrame == 3)
        #expect(clock.isFinished)
        #expect(clock.handoff == .idle)

        // Finished means finished: further ticks must not wrap or drift.
        run(&clock, seconds: 1.0)
        #expect(clock.currentFrame == 3)
        #expect(clock.isFinished)
    }

    @Test func loopingSequenceIsNeverFinished() {
        var clock = FrameClock(AnimationLibrary.idle)
        run(&clock, seconds: 5.0)
        #expect(clock.isFinished == false)
        #expect(clock.handoff == nil)
    }

    // MARK: - restart

    @Test func restartSwapsTheSequenceAndResetsPhase() {
        var clock = FrameClock(AnimationLibrary.landing)
        run(&clock, seconds: 0.50)
        #expect(clock.isFinished)

        clock.restart(AnimationLibrary.idle)
        #expect(clock.currentFrame == 0)
        #expect(clock.isFinished == false)
        #expect(clock.sequence == AnimationLibrary.idle)

        // Phase is reset too, not just the frame index: 200 ms after a restart
        // must still be inside idle's 380 ms first frame.
        run(&clock, seconds: 0.20)
        #expect(clock.currentFrame == 0)
    }

    @Test func restartReplaysTheCurrentSequence() {
        var clock = FrameClock(AnimationLibrary.groom)   // 2–3 passes, per §3
        run(&clock, seconds: 1.0)
        #expect(clock.isFinished)

        clock.restart()
        #expect(clock.currentFrame == 0)
        #expect(clock.isFinished == false)
        #expect(clock.sequence == AnimationLibrary.groom)
    }

    // MARK: - Degenerate input

    @Test func nonPositiveDtDoesNothing() {
        var clock = FrameClock(AnimationLibrary.idle)
        run(&clock, seconds: 0.45)
        let before = clock.currentFrame

        clock.advance(by: 0)
        clock.advance(by: -1)
        #expect(clock.currentFrame == before)
    }

    @Test func emptySequenceIsInertRatherThanFatal() {
        var clock = FrameClock(FrameSequence(frames: [], loops: false, then: .idle))
        let frame = clock.advance(by: 0.1)
        #expect(frame == 0)
        #expect(clock.isFinished)
    }
}
