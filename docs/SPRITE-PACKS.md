# Sprite packs — format v1

Owns: the custom-artwork format, the loader contract, and validation.

**Status:** Phase 6. Specified now because the v2 rendering pipeline has to be
built with it in mind — a format bolted on afterwards forces a rewrite of the
composer.

---

## 1. Why this matters more than it looks

The shipped roster is not what makes a desktop pet spread. In every case where
one did:

- **Shimeji** has a community library of 1,190+ characters with weekly additions.
- **Bongo Cat**'s originators released the assets freely, which spawned an entire
  ecosystem of animators, musicians, and programmers.
- **oneko.js** spreads because it's a script anyone can paste onto their own site.

The pets are the demo. The format is the product. Most Mac apps in this category
under-build exactly this.

v1 already has the hook — `PixelArtGenerator.customImage(named:)` checks
`~/Library/Application Support/PixelPet/Assets` before the built-in art. What's
missing is a real format, a manifest, validation, and a one-click import.

---

## 2. Compatibility with v1

The v1 loose-PNG convention **keeps working**, unchanged and undocumented-as-
deprecated:

```
~/Library/Application Support/PixelPet/Assets/
    Orange Calico Neko_idle_0.png
    Octopus_walkingRight_2.png
```

Anyone who dropped files in that folder keeps their art. The loader tries pack
format first, then falls back to the loose convention. `Assets/README.md` remains
accurate for the fallback path.

---

## 3. Pack structure

A pack is a folder (or a zip of one) with the extension `.pixelpet`:

```
Marmalade.pixelpet/
├── pack.json                  ← manifest, required
├── icon.png                   ← 128×128, for the picker
├── palette.json               ← optional; index → color
└── sprites/
    ├── idle.png               ← horizontal strip: frames left to right
    ├── walk.png
    ├── sit.png
    ├── sleep.png
    ├── stretch.png
    ├── groom.png
    ├── play.png
    ├── eat.png
    ├── fall.png
    ├── land.png
    └── happy.png
```

**Strips, not one file per frame.** v1's `_0`, `_1`, `_2` convention produces 91
files per pet and makes the frame count implicit. A strip makes it explicit,
halves the file count, and is what every sprite editor exports natively.

---

## 4. `pack.json`

```json
{
  "format": 1,
  "id": "com.example.marmalade",
  "name": "Marmalade",
  "author": "Jane Doe",
  "url": "https://example.com/marmalade",
  "license": "CC-BY-4.0",
  "species": "cat",
  "grid": 48,
  "footInset": null,

  "animations": {
    "idle":    { "file": "idle.png",    "holds": [380, 160, 300, 160], "loop": true },
    "walk":    { "file": "walk.png",    "holds": [95, 95, 95, 95, 95, 95, 95, 95],
                 "loop": true, "strideCells": 16 },
    "sit":     { "file": "sit.png",     "holds": [700, 250, 550, 250], "loop": true },
    "sleep":   { "file": "sleep.png",   "holds": [900, 320, 750, 320], "loop": true },
    "stretch": { "file": "stretch.png", "holds": [90, 70, 60, 280, 110, 140, 200],
                 "loop": false, "then": "idle" },
    "groom":   { "file": "groom.png",   "holds": [75, 75, 190, 75, 75, 230],
                 "loop": false, "then": "idle" },
    "play":    { "file": "play.png",    "holds": [80, 70, 60, 120, 70, 60, 90, 150], "loop": true },
    "eat":     { "file": "eat.png",     "holds": [70, 70, 150, 70, 70, 240], "loop": true },
    "fall":    { "file": "fall.png",    "holds": [130, 130], "loop": true },
    "land":    { "file": "land.png",    "holds": [60, 85, 110, 150], "loop": false, "then": "idle" },
    "happy":   { "file": "happy.png",   "holds": [90, 60, 55, 110, 55, 60, 90, 180], "loop": true }
  },

  "eyes": {
    "region": { "x": 14, "y": 18, "width": 20, "height": 8 },
    "gazeRange": 1
  }
}
```

### Field reference

| Field | Required | Notes |
| --- | --- | --- |
| `format` | ✓ | Integer. `1` today. The app refuses unknown majors. |
| `id` | ✓ | Reverse-DNS. Uniqueness key; collisions are a load error. |
| `name` | ✓ | Shown in the picker and the menu |
| `author`, `url`, `license` | — | Shown in the pack's About row. Encourage `license`. |
| `species` | ✓ | `cat` \| `octopus`. Determines **behavior and menu wording only** — never art. A pack may ship any artwork it likes on either silhouette's behaviour; the field picks the idle repertoire and whether the menu says Walk or Crawl. |
| `grid` | ✓ | Sprite side in cells. Must be 32, 48, or 64. |
| `footInset` | — | Cells of empty space below the feet. `null` = measure it (preferred). |
| `animations` | ✓ | `idle` and `walk` are the minimum; anything absent falls back to `idle`. |
| `holds` | ✓ | Milliseconds per frame. **Length defines the frame count.** |
| `strideCells` | walk only | Cells travelled per full cycle. Locks locomotion speed to the animation so feet don't slide. |
| `then` | non-looping | State to enter on completion |
| `eyes.region` | — | Where the loader may apply gaze offset. Omit to disable gaze for this pack. |

**Deliberately not in the format:** per-layer decomposition. Pack authors supply
flat frames; the head/ear/tail phase machinery is for built-in species only.
Exposing it would make authoring a pack a research project.

---

## 5. Sprite strip requirements

| Rule | Value |
| --- | --- |
| Frame size | `grid` × `grid` px, exactly |
| Strip width | `grid × frameCount`, matching `holds.length` |
| Layout | Horizontal, frame 0 leftmost |
| Color | 8-bit RGBA PNG, **sRGB tagged** |
| Alpha | **0 or 255 only.** Partial alpha is rejected except in a declared shadow row |
| Direction | Draw facing **right**; the app mirrors for left |

Untagged PNGs are assumed sRGB with a validation warning — a display-P3 pack
will look subtly wrong on some Macs and correct on others, which is the worst
kind of bug to receive a report about.

---

## 6. Loader contract

```swift
public protocol SpriteSource {
    func grid(for state: PetState, frame: Int) -> SpriteGrid?
    func sequence(for state: PetState) -> FrameSequence
    var footInsetCells: Int { get }
    var supportsGaze: Bool { get }
}
```

Both `BuiltinArtist` and `PackSource` implement it, so the composer and cache
never learn which is which. **This is the reason the format is specified in Phase
2 even though it ships in Phase 6** — retrofitting this protocol later means
rewriting the composer.

**Resolution order**, first hit wins:

1. `~/Library/Application Support/PixelPet/Packs/*.pixelpet`
2. `PixelPet.app/Contents/Resources/Packs/*.pixelpet`
3. `~/Library/Application Support/PixelPet/Assets/` — the v1 loose-PNG fallback
4. Built-in procedural art

Packs are decoded into `SpriteGrid` on load, not held as `NSImage`, so foot-inset
measurement, gaze offsetting, and caching work identically for imported and
built-in art.

---

## 7. Import flow

Double-clicking a `.pixelpet` bundle, or dragging one onto the pet:

1. Validate (§8). On failure, show **what** failed and **where** — file, frame
   index, and the rule broken. Never "invalid pack."
2. Copy into `~/Library/Application Support/PixelPet/Packs/`.
3. Show a preview: the pet's idle animation playing at real speed, its name and
   author, and a single **Use This Pet** button.
4. Register a `.pixelpet` UTI and document type so Finder shows the icon.

**Packs are untrusted data.** They contain images and JSON — no code, no scripts,
no executables. The loader must be defensive: a malformed pack fails to load; it
never crashes the app and never escapes its folder. Reject any path component
containing `..` or an absolute path.

---

## 8. Validation

`pixelpet-validate` — a small CLI shipped in the repo, and the same code path the
importer uses.

**Errors** (reject the pack):
- Unknown `format` major
- Missing `pack.json`, `id`, `name`, `species`, `grid`, or an `idle` animation
- `grid` not in {32, 48, 64}
- Strip width ≠ `grid × holds.length`
- Frame height ≠ `grid`
- Partial alpha outside a declared shadow row
- Path traversal in any filename

**Warnings** (load, but tell the author):
- Uniform hold durations — *"every frame is held for the same duration; this is
  the most common cause of animation reading as mechanical"*
- More than 24 distinct colors in a frame
- No fully-opaque outline on the silhouette's outer boundary
- Fails the legibility test: desaturated, the sprite has < 20% value contrast
  against white, black, or 50% grey
- Untagged color profile
- Perfect bilateral symmetry in the idle frame
- `walk` present without `strideCells` (feet will slide)

The warnings are the interesting half. They encode the entire craft argument of
[RENDERING.md](RENDERING.md) and [ANIMATION.md](ANIMATION.md) into a tool that
teaches it to every pack author — which is worth far more than documenting it and
hoping.

---

## 9. Distribution

- A `packs/` directory in the repo with 2–3 reference packs, one deliberately
  minimal (idle + walk only) to show the floor.
- Publish the format spec and the validator. The format is the point; keep it
  open and stable.
- A community gallery is Phase 6+. Do not build it before there are packs.

**Version the format conservatively.** Bumping the major breaks every existing
pack. Additive fields under `format: 1` are free — the loader must ignore unknown
keys, which is the property that makes additive evolution possible at all.
