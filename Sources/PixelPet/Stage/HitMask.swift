import CoreGraphics

/// Per-pixel input routing: which cells of the current sprite frame are solid
/// enough to be worth clicking.
///
/// This is what lets the pet be *sprite-shaped* to the mouse instead of
/// rect-shaped. AppKit gives borderless non-opaque windows per-pixel transparency
/// hit testing for free, but docs/PLATFORM.md §3 deliberately does not rely on it:
/// there is a known Sonoma regression where transparent windows stop passing
/// clicks after repeated `setNeedsDisplay:`, so the panel sits in
/// `ignoresMouseEvents = true` and flips to interactive only while the cursor is
/// genuinely over an opaque cell. This type is the test behind that flip.
///
/// It therefore runs on every `.mouseMoved` a global monitor delivers — up to the
/// event rate of the mouse, on a battery-sensitive app. So the alpha channel is
/// sampled exactly once, at construction, into a bitset; a lookup afterwards is
/// two integer divides and a bit test, with no allocation and no image access.
public struct HitMask: Sendable {

    /// Side of the sprite grid this mask describes, in cells.
    public let side: Int

    /// One bit per cell, row-major, **top-left origin, y down** — the same
    /// orientation the `SpriteGrid` and the rasterized `CGImage` use, so no flip
    /// happens here. The single flip to layer coordinates happens at query time,
    /// where it is one subtraction.
    private let bits: [UInt64]

    /// Alpha at or above this counts as clickable.
    ///
    /// Half-opaque is the natural cut, but the load-bearing consequence is the
    /// contact shadow: it renders at ~38% alpha (docs/RENDERING.md §3.1), which
    /// lands at 97 and therefore below this line. That is correct — the shadow is a
    /// grounding cue on the desktop, not part of the animal, and being able to grab
    /// a pet by its shadow would feel wrong in a way users would notice without
    /// being able to name.
    private static let opacityThreshold: UInt8 = 128

    /// Never scan more than this many cells outward when applying `slop`. Bounds
    /// the worst case of `contains` at 81 bit tests regardless of what a caller
    /// passes, which is what keeps it safe on the `mouseMoved` path.
    private static let maximumSlopCells = 4

    // MARK: - Construction

    /// Build from a rendered sprite frame by sampling its alpha channel.
    ///
    /// The image is drawn 1:1 into a `side × side` RGBA buffer with interpolation
    /// off, so cell *n* of the mask corresponds to cell *n* of the grid exactly —
    /// no resampling, no half-covered cells at the boundary.
    public init(cgImage: CGImage, side: Int) {
        let side = max(0, side)
        self.side = side
        guard side > 0 else {
            self.bits = []
            return
        }

        let bytesPerRow = side * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * side)
        var words = [UInt64](repeating: 0, count: (side * side + 63) / 64)

        // Premultiplied RGBA rather than an alpha-only context: alpha-only contexts
        // want a NULL color space, which Swift's `CGContext` initializer will not
        // take. Premultiplication does not touch the alpha channel itself, so byte 3
        // of each pixel is the coverage regardless.
        pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.interpolationQuality = .none
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
        }

        for row in 0..<side {
            let rowBase = row * bytesPerRow
            for column in 0..<side where pixels[rowBase + column * 4 + 3] >= Self.opacityThreshold {
                let index = row * side + column
                words[index >> 6] |= UInt64(1) << UInt64(index & 63)
            }
        }
        self.bits = words
    }

    /// Build from coverage that is already known — the `SpriteGrid` path, where the
    /// renderer knows which cells it drew and no rasterization round trip is needed.
    /// Row-major, top-left origin, matching the grid.
    public init(opaqueCells: [Bool], side: Int) {
        let side = max(0, side)
        self.side = side
        guard side > 0 else {
            self.bits = []
            return
        }
        var words = [UInt64](repeating: 0, count: (side * side + 63) / 64)
        let count = min(opaqueCells.count, side * side)
        for index in 0..<count where opaqueCells[index] {
            words[index >> 6] |= UInt64(1) << UInt64(index & 63)
        }
        self.bits = words
    }

    // MARK: - Queries

    /// Is the sprite solid at this point?
    ///
    /// `point` is in layer coordinates — origin bottom-left, y **up**, as AppKit and
    /// unflipped Core Animation both use. The mask stores rows top-down, so the
    /// query flips y and nothing else does.
    ///
    /// `renderedSide` is the on-screen size of the sprite box in points, which is
    /// how the same mask serves a 48 pt pet and a 192 pt one without being rebuilt.
    public func isOpaque(at point: CGPoint, renderedSide: CGFloat) -> Bool {
        guard side > 0, renderedSide > 0 else { return false }
        let cell = renderedSide / CGFloat(side)
        let column = Int((point.x / cell).rounded(.down))
        // Flip: layer y grows upward from the bottom edge, mask rows grow downward
        // from the top.
        let row = Int(((renderedSide - point.y) / cell).rounded(.down))
        return isSet(row: row, column: column)
    }

    /// `isOpaque`, with a few points of forgiveness around the silhouette.
    ///
    /// A strict per-pixel test is technically correct and miserable to use. At the
    /// default 48 pt size a sprite pixel is one point across, the animal's outline
    /// is one pixel thick, and limbs are two or three pixels wide — so demanding an
    /// exact hit on an ear or a tail means the user aims at something the width of a
    /// cursor's hairline while it is walking. `slop` widens the target by a couple
    /// of points without widening the *visible* pet, which is the same trick touch
    /// targets have always used.
    ///
    /// Rectangular rather than radial: the difference is invisible at two points of
    /// forgiveness, and a distance test on the `mouseMoved` path would cost square
    /// roots for nothing.
    public func contains(_ point: CGPoint, renderedSide: CGFloat, slop: CGFloat) -> Bool {
        guard side > 0, renderedSide > 0 else { return false }
        if isOpaque(at: point, renderedSide: renderedSide) { return true }
        guard slop > 0 else { return false }

        let cell = renderedSide / CGFloat(side)
        let radius = min(Int((slop / cell).rounded(.up)), Self.maximumSlopCells)
        guard radius > 0 else { return false }

        let column = Int((point.x / cell).rounded(.down))
        let row = Int(((renderedSide - point.y) / cell).rounded(.down))
        for dy in -radius...radius {
            for dx in -radius...radius where isSet(row: row + dy, column: column + dx) {
                return true
            }
        }
        return false
    }

    // MARK: - Storage

    /// Bounds-checked bit test. Out-of-range is "not the pet", which is the answer
    /// the caller wants for every point in the panel that the sprite is not
    /// currently standing on — and the panel is roughly 4× the sprite, so that is
    /// most of it.
    private func isSet(row: Int, column: Int) -> Bool {
        guard row >= 0, row < side, column >= 0, column < side else { return false }
        let index = row * side + column
        return bits[index >> 6] & (UInt64(1) << UInt64(index & 63)) != 0
    }
}
