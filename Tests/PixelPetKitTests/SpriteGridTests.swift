import Testing

@testable import PixelPetKit

/// `SpriteGrid` is the format every sprite is authored and composed in, so its edge
/// cases are the edge cases of all the art. The ones tested here are the ones that
/// would otherwise be discovered as a crash or a one-pixel drift in a running pet:
/// overhanging limbs writing out of bounds, a layer's transparency erasing what it
/// was supposed to sit on top of, and the foot inset that decides whether the pet
/// stands on a window ledge or hovers a pixel above it.
@Suite struct SpriteGridTests {

    // MARK: - Fixtures

    /// A small grid keeps expectations readable — every assertion below is about
    /// indices and bounds, none of it about being 48 wide.
    private static func grid(_ side: Int = 8) -> SpriteGrid {
        SpriteGrid(side: side)
    }

    /// An L-shape: asymmetric horizontally and vertically, so mirroring and bounding
    /// boxes can't accidentally pass on a symmetric fixture.
    private static func lShape() -> SpriteGrid {
        var g = grid()
        g.fill(x: 1, y: 2, width: 1, height: 3, index: PaletteIndex.base)
        g.fill(x: 1, y: 4, width: 3, height: 1, index: PaletteIndex.light)
        return g
    }

    // MARK: - Access

    /// **Proves: the grid clips instead of trapping.**
    ///
    /// Artist code draws ears and tails that legitimately overhang during a stretch or
    /// a fall. If every one of those needed a bounds guard at the call site, the
    /// drawing code would be mostly bounds guards — and the one place someone forgot
    /// would crash the pet in front of a user.
    @Test func subscriptIsBoundsSafe() {
        var g = Self.grid()

        #expect(g[-1, 0] == 0)
        #expect(g[0, -1] == 0)
        #expect(g[8, 0] == 0)
        #expect(g[0, 8] == 0)
        #expect(g[999, 999] == 0)

        // Out-of-range writes are dropped, not wrapped into a neighbouring row —
        // wrapping is the failure mode that produces a mysterious pixel on the far
        // side of the sprite.
        g[-1, 3] = PaletteIndex.ink.rawValue
        g[8, 3] = PaletteIndex.ink.rawValue
        g[3, -1] = PaletteIndex.ink.rawValue
        g[3, 8] = PaletteIndex.ink.rawValue
        #expect(g.isEmpty, "an out-of-range write landed somewhere in the grid")

        g[3, 4] = PaletteIndex.base.rawValue
        #expect(g[3, 4] == PaletteIndex.base.rawValue)
        #expect(g.index(x: 3, y: 4) == .base)

        // y is measured downward from the top row (RENDERING.md §2.1). Row-major
        // layout means y=1, x=0 is the (side)th entry.
        #expect(g.cells[4 * 8 + 3] == PaletteIndex.base.rawValue)
    }

    /// **Proves: an unknown raw value degrades to transparent.**
    /// Imported sprite packs are untrusted input; a bad index should render a hole,
    /// not take down the app.
    @Test func unknownIndexReadsAsTransparent() {
        var g = Self.grid()
        g[2, 2] = 200
        #expect(g.index(x: 2, y: 2) == .transparent)
        #expect(MasterPalette.palette(for: .orangeCat).color(atRawIndex: 200) == .clear)
    }

    // MARK: - Drawing

    /// **Proves: fill covers exactly its rectangle, and clips at the edges.**
    /// An off-by-one here is a one-pixel seam in every sprite that uses it.
    @Test func fillCoversExactlyItsRect() {
        var g = Self.grid()
        g.fill(x: 2, y: 3, width: 3, height: 2, index: PaletteIndex.base)

        for y in 0..<8 {
            for x in 0..<8 {
                let inside = (2...4).contains(x) && (3...4).contains(y)
                #expect(
                    g[x, y] == (inside ? PaletteIndex.base.rawValue : 0),
                    "cell (\(x), \(y)) is \(g[x, y])"
                )
            }
        }

        // Degenerate extents draw nothing rather than wrapping to a full row.
        var empty = Self.grid()
        empty.fill(x: 0, y: 0, width: 0, height: 5, index: PaletteIndex.ink)
        empty.fill(x: 0, y: 0, width: 5, height: -2, index: PaletteIndex.ink)
        #expect(empty.isEmpty)

        // A rect straddling the edge is clipped, not rejected wholesale.
        var clipped = Self.grid()
        clipped.fill(x: 6, y: 6, width: 10, height: 10, index: PaletteIndex.ink)
        #expect(clipped.boundingBox.map { [$0.minX, $0.minY, $0.maxX, $0.maxY] } == [6, 6, 7, 7])
    }

    // MARK: - Compositing

    /// **Proves: transparency is honored, which is the whole point of layers.**
    ///
    /// If an overlay wrote its zeros, an eye layer would punch a hole in the head it
    /// sits on and every layer would need to be a full-size sheet. This one behavior
    /// is what makes the §5 decomposition — head, ears, tail, eyes on independent
    /// clocks — cost a phase parameter instead of a combinatorial frame explosion.
    @Test func overlayHonorsTransparency() {
        var background = Self.grid()
        background.fill(x: 0, y: 0, width: 8, height: 8, index: PaletteIndex.base)

        var sprite = SpriteGrid(side: 2)
        sprite[0, 0] = PaletteIndex.glint.rawValue
        // sprite[1, 0], [0, 1] and [1, 1] stay transparent.

        background.overlay(sprite, dx: 3, dy: 3)

        #expect(background[3, 3] == PaletteIndex.glint.rawValue, "the opaque cell did not land")
        #expect(background[4, 3] == PaletteIndex.base.rawValue, "a transparent cell erased the layer beneath it")
        #expect(background[3, 4] == PaletteIndex.base.rawValue)
        #expect(background[4, 4] == PaletteIndex.base.rawValue)
    }

    /// **Proves: an overlay hanging off the edge clips instead of wrapping.**
    /// The tail overhangs on half the walk frames; wrapping would put its tip on the
    /// pet's face.
    @Test func overlayClipsAtTheEdges() {
        var target = Self.grid()
        var stamp = SpriteGrid(side: 3)
        stamp.fill(x: 0, y: 0, width: 3, height: 3, index: PaletteIndex.ink)

        target.overlay(stamp, dx: -2, dy: -2)
        #expect(target[0, 0] == PaletteIndex.ink.rawValue)
        #expect(target.boundingBox.map { [$0.minX, $0.minY, $0.maxX, $0.maxY] } == [0, 0, 0, 0])

        var far = Self.grid()
        far.overlay(stamp, dx: 20, dy: 20)
        #expect(far.isEmpty, "an entirely off-grid overlay wrote something")
    }

    // MARK: - Transforms

    /// **Proves: mirroring is an involution.**
    ///
    /// Walking left is the walking-right grid mirrored, so this halves the art. If the
    /// flip were not exactly self-inverse, a pet that turned around twice would come
    /// back subtly different — the kind of drift that is invisible in a single frame
    /// and obvious after a minute of watching.
    @Test func mirroringIsAnInvolution() {
        let original = Self.lShape()

        var twice = original
        twice.mirrored()
        twice.mirrored()
        #expect(twice == original)

        #expect(original.mirroredHorizontally().mirroredHorizontally() == original)

        // And it genuinely flips: the L-shape is asymmetric, so a no-op would pass the
        // involution check above while doing nothing at all.
        let flipped = original.mirroredHorizontally()
        #expect(flipped != original, "mirroring an asymmetric shape changed nothing")

        for y in 0..<original.side {
            for x in 0..<original.side {
                #expect(flipped[x, y] == original[original.side - 1 - x, y])
            }
        }

        // Rows are independent — a mirror must not move anything vertically.
        #expect(flipped.boundingBox?.minY == original.boundingBox?.minY)
        #expect(flipped.boundingBox?.maxY == original.boundingBox?.maxY)

        // Degenerate sides are a no-op rather than an index crash.
        var single = SpriteGrid(side: 1)
        single[0, 0] = PaletteIndex.ink.rawValue
        single.mirrored()
        #expect(single[0, 0] == PaletteIndex.ink.rawValue)
    }

    /// **Proves: `silhouette` preserves shape and flattens only color.**
    ///
    /// It is the input to the §8 read-it-as-a-solid-fill check, so if it altered the
    /// shape it would be testing the wrong thing — and it is also the menu-bar template
    /// glyph, which AppKit renders as a single-color mask.
    @Test func silhouettePreservesShape() {
        let original = Self.lShape()
        let solid = original.silhouette()

        #expect(solid.side == original.side)
        #expect(solid.boundingBox.map { [$0.minX, $0.minY, $0.maxX, $0.maxY] }
                == original.boundingBox.map { [$0.minX, $0.minY, $0.maxX, $0.maxY] })
        #expect(solid.footInsetCells == original.footInsetCells)

        for y in 0..<original.side {
            for x in 0..<original.side {
                let wasDrawn = original[x, y] != 0
                #expect(solid[x, y] == (wasDrawn ? PaletteIndex.ink.rawValue : 0))
            }
        }

        // Multi-color input, single-color output — the point of the operation.
        #expect(Set(original.cells).count > 2)
        #expect(Set(solid.cells) == [0, PaletteIndex.ink.rawValue])

        // Idempotent: silhouetting a silhouette is the same silhouette.
        #expect(solid.silhouette() == solid)
    }

    // MARK: - Measurement

    /// **Proves: the foot inset is the integer distance from the lowest drawn cell to
    /// the bottom row.**
    ///
    /// This is what plants the pet on a window ledge. One cell too many and it hovers;
    /// one too few and its feet are buried in the title bar. v1 computed the same
    /// number by rendering to a bitmap and scanning it through a TIFF representation;
    /// this is the same answer, from the buffer we already have.
    @Test func footInsetCountsEmptyRowsBelowTheSprite() {
        var g = Self.grid()

        // Lowest drawn row is y = 5 in an 8-row grid, so rows 6 and 7 are empty.
        g.fill(x: 2, y: 1, width: 3, height: 5, index: PaletteIndex.base)
        #expect(g.footInsetCells == 2)

        // A single cell on the bottom row leaves no inset at all.
        var grounded = Self.grid()
        grounded[0, 7] = PaletteIndex.ink.rawValue
        #expect(grounded.footInsetCells == 0)

        // Only the lowest cell matters, not how much is drawn above it.
        var oneToe = Self.grid()
        oneToe.fill(x: 0, y: 0, width: 8, height: 3, index: PaletteIndex.base)
        oneToe[4, 6] = PaletteIndex.ink.rawValue
        #expect(oneToe.footInsetCells == 1)

        // An empty grid reports the full side: every row is empty.
        #expect(Self.grid().footInsetCells == 8)
        #expect(Self.grid().isEmpty)
    }

    /// **Proves: the bounding box is tight and inclusive, and absent when nothing is drawn.**
    /// The composer uses it to place layers relative to each other; an exclusive or
    /// off-by-one box would shift every attached part by a pixel.
    @Test func boundingBoxIsTightAndInclusive() {
        #expect(Self.grid().boundingBox == nil, "an empty grid must have no bounding box")

        var g = Self.grid()
        g[2, 3] = PaletteIndex.base.rawValue
        var box = g.boundingBox
        #expect(box?.minX == 2 && box?.maxX == 2 && box?.minY == 3 && box?.maxY == 3,
                "a single cell must produce a 1×1 inclusive box")

        g[5, 6] = PaletteIndex.light.rawValue
        box = g.boundingBox
        #expect(box?.minX == 2 && box?.maxX == 5 && box?.minY == 3 && box?.maxY == 6)

        // The L-shape's arm extends the box in x without extending it in y.
        let l = Self.lShape()
        let lBox = l.boundingBox
        #expect(lBox?.minX == 1 && lBox?.maxX == 3 && lBox?.minY == 2 && lBox?.maxY == 4)
    }

    // MARK: - Construction

    @Test func defaultGridIsFortyEightSquareAndEmpty() {
        let g = SpriteGrid()
        #expect(SpriteGrid.defaultSide == 48)
        #expect(g.side == 48)
        #expect(g.cells.count == 48 * 48)
        #expect(g.isEmpty)
        #expect(g.boundingBox == nil)
    }

    /// **Proves: a buffer of the wrong length is rejected at the door.**
    /// Sprite packs are decoded into this type, and a length mismatch that survives
    /// construction becomes an out-of-bounds read somewhere far from the cause.
    @Test func adoptedBuffersMustMatchTheirSide() {
        #expect(SpriteGrid(side: 2, cells: [1, 2, 3, 4]) != nil)
        #expect(SpriteGrid(side: 2, cells: [1, 2, 3]) == nil)
        #expect(SpriteGrid(side: 2, cells: []) == nil)

        let adopted = SpriteGrid(side: 2, cells: [0, 1, 2, 3])
        #expect(adopted?[0, 1] == 2, "row-major ordering: entry 2 is x=0, y=1")
    }

    // MARK: - Grid + palette

    /// **Proves: indices and palettes compose, and index 0 is genuinely nothing.**
    /// Transparent has to resolve to zero alpha rather than to a color, or every
    /// sprite renders inside a rectangle of its own background.
    @Test func paletteResolvesEveryIndex() {
        let palette = MasterPalette.palette(for: .violetOctopus)

        #expect(palette.color(at: .transparent) == .clear)
        #expect(palette.color(at: .transparent).alpha == 0)
        #expect(palette.color(at: .ink) == RGBA(palette.ink))
        #expect(palette.color(at: .glint) == RGBA(palette.glint))
        #expect(palette.color(at: .rim) == RGBA(palette.rim))

        // Every non-transparent index resolves to an opaque color — the property that
        // lets a grid be diffed as indices and still be trusted to rasterize to
        // visible pixels.
        let opaque = PaletteIndex.allCases.filter { $0 != .transparent }
        #expect(opaque.count == 12)
        for index in opaque {
            #expect(palette.color(at: index).alpha == 1, "\(index) is not opaque")
        }

        // The nine *skin* roles must additionally be distinct from one another: two
        // ramp steps that resolve to the same color would make the grid diff lie
        // about what a sprite looks like.
        //
        // The three prop slots are excluded on purpose. They are state-dependent
        // (`PropColors.forState`), not part of the skin, and they default to `ink` for
        // every state that draws no prop — so requiring them to be distinct would be
        // asserting that a cat with no yarn ball still has three unique yarn colors.
        let skinRoles = opaque.filter { ![.propA, .propB, .propC].contains($0) }
        #expect(skinRoles.count == 9)
        #expect(Set(skinRoles.map { palette.color(at: $0).rgb }).count == skinRoles.count)

        // Prop slots resolve to whatever the state loaded, and nothing else.
        let crab = PropColors.forState(.eating, species: .octopus)
        let loaded = palette.withProps(crab)
        #expect(loaded.color(at: .propA) == RGBA(crab.a))
        #expect(loaded.color(at: .propB) == RGBA(crab.b))
        #expect(loaded.color(at: .propC) == RGBA(crab.c))
        // Loading props must not disturb the skin's own ramp.
        #expect(loaded.color(at: .base) == palette.color(at: .base))

        // Raw values are part of the on-disk format for sprite packs and golden
        // fixtures: they may be appended to, never renumbered.
        #expect(PaletteIndex.transparent.rawValue == 0)
        #expect(PaletteIndex.ink.rawValue == 1)
        #expect(PaletteIndex.glint.rawValue == 9)
        #expect(PaletteIndex.propA.rawValue == 10)
        #expect(PaletteIndex.propB.rawValue == 11)
        #expect(PaletteIndex.propC.rawValue == 12)
    }
}
