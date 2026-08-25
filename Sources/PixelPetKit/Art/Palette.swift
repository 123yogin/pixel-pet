import Foundation

// MARK: - Color primitives

/// A linear-free sRGB triple in 0...1.
///
/// Deliberately not `CGColor`: palettes are built, compared, and tested in the
/// library target, which must not import AppKit outside `Platform/`. Conversion
/// to a device color happens once, at rasterization, where the sRGB color space
/// is tagged explicitly — see RENDERING.md §2.2 for why an untagged context
/// silently shifts a carefully-built hue ramp.
public struct RGB: Sendable, Equatable, Hashable {
    public let r: Double
    public let g: Double
    public let b: Double

    public init(r: Double, g: Double, b: Double) {
        // Clamping rather than trapping: ramp arithmetic routinely overshoots by a
        // hair, and a palette is not a place to crash a running pet.
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
    }

    /// `0xRRGGBB`. The literal form palettes are reviewed in — a designer can read
    /// a hex table, nobody reads a list of Doubles.
    public init(hex: UInt32) {
        self.init(
            r: Double((hex >> 16) & 0xFF) / 255,
            g: Double((hex >> 8) & 0xFF) / 255,
            b: Double(hex & 0xFF) / 255
        )
    }

    public var hex: UInt32 {
        func quantize(_ channel: Double) -> UInt32 {
            UInt32((min(max(channel, 0), 1) * 255).rounded())
        }
        return quantize(r) << 16 | quantize(g) << 8 | quantize(b)
    }

    /// `#RRGGBB`, for failure messages and documentation tables.
    public var hexString: String {
        String(format: "#%06X", hex)
    }

    /// Hue in degrees 0..<360, saturation and brightness in 0...1.
    ///
    /// HSB is the whole point of this type. The ramp rules in RENDERING.md §3.2 are
    /// stated in hue degrees and saturation/brightness points, so they are only
    /// *testable* if the code can get back to those numbers from a color. Without
    /// this, "shadows rotate cool" is a comment nobody can enforce.
    ///
    /// Achromatic colors report hue 0 and saturation 0 — hue is genuinely undefined
    /// there, so callers comparing hues must guard on saturation.
    public var hsb: (h: Double, s: Double, b: Double) {
        let maxC = max(r, g, b)
        let minC = min(r, g, b)
        let delta = maxC - minC

        var hue = 0.0
        if delta > 0 {
            if maxC == r {
                hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxC == g {
                hue = 60 * ((b - r) / delta + 2)
            } else {
                hue = 60 * ((r - g) / delta + 4)
            }
        }
        if hue < 0 { hue += 360 }

        return (hue, maxC == 0 ? 0 : delta / maxC, maxC)
    }

    /// Hue wraps; saturation and brightness clamp.
    public init(h: Double, s: Double, b: Double) {
        let hue = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        let sat = min(max(s, 0), 1)
        let bright = min(max(b, 0), 1)

        let chroma = bright * sat
        let secondary = chroma * (1 - abs((hue / 60).truncatingRemainder(dividingBy: 2) - 1))
        let offset = bright - chroma

        let rgb: (Double, Double, Double)
        switch hue {
        case ..<60:  rgb = (chroma, secondary, 0)
        case ..<120: rgb = (secondary, chroma, 0)
        case ..<180: rgb = (0, chroma, secondary)
        case ..<240: rgb = (0, secondary, chroma)
        case ..<300: rgb = (secondary, 0, chroma)
        default:     rgb = (chroma, 0, secondary)
        }

        self.init(r: rgb.0 + offset, g: rgb.1 + offset, b: rgb.2 + offset)
    }

    /// WCAG relative luminance — the "value" half of the value/hue split.
    ///
    /// RENDERING.md §4 closes with the rule this exists to serve: *design for value
    /// contrast, because hue relationships break against a photo wallpaper and value
    /// relationships mostly don't.* Perceived brightness is not HSB's `b` (which is
    /// just the max channel, so pure blue and pure yellow both score 1.0); it is this.
    public var relativeLuminance: Double {
        func linearize(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }

    /// Straight-line distance in RGB space. Crude perceptually, but exactly right for
    /// the question it is asked: *are these two palette roles actually different colors,
    /// or did an edit quietly collapse two rungs into one?*
    public func distance(to other: RGB) -> Double {
        let dr = r - other.r, dg = g - other.g, db = b - other.b
        return (dr * dr + dg * dg + db * db).squareRoot()
    }
}

/// An `RGB` plus straight (non-premultiplied) alpha.
///
/// Only two things in the palette are translucent — the contact shadow and the
/// transparent index — so alpha is kept off `RGB` rather than paid for on all
/// nine opaque roles.
public struct RGBA: Sendable, Equatable {
    public let rgb: RGB
    public let alpha: Double

    public init(_ rgb: RGB, alpha: Double = 1) {
        self.rgb = rgb
        self.alpha = min(max(alpha, 0), 1)
    }

    public init(r: Double, g: Double, b: Double, alpha: Double = 1) {
        self.init(RGB(r: r, g: g, b: b), alpha: alpha)
    }

    public var r: Double { rgb.r }
    public var g: Double { rgb.g }
    public var b: Double { rgb.b }

    public static let clear = RGBA(RGB(r: 0, g: 0, b: 0), alpha: 0)
}

// MARK: - Prop colors

/// The three colors the current state's prop is drawn with.
///
/// Props are the one part of a sprite whose colors do not come from the skin: a
/// yarn ball is pink whatever colour the cat is, and a crab is red whatever colour
/// the octopus is. Keeping them in their own three slots means the skin's
/// ramp stays exactly four steps (RENDERING.md §3.2) instead of growing a tail of
/// unrelated hues that the ramp tests would then have to exempt.
///
/// Unordered by design — see the `propA`/`propB`/`propC` note on `PaletteIndex`.
public struct PropColors: Sendable, Equatable, Hashable {
    public let a: RGB
    public let b: RGB
    public let c: RGB

    public init(a: RGB, b: RGB, c: RGB) {
        self.a = a
        self.b = b
        self.c = c
    }

    /// Used by every state that draws no prop. Not `clear`, because these are opaque
    /// roles: a state with no prop simply never writes a prop index, so the value
    /// here is unreachable rather than transparent. `ink` makes an accidental write
    /// visible in a golden image instead of invisible.
    public static let none = PropColors(a: MasterPalette.ink, b: MasterPalette.ink, c: MasterPalette.ink)
}

// MARK: - Palette

/// The ten colors a skin is drawn with: a four-step hue-rotated ramp, two accents,
/// and four values that are shared or derived.
///
/// See RENDERING.md §3.1 for the role table. The short version: `ink` and `glint`
/// are identical across every skin, which is what makes the set read as one
/// product rather than a pile of unrelated assets; `rim` is derived from `ink`; and the
/// ramp plus the two accents are all that actually varies per skin.
public struct Palette: Sendable, Equatable {
    /// External silhouette outline. Shared across all species.
    public let ink: RGB
    /// Ambient occlusion, contact, crevice.
    public let shadow2: RGB
    /// Core shadow.
    public let shadow1: RGB
    /// Local color.
    public let base: RGB
    /// Lit plane.
    public let light: RGB
    /// Nose, paw pads, tongue, inner ear.
    public let accentA: RGB
    /// Iris, collar, distinguishing mark.
    public let accentB: RGB
    /// Lit-side outline, one step up from `ink`. Derived, never hand-picked.
    public let rim: RGB
    /// Specular. At most 1–2 px, ever. Shared across all species.
    public let glint: RGB
    /// Ground ellipse, ~38% alpha. Shared across all species.
    public let castShadow: RGBA
    /// The current state's prop colors. Skin-independent; see `PropColors`.
    public let props: PropColors

    public init(
        ink: RGB,
        shadow2: RGB,
        shadow1: RGB,
        base: RGB,
        light: RGB,
        accentA: RGB,
        accentB: RGB,
        rim: RGB,
        glint: RGB,
        castShadow: RGBA,
        props: PropColors = .none
    ) {
        self.props = props
        self.ink = ink
        self.shadow2 = shadow2
        self.shadow1 = shadow1
        self.base = base
        self.light = light
        self.accentA = accentA
        self.accentB = accentB
        self.rim = rim
        self.glint = glint
        self.castShadow = castShadow
    }

    /// Build a palette the way RENDERING.md §3.2 says to: pick `base`, pick two
    /// accents, and let the ramp rules produce everything else.
    ///
    /// Every skin in this file goes through here. That is the point — the hue
    /// rotation is not seven copy-pasted hex tables that a later edit can drift out
    /// of agreement with, it is one function with tests pointed at it.
    public init(base: RGB, accentA: RGB, accentB: RGB, hueStep: Double = MasterPalette.hueStep) {
        let steps = MasterPalette.ramp(base: base, hueStep: hueStep)
        self.init(
            ink: MasterPalette.ink,
            shadow2: steps.shadow2,
            shadow1: steps.shadow1,
            base: steps.base,
            light: steps.light,
            accentA: accentA,
            accentB: accentB,
            rim: MasterPalette.rim(towardBaseHueOf: base),
            glint: MasterPalette.glint,
            castShadow: MasterPalette.castShadow
        )
    }

    /// The same skin palette with a different prop loaded.
    ///
    /// This is how a per-state palette is built: the skin's ten colors are resolved
    /// once and cached, and only the three prop slots change between "cat playing
    /// with yarn" and "cat eating kibble". Deliberately not part of the cache key
    /// for the *ramp*, because the ramp arithmetic is the expensive half and the
    /// prop is a three-value substitution.
    public func withProps(_ props: PropColors) -> Palette {
        Palette(
            ink: ink,
            shadow2: shadow2,
            shadow1: shadow1,
            base: base,
            light: light,
            accentA: accentA,
            accentB: accentB,
            rim: rim,
            glint: glint,
            castShadow: castShadow,
            props: props
        )
    }

    /// Every opaque role, in ramp order then accents. Handy for tests and for
    /// dumping a palette into a documentation table.
    ///
    /// Excludes the prop slots on purpose: props are not part of the skin's ramp, so
    /// the hue-rotation and saturation rules in `PaletteTests` must not be applied
    /// to them. A green melon rind on a ginger cat is correct, and would fail every
    /// one of those assertions.
    public var allOpaqueRoles: [(name: String, color: RGB)] {
        [
            ("ink", ink),
            ("shadow2", shadow2),
            ("shadow1", shadow1),
            ("base", base),
            ("light", light),
            ("accentA", accentA),
            ("accentB", accentB),
            ("rim", rim),
            ("glint", glint)
        ]
    }

    /// The four ramp steps, darkest first. The order the §3.2 rules are stated in.
    public var ramp: [RGB] { [shadow2, shadow1, base, light] }

    // MARK: v1 compatibility shim

    // These map the field names of v1's `PixelArtGenerator.Palette`
    // (`main`, `dark`, `chest`, `pink`, `eye`, `white`, `outline`) onto the new
    // ramp, so `PixelArtGenerator` can be repointed at this type by swapping its
    // private `getPalette(for:)` for `MasterPalette.palette(for:)` — without
    // rewriting a thousand lines of drawing code first.
    //
    // The mapping is deliberately lossy in one place worth knowing about: v1's
    // `chest` was a near-white cream on every skin, whereas `light` is the lit
    // plane of the skin's own hue. A tuxedo cat's white bib therefore comes out
    // grey until the drawing code is taught to ask for `glint` there instead.
    // That is a drawing-code fix, not a palette fix.

    public var v1Main: RGB { base }
    public var v1Dark: RGB { shadow1 }
    public var v1Chest: RGB { light }
    public var v1Pink: RGB { accentA }
    public var v1Eye: RGB { accentB }
    public var v1White: RGB { glint }
    public var v1Outline: RGB { ink }
}

// MARK: - Master palette

/// The values shared app-wide, and the ramp constructor that builds everything else.
public enum MasterPalette {

    // MARK: Shared roles

    /// A hue-shifted near-black, never `#000000`.
    ///
    /// Pure black is the tell of an unconsidered palette: it has no hue to relate to
    /// anything else on screen, and against a dark wallpaper it is a hole rather than
    /// an edge. This one sits at ~272° — the same violet the shadows rotate toward —
    /// so the outline reads as the last rung of every ramp rather than a foreign
    /// object laid on top. RENDERING.md §3.2 names this exact value.
    public static let ink = RGB(hex: 0x241C2B)

    /// Specular highlight, shared across every species.
    ///
    /// Warm off-white, not `#FFFFFF`: a pure-white glint on a warm-lit sprite reads
    /// as a dead pixel. Sharing it — along with `ink` — across every skin is
    /// what makes them look like one set (RENDERING.md §3.1).
    public static let glint = RGB(hex: 0xF7F2E8)

    /// ~38%: dark enough to guarantee a value change under the pet on any wallpaper,
    /// light enough that it never competes with the sprite for attention. Hard-edged
    /// at rasterization — a blurred, CSS-style shadow breaks the pixel idiom instantly
    /// (RENDERING.md §4.5).
    public static let castShadowAlpha = 0.38

    /// The contact shadow: `ink` at `castShadowAlpha`. Using `ink` rather than a
    /// neutral grey keeps the shadow in the same violet family as the outlines.
    public static let castShadow = RGBA(ink, alpha: castShadowAlpha)

    // MARK: Ramp constants

    /// Degrees of hue rotation per ramp step. RENDERING.md §3.2 calls for ~18–20°:
    /// enough that the rotation is legible at 48×48, little enough that a ginger cat
    /// is still ginger in shadow.
    public static let hueStep: Double = 20

    /// Brightness floor for `shadow2`.
    ///
    /// Set just above `ink`'s brightness (0.169) on purpose. If ambient occlusion is
    /// allowed to go darker than the outline, the silhouette stops reading as the
    /// outermost thing in the sprite and the shape flattens — the deep-cocoa and
    /// tuxedo skins hit this floor and would otherwise bottom out near `#12080B`.
    public static let minBrightness: Double = 0.22

    /// Brightness ceiling for `light`. Never 100 (§3.2) — a blown-out highlight has
    /// nowhere left to put the glint, which is the one thing that must out-value it.
    public static let maxBrightness: Double = 0.97

    /// Saturation guard rails. Never 0 (§3.2) — a fully desaturated rung is where a
    /// hue-rotated ramp silently degrades back into the `base * 0.7` grey scale this
    /// whole file exists to replace.
    public static let minSaturation: Double = 0.08
    public static let maxSaturation: Double = 0.94

    // MARK: Ramp construction

    /// Build the four-step ramp from a base color, per RENDERING.md §3.2:
    ///
    /// ```
    /// base      B ≈ 72%, S ≈ 65%   ← pick this first
    /// light     H + 20°, S − 12, B + 18
    /// shadow1   H − 20°, S +  8, B − 22
    /// shadow2   H − 22° (from shadow1), S − 6, B − 20
    /// ```
    ///
    /// Three properties come out of those numbers, and all three are asserted in
    /// `PaletteTests`, so a future "simplification" back to `base * 0.7` fails the
    /// build with an explanation attached:
    ///
    /// - **Hue rotates every step.** Shadows fall toward blue/violet, highlights rise
    ///   toward yellow. This is the single most diagnostic difference between drawn
    ///   and generated pixel art — value-only ramps are what make v1 read as
    ///   programmer art even where the shapes are fine.
    /// - **Saturation peaks mid-ramp** (at `shadow1`, +8 points), and falls off at both
    ///   ends. The most common amateur failure is stacking high saturation on high
    ///   brightness; the second is a shadow so desaturated it turns to mud.
    /// - **Brightness is strictly monotonic** across shadow2 → shadow1 → base → light,
    ///   and never touches 0 or 100.
    ///
    /// When a dark skin's `shadow2` would fall through `minBrightness`, the shadow
    /// side is *compressed toward the floor* rather than the whole ramp being shifted
    /// up. A black cat has to stay a black cat; lifting `base` to make room for its
    /// shadows would trade the skin's identity for arithmetic convenience. `shadow1`
    /// is rescaled by the same factor so the ordering and the visual spacing survive.
    public static func ramp(
        base: RGB,
        hueStep: Double = hueStep
    ) -> (shadow2: RGB, shadow1: RGB, base: RGB, light: RGB) {
        let (h, s, b) = base.hsb

        // Brightness deltas, straight from §3.2. shadow2 is −22 then −20 = −42 total.
        let lightRise = 0.18
        let shadow1Drop = 0.22
        let shadow2Drop = 0.42

        let lightBrightness = min(b + lightRise, maxBrightness)

        var shadow1Brightness = b - shadow1Drop
        var shadow2Brightness = b - shadow2Drop
        if shadow2Brightness < minBrightness {
            // Compress, don't shift. See the note above.
            let compression = (b - minBrightness) / shadow2Drop
            shadow1Brightness = b - shadow1Drop * compression
            shadow2Brightness = minBrightness
        }

        func clampSaturation(_ value: Double) -> Double {
            min(max(value, minSaturation), maxSaturation)
        }

        return (
            // §3.2 rotates shadow2 a further 22° from shadow1 — a slightly *longer*
            // step than the rest, because the deepest shadow is where ambient sky
            // light dominates and the hue shift should be most pronounced.
            shadow2: RGB(
                h: h - hueStep - (hueStep + 2),
                s: clampSaturation(s + 0.08 - 0.06),
                b: shadow2Brightness
            ),
            shadow1: RGB(
                h: h - hueStep,
                s: clampSaturation(s + 0.08),
                b: shadow1Brightness
            ),
            base: base,
            light: RGB(
                h: h + hueStep,
                s: clampSaturation(s - 0.12),
                b: lightBrightness
            )
        )
    }

    /// `rim` — the lit-side outline, derived from `ink` stepped one rung toward the
    /// skin's own hue (RENDERING.md §3.1, §4.2).
    ///
    /// Derived rather than hand-picked for the same reason the ramp is: seven
    /// hand-tuned rim colors would drift. Halfway to the base hue, one ramp rung
    /// brighter, with a little of the skin's saturation mixed in — enough that a
    /// coral octopus's rim is warm and a violet one's is cool, without either
    /// escaping the shared outline family.
    ///
    /// This is the half of the outline strategy that keeps the pet from vanishing on
    /// a dark terminal: the `ink` edge holds against a white document, the `rim` edge
    /// holds against a dark one, and both are always present, so nothing has to sample
    /// the wallpaper.
    public static func rim(towardBaseHueOf base: RGB) -> RGB {
        let (inkHue, inkSaturation, inkBrightness) = ink.hsb
        let baseHue = base.hsb.h

        // Shortest arc — otherwise a base at 27° and an ink at 272° rotate the long
        // way round through green, which is nobody's idea of a warm rim.
        var arc = (baseHue - inkHue).truncatingRemainder(dividingBy: 360)
        if arc > 180 { arc -= 360 }
        if arc < -180 { arc += 360 }

        return RGB(
            h: inkHue + arc * 0.5,
            s: min(max(inkSaturation * 0.8 + base.hsb.s * 0.2, 0.14), 0.6),
            // One rung up in brightness. Enough to read as a lit edge against a dark
            // background; not so much that it becomes a white outline on a dark skin.
            b: inkBrightness + 0.22
        )
    }

    // MARK: The skins

    /// Each skin keeps its v1 identity — only the ramp construction changes
    /// (RENDERING.md §3.3, §9). Anchors were chosen by reading v1's `getPalette(for:)`
    /// hand-picked `main` values back into HSB, then adjusting brightness where the
    /// legibility floor demanded it.
    public static func palette(for skin: PetSkin) -> Palette {
        switch skin {
        case .orangeCat:
            // Ginger. v1's `main` was (0.98, 0.55, 0.15) — held onto the hue, pulled
            // brightness down two points so `light` has somewhere to go before the ceiling.
            return Palette(
                base: RGB(h: 27, s: 0.68, b: 0.82),
                accentA: RGB(hex: 0xE8788C),  // rose nose and paw pads
                accentB: RGB(hex: 0x3F9E6B)   // green iris — calico eyes are rarely dark
            )

        case .violetOctopus:
            // Violet. Far enough round the wheel from the ginger cat (H27) that the two
            // pets never read as recolours of each other — which matters more now that
            // there are only two.
            return Palette(
                base: RGB(h: 280, s: 0.52, b: 0.74),
                accentA: RGB(hex: 0xFFA6C4),  // suckers
                accentB: RGB(hex: 0xE8C24A)   // gold iris behind the horizontal slit pupil
            )
        }
    }

    /// Every skin's palette, in `PetSkin.allCases` order.
    public static var allPalettes: [(skin: PetSkin, palette: Palette)] {
        PetSkin.allCases.map { ($0, palette(for: $0)) }
    }
}
