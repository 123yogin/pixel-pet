# Pixel Pet documentation

Everything here describes **v2** — the craft pass. v1 is the code currently in
`Sources/PET`. Where a document says "today," it means v1; where it says
"target," it means v2.

## Start here

| Document | What it answers |
| --- | --- |
| [V2-PLAN.md](V2-PLAN.md) | What v2 is, what it deliberately isn't, and the phase order |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Target module layout, data flow, threading, migration map |

## Subsystem specs

| Document | Owns |
| --- | --- |
| [RENDERING.md](RENDERING.md) | Sprite grid, palettes, layer composition, caching, scaling |
| [ANIMATION.md](ANIMATION.md) | Frame clocks, hold tables, state machine, transitions |
| [BEHAVIOR.md](BEHAVIOR.md) | Attention, idle direction, rarity, the annoyance rules |
| [PLATFORM.md](PLATFORM.md) | Display link, window levels, coordinates, energy, permissions |

## Product surfaces

| Document | Owns |
| --- | --- |
| [DESIGN-SYSTEM.md](DESIGN-SYSTEM.md) | Palette ramps, menu bar, menus, settings, sound, app icon |
| [SPRITE-PACKS.md](SPRITE-PACKS.md) | Custom pet pack format v1 and the loader contract |

## Engineering practice

| Document | Owns |
| --- | --- |
| [TESTING.md](TESTING.md) | Test targets, seams, golden images, performance budgets |
| [RELEASE.md](RELEASE.md) | Signing, notarization, distribution, versioning, updates |
| [adr/](adr/) | Decision records — why, not what |

## Reading order for someone new

1. `V2-PLAN.md` — the goals and the non-goals. The non-goals matter more.
2. `ARCHITECTURE.md` — where code goes and why the split exists.
3. Whichever subsystem spec covers the change you're making.
4. The relevant ADR, if you're about to argue with a decision.

## House rules for these docs

- **Specs state intent and constraints, not implementations.** If a doc and the
  code disagree about a constant, the doc is the bug report.
- **Every number has a reason next to it.** A hold duration, a grid size, a
  threshold — if we can't say why, we don't know it, we guessed it.
- **Decisions go in `adr/`, not in commit messages.** Commit messages scroll
  away; ADRs are where "why is this 48 and not 64" lives.
- **Non-goals are load-bearing.** Deleting one is a decision that needs an ADR.
