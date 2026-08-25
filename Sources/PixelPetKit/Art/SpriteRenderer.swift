import CoreGraphics
import Foundation

/// The public face of the art pipeline: ask for a frame, get something drawable.
///
/// ```
/// SpriteComposer  →  SpriteGrid  →  cgImage(palette:)  →  CALayer.contents
///        (pure)        (indices)      (this file caches)
/// ```
///
/// Composition and rasterization are both pure functions of the key, which is the
/// property that makes caching them safe and golden-image testing possible. This
/// type exists to hold the cache and to bundle the three things a caller needs
/// together — the sprite, its contact shadow, and where its feet are — because
/// computing them separately would mean composing the same grid three times.
@MainActor
public final class SpriteRenderer {

    public static let shared = SpriteRenderer()

    /// Everything needed to place and draw one frame.
    public struct Frame: Sendable {
        /// The sprite, one image pixel per grid cell. Scale it with a `.nearest`
        /// filter; see `SpriteGrid.cgImage(palette:)` for why it is not pre-scaled.
        public let sprite: CGImage
        /// The ground ellipse, sized from this pose's drawn width. `nil` when the
        /// pose is empty.
        public let shadow: CGImage?
        /// Empty cells between the lowest drawn cell and the bottom of the grid.
        /// Multiply by the cell size to get points.
        public let footInsetCells: Int
        /// Cells from the leftmost to the rightmost drawn cell, inclusive.
        public let drawnWidthCells: Int
        /// Grid cells across. Callers derive cell size as `renderedSide / gridSide`.
        public let gridSide: Int
        /// Per-cell opacity, row-major, top-left origin — the same layout as the grid.
        ///
        /// Carried here so the app shell can build its per-pixel hit mask without
        /// re-reading the rasterized image: the answer is already known one step
        /// earlier, as a byte-per-cell comparison, and it is computed once per cached
        /// frame instead of once per mouse event.
        public let opaqueCells: [Bool]
    }

    /// What a cached frame is keyed on. Everything that changes the pixels, and
    /// nothing that does not — the rendered *size* is deliberately absent, because
    /// rasterization is 1:1 and scaling happens in the compositor.
    private struct Key: Hashable {
        let skin: PetSkin
        let state: PetState
        let frame: Int
        let blink: Bool
    }

    /// Bounded so a long-running pet cannot grow its cache without limit, and large
    /// enough to hold every frame it will actually ask for.
    ///
    /// The whole key space is 7 skins × 13 states × 8 frames × 2 blink states =
    /// 1,456 entries, but one *session* only ever touches the skin the user picked:
    /// 13 × 8 × 2 = 208. 512 holds that with room for a couple of skin switches, at
    /// 4 KB per 32×32 RGBA frame — about 2 MB fully populated, against a 60 MB
    /// resident budget.
    private static let capacity = 512

    private let composer = SpriteComposer()
    private var cache: [Key: Frame] = [:]
    /// Insertion/access order, oldest first. An array is the right structure at this
    /// size: 512 entries makes the linear `firstIndex` cheaper in practice than the
    /// allocation churn of a linked list, and eviction happens at most once per new
    /// frame rather than per lookup.
    private var recency: [Key] = []

    /// Palettes are cached separately from frames because the ramp arithmetic (HSB
    /// round-trips per step) is the expensive part and there are only seven of them,
    /// while prop colors are a three-value substitution on top.
    private var palettes: [PetSkin: Palette] = [:]

    public init() {}

    // MARK: - Rendering

    public func frame(
        skin: PetSkin,
        state: PetState,
        frame frameIndex: Int,
        blink: Bool = false
    ) -> Frame? {
        let key = Key(skin: skin, state: state, frame: frameIndex, blink: blink)

        if let hit = cache[key] {
            touch(key)
            return hit
        }

        guard let built = build(key) else { return nil }
        insert(built, for: key)
        return built
    }

    /// Rasterize every frame this skin can show, so the first walk cycle does not
    /// hitch while the pet is already moving.
    ///
    /// Cheap enough to do synchronously at launch — 208 frames of 32×32 — but the
    /// caller decides, because it is still work and `PowerPolicy` may have reasons
    /// not to do it yet.
    public func warm(skin: PetSkin) {
        for state in PetState.allCases {
            for frameIndex in 0..<8 {
                for blink in [false, true] {
                    _ = frame(skin: skin, state: state, frame: frameIndex, blink: blink)
                }
            }
        }
    }

    public func palette(for skin: PetSkin) -> Palette {
        if let cached = palettes[skin] { return cached }
        let built = MasterPalette.palette(for: skin)
        palettes[skin] = built
        return built
    }

    // MARK: - Internals

    private func build(_ key: Key) -> Frame? {
        let grid = composer.compose(
            skin: key.skin,
            state: key.state,
            frame: key.frame,
            blink: key.blink
        )

        // Prop colors are per-state, so they are layered onto the cached skin palette
        // rather than baked into it.
        let paletteForFrame = palette(for: key.skin)
            .withProps(.forState(key.state, species: key.skin.species))

        guard let sprite = grid.cgImage(palette: paletteForFrame) else { return nil }

        // Sized from the *pose's* drawn width, not the grid side: a sitting loaf is
        // much narrower than a stretch, and a shadow scaled to the grid would
        // visibly overhang it.
        let box = grid.boundingBox
        let drawnWidth = box.map { $0.maxX - $0.minX + 1 } ?? 0
        let shadow = drawnWidth > 0
            ? ContactShadow.image(spriteCellsWide: drawnWidth, color: paletteForFrame.castShadow)
            : nil

        return Frame(
            sprite: sprite,
            shadow: shadow,
            footInsetCells: grid.footInsetCells,
            drawnWidthCells: drawnWidth,
            gridSide: grid.side,
            opaqueCells: grid.cells.map { $0 != PaletteIndex.transparent.rawValue }
        )
    }

    private func insert(_ frame: Frame, for key: Key) {
        cache[key] = frame
        recency.append(key)
        while recency.count > Self.capacity {
            let evicted = recency.removeFirst()
            // Guard against evicting a key that was re-inserted: `touch` keeps
            // `recency` unique, so this is belt-and-braces rather than load-bearing.
            if !recency.contains(evicted) { cache.removeValue(forKey: evicted) }
        }
    }

    private func touch(_ key: Key) {
        guard let index = recency.firstIndex(of: key) else {
            recency.append(key)
            return
        }
        // Move to the back — most recently used.
        recency.remove(at: index)
        recency.append(key)
    }

    // MARK: - Diagnostics

    /// Live entry count, for tests and for a future settings-window diagnostic.
    public var cachedFrameCount: Int { cache.count }

    public func clearCache() {
        cache.removeAll()
        recency.removeAll()
    }
}
