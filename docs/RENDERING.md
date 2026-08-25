# Rendering — v2

Owns: sprite grid, palettes, layer composition, caching, scaling to screen.

---

## 1. What's wrong today

`PixelArtGenerator.renderHDNeko` fills 32×32 = 1,024 rects directly into the
view's `CGContext` at display scale, with `shouldAntialias = false`. That has
four problems:

1. **Rounding is per-rect.** At any fractional origin, each rect rounds its edges
   independently, so some cells come out one device pixel wider than their
   neighbours. That is the uneven-pixel artifact arriving through the back door,
   despite antialiasing being off.
2. **Palettes are value-only ramps.** `dark` is a darker `main` at roughly the
   same hue. Real pixel art rotates hue as it goes down the ramp.
3. **No silhouette discipline.** Outlines exist per-species but aren't systematic,
   there's no lit rim, and there's no contact shadow — so the pet reads as a
   sticker on some wallpapers and vanishes on others.
4. **Sprites are monolithic.** One function draws the whole animal per frame, so
   ears, tail, and eyes cannot move independently without multiplying the frame
   count combinatorially.

---

## 2. The pipeline

```
   Artist (per species)
        │  draws into
        ▼
   SpriteGrid            48×48 buffer of palette indices + coverage
        │  composed by
        ▼
   SpriteComposer        layers, in z-order, each with its own phase
        │  resolved through
        ▼
   Palette               index → sRGB CGColor
        │  rasterized to
        ▼
   CGImage               48×48 px, 1:1, no scaling, cached
        │  blitted by
        ▼
   PetLayer              integer magnification, .nearest, pixel-snapped origin
```

**Key inversion from v1:** we rasterize at *sprite* resolution and scale once at
composite time, instead of drawing at *screen* resolution every frame. Scaling
becomes the compositor's job, where it's exact.

### 2.1 SpriteGrid

```swift
struct SpriteGrid {
    static let side = 48
    /// Row-major, `side * side`. 0 = transparent, 1...n = palette index.
    private(set) var cells: [UInt8]

    mutating func set(_ x: Int, _ y: Int, _ index: UInt8)
    mutating func fill(_ rect: GridRect, _ index: UInt8)
    /// Composite another grid over this one, honoring transparency.
    mutating func overlay(_ other: SpriteGrid, dx: Int, dy: Int)
}
```

Indices, not colors. Three reasons: layer compositing becomes an integer
operation; palette swaps (skins, and later Catppuccin/Gruvbox recolors) are a
lookup-table change with no redraw; and golden-image tests can diff grids
directly, which produces a readable failure instead of a pixel-difference blob.

Coordinates are **top-left origin, y down** inside the grid. The single flip to
AppKit's bottom-left happens once, at rasterization. Artists never think about it.

### 2.2 Rasterization

```swift
func rasterize(_ grid: SpriteGrid, _ palette: Palette) -> CGImage
```

- Backing: `CGContext(width: 48, height: 48, bitsPerComponent: 8,
  bytesPerRow: 48 * 4, space: sRGB, bitmapInfo: premultipliedLast)`
- Write the pixel buffer directly. No `fill(rect:)` calls, no rounding ambiguity
  possible — one array write per cell.
- **Tag sRGB explicitly.** An untagged or extended-range color space plus display
  profile conversion will subtly shift carefully-built hue-shifted ramps, and the
  shift is invisible until you compare two Macs.

### 2.3 Presentation

```swift
layer.contents = image
layer.magnificationFilter = .nearest
layer.minificationFilter  = .nearest
layer.contentsScale = window.backingScaleFactor
layer.position = Geometry.devicePixelSnapped(body.position, on: screen)
```

Two non-negotiables:

- **Integer scale only.** 48 → 96 pt = 2.0 pt/cell = 2 device px at 1×, 4 at 2×.
  Both integer. Non-integer scaling with nearest-neighbour makes adjacent cells
  different physical sizes, and when the sprite moves, cells change size — visible
  as shimmer. See [ADR-0003](adr/0003-48x48-sprite-grid.md) for why not 64.
- **Snap the origin to whole device pixels.** Better still, move the pet in whole
  *sprite*-pixel increments (2 pt at 48×48). Slightly stepped locomotion is
  authentic to the medium and guarantees the sprite never re-rasterizes at a
  different subpixel phase.

Handle `NSWindow.didChangeBackingPropertiesNotification` and reset
`contentsScale` recursively — without it, the pet goes blurry or double-size the
moment it crosses from a Retina display to a 1× external.

---

## 3. Palettes

### 3.1 Structure

One master palette, shared app-wide. Each species draws **seven opaque colors
plus one alpha**, from a five-step ramp and two accents:

| Role | Purpose | Shared? |
| --- | --- | --- |
| `ink` | External silhouette outline | **Yes — all species** |
| `shadow2` | Ambient occlusion, contact, crevice | Per species |
| `shadow1` | Core shadow | Per species |
| `base` | Local color | Per species |
| `light` | Lit plane | Per species |
| `accentA` | Nose, paw pads, tongue, inner ear | Per species |
| `accentB` | Iris, collar, distinguishing mark | Per species |
| `rim` | Lit-side outline, one step up from `ink` | Derived |
| `glint` | Specular — at most 1–2 px | **Yes — all species** |
| `castShadow` | Ground ellipse, ~38% alpha | **Yes — all species** |

Sharing `ink` and `glint` across every species is what makes the set look like a
product instead of four unrelated assets.

### 3.2 Ramp construction

Build ramps in **HSB, explicitly**, then freeze them as literal hex values that
have been looked at. Never `base * 0.7` — that's the mathematical signature of
programmer art, and it's what v1 does.

```
base      B ≈ 72%, S ≈ 65%   ← pick this first
light     H + 20°, S − 12, B + 18
shadow1   H − 20°, S +  8, B − 22
shadow2   H − 22° (from shadow1), S − 6, B − 20
```

Rules that make ramps read as designed:

- **Hue rotates ~18–20° per step.** Shadows go cool (toward blue/violet),
  highlights go warm (toward yellow). This is the single most diagnostic
  difference between drawn and generated pixel art.
- **Saturation peaks mid-ramp.** Never 0%, never 100%. The most common failure
  is combining high saturation with high brightness.
- **Brightness increases monotonically.** Never 0, never 100.
- **`ink` is a hue-shifted near-black**, e.g. `#241C2B`. Never `#000000`.

### 3.3 The seven skins

Each keeps its v1 identity; only the ramp construction changes.

| Skin | Species | Ramp anchor | Accent note |
| --- | --- | --- | --- |
| Orange Calico Neko | Cat | Ginger `#E08A46` | Rose nose, green iris in `accentB` |
| Violet Octopus | Octopus | Violet | Slit pupils, `accentA` suckers |

Violet is the legibility stress case — its `base` luminance is 0.181, so the lit
rim and the glint do most of the work separating it from a dark wallpaper. Test it
first, not last.

The roster was seven skins over four species until v2 trimmed it to these two;
three of the four species shared one body. The retired dark skins (Tuxedo Black
Cat and Cocoa Capybara, both at `base` luminance 0.088) are why the brightness
floors in `MasterPalette` sit where they do, and are the bar a re-added dark skin
has to clear.

---

## 4. Outline strategy — the "any wallpaper" problem

The pet must read against a white document, a dark terminal, and a photograph,
without knowing which. Cartography and avionics HUDs solved this identically: a
bright element gets a thin dark edge, a dark element gets a thin bright edge, so
*something* on the boundary always contrasts.

**The stack, in order:**

1. **1 px `ink` outline on the full external silhouette.** Non-negotiable for a
   floating overlay. Colored outlines fail on dark backgrounds and we don't
   control the wallpaper.
2. **1 px `rim` on the lit edge** — top-left, one ramp step up from `ink`, applied
   only where the outline is on the lit side *and* not part of the ground-contact
   row. Against a white doc the dark edge holds; against a terminal the rim holds.
   Both always present, so no background sampling is needed.
3. **Internal lines use `shadow1`/`shadow2`, never `ink`.** Black internal lines
   eat pixel budget and muddy adjacent colors.
4. **No outline pixel on the ground-contact row.** A dark line under a grounded
   shape makes it look like it's floating.
5. **Contact shadow instead**: a hard-edged pixel ellipse at ~38% alpha, which
   grounds the sprite *and* guarantees a dark value beneath every pet on every
   wallpaper. Hard-edged — a blurred CSS-style shadow instantly breaks the idiom.
   The shadow does not move when the body breathes; it shrinks when the pet is
   airborne.

**Rejected:** sampling screen luminance under the pet and adapting the outline.
It flickers as the pet crosses a boundary, costs CPU on a battery-sensitive app,
and the static solution above already works. Reconsider only if testing finds a
real failure.

**The test, run on every sprite:** desaturate it, then place it on pure white,
pure black, and 50% noise. If it disappears on any of the three, it fails. Design
for *value* contrast — hue relationships break against a photo wallpaper, value
relationships mostly don't.

---

## 5. Layer decomposition

The architectural change that buys the animation principles outright. In a
procedural renderer, each layer costs a phase parameter rather than a
combinatorial explosion of frames.

| Layer | z | Clock | Notes |
| --- | --- | --- | --- |
| `castShadow` | 0 | Body | Planted; scales with height above ground |
| `body` | 1 | Body (primary) | The breath lives here |
| `head` | 2 | Body, **1-frame lag, half amplitude** | Head stays level while the body bobs |
| `ears` | 3 | Body + phase offset, plus a random twitch clock | |
| `tail` | 1 (behind) or 4 | Body + quarter-cycle offset; tip lags base by 1 more frame | Follow-through, for free |
| `eyes` | 5 | **Independent blink clock** + gaze offset | See [BEHAVIOR.md](BEHAVIOR.md) |
| `props` | 6 | Action clock | Yarn, kibble, crab, shells |
| `fx` | 7 | **25 fps**, own clock | Dust, Zzz, hearts |

Three rules make it look intentional:

- **The head does not move with the body.** In a professional idle the torso
  rises 1–2 px while the head holds level. Translating the whole sprite up and
  down 1 px is the amateur idle — and it's what v1's `pose.bob` does.
- **Give the sleep clocks irrational phase offsets** so body, Zzz, and twitch
  never sync. Synchronized secondary motion is what makes cheap animation cheap.
- **Break bilateral symmetry.** Procedural code produces perfect symmetry by
  default, which reads as stamped rather than drawn. One ear at a different
  angle, the tail always to one side, the glint on one eye only.

---

## 6. Caching

The cache key must stay bounded, which it does:

```swift
struct SpriteKey: Hashable {
    let skin: PetSkin          // 7
    let state: PetState        // 13
    let frame: UInt8           // ≤ 8
    let bodyPhase: UInt8       // ≤ 4
    let blink: BlinkStage      // 3
    let gaze: GazeOffset       // 9  (dx, dy ∈ {-1,0,1})
    let side: UInt16           // rendered size
}
```

Worst case per skin is a few thousand entries, but the *reachable* set is far
smaller — gaze only varies in idle/sit states, blink is suppressed during
transients. Measure and cap with an LRU at 512 images per skin; a 48×48 RGBA
image is 9 KB, so 512 is under 5 MB.

**Warm the common set at launch** on a `.utility` queue: idle, sit, walk, and
sleep for the current skin. That removes the first-frame hitch when the pet
first moves.

**Evict on skin change**, keep across state changes. `footInset` (see §7) caches
alongside, keyed the same way.

---

## 7. Foot inset

v1 measures the empty rows below the sprite by scanning a rendered `NSBitmapImageRep`
with `colorAt(x:y:)` — correct, but slow enough that it's cached, and it goes
through TIFF representation to get there.

v2 measures the `SpriteGrid` directly, before rasterization:

```swift
extension SpriteGrid {
    /// Empty rows between the lowest drawn cell and the bottom of the grid.
    var footInsetCells: Int
}
```

Integer cells, no bitmap round trip, and it stays correct for imported sprite
packs because packs are decoded into a `SpriteGrid` too
(see [SPRITE-PACKS.md](SPRITE-PACKS.md)). Convert to points at the call site:
`CGFloat(cells) * (renderedSide / 48)`.

---

## 8. Silhouette requirements per species

Each animal needs a distinct outline shape, a distinct head-to-body ratio, and
one diagnostic feature exaggerated past realism. Test both as solid black fills
side by side — if you can't name the animal, no shading will save it. (This test is
why the roster is two: the dog and the capybara both failed it against the cat,
because the dog *was* the cat.)

**Cat** — pointed ear triangles set wide, height ≈ ⅓ of head height; long thin
tail in a shallow S, tapering 3→2→1 px, roughly 0.9× body length. Minimal muzzle.
Head:body ≈ 1:2.

**Octopus** — mantle widest *above* the eyes, pinching at the brow (a perfect
circle reads as a slime). Oversized eyes with **horizontal slit pupils** — the
most octopus-specific cue available. Show 3 arms per side plus 1–2 front, never 8
evenly spaced (that reads as a spider), each tapering 3→2→1 px and curling to a
different length. Suckers on the two frontmost arms only. It crawls in a
travelling wave, it does not walk.

**Universal:** no 1 px-thick appendages (unshadeable, and they vanish in motion —
minimum 2 px tapering to 1 at the tip), no orphan pixels, no jaggies (run lengths
on a curve must change monotonically), no pillow shading (shading must describe
volume, not radiate inward from the outline), one global light direction across
every state and every species.

---

## 9. Migration notes

- **Ramps and outlines are grid-independent.** They can land at 32×32 in Phase 2
  and carry to 48×48 unchanged. Do them first; they're worth more than the regrid.
- **A re-added species needs its own artist, not a recolour.** This is the lesson
  of the retired dog: it shipped as `drawCat` with a different palette, which made
  the README's "not recolours of one another" untrue for a year. A new species
  starts by passing the solid-black-silhouette test in §8, before any shading.
- **Golden images are captured before any art change** (Phase 0) so the Phase 2
  diff is reviewable frame by frame rather than as a wall of "everything changed."
