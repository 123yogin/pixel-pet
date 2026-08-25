import AppKit
import Testing
@testable import PixelPetKit

/// Reduce Motion is an accessibility setting, and until now nothing on the live path
/// read it: `PowerPolicy` reported it faithfully and the pet walked on regardless. An
/// always-travelling desktop overlay is the exact category the setting exists to
/// remove, so these tests pin both halves of the fix — that travel stops, and that the
/// pet does not go so still that it reads as a frozen sprite.
@Suite struct ReduceMotionTests {

    /// A `PowerState` whose answer can change between two reads. That is the whole
    /// point of the double: the engine must consult the setting live, and a test that
    /// could only set it before `init` would pass against a latched copy.
    private final class Toggle: PowerState {
        var reduceMotion = false
        var shouldAnimate: Bool { true }
        var preferredFrameRate: ClosedRange<Int> { 30...120 }
    }

    private static let screen = ScreenInfo(
        id: 1,
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: 0, y: 25, width: 1920, height: 1030),
        backingScaleFactor: 2,
        maximumFramesPerSecond: 60
    )

    /// A fresh, empty defaults domain per engine, so no test can reconfigure another
    /// — or the developer's own installed copy of the app.
    private static func isolatedDefaults() -> UserDefaults {
        let name = "PixelPetTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @MainActor
    private func engine(_ power: Toggle) -> PetEngine {
        let observer = WindowObserver(
            finder: { _ in [] },
            screens: { [Self.screen] },
            singleWindow: { _, _ in nil },
            observeWorkspace: false
        )
        return PetEngine(
            windows: observer,
            screens: ScreenRegistry(fixed: [Self.screen]),
            defaults: Self.isolatedDefaults(),
            power: power
        )
    }

    @MainActor
    private func run(_ engine: PetEngine, seconds: TimeInterval) {
        for _ in 0..<Int(seconds * 60) { engine.tick(dt: 1.0 / 60) }
    }

    // MARK: - Travel stops

    @MainActor
    @Test func theWanderIsRefusedWhileReduceMotionIsOn() {
        let power = Toggle()
        power.reduceMotion = true
        let e = engine(power)
        e.resetToCenter()
        let startX = e.position.x

        // Forty explicit attempts, which is far more than the idle scheduler would
        // make in a day of running.
        for _ in 0..<40 {
            e.wander()
            run(e, seconds: 0.5)
        }

        #expect(e.position.x == startX, "travelled to x=\(Int(e.position.x)) from \(Int(startX))")
        #expect(e.targetPositionX == nil, "accepted a destination")
        #expect(!e.state.isMoving, "showed the walk pose: \(e.state.rawValue)")
    }

    /// The scheduler is the only thing in the app that can start a walk, so this is
    /// the path a real user's pet would take.
    @MainActor
    @Test func theIdleSchedulerNeverStartsAWalkUnderReduceMotion() {
        let power = Toggle()
        power.reduceMotion = true
        let e = engine(power)
        e.resetToCenter()

        // Five minutes of simulated time. Breaks come every 8–16 s, so this is twenty
        // or more chances to pick a destination.
        var travelled = false
        for _ in 0..<(60 * 300) {
            e.tick(dt: 1.0 / 60)
            if e.state.isMoving || e.targetPositionX != nil { travelled = true; break }
        }
        #expect(!travelled, "the scheduler started a walk under Reduce Motion")
    }

    /// Reduce Motion can be switched on with the pet mid-stride. Refusing new walks
    /// while letting the current one run to the far side of the desktop would satisfy
    /// the code and not the user.
    @MainActor
    @Test func travelAlreadyUnderWayIsCancelledWhenReduceMotionComesOn() {
        let power = Toggle()
        let e = engine(power)
        e.perchOnWindows = false
        e.resetToCenter()
        e.setTargetForTesting(e.position.x + 600)
        run(e, seconds: 0.5)
        #expect(e.state.isMoving, "the pet never started walking, so there is nothing to cancel")

        let stoppedAt = e.position.x
        power.reduceMotion = true
        run(e, seconds: 1)

        #expect(e.targetPositionX == nil, "kept its destination")
        #expect(!e.state.isMoving, "kept the walk pose: \(e.state.rawValue)")
        #expect(abs(e.position.x - stoppedAt) < 1, "walked on to x=\(Int(e.position.x))")
    }

    /// The other direction of the same claim: nothing about Reduce Motion may be
    /// captured at init, in either state.
    @MainActor
    @Test func turningReduceMotionOffLetsThePetTravelAgain() {
        let power = Toggle()
        power.reduceMotion = true
        let e = engine(power)
        e.perchOnWindows = false
        e.resetToCenter()
        e.wander()
        #expect(e.targetPositionX == nil)

        power.reduceMotion = false
        let startX = e.position.x
        var moved = false
        for _ in 0..<40 {
            e.wander()
            run(e, seconds: 1.5)
            if abs(e.position.x - startX) > 20 { moved = true; break }
        }
        #expect(moved, "the pet stayed put after Reduce Motion was switched off")
    }

    // MARK: - What must keep happening

    /// Gravity is not decoration. A pet left floating where it was dropped looks
    /// broken, and "less motion" is not a reason to suspend the world.
    @MainActor
    @Test func gravityStillAppliesUnderReduceMotion() {
        let power = Toggle()
        power.reduceMotion = true
        let e = engine(power)
        e.perchOnWindows = false
        e.position = CGPoint(x: 800, y: 800)
        e.state = .falling

        run(e, seconds: 3)
        #expect(e.position.y < 100, "left hanging at y=\(Int(e.position.y))")
    }

    /// V2-PLAN §8's stationary lean is about *travel*. Breathing and blinking are what
    /// separate a stationary creature from a stuck one, and killing them would turn an
    /// accessibility setting into a bug report.
    @MainActor
    @Test func thePetStillBreathesAndBlinksUnderReduceMotion() {
        let power = Toggle()
        power.reduceMotion = true
        let e = engine(power)
        e.resetToCenter()

        var frames = Set<Int>()
        var blinked = false
        for _ in 0..<(60 * 30) {
            e.tick(dt: 1.0 / 60)
            frames.insert(e.frameIndex)
            if e.isBlinking { blinked = true }
        }
        #expect(frames.count > 1, "the frame clock stopped — the pet is a still image")
        #expect(blinked, "30 s produced no blink")
    }

    /// And poses still change, so the pet is visibly deciding things rather than
    /// holding one frame for the rest of the session.
    @MainActor
    @Test func theIdleRepertoireStillFiresUnderReduceMotion() {
        let power = Toggle()
        power.reduceMotion = true
        let e = engine(power)
        e.resetToCenter()

        var poses = Set<PetState>()
        for _ in 0..<(60 * 200) {
            e.tick(dt: 1.0 / 60)
            poses.insert(e.state)
        }
        #expect(poses.count > 1, "the pet never changed pose in 200 s")
        #expect(poses.allSatisfy { !$0.isMoving }, "a movement state got in: \(poses)")
    }
}
