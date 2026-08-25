import CoreGraphics
import Foundation
import Testing
@testable import PixelPetKit

/// The fixed-step accumulator. The first test here is the one that makes v2's
/// motion story true — v1 could not have passed it, because it integrated a
/// hardcoded `dt = 0.03` no matter when the tick actually fired.
@Suite struct IntegratorTests {
    let petSize: CGFloat = 96

    func landings(in events: [PhysicsEvent]) -> [PhysicsEvent] {
        events.filter { if case .landed = $0 { return true } else { return false } }
    }

    @Test func theSameFallAt120HzAnd60HzProducesTheSameTrajectory() {
        /// Runs a fall and samples the height every `sampleEvery` frames.
        func fall(frames: Int, dt: TimeInterval, sampleEvery: Int) -> [CGFloat] {
            var body = Body(position: CGPoint(x: 0, y: 500), size: petSize)
            var integrator = Integrator()
            var heights: [CGFloat] = []
            for frame in 1...frames {
                integrator.advance(&body, dt: dt, ground: 0)
                if frame % sampleEvery == 0 { heights.append(body.position.y) }
            }
            return heights
        }

        // One second of falling, sampled at 1/60 s in both runs.
        let fast = fall(frames: 120, dt: 1.0 / 120.0, sampleEvery: 2)
        let slow = fall(frames: 60, dt: 1.0 / 60.0, sampleEvery: 1)

        #expect(fast.count == 60)
        #expect(fast.count == slow.count)
        for (index, (a, b)) in zip(fast, slow).enumerated() {
            #expect(abs(a - b) < 1e-9, "sample \(index): \(a) vs \(b)")
        }

        // And the fall was a real one, not a body that never moved.
        #expect(fast.first! < 500)
        #expect(fast.last! == 0)
    }

    @Test func aThirtySecondDeltaDoesNotFastForwardThroughTheWholeFall() {
        // The machine woke from sleep and handed us a 30-second frame.
        var body = Body(position: CGPoint(x: 0, y: 1000), size: petSize)
        var integrator = Integrator()

        let events = integrator.advance(&body, dt: 30, ground: 0)

        // Clamped to 0.25 s, so ~30 steps happened, not 3,600.
        #expect(landings(in: events).isEmpty)
        #expect(body.position.y > 900)
        #expect(body.position.y < 1000)

        // And the debt did not survive to be paid off next frame.
        #expect(integrator.accumulator < Integrator.fixedStep)
    }

    @Test func landingEmitsLandedExactlyOnce() {
        var body = Body(position: CGPoint(x: 0, y: 300), size: petSize, footInset: 10)
        var integrator = Integrator()
        var events: [PhysicsEvent] = []

        // Two seconds — comfortably longer than the ~0.46 s the fall takes.
        for _ in 0..<240 {
            events += integrator.advance(&body, dt: 1.0 / 120.0, ground: 100, groundWindow: 42)
        }

        let touchdowns = landings(in: events)
        #expect(touchdowns.count == 1)
        #expect(touchdowns.first == .landed(surfaceY: 100, window: 42))
        // Feet flush with the surface, and no residual downward speed.
        #expect(body.feetY == 100)
        #expect(body.velocity.dy == 0)
    }

    @Test func aBodyAlreadyAtRestStaysAtRest() {
        let start = Body(position: CGPoint(x: 640, y: 92), size: petSize, footInset: 8)
        var body = start
        var integrator = Integrator()
        var events: [PhysicsEvent] = []

        for _ in 0..<120 {
            events += integrator.advance(&body, dt: 1.0 / 120.0, ground: 100)
        }

        #expect(events.isEmpty)
        #expect(body == start)
    }

    @Test func losingTheSurfaceEmitsLeftGroundOnce() {
        var body = Body(position: CGPoint(x: 0, y: 400), size: petSize)
        var integrator = Integrator()

        // Standing on a window top at y = 400.
        #expect(integrator.advance(&body, dt: 1.0 / 120.0, ground: 400, groundWindow: 3).isEmpty)

        // The window closes: the floor is now 600 points below.
        let events = integrator.advance(&body, dt: 1.0 / 120.0, ground: 0)
        #expect(events == [.leftGround])

        // Falling from here on, without repeating itself.
        let next = integrator.advance(&body, dt: 1.0 / 120.0, ground: 0)
        #expect(next.isEmpty)
        #expect(body.velocity.dy < 0)
    }

    @Test func aBodyThatStartsInMidAirDoesNotClaimItLeftTheGround() {
        var body = Body(position: CGPoint(x: 0, y: 800), size: petSize)
        var integrator = Integrator()

        let events = integrator.advance(&body, dt: 1.0 / 120.0, ground: 0)

        #expect(events.isEmpty)
        #expect(body.position.y < 800)
    }

    @Test func aSurfaceRisingUnderThePetSettlesItFlush() {
        // Perched, then the window it is on is nudged up 3 points — inside the
        // step-up tolerance, so this is a settle, not a fall.
        var body = Body(position: CGPoint(x: 0, y: 400), size: petSize, footInset: 6)
        var integrator = Integrator()

        let events = integrator.advance(&body, dt: 1.0 / 120.0, ground: 409)

        #expect(events == [.settled])
        #expect(body.feetY == 409)
    }

    @Test func gravityMatchesV1sVisibleFallRate() {
        // v1: velocityY += 1.8 per 0.03 s tick, position.y -= velocityY.
        // After 0.3 s that is 10 ticks × 1.8 = 18 points per tick = 600 points/s.
        #expect(Integrator.defaultGravity == 2000)

        var body = Body(position: CGPoint(x: 0, y: 5_000), size: petSize)
        var integrator = Integrator()
        for _ in 0..<36 { integrator.advance(&body, dt: 1.0 / 120.0, ground: 0) }

        #expect(abs(body.velocity.dy - -600) < 1e-9)
    }

    @Test func subStepDeltasAccumulateInsteadOfBeingDropped() {
        // A 240 Hz display hands us half-steps; two of them must add up to one
        // step rather than vanishing.
        var body = Body(position: CGPoint(x: 0, y: 500), size: petSize)
        var integrator = Integrator()

        #expect(integrator.advance(&body, dt: 1.0 / 240.0, ground: 0).isEmpty)
        #expect(body.position.y == 500)          // no whole step yet: nothing moved

        integrator.advance(&body, dt: 1.0 / 240.0, ground: 0)
        #expect(body.position.y < 500)           // the two halves paid for one step
    }
}
