import CoreGraphics
import Foundation

// The one place palette indices become pixels.
//
// Everything upstream of here — artists, the composer, layer overlays, sprite
// packs, golden-image fixtures — deals in `PaletteIndex` bytes. That is what
// makes a palette swap free and a layer composite an integer copy
// (docs/RENDERING.md §2.1). This file is the boundary where that representation
// is cashed in for something CoreAnimation can display, and it is deliberately
// the only file in `Art/` that knows what a `CGImage` is.

// MARK: - Grid → image

public extension SpriteGrid {

    /// Rasterize at exactly one image pixel per grid cell.
    ///
    /// **1:1 on purpose.** The sprite is displayed far larger than this — 32 cells
    /// across a 96 pt box — but the magnification is `PetLayer`'s job, where both
    /// filters are pinned to `.nearest` and `allowsEdgeAntialiasing` is off. Doing
    /// the scale here instead would mean re-rasterizing (and re-caching) a separate
    /// image per rendered size and per backing scale factor, for a result the
    /// compositor produces for free from one small buffer. A 32×32 RGBA frame is
    /// 4 KB, so the whole cache is measured in tens of kilobytes.
    ///
    /// Returns `nil` only for a zero-sided grid or a CoreGraphics allocation
    /// failure; callers treat that as "draw nothing this frame" rather than a
    /// reason to stop the pet.
    ///
    /// ## Orientation
    ///
    /// `SpriteGrid` counts y **downward from the top row**, and raw `CGImage` data
    /// is in raster order — byte 0 is the top-left pixel. Those agree, so writing
    /// rows in grid order is already correct and there is no flip here. The flip
    /// the grid's own documentation refers to is the AppKit *drawing* convention
    /// (bottom-left origin), which this path never touches: the image goes to
    /// `CALayer.contents`, which is top-left like the image. Adding a flip "for
    /// symmetry" would render every pet upside down.
    func cgImage(palette: Palette) -> CGImage? {
        guard side > 0 else { return nil }

        // Straight alpha in, premultiplied out. `RGBA` keeps alpha separate because
        // only two palette roles are ever translucent, but CoreGraphics wants the
        // channels already multiplied, so the conversion happens per cell below.
        var bytes = [UInt8](repeating: 0, count: side * side * Self.bytesPerPixel)

        // One lookup per *distinct index*, not per cell. A 32×32 sprite is 1,024
        // cells drawn from at most ten colors, and the HSB arithmetic behind a ramp
        // step is not free — resolving each role once per frame instead of up to a
        // thousand times is the difference between this being negligible and this
        // showing up in a profile.
        let resolved = Self.resolvedChannels(for: palette)

        for cell in 0..<(side * side) {
            let raw = cells[cell]
            // Transparent is the overwhelmingly common case (a pet occupies well
            // under half its bounding box), and the buffer is already zeroed.
            guard raw != PaletteIndex.transparent.rawValue else { continue }

            let channels = raw < resolved.count
                ? resolved[Int(raw)]
                : resolved[Int(PaletteIndex.transparent.rawValue)]

            let offset = cell * Self.bytesPerPixel
            bytes[offset]     = channels.r
            bytes[offset + 1] = channels.g
            bytes[offset + 2] = channels.b
            bytes[offset + 3] = channels.a
        }

        return Self.makeImage(bytes: bytes, width: side, height: side)
    }

    // MARK: Internals

    fileprivate static let bytesPerPixel = 4

    /// Premultiplied 8-bit channels for every index, positioned so a raw cell byte
    /// is a direct array subscript. Out-of-range indices resolve to transparent, to
    /// match `Palette.color(atRawIndex:)` — a corrupt sprite pack renders with holes
    /// rather than trapping.
    fileprivate static func resolvedChannels(
        for palette: Palette
    ) -> [(r: UInt8, g: UInt8, b: UInt8, a: UInt8)] {
        let highest = PaletteIndex.allCases.map(\.rawValue).max() ?? 0
        return (0...highest).map { raw in
            premultiplied(palette.color(atRawIndex: raw))
        }
    }

    /// Straight → premultiplied, rounded rather than truncated.
    ///
    /// Truncation biases every channel downward by up to a full level, which on the
    /// four-step ramps in `MasterPalette` is enough to collapse two adjacent rungs
    /// into the same byte on the darkest skins.
    fileprivate static func premultiplied(_ color: RGBA) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        func channel(_ value: Double) -> UInt8 {
            UInt8(min(max((value * color.alpha * 255).rounded(), 0), 255))
        }
        return (
            r: channel(color.r),
            g: channel(color.g),
            b: channel(color.b),
            a: UInt8(min(max((color.alpha * 255).rounded(), 0), 255))
        )
    }

    fileprivate static func makeImage(bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        // Explicitly tagged sRGB. An untagged (device) context is interpreted with
        // whatever profile the display happens to carry, which silently rotates the
        // hues the ramps in `MasterPalette` were built around — the exact failure
        // docs/RENDERING.md §2.2 warns about. The ramps are authored in sRGB, so
        // they are tagged sRGB.
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }

        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 8 * bytesPerPixel,
            bytesPerRow: width * bytesPerPixel,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            // The whole idiom depends on hard cell edges. Interpolation here would
            // undo the `.nearest` filters `PetLayer` sets, because a smoothed source
            // image cannot be un-smoothed downstream.
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}

// MARK: - Contact shadow

/// The ellipse on the ground under the pet.
///
/// Not a `SpriteGrid`, and not a `PaletteIndex`, for the reason stated on
/// `PaletteIndex` itself: the shadow is translucent, grid cells are opaque
/// indices, and a pet's shadow is not part of its silhouette. It is its own layer
/// at z = 0 (`PetLayer.shadowLayer`), so it lives here as its own rasterizer.
///
/// docs/RENDERING.md §4.5: hard-edged, never a blurred CSS-style drop shadow.
/// A soft shadow is the single fastest way to make pixel art look like a web page.
public enum ContactShadow {

    /// Widest the shadow gets, as a fraction of the sprite's own footprint width.
    ///
    /// Slightly *narrower* than the body: a shadow at least as wide as the animal
    /// reads as a puddle it is standing in rather than contact with the floor.
    public static let widthFraction: Double = 0.82

    /// Ellipse height as a fraction of its width. A near-flat ellipse implies a
    /// light source high overhead, which is the same direction the `light` ramp
    /// step and the `rim` outline are lit from — keeping them consistent is what
    /// makes the pet sit *on* a surface instead of hovering over it.
    public static let aspect: Double = 0.34

    /// A hard-edged pixel ellipse, sized from the drawn width of a sprite.
    ///
    /// `spriteCellsWide` is the sprite's *bounding-box* width in cells, not the
    /// grid side — a sitting cat is narrower than a stretching one, and a shadow
    /// scaled to the grid rather than the pose would visibly overhang a loaf.
    public static func image(spriteCellsWide: Int, color: RGBA) -> CGImage? {
        let width = max(Int((Double(spriteCellsWide) * widthFraction).rounded()), 1)
        // At least one row, so a very narrow sprite still gets a contact point
        // rather than silently losing its shadow.
        let height = max(Int((Double(width) * aspect).rounded()), 1)
        return image(width: width, height: height, color: color)
    }

    /// Exact-size form, for tests and for callers that have already chosen a size.
    public static func image(width: Int, height: Int, color: RGBA) -> CGImage? {
        guard width > 0, height > 0 else { return nil }

        var bytes = [UInt8](repeating: 0, count: width * height * SpriteGrid.bytesPerPixel)
        let channels = SpriteGrid.premultiplied(color)

        // Midpoints in *cell* space. The +0.5 puts the test at each cell's centre
        // rather than its corner, which is what keeps the ellipse symmetric on even
        // widths instead of a column heavier on one side.
        let centreX = Double(width) / 2
        let centreY = Double(height) / 2
        let radiusX = Double(width) / 2
        let radiusY = Double(height) / 2

        for y in 0..<height {
            for x in 0..<width {
                let dx = (Double(x) + 0.5 - centreX) / radiusX
                let dy = (Double(y) + 0.5 - centreY) / radiusY
                // Binary test, no coverage falloff — that is what "hard-edged" means
                // here. Any partial-alpha edge would reintroduce the soft shadow this
                // whole type exists to avoid.
                guard dx * dx + dy * dy <= 1.0 else { continue }

                let offset = (y * width + x) * SpriteGrid.bytesPerPixel
                bytes[offset]     = channels.r
                bytes[offset + 1] = channels.g
                bytes[offset + 2] = channels.b
                bytes[offset + 3] = channels.a
            }
        }

        return SpriteGrid.makeImage(bytes: bytes, width: width, height: height)
    }
}
