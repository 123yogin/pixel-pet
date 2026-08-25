# 0008. Trim the roster to two pets, and the menu to five items

**Status:** Accepted
**Date:** 2026-08-25

## Context

v1 shipped seven skins across four species. Three of those four species did not
have their own body:

- `PixelArtGenerator` routed the dog to `drawCat` for every pose
  (`case .cat, .dog: drawCat(...)`), so the Shiba Inu was the cat in a tan palette.
- The two capybara skins were one barrel silhouette in two palettes.
- The two cat skins and the two octopus skins were likewise palette pairs.

So the roster read as seven pets and rendered as three bodies — while
[README](../../README.md) claimed the skins were "each drawn with its own body — not
recolours of one another." That claim was false for four of the seven.

This mattered more than a documentation bug, because
[V2-PLAN](../V2-PLAN.md) commits v2 to a craft pass on the art. The cost of that
pass scales with the number of bodies *and* the number of palettes:

- **Per-pose work multiplies.** Adding a proper four-beat gait, an outline pass, a
  contact shadow, or per-layer phase clocks meant doing it once per artist and
  verifying it once per skin — 7 skins × 13 states × 8 frames = 728 frames to eyeball.
- **The legibility budget is per skin.** [RENDERING.md §4](../RENDERING.md) requires
  every sprite to survive desaturation onto white, black, and 50% noise. Three of the
  seven skins were dark stress cases that each needed individual attention.
- **Attention divided is attention wasted.** The two species with genuinely distinct
  silhouettes — a quadruped with ears and a tail, and a cephalopod with eight arms
  and neither — got roughly a quarter of the effort each.

[ADR-0003](0003-48x48-sprite-grid.md) makes this sharper. The 48×48 regrid is "a
full art redraw" at high cost, and its cost is directly proportional to the number
of artists. At four artists it is the reason the regrid keeps being deferred.

## Decision

**The roster is two pets: Orange Calico Neko (cat) and Violet Octopus (octopus).**

Retired: Tuxedo Black Cat, Shiba Inu Dog, Capybara, Cocoa Capybara, Coral Octopus.

The two survivors were chosen on two criteria:

1. **Silhouette distinctness.** They are the two that pass §8's solid-black test
   against each other. A cat and an octopus cannot be confused as fills.
2. **Ramp quality.** Orange carries the hue rotation furthest — a ginger base at
   H27 with shadows swinging to H345 and highlights to H47 — so it demonstrates the
   ramp work rather than hiding it. Violet sits far enough round the wheel from
   orange that the pair never reads as a recolour, and its `base` luminance of 0.181
   keeps one genuine legibility stress case in the set.

This **amends** the V2-PLAN non-goal "No new species or skins," which assumed the
roster was fixed at seven. The non-goal stands in the direction it was written for —
do not *add* a species to dodge the craft work — and now also means: do not add one
back until the two remaining pets meet the standard.

`PetSkin` stays a separate type from `PetSpecies` even though the mapping is now
1:1. It is what `MasterPalette` is keyed on and what a sprite pack declares
([SPRITE-PACKS.md](../SPRITE-PACKS.md)), so it is the seam that lets a recolour ship
without touching art or behaviour. Collapsing it would be undone by the first added
palette.

## Decision, part two: the menu

The same audit that found three species sharing one body found the menu carrying
fourteen items for a cosmetic desktop toy. Each was exercised against a live
`PetEngine` rather than read:

| Item | Finding |
| --- | --- |
| Stretch, Groom, Sit, Play | Work — and `idleBehaviours` already fires all four unprompted |
| Eat, Sleep | Work; the only two the pet never does on its own |
| Walk Left / Walk Right | Work — dragging the pet already does this |
| Follow Mouse Pointer | **Mislabelled.** Clears `isFollowingMouse` on arrival, so it walks to the cursor once and sits. Also gated gravity behind `&& !isFollowingMouse`, so a perched pet snapped to the floor instead of falling |
| Sit on Nearest Window | Works — duplicates dragging onto a window with perching on |
| Disabled name header | Restated what the checkmark below it already showed |

**The menu is now five items** (six in the menu bar, which adds Hide Pet): the two
pets, Perch on Window Edges, Reset Position, Quit. Everything above is deleted,
along with `PetAction`, `PetSpecies.actions`, `PetSpecies.travelVerb`, every
`command*` method, and `PetEngine.isPaused` — which was declared, guarded in three
places, and never once set to `true`.

The rule is V2-PLAN §4: *prefer the fix that removes work over the fix that adds a
setting.* A pet you operate is not a companion. Six of the fourteen items were a
remote control for behaviour that was already going to happen.

### What this cost, and the thing it nearly broke

`PetSpecies.actions` was the species-specific wording that
[CLAUDE.md](../../CLAUDE.md) explicitly named as "the best craft already in the
codebase" and said to preserve. Deleting the menu made it dead code. That
instruction has been amended rather than quietly violated: the distinctness moved
into `idleBehaviours`, `wanderChance`, per-artist gait `reach`, and the octopus's
crawl table — places where it is visible without anyone opening a menu.

More seriously: **`idleBehaviours` contains no movement states.** v1 had no
autonomous locomotion whatsoever, so the pet moved horizontally *only* when a human
clicked one of the three travel commands. Removing them would have produced a
permanently stationary pet, against a README whose first line is "walks around your
desktop." `PetSpecies.wanderChance` exists entirely to close that hole, and is
verified end-to-end: 6 distinct positions and 1,276 pt travelled over 48 s of
observation on a running build.

That near-miss is the general lesson. **Removing a control is only safe once you know
what was relying on it.** A menu item can be the sole trigger for a behaviour the
product describes as intrinsic.

## Alternatives considered

**Keep seven, give the dog and capybara real bodies.** This is the honest version of
the v1 promise, and it is what [RENDERING.md §9](../RENDERING.md) originally called
for. Rejected for sequencing, not for merit: it front-loads two new artists before
the pipeline they would be written against (ramps, outline pass, contact shadows,
hold tables) is proven on even one animal. Building four artists against an unproven
pipeline is how the first three ended up sharing a body.

**Keep four species, one skin each.** Halves the palette verification but keeps four
artists, so it does not reduce the part that actually costs — and it would have
deleted the dark-skin stress cases that justify the brightness floors, while still
shipping a dog that needs a from-scratch body.

**Keep seven and just fix the README.** Cheapest, and dishonest in the other
direction: it makes the docs describe a roster of recolours as if that were the
intent, and leaves the regrid permanently unaffordable.

**Two species, two skins each (four pets).** Tempting, because palette swaps are
nearly free on an indexed pipeline. Rejected for now because the second palette per
species adds verification work without adding a silhouette, and the point of the trim
is to concentrate on silhouettes and motion. This is the easiest decision to revisit
— adding a skin is one `PetSkin` case plus one `MasterPalette` entry.

## Consequences

**Good.**

- Frame count to review drops from 728 to 208, and the art pass becomes a thing one
  person can actually hold in their head.
- The README's "own body" claim becomes true.
- The 48×48 regrid goes from four artists to two, which is what makes ADR-0003
  affordable rather than perpetually deferred.
- The two pets differ in gait as well as shape: the cat walks a four-beat quadruped
  cycle, the octopus crawls on a travelling wave. Species difference is now visible in
  motion, not just in palette.

**Bad, and accepted.**

- **Two visible feature removals, not one.** Five pets and nine menu items. Anyone
  who liked the capybara, or liked telling the cat to wash its face, loses that.
  There is no way to soften it; it is the cost of the decision.
- **The pet is less immediately interactive.** A new user has nothing to click
  except the pet itself, so the first thirty seconds are quieter. The bet is that
  autonomy reads better over a week than a command list reads in a minute — which is
  V2-PLAN §4's one-week test, and is the claim most worth checking against real use.
- **This is a visible feature removal.** Anyone who liked the capybara loses it. There
  is no way to soften that; it is the actual cost of the decision.
- Existing installs holding a retired skin name fall back to Orange Calico Neko.
  `PetSkin(rawValue:)` returns `nil` for retired names and `PetEngine.savedSkin()`
  defaults — pinned by `retiredSkinNamesNoLongerResolve`. Deliberately *not* a
  silent remap onto a "nearest" pet: a `default:` broad enough to catch retired names
  would also swallow genuinely corrupt preferences.
- A smaller roster is a weaker answer to "why this over the alternatives," in a
  category where the incumbent ships 100+ pets. The bet is that two pets that move
  correctly beat seven that do not, and that
  [SPRITE-PACKS.md](../SPRITE-PACKS.md) — not a shipped roster — is what actually
  answers roster size.
- The retired palettes are deleted, not commented out. Their hex values survive in
  this file's git history and in RENDERING.md §3's note about the brightness floors
  they justified.
