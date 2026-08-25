import AppKit
import Testing
@testable import PixelPetKit

/// "Stay where I put it": gravity off, the drop height becomes the floor.
///
/// The mode is one line in `advancePhysics` — hand the integrator a floor at the
/// anchor instead of at the desktop — so these tests are mostly about the things
/// that must *keep* working around it. A mode that also froze the walk, or that
/// drifted as the pose changed, would look like a bug rather than a setting.
@Suite struct StayPutTests {

    private static let screen = ScreenInfo(
        id: 1,
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: 0, y: 25, width: 1920, height: 1030),
        backingScaleFactor: 2,
        maximumFramesPerSecond: 60
    )

    /// A fresh, empty defaults domain per engine. Sharing `UserDefaults.standard`
    /// means one test's preference change silently reconfigures every later test in
    /// the process — and writes to the developer's own installed copy of the app.
    private static func isolatedDefaults() -> UserDefaults {
        let name = "PixelPetTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @MainActor
    private func engine(ledges: [WindowLedge] = []) -> PetEngine {
        let observer = WindowObserver(
            finder: { _ in ledges },
            screens: { [Self.screen] },
            singleWindow: { number, _ in ledges.first { $0.windowNumber == number } },
            observeWorkspace: false
        )
        return PetEngine(
            windows: observer,
            screens: ScreenRegistry(fixed: [Self.screen]),
            defaults: Self.isolatedDefaults()
        )
    }

    @MainActor
    private func run(_ engine: PetEngine, seconds: TimeInterval) {
        for _ in 0..<Int(seconds * 60) { engine.tick(dt: 1.0 / 60) }
    }

    // MARK: - The whole point

    @MainActor
    @Test func thePetDoesNotFallWhenLeftInMidAir() {
        let e = engine()
        e.staysWherePut = true
        e.position = CGPoint(x: 800, y: 700)
        e.anchorToCurrentPosition()

        run(e, seconds: 3)

        #expect(abs(e.position.y - 700) < 1, "drifted to y=\(Int(e.position.y)) from 700")
        #expect(e.state != .falling)
    }

    /// The mode has to survive the pose changing under it. The anchor is stored as the
    /// *feet* height precisely because the foot inset differs per pose — a sleeping
    /// curl has less empty canvas beneath it than a stretch — so anchoring the sprite
    /// origin instead would make the pet visibly rise and sink as it idled.
    @MainActor
    @Test func theFeetStayLevelAcrossPoseChanges() {
        let e = engine()
        e.staysWherePut = true
        e.position = CGPoint(x: 800, y: 700)
        e.anchorToCurrentPosition()
        run(e, seconds: 0.5)

        let feetAtStart = e.position.y + e.footInsetForTesting

        for pose in [PetState.sitting, .sleeping, .stretch, .groom, .idle] {
            e.enter(pose)
            run(e, seconds: 1)
            let feet = e.position.y + e.footInsetForTesting
            #expect(
                abs(feet - feetAtStart) < 2,
                "\(pose.rawValue): feet moved to \(Int(feet)) from \(Int(feetAtStart))"
            )
        }
    }

    /// Only the vertical is pinned. A pet that cannot move at all is a sticker, and
    /// the mode is about choosing where it lives, not switching it off.
    @MainActor
    @Test func itStillWandersHorizontally() {
        let e = engine()
        e.staysWherePut = true
        e.position = CGPoint(x: 800, y: 700)
        e.anchorToCurrentPosition()

        let startX = e.position.x
        var moved = false
        for _ in 0..<40 {
            e.wander()
            run(e, seconds: 1.5)
            if abs(e.position.x - startX) > 20 { moved = true; break }
        }
        #expect(moved, "never moved horizontally")
        #expect(abs(e.position.y - 700) < 1, "wandering pulled it off its anchor")
    }

    // MARK: - Switching back

    @MainActor
    @Test func turningTheModeOffLetsGravityTakeOver() {
        let e = engine()
        e.staysWherePut = true
        e.position = CGPoint(x: 800, y: 700)
        e.anchorToCurrentPosition()
        run(e, seconds: 1)
        #expect(abs(e.position.y - 700) < 1)

        e.staysWherePut = false
        run(e, seconds: 3)
        #expect(e.position.y < 100, "still floating at y=\(Int(e.position.y)) with gravity back on")
    }

    /// Windows are not solid in this mode — nothing pulls the pet onto them — so the
    /// perch setting is inert while it is on. The menu greys the item out to say so.
    @MainActor
    @Test func windowsAreNotSolidWhileTheModeIsOn() {
        let ledge = WindowLedge(windowNumber: 42, minX: 600, maxX: 1000, y: 500)
        let e = engine(ledges: [ledge])
        e.perchOnWindows = true
        e.staysWherePut = true
        // Directly above the ledge, and above it in y.
        e.position = CGPoint(x: 800, y: 700)
        e.anchorToCurrentPosition()

        run(e, seconds: 3)
        #expect(abs(e.position.y - 700) < 1, "snapped to the window at y=\(Int(e.position.y))")
    }

    // MARK: - Placement

    @MainActor
    @Test func switchingTheModeOnAdoptsTheCurrentHeight() {
        let e = engine()
        e.position = CGPoint(x: 400, y: 555)
        // Toggling the mode on should anchor here, with no explicit call.
        e.staysWherePut = true

        run(e, seconds: 2)
        #expect(abs(e.position.y - 555) < 2, "fell to y=\(Int(e.position.y)) instead of anchoring at 555")
    }

    @MainActor
    @Test func resetPositionClearsAStaleAnchor() {
        let e = engine()
        e.staysWherePut = true
        e.position = CGPoint(x: 800, y: 900)
        e.anchorToCurrentPosition()
        run(e, seconds: 1)

        e.resetToCenter()
        run(e, seconds: 1)

        // Reset drops the anchor, so the pet re-anchors wherever reset put it —
        // near the floor — rather than being yanked back to its old floating height.
        #expect(e.position.y < 200, "reset left the pet at its old anchor, y=\(Int(e.position.y))")
    }

    /// Opt-in, because gravity and perching are the product's premise. Asserted on a
    /// clean defaults domain rather than on the shared one, which any earlier test —
    /// or the developer's own running copy — may have written to.
    @MainActor
    @Test func theModeDefaultsToOff() {
        // A brand-new engine on an empty defaults domain: gravity must be on.
        let e = engine()
        #expect(e.staysWherePut == false, "the mode is opt-in")
        #expect(e.perchOnWindows == true, "perching defaults on, absent key or not")
        e.position = CGPoint(x: 800, y: 800)
        e.state = .falling
        run(e, seconds: 3)
        #expect(e.position.y < 100)
    }
}
