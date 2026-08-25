# 0003. 48×48 sprite grid

**Status:** Accepted, deferred to Phase 2
**Date:** 2026-08-15

## Context

v1 draws on a 32×32 grid rendered at 96 pt. That works, but it constrains the art
in ways that are now the limiting factor.

**The scaling math is unforgiving.** At a 96 pt rendered size:

| Grid | pt/cell | device px @1× | device px @2× |
| --- | --- | --- | --- |
| 32×32 | 3.0 | 3 | 6 |
| **48×48** | **2.0** | **2** | **4** |
| 64×64 | 1.5 | **1.5** ✗ | 3 |

Non-integer scaling with nearest-neighbour produces cells of different physical
sizes, and when the sprite moves, cells change size — visible as shimmer. So
64×64 is disqualified outright unless we give up 1× displays.

**32×32 is too tight for what v2 needs.** The decision rule is: what is the
smallest necessary detail, and how many pixels does it need? For these pets:

- An eye with a specular highlight needs 2×3 px. At 32×32 it's 1×2 with no room
  for a glint — and gaze is the load-bearing aliveness cue.
- A tail tapering 3→2→1 px needs three distinct widths.
- Three shades per material plus an outline plus a lit rim needs vertical room
  the current body doesn't have.

Each of those fails at 32 and works at 48.

## Decision

Move to **48×48**, with the creature occupying roughly 36×30 inside the field,
leaving margin for stretch, ear flicks, and the contact shadow.

**Defer to Phase 2.** The palette, outline, contact-shadow, and hold-timing work
is grid-independent and worth more per hour. Land those at 32×32 first; they
carry over unchanged.

## Alternatives considered

**Stay at 32×32.** A legitimate choice — it's the Tamagotchi/Digimon chunk, and
a deliberate constraint reads as a style. But then we drop the whisker, sucker,
and eye-highlight ambitions entirely and go to four colors plus outline per
species, LCD-style. That is a *different product direction*, not a smaller
version of this one, and it forecloses the gaze work.

**64×64 at a larger rendered size.** 64 → 128 pt is 2.0 pt/cell and integer. But
128 pt is a big pet — noticeably more intrusive on screen, which fights the
yielding principle in [BEHAVIOR.md](../BEHAVIOR.md#5-yielding). And more pixels
invites noise and pillow shading; the guidance from practitioners is consistently
"if in doubt, go smaller."

**Variable grid per species.** Tempting for the octopus, which wants more room
than the capybara. Rejected: it makes the cache key, foot-inset math, and pack
format all conditional, for an aesthetic gain nobody would notice.

## Consequences

- **This is a full art redraw**, four species, every state. It is the single most
  expensive item in v2 and the reason it's deferred rather than dropped.
- Sprite pack format must accept 32, 48, and 64 so existing loose-PNG art and
  future packs both work. Already specified in
  [SPRITE-PACKS.md](../SPRITE-PACKS.md#4-packjson).
- All golden images regenerate. Reviewed frame by frame, not rubber-stamped.
- The regrid is the natural moment to give the dog its own body — v1 routes
  `case .cat, .dog` to `drawCat`, contradicting the README's claim that the skins
  aren't recolors of each other.
- If Phase 2 runs long, everything except the regrid can ship. That's why the
  ordering is this way.
