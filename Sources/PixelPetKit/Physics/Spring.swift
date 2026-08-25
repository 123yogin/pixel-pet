import CoreGraphics
import Foundation

/// A damped spring, used to chase a target that only updates occasionally.
///
/// This is the trick that lets Pixel Pet stay permission-free (docs/adr/0005):
/// while perched we sample the window's position at roughly 10–20 Hz, but the
/// pet is drawn at full refresh rate. Feeding that low-rate sample through a
/// critically-damped spring makes the motion look event-driven — no visible
/// steps, no lag that reads as a stutter — without ever asking for the
/// Accessibility permission that would buy us instant notifications.
public struct Spring: Sendable {
    /// Radians per second. Higher is snappier.
    ///
    /// 7.5 settles in roughly 0.5 s — fast enough that a dragged window doesn't
    /// visibly outrun the pet, slow enough that the pet reads as having weight.
    public var angularFrequency: CGFloat

    /// 1.0 = critically damped: the fastest approach that never overshoots.
    /// Below 1 the spring overshoots and springs back, which is livelier and
    /// right for a follow that is meant to feel animate rather than mechanical
    /// — 0.5 is the usual "lively" setting. Above 1 it crawls in.
    public var dampingRatio: CGFloat

    public init(angularFrequency: CGFloat = 7.5, dampingRatio: CGFloat = 1.0) {
        self.angularFrequency = angularFrequency
        self.dampingRatio = dampingRatio
    }

    /// Advance one scalar toward `target`.
    ///
    /// **Implicit (backward) Euler, not the naive explicit form.** Explicit Euler
    /// on a spring is only stable while `dt · ω` stays small; at a 10 Hz sample
    /// with ω = 7.5 that product is 0.75 and the naive update diverges — the pet
    /// would fling off screen the first time a frame ran long. Solving the step
    /// implicitly instead:
    ///
    ///     v₁ = v₀ + h·(-ω²·(x₁ - target) - 2ζω·v₁),  x₁ = x₀ + h·v₁
    ///
    /// substituting x₁ and rearranging gives a closed form whose denominator is
    /// always > 0:
    ///
    ///     v₁ = (v₀ - h·ω²·(x₀ - target)) / (1 + 2ζωh + h²ω²)
    ///
    /// That is unconditionally stable at any step size, and for ζ ≥ 1 it cannot
    /// overshoot. Its only vice is a little extra numerical damping at large
    /// steps, which for a follow spring is exactly the failure mode you want.
    public mutating func advance(
        value: inout CGFloat,
        velocity: inout CGFloat,
        toward target: CGFloat,
        dt: TimeInterval
    ) {
        guard dt > 0 else { return }

        let h = CGFloat(dt)
        let w = angularFrequency
        let z = dampingRatio

        let denominator = 1 + 2 * z * w * h + w * w * h * h
        let nextVelocity = (velocity - h * w * w * (value - target)) / denominator

        velocity = nextVelocity
        value += nextVelocity * h
    }

    /// Advance a point toward `target`. Each axis is an independent spring,
    /// which is what keeps a diagonal follow from curving.
    public mutating func advance(
        value: inout CGPoint,
        velocity: inout CGVector,
        toward target: CGPoint,
        dt: TimeInterval
    ) {
        advance(value: &value.x, velocity: &velocity.dx, toward: target.x, dt: dt)
        advance(value: &value.y, velocity: &velocity.dy, toward: target.y, dt: dt)
    }
}
