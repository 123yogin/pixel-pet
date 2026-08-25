import CoreGraphics
import Foundation

/// The pet's physical state as a pure value.
///
/// Everything the integrator and the ledge resolver need to know about the pet
/// lives here, and nothing else does: no state machine, no sprite, no window.
/// That is what lets the physics be exercised without a running app — see
/// docs/ARCHITECTURE.md §7, where `PetEngine`'s `position` / `velocityY` pair
/// dissolves into this type plus `Integrator`.
///
/// Coordinates are AppKit screen coordinates: origin bottom-left, y growing
/// upward. `position` is the *window origin* (bottom-left of the sprite box),
/// which is what the panel is ultimately positioned by.
public struct Body: Equatable, Sendable {
    /// Bottom-left of the sprite box, in AppKit screen coordinates.
    public var position: CGPoint
    /// Points per second. `dy` is positive upward, so gravity is negative.
    public var velocity: CGVector
    /// The sprite box is square, so one number covers both axes.
    public var size: CGFloat
    /// Empty space between the bottom of the sprite box and the pet's feet.
    ///
    /// Pixel art almost never fills its own box — the feet sit some rows up from
    /// the bottom edge. Without this the pet floats above every surface by
    /// however much transparent padding the artist left. v1 read it from
    /// `PixelArtGenerator.footInset(for:skin:size:)` each tick; here it is just
    /// a number the caller supplies, so the physics never touches the art.
    public var footInset: CGFloat

    public init(
        position: CGPoint,
        velocity: CGVector = .zero,
        size: CGFloat,
        footInset: CGFloat = 0
    ) {
        self.position = position
        self.velocity = velocity
        self.size = size
        self.footInset = footInset
    }

    /// Where the pet's feet actually are. This — not `position.y` — is what gets
    /// compared against ledge heights.
    public var feetY: CGFloat { position.y + footInset }

    /// The x the pet is standing *at*. Support is decided by the centre of the
    /// pet, not its edges, so a pet half off a ledge is still on it.
    public var footCenterX: CGFloat { position.x + size / 2 }

    /// The sprite box in screen coordinates.
    public var frame: CGRect {
        CGRect(x: position.x, y: position.y, width: size, height: size)
    }

    /// A copy whose feet rest exactly on `surfaceY`.
    ///
    /// The relationship, which every other piece of the physics leans on:
    /// **a surface height minus the foot inset is the window origin that puts
    /// the feet flush with that surface.** `feetY = position.y + footInset`, so
    /// asking for `feetY == surfaceY` means `position.y == surfaceY - footInset`.
    ///
    /// Purely geometric — it moves the body and nothing else. Zeroing the
    /// velocity on landing is the integrator's job, because only the integrator
    /// knows whether this was a landing or just a correction.
    public func settled(onSurfaceY surfaceY: CGFloat) -> Body {
        var copy = self
        copy.position.y = surfaceY - footInset
        return copy
    }
}
