import AppKit
import Testing
@testable import PixelPetKit

/// Releasing a drag used to drop the pet straight down — the gesture imparted no
/// velocity at all, so a flick across the desk and a careful placement produced exactly
/// the same fall. These tests cover the two halves that are easy to get wrong in
/// opposite directions: a throw that does nothing, and a throw that fires the pet off
/// the display.
///
/// The smoothing itself lives in `PetPanel`, which is in the app target; what is
/// testable here is every rule the engine applies to the number it is handed.
@Suite struct ThrowTests {

    private static let screen = ScreenInfo(
        id: 1,
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: 0, y: 25, width: 1920, height: 1030),
        backingScaleFactor: 2,
        maximumFramesPerSecond: 60
    )

    /// The bounds `advancePhysics` walks the pet between.
    private static let minX = screen.visibleFrame.minX + 10
    @MainActor
    private static func maxX(_ engine: PetEngine) -> CGFloat {
        screen.visibleFrame.maxX - engine.petSize - 10
    }

    /// A fresh, empty defaults domain per engine, so no test can reconfigure another
    /// — or the developer's own installed copy of the app.
    private static func isolatedDefaults() -> UserDefaults {
        let name = "PixelPetTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @MainActor
    private func engine() -> PetEngine {
        let observer = WindowObserver(
            finder: { _ in [] },
            screens: { [Self.screen] },
            singleWindow: { _, _ in nil },
            observeWorkspace: false
        )
        let e = PetEngine(
            windows: observer,
            screens: ScreenRegistry(fixed: [Self.screen]),
            defaults: Self.isolatedDefaults()
        )
        // Desktop floor only: a throw that clipped a window ledge would make the
        // distances below depend on the test's window fixture rather than on friction.
        e.perchOnWindows = false
        return e
    }

    @MainActor
    private func run(_ engine: PetEngine, seconds: TimeInterval) {
        for _ in 0..<Int(seconds * 60) { engine.tick(dt: 1.0 / 60) }
    }

    // MARK: - A throw is a throw

    @MainActor
    @Test func aFlickCarriesThePetSideways() {
        let e = engine()
        e.resetToCenter()
        let start = e.position.x

        e.state = .dragged
        e.release(withCursorVelocity: CGVector(dx: 800, dy: 0))
        run(e, seconds: 3)

        // 800 pt/s against 900 pt/s² of ground friction: v² / 2a ≈ 355 pt.
        let travelled = e.position.x - start
        #expect(travelled > 250, "a hard flick moved the pet only \(Int(travelled)) pt")
        #expect(travelled < 480, "the throw overshot to \(Int(travelled)) pt — check the friction")
    }

    /// Friction is the *ground's*. A pet thrown across the room should still be
    /// travelling when it lands, not stall in mid-air like it hit something.
    @MainActor
    @Test func aThrowInMidAirKeepsItsSpeedUntilTheFeetAreDown() {
        let e = engine()
        e.position = CGPoint(x: 400, y: 800)
        e.state = .dragged
        e.release(withCursorVelocity: CGVector(dx: 600, dy: 0))

        // A 775 pt fall at 2000 pt/s² takes ~0.88 s, so at 0.3 s the pet is still in
        // the air and nothing should have slowed it down.
        run(e, seconds: 0.3)
        #expect(abs(e.position.x - (400 + 180)) < 25, "drifted to x=\(Int(e.position.x)) instead of ~580")
    }

    // MARK: - A placement is a placement

    /// The failure mode that would make the whole feature unwelcome: a pet that skates
    /// away from where it was carefully set down.
    @MainActor
    @Test func aSlowPlacementIsNotAThrow() {
        let e = engine()
        e.resetToCenter()
        let start = e.position.x

        e.state = .dragged
        // Just under `minThrowSpeed`, which is where a positioning drag lets go.
        e.release(withCursorVelocity: CGVector(dx: 120, dy: -60))
        run(e, seconds: 2)

        #expect(e.position.x == start, "a placement slid to x=\(Int(e.position.x))")
        #expect(e.state != .falling, "held the falling pose after being placed on the floor")
    }

    @MainActor
    @Test func theDeadZoneIsMeasuredOnTheWholeVelocityNotOneAxis() {
        // Two axes each under the threshold, but a combined speed well over it: a
        // diagonal flick is still a flick.
        let diagonal = PetEngine.throwVelocity(from: CGVector(dx: 160, dy: 160))
        #expect(diagonal.dx != 0, "a 226 pt/s diagonal flick was treated as a placement")

        let placement = PetEngine.throwVelocity(from: CGVector(dx: 100, dy: 100))
        #expect(placement.dx == 0 && placement.dy == 0)
    }

    // MARK: - The ceiling

    @MainActor
    @Test func theThrowSpeedIsCapped() {
        // A trackpad flick reports numbers like this routinely.
        let thrown = PetEngine.throwVelocity(from: CGVector(dx: 6_000, dy: 0))
        #expect(thrown.dx == PetEngine.maxThrowSpeed)
    }

    /// Clamping each axis on its own would bend every hard diagonal towards 45°, so the
    /// pet would leave the hand in a direction the hand never went.
    @MainActor
    @Test func cappingAThrowPreservesItsDirection() {
        let thrown = PetEngine.throwVelocity(from: CGVector(dx: 4_000, dy: 2_000))
        #expect(abs(hypot(thrown.dx, thrown.dy) - PetEngine.maxThrowSpeed) < 0.001)
        #expect(abs(thrown.dx / thrown.dy - 2) < 0.001, "the direction changed under the cap")
    }

    @MainActor
    @Test func theHardestThrowStillLandsOnTheScreen() {
        let e = engine()
        e.resetToCenter()
        e.state = .dragged
        e.release(withCursorVelocity: CGVector(dx: 20_000, dy: 0))
        run(e, seconds: 6)

        #expect(e.position.x <= Self.maxX(e) + 0.5, "left the screen at x=\(Int(e.position.x))")
        #expect(e.position.x >= Self.minX - 0.5)
    }

    // MARK: - Coming to rest

    @MainActor
    @Test func aThrownPetComesToRestAndStaysThere() {
        let e = engine()
        e.resetToCenter()
        e.state = .dragged
        e.release(withCursorVelocity: CGVector(dx: -1_200, dy: 0))
        run(e, seconds: 5)

        let settled = e.position.x
        run(e, seconds: 1)
        #expect(e.position.x == settled, "still sliding at x=\(Int(e.position.x))")
        #expect(e.state != .falling, "never came out of the falling pose")
    }

    /// It has to be friction that stops the pet, not the wall. A throw that only ever
    /// ends against the screen edge would look like the pet was being dragged there.
    @MainActor
    @Test func frictionStopsAModerateThrowWellBeforeTheScreenEdge() {
        let e = engine()
        e.resetToCenter()
        let start = e.position.x

        e.state = .dragged
        e.release(withCursorVelocity: CGVector(dx: -600, dy: 0))
        run(e, seconds: 3)

        // 600² / (2 × 900) = 200 pt.
        let travelled = start - e.position.x
        #expect(abs(travelled - 200) < 60, "slid \(Int(travelled)) pt, expected about 200")
        #expect(e.position.x > Self.minX + 50, "reached the wall instead of stopping on its own")
    }

    // MARK: - Interactions

    /// `staysWherePut` has no gravity, so there is no arc for a throw to follow and
    /// nothing to bring the pet down again. The release is a placement, whatever the
    /// hand was doing.
    @MainActor
    @Test func aThrowIsIgnoredWhileTheStayPutModeIsOn() {
        let e = engine()
        e.staysWherePut = true
        e.position = CGPoint(x: 800, y: 700)
        e.anchorToCurrentPosition()

        e.state = .dragged
        e.release(withCursorVelocity: CGVector(dx: 1_500, dy: 400))
        #expect(e.state == .idle, "a release in stay-put mode should hand back to idle")

        run(e, seconds: 3)
        #expect(e.position.x == 800, "drifted to x=\(Int(e.position.x))")
        #expect(abs(e.position.y - 700) < 2, "left its anchor for y=\(Int(e.position.y))")
    }

    @MainActor
    @Test func releasingDropsATravelOrderFromBeforeThePickUp() {
        let e = engine()
        e.resetToCenter()
        e.setTargetForTesting(e.position.x + 300)

        e.state = .dragged
        e.release(withCursorVelocity: CGVector(dx: 0, dy: 0))
        #expect(e.targetPositionX == nil, "the pet went back to where it was walking before being moved")
    }

    /// A walk plants the feet. Without this the two ways the pet's x can change —
    /// `walkSpeed` and a leftover slide — would add together, and the pet would cross
    /// the desktop at nine times its own walking speed.
    @MainActor
    @Test func startingAWalkCancelsAnyRemainingSlide() {
        let e = engine()
        e.resetToCenter()
        e.state = .dragged
        e.release(withCursorVelocity: CGVector(dx: 1_000, dy: 0))
        run(e, seconds: 0.1)   // still sliding: 1000 pt/s loses only 90 pt/s in that time

        // `wander` declines a walk the screen edge has clamped down to a twitch, so
        // ask until it accepts one.
        var started = false
        for _ in 0..<40 where !started {
            e.wander()
            started = e.targetPositionX != nil
        }
        #expect(started, "the pet never accepted a destination")

        let before = e.position.x
        e.tick(dt: 1.0 / 60)
        let moved = abs(e.position.x - before)
        let oneStep = e.walkSpeed / 60
        #expect(
            moved <= oneStep + 0.5,
            "moved \(moved) pt in one tick, more than the \(oneStep) pt a walk allows"
        )
    }
}
