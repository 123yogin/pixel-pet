import Foundation
import Testing
@testable import PixelPetKit

@Suite struct CadenceTests {

    private static let step: TimeInterval = 0.01

    /// Runs a cadence for `seconds` and returns the time of every fire.
    private func fireTimes(
        _ cadence: inout Cadence,
        seconds: TimeInterval,
        step: TimeInterval = CadenceTests.step
    ) -> [TimeInterval] {
        var times: [TimeInterval] = []
        var t: TimeInterval = 0
        while t < seconds {
            t += step
            if cadence.advance(by: step) { times.append(t) }
        }
        return times
    }

    // MARK: - Range

    /// Every gap lands inside the declared window. The upper tolerance is one
    /// step, because a fire is only observable on the tick that crosses it.
    @Test func firesWithinTheDeclaredRange() {
        var cadence = Cadence(range: 2.5...6.5, seed: 0xC0FFEE)
        let times = fireTimes(&cadence, seconds: 600)

        #expect(times.count > 90)   // ~600 / 4.5 s average

        var previous: TimeInterval = 0
        for time in times {
            let gap = time - previous
            #expect(gap >= 2.5 - Self.step)
            #expect(gap <= 6.5 + Self.step)
            previous = time
        }
    }

    /// The interval is redrawn each time — a cadence that reused one interval
    /// would be a metronome with extra steps, which is the thing this type
    /// exists to avoid.
    @Test func intervalsAreNotAllTheSame() {
        var cadence = Cadence(range: 2.5...6.5, seed: 7)
        let times = fireTimes(&cadence, seconds: 300)
        let gaps = zip(times, [0] + times).map { $0 - $1 }
        #expect(Set(gaps.map { Int($0 * 100) }).count > gaps.count / 2)
    }

    // MARK: - Determinism

    /// The whole reason this uses its own seeded PRNG instead of
    /// `SystemRandomNumberGenerator`: without this property none of the tests
    /// above could exist.
    @Test func sameSeedProducesTheSameSchedule() {
        var a = Cadence(range: 2.5...6.5, seed: 1234)
        var b = Cadence(range: 2.5...6.5, seed: 1234)
        let first = fireTimes(&a, seconds: 200)
        let second = fireTimes(&b, seconds: 200)
        #expect(first.isEmpty == false)
        #expect(first == second)
    }

    /// Two pets on screen must not blink in unison — that is uncannier than not
    /// blinking at all.
    @Test func differentSeedsDiverge() {
        var a = Cadence(range: 2.5...6.5, seed: 1)
        var b = Cadence(range: 2.5...6.5, seed: 2)
        let first = fireTimes(&a, seconds: 200)
        let second = fireTimes(&b, seconds: 200)
        #expect(first != second)
    }

    @Test func resetStartsTheWaitOverWithoutReplayingTheStream() {
        var cadence = Cadence(range: 2.5...6.5, seed: 99)
        _ = fireTimes(&cadence, seconds: 2.4)
        let remainingBefore = cadence.timeUntilFire

        cadence.reset()
        // A fresh full interval, so no fire can be imminent...
        #expect(cadence.timeUntilFire >= 2.5)
        let firesInTheNextTwoSeconds = fireTimes(&cadence, seconds: 2.4)
        #expect(firesInTheNextTwoSeconds.isEmpty)
        // ...and a *new* one: reset must not re-seed, or a pet that gets
        // interrupted a lot would visibly loop.
        #expect(cadence.timeUntilFire != remainingBefore)
    }

    /// A suspended app must not wake up owing a dozen blinks.
    @Test func aLongStallFiresOnceNotABacklog() {
        var cadence = Cadence(range: 2.5...6.5, seed: 5)
        let firedOnce = cadence.advance(by: 60)
        let firedAgainImmediately = cadence.advance(by: 0.01)
        #expect(firedOnce)
        #expect(firedAgainImmediately == false)
        #expect(cadence.timeUntilFire >= 2.4)
    }

    // MARK: - Blink

    /// Groups fires into blink *events*: anything within a second of the previous
    /// fire is part of the same event (a double blink lands 380 ms after its
    /// first half; the next event is at least 2.5 s away).
    private func blinkEvents(seed: UInt64, seconds: TimeInterval) -> [Int] {
        var blink = BlinkCadence(seed: seed)
        var events: [Int] = []
        var lastFire: TimeInterval = -100
        var t: TimeInterval = 0

        while t < seconds {
            t += Self.step
            if blink.advance(by: Self.step) {
                if t - lastFire < 1.0 {
                    events[events.count - 1] += 1
                } else {
                    events.append(1)
                }
                lastFire = t
            }
        }
        return events
    }

    /// Three blinks in a row does not read as alive, it reads as a nervous tic.
    /// The cap is structural in `BlinkCadence`, and this is the guard on it.
    @Test func blinkNeverFiresThreeTimesInARow() {
        let events = blinkEvents(seed: 0xBEEF, seconds: 6000)
        #expect(events.isEmpty == false)
        #expect(events.allSatisfy { $0 <= 2 })
    }

    /// docs/ANIMATION.md §3: double-blink 14% of the time.
    @Test func doubleBlinkRateIsAboutFourteenPercent() {
        let events = blinkEvents(seed: 20250814, seconds: 40_000)
        let doubles = events.filter { $0 == 2 }.count
        let rate = Double(doubles) / Double(events.count)

        #expect(events.count > 5000)
        // ±4 points is more than five standard deviations at this sample size,
        // so this catches "someone changed the constant" without ever flaking.
        #expect(rate > 0.10)
        #expect(rate < 0.18)
    }

    /// The cadence is measured start-to-start between blink *events*. The second
    /// half of a double runs on its own fixed 180 ms gap and is not a new event,
    /// so it is skipped here.
    @Test func blinkFiresWithinTheDeclaredRange() {
        var blink = BlinkCadence(seed: 3)
        var gaps: [TimeInterval] = []
        var lastFire: TimeInterval = -100
        var lastEventStart: TimeInterval?
        var t: TimeInterval = 0

        while t < 2000 {
            t += Self.step
            if blink.advance(by: Self.step) {
                if t - lastFire > 1.0 {
                    if let start = lastEventStart { gaps.append(t - start) }
                    lastEventStart = t
                }
                lastFire = t
            }
        }

        #expect(gaps.count > 250)
        #expect(gaps.allSatisfy { $0 >= 2.5 - Self.step && $0 <= 6.5 + Self.step })
    }

    /// The lids travel fast and the shut frame gets the hold: 55 half, 90 closed,
    /// 55 half, then open. 200 ms end to end.
    @Test func blinkStageClosesAndReopens() {
        var blink = BlinkCadence(seed: 42)
        #expect(blink.stage == .open)

        while blink.advance(by: 0.005) == false {}
        #expect(blink.stage == .half)

        blink.advance(by: 0.060)     // t = 60 ms into the blink
        #expect(blink.stage == .closed)

        blink.advance(by: 0.100)     // t = 160 ms — lids on the way back up
        #expect(blink.stage == .half)

        blink.advance(by: 0.050)     // t = 210 ms — past the 200 ms blink
        #expect(blink.stage == .open)
    }

    /// The second half of a double lands 180 ms after the first *ends*, i.e.
    /// 380 ms after it starts. Measuring from the start would overlap the blink
    /// itself and the two would smear into one long one.
    @Test func doubleBlinkGapIsOneHundredEightyMillisecondsOfOpenEye() {
        var blink = BlinkCadence(seed: 0)
        var t: TimeInterval = 0
        var firstFire: TimeInterval?

        while t < 200 {
            t += 0.005
            if blink.advance(by: 0.005) {
                if let start = firstFire, t - start < 1.0 {
                    #expect(abs((t - start) - 0.380) < 0.02)
                    return
                }
                firstFire = blink.isDoubleBlink ? t : nil
            }
        }
        Issue.record("no double blink occurred in 200 s of simulated time")
    }

    @Test func blinkResetOpensTheEyes() {
        var blink = BlinkCadence(seed: 11)
        while blink.advance(by: 0.005) == false {}
        #expect(blink.isBlinking)

        blink.reset()
        #expect(blink.isBlinking == false)
        #expect(blink.stage == .open)
    }

    /// Same clamp as `FrameClock`: a wake-from-sleep dt means the pet was away,
    /// not that it owes us four blinks.
    @Test func blinkIgnoresAWakeUpSizedDt() {
        var blink = BlinkCadence(seed: 8)
        let firedOnWake = blink.advance(by: 45.0)
        #expect(firedOnWake == false)
        #expect(blink.stage == .open)
    }
}
