import CoreGraphics
import Foundation
import Testing
@testable import PixelPetKit

/// The follow spring that hides the ~10–20 Hz perched-window sample rate
/// (docs/adr/0005). The stability test is the load-bearing one: the whole
/// permission-free observation strategy rests on this staying sane when a frame
/// runs long.
@Suite struct SpringTests {
    /// Runs a spring to `target` and returns the value after every step.
    func track(
        _ spring: Spring,
        from start: CGFloat = 0,
        to target: CGFloat,
        dt: TimeInterval,
        steps: Int
    ) -> [CGFloat] {
        var spring = spring
        var value = start
        var velocity: CGFloat = 0
        var samples: [CGFloat] = []
        for _ in 0..<steps {
            spring.advance(value: &value, velocity: &velocity, toward: target, dt: dt)
            samples.append(value)
        }
        return samples
    }

    @Test func convergesToTheTarget() {
        // Two seconds at full refresh: the default spring settles in about half
        // that, so this is well past arrival.
        let samples = track(Spring(), to: 100, dt: 1.0 / 120.0, steps: 240)

        #expect(abs(samples.last! - 100) < 0.5)
    }

    @Test func criticallyDampedDoesNotOvershoot() {
        let samples = track(Spring(dampingRatio: 1.0), to: 100, dt: 1.0 / 120.0, steps: 480)

        // Never past the target...
        #expect(samples.allSatisfy { $0 <= 100 })
        // ...and never doubling back, which is the other half of "no ringing".
        for (previous, next) in zip(samples, samples.dropFirst()) {
            #expect(next >= previous)
        }
    }

    @Test func aLivelierSpringOvershootsOnPurpose() {
        // 0.5 is the documented "livelier follow" setting; if the damping ratio
        // stopped mattering, this is the test that would notice.
        let samples = track(Spring(dampingRatio: 0.5), to: 100, dt: 1.0 / 120.0, steps: 480)

        #expect(samples.max()! > 100)
        #expect(abs(samples.last! - 100) < 0.5)   // it still settles
    }

    @Test func isStableAtTenHertz() {
        // The worst realistic case: a 10 Hz sample driving the spring directly,
        // with ω·dt = 0.75. Explicit Euler diverges here; this must not.
        let samples = track(Spring(), to: 100, dt: 0.1, steps: 100)

        #expect(samples.allSatisfy { $0.isFinite })
        #expect(samples.allSatisfy { $0 <= 100 })
        #expect(abs(samples.last! - 100) < 0.5)
    }

    @Test func survivesAnAbsurdTimeStep() {
        // A frame delta the size of a display sleep. It should arrive, not
        // explode — unconditional stability is the reason for the implicit form.
        var spring = Spring()
        var value: CGFloat = 0
        var velocity: CGFloat = 0

        spring.advance(value: &value, velocity: &velocity, toward: 100, dt: 30)

        #expect(value.isFinite)
        #expect(value <= 100)
        #expect(value > 99)
    }

    @Test func aStepOfZeroChangesNothing() {
        var spring = Spring()
        var value: CGFloat = 10
        var velocity: CGFloat = 5

        spring.advance(value: &value, velocity: &velocity, toward: 100, dt: 0)

        #expect(value == 10)
        #expect(velocity == 5)
    }

    @Test func theTwoDimensionalFollowConvergesOnBothAxes() {
        var spring = Spring()
        var value = CGPoint(x: 0, y: 0)
        var velocity = CGVector.zero
        let target = CGPoint(x: 300, y: -120)

        for _ in 0..<240 {
            spring.advance(value: &value, velocity: &velocity, toward: target, dt: 1.0 / 120.0)
        }

        #expect(abs(value.x - target.x) < 0.5)
        #expect(abs(value.y - target.y) < 0.5)
    }
}
