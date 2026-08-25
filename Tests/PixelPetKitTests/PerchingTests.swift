import AppKit
import Testing
@testable import PixelPetKit

/// Perching against a *known* desktop — the thing ADR-0007 was written to make
/// possible and that nothing could do until `PetEngine` took its window source as a
/// parameter. Every number below is chosen so the expected outcome is arithmetic
/// rather than observation.
@Suite struct PerchingTests {

    /// A single 1920×1080 display with its origin at zero, so the coordinate flip has
    /// an unambiguous reference.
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
    private func engine(ledges: [WindowLedge]) -> PetEngine {
        // Both paths point at the fixture: the full enumeration *and* the decimated
        // perch poll. Leaving the second at its default sent it to the real window
        // server, which knows nothing about window 42 and would conclude the pet's
        // perch had closed.
        let observer = WindowObserver(
            finder: { _ in ledges },
            screens: { [Self.screen] },
            singleWindow: { number, _ in ledges.first { $0.windowNumber == number } },
            observeWorkspace: false
        )
        let e = PetEngine(
            windows: observer,
            screens: ScreenRegistry(fixed: [Self.screen]),
            defaults: Self.isolatedDefaults()
        )
        e.perchOnWindows = true
        return e
    }

    @MainActor
    private func run(_ engine: PetEngine, seconds: TimeInterval) {
        let dt = 1.0 / 60
        for _ in 0..<Int(seconds * 60) { engine.tick(dt: dt) }
    }

    // MARK: - Falling to the floor

    @MainActor
    @Test func aPetDroppedInMidAirFallsToTheFloor() {
        let e = engine(ledges: [])
        e.position = CGPoint(x: 800, y: 700)
        e.state = .falling

        run(e, seconds: 3)

        // The floor is `visibleFrame.minY` minus the pose's foot inset, so assert the
        // pet stopped low and stopped moving rather than a specific y.
        #expect(e.position.y < 100, "still at y=\(Int(e.position.y)) after 3 s of falling")
        let settled = e.position.y
        run(e, seconds: 1)
        #expect(abs(e.position.y - settled) < 1, "never came to rest")
    }

    /// How long a full-screen drop takes. Not a correctness bound — a *documented*
    /// one, so a change to `Integrator.defaultGravity` shows up as a failing test with
    /// the felt consequence written next to it rather than as a vague "feels different".
    @MainActor
    @Test func aFullHeightDropTakesUnderASecond() {
        let e = engine(ledges: [])
        e.position = CGPoint(x: 800, y: 1000)
        e.state = .falling

        var elapsed: TimeInterval = 0
        let dt = 1.0 / 120
        while elapsed < 5 {
            e.tick(dt: dt)
            elapsed += dt
            if e.state == .landing || e.state == .idle { break }
        }

        // 2000 pt/s² over ~975 pt is √(2·975/2000) ≈ 0.99 s. Roughly four times slower
        // than real gravity at 72 dpi, which is deliberate: a physically accurate drop
        // is over in 0.25 s and reads as a glitch rather than as a fall.
        #expect(elapsed > 0.5, "landed in \(elapsed) s — too fast to read as a fall")
        #expect(elapsed < 1.5, "took \(elapsed) s to land — floaty")
    }

    // MARK: - Landing on a window

    @MainActor
    @Test func aPetDroppedOverAWindowLandsOnIt() {
        let ledge = WindowLedge(windowNumber: 42, minX: 600, maxX: 1000, y: 500)
        let e = engine(ledges: [ledge])
        e.position = CGPoint(x: 800, y: 900)
        e.state = .falling

        run(e, seconds: 3)

        // Feet on the ledge: position.y + footInset == ledge.y, within the settle
        // epsilon the integrator uses.
        let feet = e.position.y + e.footInsetForTesting
        #expect(abs(feet - ledge.y) < 1.5, "feet at \(Int(feet)), ledge at \(Int(ledge.y))")
        #expect(e.position.y > 100, "fell past the ledge to the floor")
    }

    @MainActor
    @Test func aPetOutsideAWindowsSpanFallsPastIt() {
        // Same ledge, but the pet is to the left of it.
        let ledge = WindowLedge(windowNumber: 42, minX: 600, maxX: 1000, y: 500)
        let e = engine(ledges: [ledge])
        e.position = CGPoint(x: 100, y: 900)
        e.state = .falling

        run(e, seconds: 3)
        #expect(e.position.y < 100, "stopped at y=\(Int(e.position.y)) with no ledge beneath it")
    }

    /// Support is decided by the **foot centre**, not the sprite edges, so a pet
    /// standing half off the end of a ledge is still standing on it. This is v1
    /// behaviour and it looks right — a cat's tail hanging off a window is charming.
    @MainActor
    @Test func aPetHalfOffTheEndIsStillSupported() {
        let ledge = WindowLedge(windowNumber: 7, minX: 600, maxX: 1000, y: 500)
        let e = engine(ledges: [ledge])
        // Foot centre = position.x + petSize/2. Put it just inside maxX.
        e.position = CGPoint(x: 1000 - e.petSize / 2 - 2, y: 900)
        e.state = .falling

        run(e, seconds: 3)
        let feet = e.position.y + e.footInsetForTesting
        #expect(abs(feet - ledge.y) < 1.5, "fell off a ledge its foot centre was over")
    }

    // MARK: - Perching switched off

    @MainActor
    @Test func perchingOffMeansWindowsAreNotSolid() {
        let ledge = WindowLedge(windowNumber: 42, minX: 600, maxX: 1000, y: 500)
        let e = engine(ledges: [ledge])
        e.perchOnWindows = false
        e.position = CGPoint(x: 800, y: 900)
        e.state = .falling

        run(e, seconds: 3)
        #expect(e.position.y < 100, "landed on a window with perching disabled")
    }

    // MARK: - The coordinate flip, against a real two-display layout

    /// The bug that was live for the whole of v1: the flip was anchored to
    /// `NSScreen.screens.first`, which is correct on a laptop by accident and wrong the
    /// moment a display sits above the primary. A window 100 px from the top of a
    /// 1080-tall desktop must produce the same ledge whichever order the screens
    /// arrive in.
    @Test func theFlipIgnoresScreenArrayOrder() {
        let primary = ScreenInfo(
            id: 1,
            frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            visibleFrame: CGRect(x: 0, y: 25, width: 1920, height: 1030)
        )
        // A second display placed *above* the primary, which is where the old
        // arithmetic went wrong.
        let above = ScreenInfo(
            id: 2,
            frame: CGRect(x: 0, y: 1080, width: 1920, height: 1080),
            visibleFrame: CGRect(x: 0, y: 1080, width: 1920, height: 1080)
        )

        // Quartz y measured down from the top of the *zero-origin* screen.
        let quartzTop: CGFloat = 100
        let expected = Geometry.appKitY(fromQuartzY: quartzTop, screens: [primary, above])

        // Order must not matter.
        #expect(Geometry.appKitY(fromQuartzY: quartzTop, screens: [above, primary]) == expected)
        // And the reference is the zero-origin screen's top edge, 1080 — not the
        // greatest maxY in the array, which is 2160.
        #expect(expected == 1080 - quartzTop)
    }
}
