import AppKit
import Testing
@testable import PixelPetKit

/// The tick replaced four `Timer`s, and its two riskiest properties are ones no
/// other test covers: that animation timing is genuinely *variable* rather than
/// uniform, and that physics produces the same motion at any refresh rate. Both are
/// invisible on the machine you develop on and obvious on someone else's.
@Suite struct TickTests {

    /// A fresh, empty defaults domain per engine, so no test can reconfigure another
    /// — or the developer's own installed copy of the app.
    private static func isolatedDefaults() -> UserDefaults {
        let name = "PixelPetTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// Run `duration` seconds of simulated time at a fixed refresh rate.
    ///
    /// An exact step *count* rather than an accumulating float comparison: at 30 Hz a
    /// `while elapsed < duration` loop can run one extra tick depending on rounding,
    /// which is 1/15th of the simulation and swamps the very difference these tests
    /// are trying to measure.
    @MainActor
    private func run(_ engine: PetEngine, seconds duration: TimeInterval, hz: Double) {
        let steps = Int((duration * hz).rounded())
        let dt = 1.0 / hz
        for _ in 0..<steps { engine.tick(dt: dt) }
    }

    // MARK: - Animation

    @MainActor
    @Test func tickingAdvancesTheFrame() {
        let engine = PetEngine(defaults: Self.isolatedDefaults())
        engine.enter(.idle)

        var seen = Set<Int>()
        run(engine, seconds: 3, hz: 60)
        for _ in 0..<180 {
            engine.tick(dt: 1.0 / 60)
            seen.insert(engine.frameIndex)
        }
        #expect(seen.count > 1, "the frame index never changed — the clock is not advancing")
    }

    /// The point of the whole animation subsystem. v1 held every frame for 0.15 s;
    /// pixel art cannot ease spatially, so slow-in/slow-out exists *only* as uneven
    /// frame durations. If this ever comes back uniform, the art is mechanical again.
    @MainActor
    @Test func frameHoldsAreNotUniform() {
        let engine = PetEngine(defaults: Self.isolatedDefaults())
        engine.enter(.idle)

        // Measure how long each frame stays on screen.
        let dt = 1.0 / 240.0   // fine enough to resolve a 160 ms hold precisely
        var holds: [Int] = []
        var currentFrame = engine.frameIndex
        var ticksOnFrame = 0

        for _ in 0..<Int(240 * 6) {
            engine.tick(dt: dt)
            if engine.frameIndex == currentFrame {
                ticksOnFrame += 1
            } else {
                holds.append(ticksOnFrame)
                currentFrame = engine.frameIndex
                ticksOnFrame = 1
            }
        }

        // Drop the first and last, which are partial.
        let measured = holds.dropFirst().dropLast()
        #expect(measured.count >= 4, "not enough frame changes to judge timing")
        #expect(Set(measured).count > 1, "every frame was held the same length — timing is uniform")
    }

    @MainActor
    @Test func theIdleSequenceMatchesTheHoldTable() {
        // AnimationLibrary.idle is [380, 160, 300, 160] ms — 1000 ms per cycle.
        let engine = PetEngine(defaults: Self.isolatedDefaults())
        engine.enter(.idle)
        #expect(AnimationLibrary.idle.totalDurationMS == 1000)
        #expect(!AnimationLibrary.idle.isUniformlyTimed)
    }

    @MainActor
    @Test func blinkEventuallyFires() {
        let engine = PetEngine(defaults: Self.isolatedDefaults())
        engine.enter(.idle)

        var blinked = false
        // The interval range is 2.5–6.5 s, so 30 s is many opportunities.
        let dt = 1.0 / 60
        for _ in 0..<Int(60 * 30) {
            engine.tick(dt: dt)
            if engine.isBlinking { blinked = true; break }
        }
        #expect(blinked, "30 s produced no blink")
    }

    // MARK: - Frame-rate independence

    /// The bug this replaced: v1 integrated in per-tick units on a 0.03 s timer, so
    /// the same fall took a different amount of *time* at a different refresh rate.
    /// A pet dropped from the same height must land at the same moment on a 60 Hz
    /// panel and a 120 Hz one.
    @MainActor
    @Test func fallingTakesTheSameTimeAtAnyRefreshRate() {
        func fallDistance(hz: Double, seconds: TimeInterval) -> CGFloat {
            let engine = PetEngine(defaults: Self.isolatedDefaults())
            engine.perchOnWindows = false      // desktop floor only, so the test is deterministic
            engine.resetToCenter()
            let startY = engine.position.y + 400   // well above the floor
            engine.position.y = startY
            engine.state = .falling
            run(engine, seconds: seconds, hz: hz)
            return startY - engine.position.y
        }

        // Half a second of falling, sampled at three very different rates.
        let at30 = fallDistance(hz: 30, seconds: 0.5)
        let at60 = fallDistance(hz: 60, seconds: 0.5)
        let at120 = fallDistance(hz: 120, seconds: 0.5)

        #expect(at60 > 1, "the pet did not fall at all")
        // Trapezoidal integration is *exact* for constant acceleration, so these
        // should agree to within the half-point settle threshold — not merely
        // "close". A regression to plain Euler shows up here as 4.8%.
        let spread = (max(at30, at60, at120) - min(at30, at60, at120)) / at60
        #expect(
            spread < 0.01,
            "fall distance varies \(Int(spread * 100))% across refresh rates: 30Hz=\(Int(at30)) 60Hz=\(Int(at60)) 120Hz=\(Int(at120))"
        )
    }

    /// Same claim for locomotion: a wander of a given length must take the same wall
    /// time regardless of how often the engine is ticked.
    @MainActor
    @Test func walkingCoversTheSameGroundAtAnyRefreshRate() {
        func distanceWalked(hz: Double) -> CGFloat {
            let engine = PetEngine(defaults: Self.isolatedDefaults())
            engine.perchOnWindows = false
            engine.resetToCenter()
            let start = engine.position.x
            // A target far enough that one second of walking will not reach it.
            engine.state = .walkingRight
            engine.setTargetForTesting(start + 400)
            run(engine, seconds: 1.0, hz: hz)
            return engine.position.x - start
        }

        let at30 = distanceWalked(hz: 30)
        let at120 = distanceWalked(hz: 120)
        #expect(at30 > 50, "the pet did not walk")
        let spread = abs(at120 - at30) / at30
        #expect(spread < 0.05, "walk distance differs \(Int(spread * 100))%: 30Hz=\(Int(at30)) 120Hz=\(Int(at120))")
    }

    /// A `dt` of several seconds arrives after a sleep or a stalled main thread.
    /// Integrating it literally teleports the pet through the floor and any ledge in
    /// between.
    @MainActor
    @Test func anEnormousDeltaIsClamped() {
        let engine = PetEngine(defaults: Self.isolatedDefaults())
        engine.perchOnWindows = false
        engine.resetToCenter()
        engine.position.y += 600
        engine.state = .falling

        let before = engine.position.y
        engine.tick(dt: 30)          // thirty seconds in one tick
        let moved = before - engine.position.y

        // One clamped step at 2000 pt/s² over 1/20 s is a few points, not 600.
        #expect(moved < 50, "a 30 s delta moved the pet \(Int(moved)) pt in one tick")
    }

    @MainActor
    @Test func aZeroOrNegativeDeltaIsIgnored() {
        let engine = PetEngine(defaults: Self.isolatedDefaults())
        engine.enter(.idle)
        let frame = engine.frameIndex
        engine.tick(dt: 0)
        engine.tick(dt: -1)
        #expect(engine.frameIndex == frame)
    }
}
