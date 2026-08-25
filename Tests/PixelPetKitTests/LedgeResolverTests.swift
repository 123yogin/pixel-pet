import CoreGraphics
import Testing
@testable import PixelPetKit

/// The perching math from v1's `PetEngine`, which until now no test could reach.
/// Every case here is a desktop layout the author would otherwise have had to
/// arrange by hand, with real windows, to check once.
@Suite struct LedgeResolverTests {
    let resolver = LedgeResolver()
    /// v1's default sprite size.
    let petSize: CGFloat = 96

    func ledge(_ number: Int, _ minX: CGFloat, _ maxX: CGFloat, y: CGFloat) -> WindowLedge {
        WindowLedge(windowNumber: number, minX: minX, maxX: maxX, y: y)
    }

    // MARK: - support()

    @Test func picksTheHighestLedgeAtOrBelowTheFeet() {
        let ledges = [
            ledge(1, 0, 500, y: 200),
            ledge(2, 0, 500, y: 400),
            ledge(3, 0, 500, y: 900)   // above the feet: not a floor, it's a ceiling
        ]

        let ground = resolver.support(footCenterX: 250, feetY: 600, floorY: 0, ledges: ledges)

        #expect(ground.y == 400)
        #expect(ground.window == 2)
    }

    @Test func stepsUpFourPointsButWalksPastFive() {
        let feetY: CGFloat = 100

        let stepUp = resolver.support(
            footCenterX: 250, feetY: feetY, floorY: 100,
            ledges: [ledge(1, 0, 500, y: feetY + 4)]      // exactly the tolerance
        )
        #expect(stepUp.y == 104)
        #expect(stepUp.window == 1)

        let tooTall = resolver.support(
            footCenterX: 250, feetY: feetY, floorY: 100,
            ledges: [ledge(1, 0, 500, y: feetY + 5)]      // one point past it
        )
        #expect(tooTall.y == 100)
        #expect(tooTall.window == nil)
    }

    @Test func fallsToTheFloorWhenNoLedgeSupportsThatX() {
        let ledges = [ledge(1, 100, 300, y: 400)]

        let ground = resolver.support(footCenterX: 800, feetY: 400, floorY: 25, ledges: ledges)

        #expect(ground.y == 25)
        #expect(ground.window == nil)
    }

    @Test func overlappingWindowsTopmostWins() {
        let ledges = [
            ledge(1, 0, 400, y: 300),
            ledge(2, 200, 600, y: 350)   // overlaps the first, sits higher
        ]

        let ground = resolver.support(footCenterX: 300, feetY: 500, floorY: 0, ledges: ledges)

        #expect(ground.y == 350)
        #expect(ground.window == 2)
    }

    @Test func walkingOffTheRightEdgeLeavesThePetUnsupported() {
        let ledges = [ledge(1, 100, 300, y: 400)]
        // Foot centre is what decides support, so the pet walks until its middle
        // clears the edge — not its trailing pixel.
        var body = Body(position: CGPoint(x: 300 - petSize / 2, y: 400), size: petSize)

        let onIt = resolver.support(for: body, floorY: 0, ledges: ledges)
        #expect(onIt.window == 1)

        body.position.x += 1
        let offIt = resolver.support(for: body, floorY: 0, ledges: ledges)
        #expect(offIt.window == nil)
        #expect(offIt.y == 0)
    }

    @Test func thePerchedWindowDisappearingLeavesThePetUnsupported() {
        let body = Body(position: CGPoint(x: 200, y: 400), size: petSize)
        let ledges = [ledge(7, 100, 500, y: 400)]

        #expect(resolver.support(for: body, floorY: 0, ledges: ledges).window == 7)

        // The window closed between two samples: nothing is under the pet now.
        let afterClose = resolver.support(for: body, floorY: 0, ledges: [])
        #expect(afterClose.window == nil)
        #expect(afterClose.y == 0)
    }

    // MARK: - Choosing a perch

    @Test func nearestLedgeIsMeasuredToTheClosestPointOnIt() {
        let feet = CGPoint(x: 250, y: 500)
        let ledges = [
            ledge(1, 0, 500, y: 300),      // 200 below the feet, directly under them
            ledge(2, 240, 260, y: 460),    // 40 below and also under them: closer
            ledge(3, 900, 1200, y: 495)    // nearly level, but 650 to the side
        ]

        #expect(resolver.nearestLedge(to: feet, ledges: ledges)?.windowNumber == 2)
        #expect(resolver.nearestLedge(to: feet, ledges: [])  == nil)
    }

    @Test func aWindowNarrowerThanThePetCentresThePetOnIt() {
        let narrow = ledge(1, 200, 260, y: 400)   // 60 points wide; the pet is 96
        let landedX = resolver.landingX(on: narrow, currentX: 0, petSize: petSize)

        // Centred: the pet's middle sits on the window's middle.
        #expect(landedX == 182)
        #expect(landedX + petSize / 2 == (narrow.minX + narrow.maxX) / 2)
    }

    @Test func aWideWindowKeepsThePetWhereItIsUntilTheEdge() {
        let wide = ledge(1, 100, 700, y: 400)

        // Already over the window: don't move it sideways at all.
        #expect(resolver.landingX(on: wide, currentX: 400, petSize: petSize) == 400)

        // Off to the left: clamped to the furthest left its foot centre may sit.
        #expect(resolver.landingX(on: wide, currentX: -50, petSize: petSize) == 100 - petSize / 2)
        // Off to the right, likewise.
        #expect(resolver.landingX(on: wide, currentX: 9_999, petSize: petSize) == 700 - petSize / 2)
    }

    @Test func perchingPutsTheFeetOnTheLedgeAndStopsTheBody() {
        let target = ledge(4, 100, 700, y: 400)
        let body = Body(
            position: CGPoint(x: 300, y: 900),
            velocity: CGVector(dx: 0, dy: -250),
            size: petSize,
            footInset: 12
        )

        let perched = resolver.perched(body: body, on: target)

        #expect(perched.feetY == 400)
        #expect(perched.position.y == 388)   // 400 - footInset
        #expect(perched.position.x == 300)
        #expect(perched.velocity == .zero)
    }

    // MARK: - Riding a moving window

    @Test func thePerchedWindowMovingCarriesThePet() {
        let before = ledge(9, 100, 500, y: 400)
        let after  = ledge(9, 200, 600, y: 450)
        let body = Body(position: CGPoint(x: 300, y: 388), size: petSize, footInset: 12)

        let carried = resolver.carried(body: body, from: before, to: after, petSize: petSize)

        #expect(carried.position.x == 400)   // +100, same as the window
        #expect(carried.position.y == 438)   // +50, same as the window
    }

    @Test func aCarriedPetIsClampedToTheNewBounds() {
        let before = ledge(9, 100, 500, y: 400)
        // The window moved right *and* got much narrower — a window being resized
        // out from under the pet.
        let after  = ledge(9, 200, 260, y: 400)
        let body = Body(position: CGPoint(x: 300, y: 400), size: petSize)

        let carried = resolver.carried(body: body, from: before, to: after, petSize: petSize)

        // Would have gone to 400; clamped back so the foot centre is still over
        // the window's right edge.
        #expect(carried.position.x == 260 - petSize / 2)
        #expect(carried.footCenterX == 260)
    }

    @Test func aWindowThatDidNotMoveLeavesThePetExactlyWhereItIs() {
        let stationary = ledge(9, 100, 500, y: 400)
        let body = Body(position: CGPoint(x: 9_999, y: 400), size: petSize)

        // Deliberately out of bounds: an unmoved window must not quietly drag the
        // pet around, or every sample while perched would nudge it.
        let carried = resolver.carried(body: body, from: stationary, to: stationary, petSize: petSize)

        #expect(carried == body)
    }
}
