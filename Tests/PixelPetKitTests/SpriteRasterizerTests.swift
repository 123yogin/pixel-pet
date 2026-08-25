import CoreGraphics
import Foundation
import Testing
@testable import PixelPetKit

// The rasterizer is the boundary where an integer buffer becomes something a
// human can see, so the failures it can produce are the ones nobody notices in a
// unit test and everybody notices on screen: a sprite upside down, a hue rotated
// by the wrong color space, a ramp step collapsed into its neighbour. Each test
// below is named for the on-screen symptom rather than the method.

@Suite struct SpriteRasterizerTests {

    // MARK: - Helpers

    /// Read back premultiplied RGBA at an image pixel. Goes through the image's own
    /// data provider rather than redrawing into a context, so the test observes the
    /// exact bytes the rasterizer emitted and not CoreGraphics' recomposition.
    private func pixel(
        _ image: CGImage,
        x: Int,
        y: Int
    ) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let data = image.dataProvider!.data!
        let bytes = CFDataGetBytePtr(data)!
        let offset = y * image.bytesPerRow + x * 4
        return (bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3])
    }

    private func expected(_ color: RGB) -> (r: UInt8, g: UInt8, b: UInt8) {
        func channel(_ value: Double) -> UInt8 { UInt8((value * 255).rounded()) }
        return (channel(color.r), channel(color.g), channel(color.b))
    }

    private var palette: Palette { MasterPalette.palette(for: .orangeCat) }

    // MARK: - Orientation

    /// The bug this whole test file was written to prevent.
    ///
    /// `SpriteGrid` counts y downward from the top; `CGImage` raster data also
    /// starts at the top-left. They agree, so a "corrective" flip would invert
    /// every sprite. A pet rendered upside down is obvious on screen and invisible
    /// to every other assertion here, because a vertical flip preserves the colour
    /// histogram, the bounding box area, and the image dimensions.
    @Test func gridTopLeftLandsAtImageTopLeft() {
        var grid = SpriteGrid(side: 4)
        grid.set(.base, x: 0, y: 0)

        let image = grid.cgImage(palette: palette)!
        let want = expected(palette.base)

        let topLeft = pixel(image, x: 0, y: 0)
        #expect(topLeft.r == want.r)
        #expect(topLeft.g == want.g)
        #expect(topLeft.b == want.b)
        #expect(topLeft.a == 255)

        // And nothing leaked to the opposite corner, which is where a flip would
        // have put it.
        #expect(pixel(image, x: 0, y: 3).a == 0)
    }

    @Test func rowsAreNotTransposed() {
        // An asymmetric mark: distinguishing a transpose from a flip needs a cell
        // whose x and y differ.
        var grid = SpriteGrid(side: 4)
        grid.set(.accentA, x: 1, y: 3)

        let image = grid.cgImage(palette: palette)!
        #expect(pixel(image, x: 1, y: 3).a == 255)
        #expect(pixel(image, x: 3, y: 1).a == 0)
    }

    // MARK: - Dimensions

    @Test func imageIsOnePixelPerCell() {
        let image = SpriteGrid(side: 32).cgImage(palette: palette)
        #expect(image?.width == 32)
        #expect(image?.height == 32)
    }

    @Test func zeroSidedGridRasterizesToNothing() {
        #expect(SpriteGrid(side: 0).cgImage(palette: palette) == nil)
    }

    /// Interpolation here could not be undone by `PetLayer`'s `.nearest` filters —
    /// a smoothed source image stays smoothed — so the flag matters more than it
    /// looks.
    @Test func imageRefusesInterpolation() {
        let image = SpriteGrid(side: 8).cgImage(palette: palette)!
        #expect(image.shouldInterpolate == false)
    }

    /// An untagged context is read with the display's own profile, which rotates
    /// the hues the ramps were authored in. This is the assertion that keeps the
    /// palette work meaningful once it reaches a screen.
    @Test func imageIsTaggedSRGBNotDeviceDependent() {
        let image = SpriteGrid(side: 8).cgImage(palette: palette)!
        #expect(image.colorSpace?.name == CGColorSpace.sRGB)
    }

    // MARK: - Colour fidelity

    @Test func everyOpaqueIndexRasterizesToItsPaletteColour() {
        let opaque = PaletteIndex.allCases.filter { $0 != .transparent }
        var grid = SpriteGrid(side: opaque.count)
        for (column, index) in opaque.enumerated() {
            grid.set(index, x: column, y: 0)
        }

        let image = grid.cgImage(palette: palette)!
        for (column, index) in opaque.enumerated() {
            let want = expected(palette.color(at: index).rgb)
            let got = pixel(image, x: column, y: 0)
            #expect(got.r == want.r, "index \(index) red")
            #expect(got.g == want.g, "index \(index) green")
            #expect(got.b == want.b, "index \(index) blue")
            #expect(got.a == 255, "index \(index) must be fully opaque")
        }
    }

    @Test func transparentCellsStayFullyClear() {
        let image = SpriteGrid(side: 4).cgImage(palette: palette)!
        for y in 0..<4 {
            for x in 0..<4 {
                #expect(pixel(image, x: x, y: y).a == 0)
            }
        }
    }

    /// Rounding rather than truncating. On the darkest skins two adjacent ramp
    /// rungs are close enough that a downward bias of one level merges them, which
    /// destroys exactly the value separation the ramp exists to create.
    @Test func adjacentRampStepsStayDistinctAfterQuantization() {
        for skin in PetSkin.allCases {
            let skinPalette = MasterPalette.palette(for: skin)
            var grid = SpriteGrid(side: 4)
            let ramp = [PaletteIndex.shadow2, .shadow1, .base, .light]
            for (column, index) in ramp.enumerated() {
                grid.set(index, x: column, y: 0)
            }

            let image = grid.cgImage(palette: skinPalette)!
            let quantized = (0..<4).map { pixel(image, x: $0, y: 0) }
            for step in 1..<quantized.count {
                let previous = quantized[step - 1]
                let current = quantized[step]
                #expect(
                    previous != current,
                    "\(skin.rawValue): ramp steps \(step - 1) and \(step) quantized to the same bytes"
                )
            }
        }
    }

    /// Out-of-range bytes are what a corrupt or future-versioned sprite pack looks
    /// like. Rendering holes is recoverable; trapping is not.
    @Test func unknownIndexRendersAsAHoleNotACrash() {
        var grid = SpriteGrid(side: 2)
        grid[0, 0] = 250   // no such PaletteIndex

        let image = grid.cgImage(palette: palette)!
        #expect(pixel(image, x: 0, y: 0).a == 0)
    }

    // MARK: - Contact shadow

    @Test func shadowIsWiderThanItIsTallAndNarrowerThanTheSprite() {
        let image = ContactShadow.image(spriteCellsWide: 20, color: palette.castShadow)!
        #expect(image.width < 20)               // narrower than the body it sits under
        #expect(image.height < image.width)     // flat: light is overhead
    }

    /// Every drawn pixel carries the *same* alpha. A coverage-based edge would be a
    /// soft shadow, which reads as a web page rather than a sprite.
    @Test func shadowEdgeIsHardNotFeathered() {
        let image = ContactShadow.image(width: 15, height: 5, color: palette.castShadow)!
        let full = UInt8((MasterPalette.castShadowAlpha * 255).rounded())

        var drawn = 0
        for y in 0..<image.height {
            for x in 0..<image.width {
                let alpha = pixel(image, x: x, y: y).a
                #expect(alpha == 0 || alpha == full, "partial alpha \(alpha) at (\(x), \(y))")
                if alpha != 0 { drawn += 1 }
            }
        }
        #expect(drawn > 0, "the shadow drew nothing at all")
    }

    @Test func shadowFillsItsCentreAndClearsItsCorners() {
        let image = ContactShadow.image(width: 15, height: 5, color: palette.castShadow)!
        #expect(pixel(image, x: 7, y: 2).a != 0, "centre should be filled")
        #expect(pixel(image, x: 0, y: 0).a == 0, "corner should be clear")
        #expect(pixel(image, x: 14, y: 4).a == 0, "corner should be clear")
    }

    /// A sprite one cell wide still touches the ground, so it still needs a contact
    /// point. Rounding a tiny ellipse down to zero rows would drop it silently.
    @Test func verySmallSpriteStillGetsAShadow() {
        let image = ContactShadow.image(spriteCellsWide: 1, color: palette.castShadow)
        #expect(image != nil)
        #expect(image!.height >= 1)
    }

    @Test func degenerateShadowSizeIsRefused() {
        #expect(ContactShadow.image(width: 0, height: 4, color: palette.castShadow) == nil)
        #expect(ContactShadow.image(width: 4, height: 0, color: palette.castShadow) == nil)
    }
}
