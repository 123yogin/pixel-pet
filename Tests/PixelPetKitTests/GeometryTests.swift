import CoreGraphics
import Testing

@testable import PixelPetKit

/// Coordinate conversion is the one piece of this codebase that is wrong in a way
/// no amount of looking at a laptop screen will reveal: every layout below except
/// the single-display one is unreachable on the machine most of this was written
/// on. So the displays are fixtures, and the arrangements that break naive
/// implementations get named tests.
@Suite struct GeometryTests {

    // MARK: - Fixtures

    /// `visibleFrame` is deliberately the full frame here — none of the flip math
    /// reads it, and shrinking it would only invite a test to accidentally depend
    /// on a menu-bar height.
    private static func display(
        _ id: UInt32,
        _ frame: CGRect,
        scale: CGFloat = 2,
        fps: Int = 60
    ) -> ScreenInfo {
        ScreenInfo(
            id: id,
            frame: frame,
            visibleFrame: frame,
            backingScaleFactor: scale,
            maximumFramesPerSecond: fps
        )
    }

    /// The menu-bar screen: `frame.origin == .zero` is what makes it the anchor of
    /// both coordinate spaces.
    private static let primary = display(1, CGRect(x: 0, y: 0, width: 1920, height: 1080))
    private static let rightOfPrimary = display(2, CGRect(x: 1920, y: 0, width: 1920, height: 1080))
    private static let abovePrimary = display(3, CGRect(x: 0, y: 1080, width: 1920, height: 1080))
    private static let belowPrimary = display(4, CGRect(x: 0, y: -1080, width: 1920, height: 1080))
    private static let leftOfPrimary = display(5, CGRect(x: -1920, y: 0, width: 1920, height: 1080))

    // MARK: - Baseline

    @Test func singleDisplayFlipMirrorsAboutTheScreenHeight() {
        let screens = [Self.primary]
        let quartz = CGRect(x: 100, y: 50, width: 200, height: 100)

        // 50 pt below the top of a 1080 pt screen, 100 pt tall → bottom edge at 930.
        #expect(Geometry.appKitRect(fromQuartz: quartz, screens: screens)
            == CGRect(x: 100, y: 930, width: 200, height: 100))
    }

    @Test func flipIsIndependentOfHorizontalArrangement() {
        // This layout passes even against the `screens.first` bug, because the
        // primary happens to be both index 0 and the origin screen. It is here so
        // that a suite where every other test fails still shows a green row —
        // i.e. to prove the failures below are about arrangement, not about the
        // fixtures being malformed.
        let screens = [Self.primary, Self.rightOfPrimary]
        let onSecondary = CGRect(x: 2000, y: 50, width: 200, height: 100)

        #expect(Geometry.appKitRect(fromQuartz: onSecondary, screens: screens)
            == CGRect(x: 2000, y: 930, width: 200, height: 100))
    }

    // MARK: - Vertical arrangements

    @Test func displayStackedAboveTheOriginScreenHasNegativeQuartzY() {
        // Everything above the menu-bar screen's top edge is at negative Quartz y,
        // because Quartz's origin is that edge and its y grows downward. An
        // implementation that assumes Quartz y is non-negative — or that clamps it
        // — puts the pet on the wrong display entirely.
        let screens = [Self.primary, Self.abovePrimary]
        let quartz = CGRect(x: 200, y: -620, width: 300, height: 200)

        let appKit = Geometry.appKitRect(fromQuartz: quartz, screens: screens)
        #expect(appKit == CGRect(x: 200, y: 1500, width: 300, height: 200))
        // And it really is on the upper display, not merely arithmetically plausible.
        #expect(Geometry.screen(bestFor: appKit, in: screens)?.id == Self.abovePrimary.id)

        #expect(Geometry.quartzRect(fromAppKit: appKit, screens: screens) == quartz)
    }

    @Test func displayStackedBelowTheOriginScreenHasQuartzYBeyondItsHeight() {
        // The mirror-image sign error: below the origin screen, Quartz y exceeds
        // 1080 while AppKit y goes negative.
        let screens = [Self.primary, Self.belowPrimary]
        let quartz = CGRect(x: 0, y: 1580, width: 400, height: 300)

        let appKit = Geometry.appKitRect(fromQuartz: quartz, screens: screens)
        #expect(appKit == CGRect(x: 0, y: -800, width: 400, height: 300))
        #expect(Geometry.screen(bestFor: appKit, in: screens)?.id == Self.belowPrimary.id)
    }

    @Test func negativeXIsCarriedThroughUntouched() {
        // x is shared by both spaces; the flip must not "normalise" it. A left-hand
        // display lives entirely at negative x in both.
        let screens = [Self.primary, Self.leftOfPrimary]
        let quartz = CGRect(x: -1800, y: 100, width: 200, height: 100)

        #expect(Geometry.appKitRect(fromQuartz: quartz, screens: screens)
            == CGRect(x: -1800, y: 880, width: 200, height: 100))
    }

    // MARK: - The bug this file exists for

    @Test func flipUsesOriginScreenNotFocusedScreen() {
        // The failure mode in full: focus is on the upper display, so `NSScreen.main`
        // is that display and — on a real machine — it is often first in
        // `NSScreen.screens` too. Anything that reads `screens.first` or `.main`
        // flips against 2160 instead of 1080 and puts the pet 1080 pt off.
        let focusFirst = [Self.abovePrimary, Self.primary]
        let originFirst = [Self.primary, Self.abovePrimary]
        let quartz = CGRect(x: 200, y: -620, width: 300, height: 200)

        let fromFocusFirst = Geometry.appKitRect(fromQuartz: quartz, screens: focusFirst)

        // Array order must not be observable in the result.
        #expect(fromFocusFirst == Geometry.appKitRect(fromQuartz: quartz, screens: originFirst))
        #expect(fromFocusFirst.minY == 1500)
        // The specific wrong answer `screens[0].frame.maxY` produces, named so a
        // regression reports as this bug rather than as "some number differs".
        #expect(fromFocusFirst.minY != 2580)
    }

    @Test func flipFallsBackToTheTopmostScreenWhenNoneSitsAtTheOrigin() {
        // Not a real arrangement — a fixture or a snapshot caught mid-reconfiguration.
        // The contract is that the fallback is still order-independent.
        let lower = Self.display(6, CGRect(x: 100, y: 0, width: 800, height: 600))     // maxY 600
        let upper = Self.display(7, CGRect(x: 0, y: 700, width: 1000, height: 500))    // maxY 1200
        let quartz = CGRect(x: 0, y: 100, width: 50, height: 50)

        let expected = CGRect(x: 0, y: 1050, width: 50, height: 50)   // 1200 - 100 - 50
        #expect(Geometry.appKitRect(fromQuartz: quartz, screens: [lower, upper]) == expected)
        #expect(Geometry.appKitRect(fromQuartz: quartz, screens: [upper, lower]) == expected)
    }

    @Test func emptyScreenListLeavesTheRectAlone() {
        let rect = CGRect(x: 3, y: 4, width: 5, height: 6)
        #expect(Geometry.appKitRect(fromQuartz: rect, screens: []) == rect)
        #expect(Geometry.quartzRect(fromAppKit: rect, screens: []) == rect)
    }

    // MARK: - Round trip

    @Test func quartzToAppKitToQuartzIsExactInEveryArrangement() {
        // Exact, not approximate: the flip is a subtraction from a shared constant,
        // so any drift here means someone introduced a scale factor.
        let arrangements: [[ScreenInfo]] = [
            [Self.primary],
            [Self.primary, Self.rightOfPrimary],
            [Self.abovePrimary, Self.primary],
            [Self.primary, Self.belowPrimary],
            [Self.leftOfPrimary, Self.primary],
        ]
        let rects = [
            CGRect(x: 0, y: 0, width: 1, height: 1),
            CGRect(x: 100, y: 50, width: 200, height: 100),
            CGRect(x: -1800, y: -620, width: 300, height: 200),
            CGRect(x: 2000, y: 1580, width: 48, height: 48),
        ]

        for screens in arrangements {
            for rect in rects {
                let appKit = Geometry.appKitRect(fromQuartz: rect, screens: screens)
                #expect(Geometry.quartzRect(fromAppKit: appKit, screens: screens) == rect)
            }
        }
    }

    @Test func scalarFlipMatchesTheTopEdgeOfTheRectFlip() {
        // This is the substitution `WindowLedges` needs: a ledge is the window's top
        // edge, so height is zero and the answer is the maxY of the flipped rect.
        let screens = [Self.abovePrimary, Self.primary]
        let window = CGRect(x: 100, y: 200, width: 400, height: 300)

        let ledgeY = Geometry.appKitY(fromQuartzY: window.minY, screens: screens)
        #expect(ledgeY == 880)
        #expect(ledgeY == Geometry.appKitRect(fromQuartz: window, screens: screens).maxY)

        // Passing a real height gives the bottom edge instead.
        #expect(Geometry.appKitY(fromQuartzY: window.minY, height: window.height, screens: screens) == 580)
    }

    // MARK: - Scale

    @Test func backingScaleDoesNotAffectTheFlip() {
        // Points and pixels are different units; a 2× screen is not twice as tall.
        // Conflating them halves or doubles every y on a mixed-scale desk.
        let retina = Self.display(1, CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 2)
        let external = Self.display(2, CGRect(x: 1920, y: 0, width: 1920, height: 1080), scale: 1)
        let quartz = CGRect(x: 2000, y: 50, width: 200, height: 100)

        #expect(Geometry.appKitRect(fromQuartz: quartz, screens: [retina, external])
            == CGRect(x: 2000, y: 930, width: 200, height: 100))
    }

    @Test func devicePixelSnapUsesTheScreenTheSpriteIsOn() {
        let retina = Self.display(1, CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 2)
        let external = Self.display(2, CGRect(x: 1920, y: 0, width: 1920, height: 1080), scale: 1)
        let point = CGPoint(x: 10.3, y: 20.9)

        // 2× → a half-point grid.
        #expect(Geometry.devicePixelSnapped(point, on: retina) == CGPoint(x: 10.5, y: 21))
        // 1× → whole points. Same pet, same instant, different answer — which is why
        // this takes a screen and not a constant.
        #expect(Geometry.devicePixelSnapped(point, on: external) == CGPoint(x: 10, y: 21))
        // Already on-grid values must not drift.
        #expect(Geometry.devicePixelSnapped(CGPoint(x: 10.5, y: -3), on: retina) == CGPoint(x: 10.5, y: -3))
    }

    @Test func spritePixelSnapQuantisesToWholeCells() {
        let point = CGPoint(x: 10.3, y: 20.9)
        #expect(Geometry.spritePixelSnapped(point, cellSize: 3) == CGPoint(x: 9, y: 21))
        // Negative coordinates land on the same lattice — a pet on a left-hand
        // display must not step at a different phase.
        #expect(Geometry.spritePixelSnapped(CGPoint(x: -10.3, y: -20.9), cellSize: 3) == CGPoint(x: -9, y: -21))
        // A degenerate cell size is a bug elsewhere; don't divide by it.
        #expect(Geometry.spritePixelSnapped(point, cellSize: 0) == point)
    }

    // MARK: - Which display

    @Test func screenContainingPointIgnoresArrayOrderAndFocus() {
        let screens = [Self.abovePrimary, Self.primary, Self.leftOfPrimary]

        #expect(Geometry.screen(containing: CGPoint(x: 10, y: 10), in: screens)?.id == Self.primary.id)
        #expect(Geometry.screen(containing: CGPoint(x: 10, y: 1500), in: screens)?.id == Self.abovePrimary.id)
        #expect(Geometry.screen(containing: CGPoint(x: -10, y: 10), in: screens)?.id == Self.leftOfPrimary.id)
        // Off every display — the state right after an unplug.
        #expect(Geometry.screen(containing: CGPoint(x: 5000, y: 5000), in: screens) == nil)
    }

    @Test func straddlingRectBelongsToTheScreenItCoversMost() {
        let screens = [Self.primary, Self.rightOfPrimary]

        // 100 pt on the primary, 300 pt on the secondary.
        let mostlyRight = CGRect(x: 1820, y: 100, width: 400, height: 200)
        #expect(Geometry.screen(bestFor: mostlyRight, in: screens)?.id == Self.rightOfPrimary.id)

        let mostlyLeft = CGRect(x: 1620, y: 100, width: 400, height: 200)
        #expect(Geometry.screen(bestFor: mostlyLeft, in: screens)?.id == Self.primary.id)

        // Exact tie resolves to the first screen, deterministically, so a pet parked
        // on the seam doesn't flicker between owners.
        let evenSplit = CGRect(x: 1720, y: 100, width: 400, height: 200)
        #expect(Geometry.screen(bestFor: evenSplit, in: screens)?.id == Self.primary.id)

        #expect(Geometry.screen(bestFor: CGRect(x: 9000, y: 9000, width: 10, height: 10), in: screens) == nil)
    }

    // MARK: - Containment

    @Test func clampSlidesTheRectInsideBoundsWithoutResizingIt() {
        let bounds = CGRect(x: 0, y: 0, width: 1920, height: 1080)

        // Hanging off the right and below the floor at once.
        #expect(Geometry.clamp(CGRect(x: 1900, y: -20, width: 100, height: 100), into: bounds)
            == CGRect(x: 1820, y: 0, width: 100, height: 100))
        // Already inside: untouched.
        let inside = CGRect(x: 400, y: 400, width: 48, height: 48)
        #expect(Geometry.clamp(inside, into: bounds) == inside)
        // Larger than the bounds: pin to the origin rather than shrink the pet.
        #expect(Geometry.clamp(CGRect(x: 500, y: 500, width: 3000, height: 3000), into: bounds)
            == CGRect(x: 0, y: 0, width: 3000, height: 3000))
        // Bounds that aren't at the origin — a surviving secondary display after a
        // disconnect, which is the actual caller.
        let secondary = Self.rightOfPrimary.visibleFrame
        #expect(Geometry.clamp(CGRect(x: 0, y: 0, width: 48, height: 48), into: secondary)
            == CGRect(x: 1920, y: 0, width: 48, height: 48))
    }

    // MARK: - Registry

    @Test @MainActor func fixedRegistryReportsExactlyWhatItWasGiven() {
        // The pure-value path installs no observers, so tests never depend on the
        // hardware attached to the machine running them — including CI, which has
        // no displays at all.
        let screens = [Self.primary, Self.abovePrimary]
        #expect(ScreenRegistry(fixed: screens).screens == screens)
    }
}
