import AppKit
import Testing
@testable import PixelPetKit

/// Size and speed are the two preferences with a rendering constraint attached: a
/// size that is not a whole multiple of the sprite grid makes the sprite shimmer as it
/// moves (RENDERING.md §2), and a speed the gait cannot absorb makes the feet skate.
/// A slider cannot be trusted to know either rule, so the engine enforces both and
/// these tests are what stop the enforcement from being quietly removed.
@Suite struct SizeAndSpeedTests {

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
    private func engine(defaults: UserDefaults? = nil) -> PetEngine {
        let observer = WindowObserver(
            finder: { _ in [] },
            screens: { [Self.screen] },
            singleWindow: { _, _ in nil },
            observeWorkspace: false
        )
        return PetEngine(
            windows: observer,
            screens: ScreenRegistry(fixed: [Self.screen]),
            defaults: defaults ?? Self.isolatedDefaults()
        )
    }

    @MainActor
    private func run(_ engine: PetEngine, seconds: TimeInterval) {
        for _ in 0..<Int(seconds * 60) { engine.tick(dt: 1.0 / 60) }
    }

    // MARK: - The rendering constraint

    /// The invariant the setter exists for: whatever anyone assigns, the magnification
    /// stays a whole number of points per sprite cell. Anything else gives adjacent
    /// cells different physical sizes, and the sprite shimmers as it walks.
    @MainActor
    @Test func everySizeMagnifiesByAWholeNumberOfPointsPerCell() {
        let e = engine()
        let requests: [CGFloat] = [0, -50, 1, 33, 50, 64, 80, 97, 100, 111, 129, 160, 191, 5_000, .infinity, .nan]

        for requested in requests {
            e.petSize = requested
            let pointsPerCell = e.petSize / CGFloat(SpriteComposer.side)
            #expect(
                pointsPerCell == pointsPerCell.rounded(),
                "\(requested) became \(e.petSize), i.e. \(pointsPerCell) pt per cell"
            )
            #expect(
                e.petSize >= PetEngine.minPetSize && e.petSize <= PetEngine.maxPetSize,
                "\(requested) became \(e.petSize), outside the legal range"
            )
        }
    }

    /// The quantum is derived from `SpriteComposer.side` rather than written as 32, so
    /// the 48×48 regrid (ADR-0003) moves the legal sizes instead of legalising
    /// fractional scales. If someone re-hardcodes it, this is what notices.
    @MainActor
    @Test func theLegalSizesAreDerivedFromTheComposersGrid() {
        #expect(PetEngine.sizeQuantum == CGFloat(SpriteComposer.side))
        for size in [PetEngine.minPetSize, PetEngine.defaultPetSize, PetEngine.maxPetSize] {
            #expect(size.truncatingRemainder(dividingBy: PetEngine.sizeQuantum) == 0)
        }
        #expect(PetEngine.minPetSize < PetEngine.maxPetSize)
    }

    @MainActor
    @Test func speedIsHeldInsideTheRangeTheGaitCanAbsorb() {
        let e = engine()
        for requested in [CGFloat(0), -20, 1, 39, 40, 117, 300, 301, 10_000, .infinity] {
            e.walkSpeed = requested
            #expect(
                e.walkSpeed >= PetEngine.minWalkSpeed && e.walkSpeed <= PetEngine.maxWalkSpeed,
                "\(requested) became \(e.walkSpeed)"
            )
        }
        e.walkSpeed = .nan
        #expect(e.walkSpeed == PetEngine.defaultWalkSpeed, "NaN has to land on something")
    }

    // MARK: - What the numbers do

    /// A preference nobody can see the effect of is not a preference. Distance over a
    /// fixed second is the honest measure — it is what the user actually watches.
    @MainActor
    @Test func theSpeedSettingChangesHowFarThePetWalksInASecond() {
        func distanceInOneSecond(at speed: CGFloat) -> CGFloat {
            let e = engine()
            e.perchOnWindows = false
            e.resetToCenter()
            e.walkSpeed = speed
            let start = e.position.x
            // Far enough that a second of walking cannot arrive and stop early.
            e.setTargetForTesting(start + 1_000)
            run(e, seconds: 1)
            return e.position.x - start
        }

        let slow = distanceInOneSecond(at: PetEngine.minWalkSpeed)
        let fast = distanceInOneSecond(at: PetEngine.maxWalkSpeed)

        #expect(abs(slow - PetEngine.minWalkSpeed) < 5, "walked \(Int(slow)) pt at \(PetEngine.minWalkSpeed) pt/s")
        #expect(abs(fast - PetEngine.maxWalkSpeed) < 10, "walked \(Int(fast)) pt at \(PetEngine.maxWalkSpeed) pt/s")
    }

    // MARK: - Persistence

    /// The defaults keys are a contract with the settings window, so they are asserted
    /// as literal strings: renaming one here has to break a test, not a feature.
    @MainActor
    @Test func sizeAndSpeedPersistUnderTheirSharedKeys() {
        let defaults = Self.isolatedDefaults()
        let first = engine(defaults: defaults)
        first.petSize = 160
        first.walkSpeed = 200

        #expect(defaults.double(forKey: "PetSize") == 160)
        #expect(defaults.double(forKey: "WalkSpeed") == 200)

        let second = engine(defaults: defaults)
        #expect(second.petSize == 160, "a restart forgot the size")
        #expect(second.walkSpeed == 200, "a restart forgot the speed")
    }

    /// An untouched install gets v1's fixed numbers, which is what the art was drawn
    /// and timed against.
    @MainActor
    @Test func anEmptyDomainGivesV1sSizeAndSpeed() {
        let e = engine()
        #expect(e.petSize == 96)
        #expect(e.walkSpeed == 117)
    }

    /// A stored value can come from an older build, another surface, or `defaults
    /// write`, and none of those are obliged to know about the grid — so the rules are
    /// applied on the way in as well as on the way out.
    @MainActor
    @Test func aStoredValueIsCorrectedOnTheWayIn() {
        let defaults = Self.isolatedDefaults()
        defaults.set(100.0, forKey: "PetSize")      // not a multiple of the grid
        defaults.set(9_999.0, forKey: "WalkSpeed")  // absurd

        let e = engine(defaults: defaults)
        #expect(e.petSize == 96, "loaded \(e.petSize), which would shimmer")
        #expect(e.walkSpeed == PetEngine.maxWalkSpeed)
    }

    /// Resizing must not sink the pet into the floor or leave it hovering: the feet are
    /// what stands on a surface, and the physics re-derives the foot inset from the
    /// new size on the next tick.
    @MainActor
    @Test func resizingLeavesThePetStandingOnTheFloor() {
        let e = engine()
        e.perchOnWindows = false
        e.resetToCenter()
        run(e, seconds: 1)

        for size in [PetEngine.minPetSize, PetEngine.maxPetSize, PetEngine.defaultPetSize] {
            e.petSize = size
            run(e, seconds: 1)
            let feet = e.position.y + e.footInsetForTesting
            #expect(
                abs(feet - Self.screen.visibleFrame.minY) < 1,
                "at \(size) pt the feet sat at \(Int(feet)) instead of \(Int(Self.screen.visibleFrame.minY))"
            )
        }
    }
}
