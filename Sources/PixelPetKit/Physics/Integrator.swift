import CoreGraphics
import Foundation

/// Something the physics noticed. Emitted rather than acted on.
///
/// The integrator does not own the behaviour state machine, play sounds, or
/// schedule a return to `.idle` — v1's `updatePhysics()` did all three inline,
/// which is why none of it could be tested. Here the integrator reports and the
/// caller decides. See docs/ARCHITECTURE.md §7.
public enum PhysicsEvent: Equatable, Sendable {
    /// The feet touched down. `window` is the window number of the surface, or
    /// `nil` when it was the desktop floor — the caller needs it to know which
    /// window to ride along with from now on.
    case landed(surfaceY: CGFloat, window: Int?)
    /// The surface under the pet went away — walked off an edge, or the window
    /// it was perched on closed or moved.
    case leftGround
    /// The pet was standing but not flush, and has been snapped onto the
    /// surface. A correction, not a landing.
    case settled
}

/// Fixed-step accumulator: the thing that makes the pet fall at the same rate on
/// a 60 Hz display and a 120 Hz one.
///
/// v1 ran physics off a 0.03 s `Timer` and integrated with a hardcoded
/// `dt = 0.03` regardless of when the tick actually fired, so trajectories drifted
/// with system load and refresh rate (docs/PLATFORM.md §1). v2 takes the real
/// frame delta, banks it, and simulates whole steps of a constant size.
public struct Integrator: Sendable {
    /// One simulation step. 1/120 s so that both 60 Hz and 120 Hz displays land
    /// on whole numbers of steps per frame — no partial-step remainder that
    /// beats against the refresh rate.
    public static let fixedStep: TimeInterval = 1.0 / 120.0

    /// The largest frame delta we will believe, in seconds.
    ///
    /// After display sleep, app suspension, or a debugger pause, `dt` can be
    /// minutes. Without this clamp the pet fast-forwards through a thousand
    /// steps in one frame and arrives somewhere absurd. Clamping *before*
    /// accumulating (not after) is what keeps the backlog from ever building up.
    public static let maxFrameDelta: TimeInterval = 0.25

    /// How far from the surface still counts as standing on it, in points.
    ///
    /// v1's `newPos.y > restY + 0.5` — sub-half-point gaps are invisible and
    /// re-snapping every tick just burns window moves.
    public static let restEpsilon: CGFloat = 0.5

    /// v1's gravity, converted to points per second squared.
    ///
    ///     v1: velocityY += 1.8      once per 0.03 s tick
    ///         position.y -= velocityY   (points *per tick*)
    ///
    /// So one tick added 1.8 points-per-tick of speed. In per-second terms:
    ///   • 1.8 points/tick ÷ 0.03 s/tick  = 60 points/second of speed, per tick
    ///   • 60 points/s ÷ 0.03 s/tick      = 2000 points/second²
    ///
    /// i.e. `1.8 / 0.03² = 2000`. Sanity check: 0.3 s into a fall v1 reached
    /// 18 points/tick = 600 points/s; 2000 × 0.3 = 600 points/s. Same fall,
    /// same look, now independent of the tick rate.
    public static let defaultGravity: CGFloat = 1.8 / (0.03 * 0.03)

    /// Points per second squared, downward.
    public var gravity: CGFloat

    /// Simulated-time debt not yet spent on a whole step.
    public private(set) var accumulator: TimeInterval = 0

    /// `nil` until the first step, so a body that starts in mid-air does not
    /// report `.leftGround` for ground it was never on.
    private var grounded: Bool?

    public init(gravity: CGFloat = Integrator.defaultGravity) {
        self.gravity = gravity
    }

    /// Advance the body over a real frame delta against a fixed surface.
    ///
    /// - Parameters:
    ///   - ground: the surface height under the pet (a window top, or the floor).
    ///   - groundWindow: the window number of that surface, `nil` for the floor.
    /// - Returns: everything that happened, in order.
    @discardableResult
    public mutating func advance(
        _ body: inout Body,
        dt: TimeInterval,
        ground: CGFloat,
        groundWindow: Int? = nil
    ) -> [PhysicsEvent] {
        advance(&body, dt: dt) { _ in (ground, groundWindow) }
    }

    /// Advance the body over a real frame delta, re-resolving what is underneath
    /// it on every step.
    ///
    /// v1 recomputed `support()` each tick, so the pet notices a ledge appearing
    /// or vanishing mid-fall. The closure keeps that without the integrator
    /// having to know what a ledge is.
    @discardableResult
    public mutating func advance(
        _ body: inout Body,
        dt: TimeInterval,
        support: (Body) -> (y: CGFloat, window: Int?)
    ) -> [PhysicsEvent] {
        guard dt > 0 else { return [] }

        // Clamp first, then bank. See `maxFrameDelta`.
        accumulator += min(dt, Self.maxFrameDelta)

        var events: [PhysicsEvent] = []
        while accumulator >= Self.fixedStep {
            accumulator -= Self.fixedStep
            step(&body, support: support, into: &events)
        }
        return events
    }

    /// One fixed step. This is v1's `updatePhysics()` sections 1 and 2, with the
    /// per-tick constants replaced by per-second ones.
    private mutating func step(
        _ body: inout Body,
        support: (Body) -> (y: CGFloat, window: Int?),
        into events: inout [PhysicsEvent]
    ) {
        let h = CGFloat(Self.fixedStep)
        let surface = support(body)
        // Window origin that puts the feet flush with whatever is underneath.
        let restY = body.settled(onSurfaceY: surface.y).position.y

        if body.position.y > restY + Self.restEpsilon {
            // Airborne: dropped in mid-air, or walked off an edge.
            if grounded == true { events.append(.leftGround) }
            grounded = false

            // Semi-implicit (symplectic) Euler — velocity first, then position,
            // exactly as v1 did it. Explicit Euler would under-integrate the
            // fall and drift from v1's arc.
            body.velocity.dy -= gravity * h
            body.position.y += body.velocity.dy * h
            body.position.x += body.velocity.dx * h

            if body.position.y <= restY {
                body.position.y = restY
                body.velocity.dy = 0
                grounded = true
                events.append(.landed(surfaceY: surface.y, window: surface.window))
            }
        } else {
            // Standing. Nothing accelerates the pet downward while supported.
            grounded = true
            body.velocity.dy = 0
            body.position.x += body.velocity.dx * h

            // The surface can move to us — a perched window nudged up a pixel,
            // or a taller ledge sliding under the feet within the step-up
            // tolerance. Snap flush, both directions.
            if abs(body.position.y - restY) > Self.restEpsilon {
                body.position.y = restY
                events.append(.settled)
            }
        }
    }
}
