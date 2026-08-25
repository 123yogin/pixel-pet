import Foundation

// MARK: - Palette index

/// A cell's meaning, resolved to a color only at rasterization.
///
/// The raw values are part of the format: sprite packs and golden-image fixtures
/// store these numbers, so cases may be appended but never renumbered.
///
/// There is deliberately no `castShadow` case. The contact shadow is translucent
/// (RENDERING.md §4.5) and grid cells are opaque indices, so the shadow is its own
/// layer at z = 0, composited with `palette.castShadow` at rasterization. Keeping it
/// out of the index space also keeps `silhouette()` honest — a pet's shadow is not
/// part of its silhouette.
public enum PaletteIndex: UInt8, CaseIterable, Sendable {
    case transparent = 0
    case ink
    case shadow2
    case shadow1
    case base
    case light
    case accentA
    case accentB
    case rim
    case glint

    // Props — the yarn ball, the melon slice, the crab. Three slots, because no
    // prop in the repertoire uses more than three colors, and they are deliberately
    // *unordered* (not dark/mid/light): a melon needs a green rind, a red flesh and
    // a near-black seed, which is three hues rather than three values of one. Each
    // prop declares what goes in each slot via `PropColors`.
    //
    // These live in the sprite's own index space rather than on a separate layer
    // because a cat holding a yarn ball is one sprite — splitting it would mean a
    // second grid, a second rasterization and a second cache key for something that
    // never moves independently of the paws holding it.
    case propA
    case propB
    case propC
}

public extension Palette {
    /// Resolve a cell index to a color. The one place indices become pixels.
    func color(at index: PaletteIndex) -> RGBA {
        switch index {
        case .transparent: return .clear
        case .ink:         return RGBA(ink)
        case .shadow2:     return RGBA(shadow2)
        case .shadow1:     return RGBA(shadow1)
        case .base:        return RGBA(base)
        case .light:       return RGBA(light)
        case .accentA:     return RGBA(accentA)
        case .accentB:     return RGBA(accentB)
        case .rim:         return RGBA(rim)
        case .glint:       return RGBA(glint)
        case .propA:       return RGBA(props.a)
        case .propB:       return RGBA(props.b)
        case .propC:       return RGBA(props.c)
        }
    }

    /// Resolve a raw cell value. Anything outside the defined index space is treated
    /// as transparent rather than trapping — a corrupt imported sprite pack should
    /// render with holes, not crash the pet.
    func color(atRawIndex raw: UInt8) -> RGBA {
        color(at: PaletteIndex(rawValue: raw) ?? .transparent)
    }
}

// MARK: - SpriteGrid

/// A square buffer of palette indices — the format every sprite is authored,
/// composed, and tested in.
///
/// **Indices, not colors** (RENDERING.md §2.1). Three reasons:
///
/// 1. **Layer compositing becomes an integer operation.** `overlay` is a byte copy
///    with a zero check — no blending, no color space, no rounding. Ears, tail, and
///    eyes can each carry their own clock without multiplying the frame count.
/// 2. **Palette swaps are a lookup-table change with no redraw.** Every skin,
///    and later Catppuccin/Gruvbox recolors, all share one set of grids.
/// 3. **Golden-image tests can diff grids directly**, which produces a readable
///    failure — "cell (12, 30) is `light`, expected `shadow1`" — instead of a
///    pixel-difference blob nobody can review.
///
/// Coordinates are **top-left origin, y down**. The single flip to AppKit's
/// bottom-left coordinate space happens once, at rasterization, so artists (and the
/// artist code) never think about it. Every y in this type counts downward from the
/// top row.
public struct SpriteGrid: Sendable, Equatable {
    /// 48×48. See ADR-0003 for why not 64: 48 divides into integer point scales that
    /// land on whole device pixels at both 1× and 2×.
    public static let defaultSide = 48

    public let side: Int

    /// Row-major, `side * side` entries. 0 = transparent; 1...n = palette index.
    public private(set) var cells: [UInt8]

    /// An empty (fully transparent) grid.
    public init(side: Int = SpriteGrid.defaultSide) {
        let clamped = max(side, 0)
        self.side = clamped
        self.cells = [UInt8](repeating: 0, count: clamped * clamped)
    }

    /// Adopt an existing buffer — for decoded sprite packs and test fixtures.
    /// Returns `nil` on a length mismatch rather than trusting the caller's arithmetic.
    public init?(side: Int, cells: [UInt8]) {
        guard side >= 0, cells.count == side * side else { return nil }
        self.side = side
        self.cells = cells
    }

    // MARK: Access

    /// Bounds-safe by design: out-of-range reads return 0 (transparent) and
    /// out-of-range writes are dropped.
    ///
    /// Artist code draws ears and tails that legitimately overhang the grid during a
    /// stretch or a fall, and every one of those would otherwise need a guard at the
    /// call site. Clipping here means the drawing code reads like drawing rather than
    /// like bounds checking, and a one-off-by-one in a pose never crashes the pet.
    public subscript(x: Int, y: Int) -> UInt8 {
        get {
            guard contains(x: x, y: y) else { return 0 }
            return cells[y * side + x]
        }
        set {
            guard contains(x: x, y: y) else { return }
            cells[y * side + x] = newValue
        }
    }

    /// The enum form, which is what artist code should read.
    ///
    /// A named accessor rather than a second subscript overloaded on return type:
    /// `grid[3, 4]` with two candidate types is ambiguous wherever the context does
    /// not pin one down, and that ambiguity would surface as an error in *callers*
    /// rather than here.
    public func index(x: Int, y: Int) -> PaletteIndex {
        PaletteIndex(rawValue: self[x, y]) ?? .transparent
    }

    public mutating func set(_ index: PaletteIndex, x: Int, y: Int) {
        self[x, y] = index.rawValue
    }

    public func contains(x: Int, y: Int) -> Bool {
        x >= 0 && y >= 0 && x < side && y < side
    }

    // MARK: Drawing

    /// Fill an axis-aligned rectangle, clipped to the grid.
    /// Negative or zero extents draw nothing rather than wrapping.
    public mutating func fill(x: Int, y: Int, width: Int, height: Int, index: UInt8) {
        guard width > 0, height > 0 else { return }
        let x0 = max(x, 0), y0 = max(y, 0)
        let x1 = min(x + width, side), y1 = min(y + height, side)
        guard x0 < x1, y0 < y1 else { return }

        for row in y0..<y1 {
            let start = row * side
            for column in x0..<x1 {
                cells[start + column] = index
            }
        }
    }

    public mutating func fill(x: Int, y: Int, width: Int, height: Int, index: PaletteIndex) {
        fill(x: x, y: y, width: width, height: height, index: index.rawValue)
    }

    /// Composite another grid over this one at an offset, honoring transparency.
    ///
    /// Transparent cells in `other` leave this grid untouched — that is what makes
    /// layer order meaningful and what lets an eye layer be a 3×2 grid rather than a
    /// full-size sheet with a hole in it. Cells landing outside the bounds are clipped.
    public mutating func overlay(_ other: SpriteGrid, dx: Int, dy: Int) {
        guard other.side > 0 else { return }
        for sourceY in 0..<other.side {
            let targetY = sourceY + dy
            guard targetY >= 0, targetY < side else { continue }
            let sourceRow = sourceY * other.side
            let targetRow = targetY * side
            for sourceX in 0..<other.side {
                let value = other.cells[sourceRow + sourceX]
                guard value != PaletteIndex.transparent.rawValue else { continue }
                let targetX = sourceX + dx
                guard targetX >= 0, targetX < side else { continue }
                cells[targetRow + targetX] = value
            }
        }
    }

    // MARK: Transforms

    /// Flip in place about the vertical axis.
    ///
    /// Named to match the shape sheet in RENDERING.md §2.1 rather than Swift's usual
    /// mutating/non-mutating pairing; `mirroredHorizontally()` is the value-returning
    /// form. Walking left is the walking-right grid mirrored, which halves the art.
    /// Note that a mirrored sprite also mirrors the light direction, so anything with
    /// a hard lit plane — the rim, the glint — is re-applied after the flip by the
    /// composer, not carried through it.
    public mutating func mirrored() {
        guard side > 1 else { return }
        for y in 0..<side {
            let row = y * side
            var left = 0
            var right = side - 1
            while left < right {
                cells.swapAt(row + left, row + right)
                left += 1
                right -= 1
            }
        }
    }

    /// Wrap the drawn shape in a one-cell outline: `ink` everywhere, `rim` along the
    /// top edge.
    ///
    /// This is the "halo outline" of docs/RENDERING.md §4 — the single change that
    /// makes a sprite legible against an unknown wallpaper. Without it the pet's
    /// edge colour competes with whatever is behind it, and on a busy photo
    /// background the silhouette simply dissolves. `ink` is a hue-shifted near-black
    /// shared by every skin, so the outline reads as the last rung of the ramp
    /// rather than as a black sticker.
    ///
    /// The `rim` cells are what stop that outline from looking like a cartoon
    /// keyline. A cell is given the lit rim when the body sits *below* it — i.e.
    /// when it is on a top-facing edge — because the light in this art is directly
    /// overhead, the same direction `light` and `ContactShadow.aspect` assume.
    /// Consistency between those three is what makes the pet feel lit rather than
    /// merely outlined.
    ///
    /// Runs **after** any mirroring. A mirrored sprite has a mirrored light
    /// direction, so applying the rim before a flip would put the lit edge
    /// underneath — see the note on `mirrored()`.
    ///
    /// Cells that would fall outside the grid are clipped by `fill`'s bounds check,
    /// so art drawn flush to an edge loses its outline on that edge rather than
    /// wrapping around to the far side.
    /// `minimumComponentArea` keeps the outline off detached specks.
    ///
    /// An outline is a *silhouette* device: it exists so the figure separates from the
    /// wallpaper. Ringing a 4-cell decoration — the octopus's sleepy bubbles, a
    /// future dust puff or particle — turns it into a 12-cell blob, tripling the
    /// visual weight of something that was drawn to be barely there. The bubbles were
    /// the case that surfaced this: outlined, they read as a solid stick-and-ball
    /// stuck to the mantle rather than as two faint bubbles drifting off.
    ///
    /// So components smaller than this are left bare. The default of 6 cells is set
    /// just above the largest decoration in the current art (a 2×2 bubble is 4) and
    /// far below the smallest thing that is genuinely part of a body — an ear is
    /// attached to the head, so it is part of the head's component and is never
    /// measured separately.
    public func silhouetted(
        outline: PaletteIndex = .ink,
        rim: PaletteIndex = .rim,
        minimumComponentArea: Int = 6
    ) -> SpriteGrid {
        var result = self
        let componentArea = drawnComponentAreas()

        /// The row below the lowest drawn cell. Nothing may be outlined there.
        ///
        /// docs/RENDERING.md §4 item 4: *no outline pixel on the ground-contact row —
        /// a dark line under a grounded shape makes it look like it is floating.* The
        /// contact shadow is what grounds the sprite instead (item 5), and it is drawn
        /// on its own layer beneath. Without this the feet get a 1 px ink shelf and the
        /// whole pet reads as hovering a pixel above every ledge it stands on.
        let groundRow = boundingBox.map { $0.maxY + 1 }

        /// Whether the drawn cell at this position belongs to a shape big enough to
        /// deserve a silhouette.
        func isSubstantial(_ x: Int, _ y: Int) -> Bool {
            guard contains(x: x, y: y) else { return false }
            let area = componentArea[y * side + x]
            return area > 0 && area >= minimumComponentArea
        }

        for y in 0..<side {
            for x in 0..<side {
                // Only empty cells become outline; the body is never overwritten.
                guard self[x, y] == PaletteIndex.transparent.rawValue else { continue }
                // …and never the ground-contact row.
                if let groundRow, y >= groundRow { continue }

                // Reading from `self` throughout, writing only to `result`: an
                // outline cell must never seed further outline cells, or a single
                // pass would flood the grid outward.
                let ink = outline.rawValue
                func drawn(_ dx: Int, _ dy: Int) -> Bool {
                    isSubstantial(x + dx, y + dy)
                }
                /// An edge the art has already outlined for itself.
                func alreadyOutlined(_ dx: Int, _ dy: Int) -> Bool {
                    self[x + dx, y + dy] == ink
                }

                if drawn(0, 1) {
                    // Body directly below, so this is a top-facing edge and it gets
                    // the lit rim — including when the cell below is itself `ink`.
                    // That stacking is the intent: the rim is a lit highlight sitting
                    // *on* the dark silhouette, not a replacement for it.
                    result[x, y] = rim.rawValue
                } else if (drawn(0, -1) && !alreadyOutlined(0, -1))
                    || (drawn(-1, 0) && !alreadyOutlined(-1, 0))
                    || (drawn(1, 0) && !alreadyOutlined(1, 0)) {
                    // A raw body edge the art left unoutlined — give it the
                    // silhouette. Skipping edges that are already `ink` is what keeps
                    // the outline one cell thick: the ported v1 art draws its own
                    // outline on most of the body, and adding a second ring around
                    // that would render as a 6 pt keyline at the shipping size.
                    result[x, y] = ink
                }
            }
        }

        return result
    }

    /// For each cell, the size of the drawn shape it belongs to. Empty cells report 0.
    ///
    /// Four-connected, matching `silhouetted`'s orthogonal-only neighbour test — a
    /// shape joined to the body only diagonally does not get an outline from it, so it
    /// must not inherit its area either.
    ///
    /// An explicit stack rather than recursion: a full grid is one component of
    /// `side * side` cells, and at 48×48 that is 2,304 frames of recursion for a
    /// sprite that happens to be solid.
    private func drawnComponentAreas() -> [Int] {
        var areas = [Int](repeating: 0, count: cells.count)
        var visited = [Bool](repeating: false, count: cells.count)
        var stack: [Int] = []

        for start in 0..<cells.count {
            guard !visited[start], cells[start] != PaletteIndex.transparent.rawValue else { continue }

            // Collect the component, then write its size back to every member — the
            // area is not known until the whole component has been walked.
            var members: [Int] = []
            visited[start] = true
            stack.append(start)

            while let current = stack.popLast() {
                members.append(current)
                let x = current % side
                let y = current / side

                for (dx, dy) in [(0, -1), (0, 1), (-1, 0), (1, 0)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, ny >= 0, nx < side, ny < side else { continue }
                    let neighbour = ny * side + nx
                    guard !visited[neighbour],
                          cells[neighbour] != PaletteIndex.transparent.rawValue else { continue }
                    visited[neighbour] = true
                    stack.append(neighbour)
                }
            }

            for member in members { areas[member] = members.count }
        }

        return areas
    }

    public func mirroredHorizontally() -> SpriteGrid {
        var copy = self
        copy.mirrored()
        return copy
    }

    /// Every non-transparent cell becomes `ink`.
    ///
    /// Two jobs. It is the input to the §8 legibility check — read the sprite as a
    /// solid fill and see whether the animal is still nameable, because no amount of
    /// shading rescues a silhouette that isn't. And it is the source for the menu-bar
    /// template glyph, which AppKit renders as a single-color mask anyway.
    public func silhouette() -> SpriteGrid {
        var result = self
        for index in result.cells.indices where result.cells[index] != PaletteIndex.transparent.rawValue {
            result.cells[index] = PaletteIndex.ink.rawValue
        }
        return result
    }

    // MARK: Measurement

    public var isEmpty: Bool {
        cells.allSatisfy { $0 == PaletteIndex.transparent.rawValue }
    }

    /// The tight bounds of the drawn cells, or `nil` when nothing is drawn.
    /// Inclusive on all four sides.
    public var boundingBox: (minX: Int, minY: Int, maxX: Int, maxY: Int)? {
        var minX = side, minY = side, maxX = -1, maxY = -1
        for y in 0..<side {
            let row = y * side
            for x in 0..<side where cells[row + x] != PaletteIndex.transparent.rawValue {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= 0 else { return nil }
        return (minX, minY, maxX, maxY)
    }

    /// Empty rows between the lowest drawn cell and the bottom of the grid.
    ///
    /// This is how far the pet must be pushed down to stand on a ledge rather than
    /// hover above it. v1 answered the same question by rendering to an
    /// `NSBitmapImageRep` and scanning it with `colorAt(x:y:)` — correct, but slow
    /// enough that it needed a cache, and it went through a TIFF representation to
    /// get there. Here it is an integer scan of the buffer we already have, before
    /// rasterization, and it stays correct for imported sprite packs because packs
    /// decode into a `SpriteGrid` too.
    ///
    /// Convert to points at the call site: `CGFloat(cells) * (renderedSide / 48)`.
    /// An empty grid reports the full side — every row is empty, and no caller should
    /// be planting an empty sprite on a ledge anyway.
    public var footInsetCells: Int {
        guard let box = boundingBox else { return side }
        return side - 1 - box.maxY
    }
}
