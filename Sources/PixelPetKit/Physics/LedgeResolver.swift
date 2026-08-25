import CoreGraphics
import Foundation

/// The perching math, lifted out of `PetEngine` unchanged.
///
/// Every function here is pure over its arguments: give it a desktop layout and
/// a pair of coordinates and it answers. That is the whole point — in v1 this
/// same arithmetic sat behind a `@MainActor` class whose `init` called
/// `NSScreen.main`, so no test could reach it (docs/ARCHITECTURE.md §1).
public struct LedgeResolver: Sendable {
    /// How far the pet will step *up* onto a slightly taller surface rather than
    /// walking past it, in points.
    ///
    /// v1's value, kept. It is deliberately about one pixel of a 96 pt sprite:
    /// big enough to absorb the sub-point differences between two windows whose
    /// title bars are visually flush, small enough that a real step up onto
    /// another window still requires falling or jumping onto it.
    public var stepUpTolerance: CGFloat

    public init(stepUpTolerance: CGFloat = 4.0) {
        self.stepUpTolerance = stepUpTolerance
    }

    // MARK: - What is underneath

    /// The highest surface at or below the pet's feet at this x — a window top
    /// if there is one, otherwise the desktop floor.
    ///
    /// Direct port of v1's `support(footCenterX:feetY:floorY:)`, including two
    /// details worth stating out loud:
    ///
    /// * Support is decided by the **foot centre**, not the sprite's edges, so a
    ///   pet standing half off the end of a ledge is still standing on it.
    /// * The comparison is strictly greater (`ledge.y > bestY`), so a ledge
    ///   exactly level with the floor loses to the floor, and the first of two
    ///   exactly-level ledges wins. Ties never make the pet twitch between two
    ///   windows.
    public func support(
        footCenterX: CGFloat,
        feetY: CGFloat,
        floorY: CGFloat,
        ledges: [WindowLedge]
    ) -> (y: CGFloat, window: Int?) {
        var bestY = floorY
        var bestWindow: Int? = nil

        for ledge in ledges where ledge.supports(x: footCenterX) {
            // At or below the feet — plus the little bit the pet will step up.
            guard ledge.y <= feetY + stepUpTolerance else { continue }
            if ledge.y > bestY {
                bestY = ledge.y
                bestWindow = ledge.windowNumber
            }
        }

        return (bestY, bestWindow)
    }

    /// Convenience over a `Body`, since that is what the integrator carries.
    public func support(for body: Body, floorY: CGFloat, ledges: [WindowLedge]) -> (y: CGFloat, window: Int?) {
        support(footCenterX: body.footCenterX, feetY: body.feetY, floorY: floorY, ledges: ledges)
    }

    // MARK: - Choosing a perch

    /// The ledge whose nearest point is closest to the pet's feet.
    ///
    /// From v1's `commandPerchOnNearestWindow()`. Distance is measured to the
    /// nearest spot *on* the ledge (`WindowLedge.distance(to:)`), not to its
    /// centre, so a wide window directly overhead beats a narrow one further
    /// along the same edge.
    public func nearestLedge(to feet: CGPoint, ledges: [WindowLedge]) -> WindowLedge? {
        ledges.min { $0.distance(to: feet) < $1.distance(to: feet) }
    }

    /// Where along a ledge the pet should land, given where it currently is.
    ///
    /// Ported from `commandPerchOnNearestWindow()`. Two cases:
    ///
    /// * **Normally** the pet keeps its x and is clamped so its foot centre stays
    ///   over the ledge — the same criterion `support(…)` uses, so the pet never
    ///   lands somewhere the physics would immediately call unsupported. This
    ///   allows the pet to overhang an edge by up to half its width, which is v1
    ///   behaviour and looks right: a cat's tail hanging off a window is charming.
    /// * **When the window is narrower than the pet** there is no x that looks
    ///   deliberate, so it is centred on the window instead.
    ///
    /// (v1 expressed the narrow case as `upperBound < lowerBound`, which after
    /// subtracting `petSize / 2` from *both* bounds can never be true — the
    /// branch was unreachable. The condition it plainly meant is the one used
    /// here. This is the only place where behaviour differs from v1 as written,
    /// and it matches v1 as documented, per docs/TESTING.md §4.2.)
    public func landingX(on ledge: WindowLedge, currentX: CGFloat, petSize: CGFloat) -> CGFloat {
        let centredX = (ledge.minX + ledge.maxX) / 2 - petSize / 2
        guard ledge.maxX - ledge.minX >= petSize else { return centredX }

        // Bounds on the window origin that keep the foot centre over the ledge.
        let lowerBound = ledge.minX - petSize / 2
        let upperBound = ledge.maxX - petSize / 2
        return min(max(currentX, lowerBound), upperBound)
    }

    /// Everything needed to sit the pet on a ledge: x from `landingX`, y from the
    /// foot-inset relationship in `Body.settled(onSurfaceY:)`.
    public func perched(body: Body, on ledge: WindowLedge) -> Body {
        var perched = body.settled(onSurfaceY: ledge.y)
        perched.position.x = landingX(on: ledge, currentX: body.position.x, petSize: body.size)
        perched.velocity = .zero
        return perched
    }

    // MARK: - Riding a moving window

    /// Carry the pet along with the window it is perched on.
    ///
    /// Ported from v1's `refreshLedges()`: the pet takes the window's delta and
    /// is then clamped so its foot centre is still over the window's *new*
    /// bounds — a window that moves out from under the pet leaves it at the edge
    /// it can still stand on, rather than dangling in space.
    ///
    /// A window that did not move returns the body untouched, so callers can
    /// apply this every sample without accumulating clamp drift.
    public func carried(
        body: Body,
        from before: WindowLedge,
        to after: WindowLedge,
        petSize: CGFloat
    ) -> Body {
        let deltaX = after.minX - before.minX
        let deltaY = after.y - before.y
        guard deltaX != 0 || deltaY != 0 else { return body }

        var moved = body
        moved.position.x = min(
            max(moved.position.x + deltaX, after.minX - petSize / 2),
            after.maxX - petSize / 2
        )
        moved.position.y += deltaY
        return moved
    }
}
