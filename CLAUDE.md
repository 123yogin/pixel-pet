# Pixel Pet — working notes

Guidance for anyone (human or agent) making changes here.

## What this is

A macOS menu-bar desktop pet. A pixel-art animal walks around the desktop and
perches on the top edge of real windows. Pure Swift + AppKit, no dependencies,
**no image files** — every sprite is drawn procedurally at runtime.

The code is split into `Sources/PixelPetKit` (testable core) and `Sources/PixelPet`
(thin AppKit shell) — see [ADR-0007](docs/adr/0007-library-app-split.md). The
**v2** plan in [docs/](docs/) is a craft pass, not a feature release.

**The roster is two pets: a cat and an octopus.** v1 shipped seven skins over four
species, three of which shared one body. Trimming to the two with genuinely distinct
silhouettes is what makes a craft pass affordable — see `PetSpecies` for the full
reasoning. Adding a species back is a real art job, not an enum case.

## Build and run

```bash
swift build                    # debug
swift run PixelPet             # or ./run.sh
./Scripts/build-app.sh          # full .app bundle in build/
open build/PixelPet.app
```

Requires macOS 14+ and the Xcode Command Line Tools (not full Xcode) — see
[ADR-0002](docs/adr/0002-display-link-over-timer.md).

**Run tests with `./Scripts/test.sh`, not `swift test`.** Swift Testing ships inside
the Command Line Tools, but SwiftPM does not put it on the search or runtime paths
when full Xcode is absent, so plain `swift test` fails with `no such module
'Testing'`. The script supplies both paths and short-circuits to `swift test` when
full Xcode is present. 199 tests currently pass.

## Layout

### The art pipeline (`PixelPetKit/Art`)

One direction, indices until the last step:

```
SpriteComposer  →  SpriteGrid  →  cgImage(palette:)  →  CGImage
   (poses)          (indices)       (SpriteRasterizer)
                                          ↑
                    MasterPalette ────────┘   (hue-shifted ramps per skin)
```

| File | Role |
| --- | --- |
| `Palette.swift` | `RGB`/`RGBA`, hue-rotated ramp construction, per-skin palettes, `PropColors` |
| `SpriteGrid.swift` | `PaletteIndex` + the 32×32 index buffer; `silhouetted()` does outline/rim |
| `SpriteComposer.swift` | The poses. Cat and octopus artists, props, the gait table |
| `SpriteRasterizer.swift` | Grid → `CGImage`, and the contact-shadow ellipse |
| `SpriteRenderer.swift` | Bounded LRU cache; hands out sprite + shadow + foot inset |
| `PixelArtGenerator.swift` | `NSImage` shim for the SwiftUI view. **Delete when the stage moves to `PetLayer`** |

### Still v1 and still wired

`AppDelegate` → `PetEngine` → `PetPanel`/`PetSpriteView` → `MenuBarManager`.
`PetEngine` is the v1 engine: four `Timer`s, `NSScreen.main`, `NSSound.beep()`.

Everything in `Kit/{Time,Behavior,Physics,Platform}` and most of `PixelPet/{Stage,
Settings,Onboarding,Audio,MenuBar}` is **built and tested but not connected to
`main`**. Wiring it is the next job and lands most of Phases 1–4 at once. The
migration table is in
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#7-migration-map).

## Non-negotiables

These are decisions with reasoning behind them, not preferences. Each links to an
ADR. Don't quietly reverse one.

1. **The app requests zero permissions.** Perching reads window *bounds* only —
   `kCGWindowName` would trigger Screen Recording, so we never ask for it.
   ([ADR-0005](docs/adr/0005-permission-free-window-observation.md))
2. **No care/hunger/neglect loop.** The pet is happy unconditionally, never dies,
   never guilt-trips. ([ADR-0004](docs/adr/0004-no-care-loop.md))
3. **The pet never speaks.** No text, no advice, no bubbles. Body language only.
4. **The pet never takes focus and never blocks content.** `.nonactivatingPanel`
   stays. ([docs/BEHAVIOR.md](docs/BEHAVIOR.md#6-the-annoyance-rules))
5. **No network, no analytics.** For this category that's a feature; keep it true.
6. **No new SPM dependencies** without an ADR. Sparkle in Phase 5 is the one
   planned exception.

## Conventions

- **Comments explain *why*, not *what*.** The existing code does this well —
  `WindowLedges.swift` explaining why it never reads window titles is the model.
  Match that density; don't add narration.
- **Every magic number gets a reason next to it.** A hold duration, a tolerance, a
  threshold. If we can't say why, we guessed it.
- Swift API design guidelines. `public` only where the app target genuinely needs
  it — v1 marks nearly everything public out of habit.
- **Per-species distinctness is the craft to protect.** It used to live in
  `PetSpecies.actions` — menu wording like "Crack Open a Crab" vs "Crunch Some
  Kibble". Those items are gone ([ADR-0008](docs/adr/0008-two-pet-roster.md)): a
  menu that commands a pose makes a companion into a puppet, and four of the six
  poses fired autonomously anyway. The distinctness moved into behaviour and motion
  instead, where it does not need a menu to be noticed:
  `PetSpecies.idleBehaviours`, `PetSpecies.wanderChance` (a cat crosses the room, an
  octopus lurks), the gait `reach` per artist, and `AnimationLibrary`'s octopus
  crawl. Keep adding there. Do not reintroduce a command menu to carry it.
- Coordinates: **one** Quartz↔AppKit flip, in `Geometry`. If you write another
  one, that's a bug.

## Things that are currently wrong

- **The octopus does not match its own spec.** [RENDERING.md §8](docs/RENDERING.md)
  asks for a mantle that pinches at the brow, horizontal slit pupils, and 3 arms per
  side plus 1–2 front rather than 8 evenly spaced — the current one is a dome with
  eight even arms, which §8 warns reads as a spider. The cat has been redrawn to §8;
  the octopus has not. **Biggest remaining visual gap.**
- **The sleeping cat loses its face** inside the curl. A candidate for the 48×48
  regrid rather than for more pixels at 32.
- **Gaze is plumbed as far as `Attention` but never reaches a sprite.** The 2×3 eye it
  needs does not fit at 32×32 ([ADR-0003](docs/adr/0003-48x48-sprite-grid.md)).
- **24 sprawled octopus poses lose their outline at the grid edge.** Pinned by a
  baseline test; the regrid is what buys the room. The cat clips zero.
- **`BehaviorMachine`, `IdleDirector`, `Attention` and `Spring` are still unwired.**
  `PetEngine` owns the state graph and the idle scheduler itself. This is the last of
  the migration: physics, ledges, screens, animation, rendering, power and audio are
  all wired now.
- **Phase-4 surfaces are written and unreachable** — `SettingsScene`,
  `WelcomeWindow`, `StatusIcon`, and `Preferences` (which `SoundBoard` can sync from
  but nothing populates).

## Before you change the art

Read [docs/RENDERING.md](docs/RENDERING.md). The short version: no `base * 0.7`
ramps (hue-shift instead), always a dark silhouette outline plus a lit rim, always
a contact shadow, never a uniform frame duration, and every sprite must survive
being desaturated onto white, black, and 50% noise.

## Before you add a feature

Check the non-goals in [docs/V2-PLAN.md](docs/V2-PLAN.md#3-non-goals). v2 is
explicitly about how the existing seven pets look and move. The most useful
contribution right now is almost certainly not a new pet.
