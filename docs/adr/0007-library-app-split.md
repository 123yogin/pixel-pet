# 0007. Split into PixelPetKit and a thin app shell

**Status:** Accepted
**Date:** 2026-08-15

## Context

v1 is one executable target. Nothing in it can be imported, so nothing in it can
be tested. The evidence is in the repo: `Tests/PETTests/PETTests.swift` imports a
module named `PET` that doesn't exist (the module is `PixelPet`), and
`Package.swift` declares no test target — so the mismatch has never even produced
an error.

The code shows the author saw the problem. `PetEngine` exposes:

```swift
public var ledgeProvider: () -> [WindowLedge] = { WindowLedgeFinder.currentLedges() }
```

A dependency-injection seam, built deliberately, used zero times — because
there's nowhere to use it from.

Meanwhile `PetEngine` has grown into four objects sharing one class: a behavior
state machine, a physics integrator, a window observer, and a persistence layer,
plus four `Timer`s. v2 changes all four, and changing any one currently risks the
others.

The specific things v2 must not silently break — coordinate flips, frame-rate
independence, state transitions, suspension logic — are all pure functions over
values. They are exactly what unit tests are good at, and exactly what is
currently unreachable.

## Decision

Two targets:

- **`PixelPetKit`** — a library holding state, time, behavior, physics, art, and
  a `Platform/` layer that quarantines AppKit. No `NSApplication`, no app
  lifecycle.
- **`PixelPet`** — a thin executable owning AppKit: the panel, the layer, menus,
  settings, onboarding, audio.

**The rule that keeps it honest:** `PixelPetKit` must not import AppKit for
anything but geometry types. If a file needs `NSApplication`, `NSScreen`,
`NSWindow`, or `NSEvent`, it belongs in `Platform/` or in the app target.

Protocol seams — `LedgeSource`, `ScreenSource`, `CursorSource`, `Clock`,
`PowerState` — let tests replace the world. `ledgeProvider` finally does its job.

**Phase 0 does the move with no behavior change**, verified by golden images
captured before it starts.

## Alternatives considered

**One target, add a test target against it.** SwiftPM can test an executable
target via `@testable import`, so this is technically possible and much less
work. Rejected for two reasons: it doesn't force the AppKit boundary, so pure
logic keeps drifting back behind `NSScreen.main` calls; and it leaves `PetEngine`
as a four-headed class, which is the actual maintenance problem.

**Three or more targets** (separate Art, Platform, Core). More boundaries than a
~3,000-line project earns. Directories inside one library give the same clarity
with less ceremony.

**Restructure later, after the v2 improvements.** Rejected, and this ordering is
the important part of the decision: doing art and timing work *first* means the
restructure lands with no safety net, and every regression looks like an art
change. The tests have to exist before the changes they're meant to catch.

## Consequences

- Phase 0 is real work — a week or so — that produces **zero user-visible
  change**. That's uncomfortable and it's correct.
- `PetEngine` disappears as a type. Anyone reading old notes or diffs will look
  for it; the migration table in
  [ARCHITECTURE.md](../ARCHITECTURE.md#7-migration-map) says where each of its
  responsibilities went.
- Slightly more ceremony to add a feature that spans both targets.
- Sprite packs and the built-in artists can share one `SpriteSource` protocol,
  which is what makes [SPRITE-PACKS.md](../SPRITE-PACKS.md) implementable without
  a second rewrite.
- The golden-image suite that Phase 0 requires is reusable for the rest of the
  project's life.
