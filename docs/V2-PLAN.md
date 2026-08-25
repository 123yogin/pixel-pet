# Pixel Pet v2 — the craft pass

**Status:** planned
**Target:** macOS 14+ (drops 13; see [ADR-0002](adr/0002-display-link-over-timer.md))
**Predecessor:** v1.0.0, the code in `Sources/PET`

---

## 1. The thesis

v1 works. It has the two things that are hard to get: a premise people
immediately understand, and a window-perching mechanic that reads only window
*bounds* — so it asks for **no macOS permissions at all**. Nothing else in this
category has both.

What v1 lacks is craft, and the gap splits cleanly in two:

**The rendering is programmer pixel art.** Value-only palettes, one uniform
frame duration for every animation, no outline discipline, no contact shadow,
perfect bilateral symmetry. Each of those is a *named, documented* defect in the
pixel-art literature with a *named* fix. None requires an artist. They require
different constants and one architectural change.

**The integration is a macOS 12-era app running on macOS 26.** A 30 fps `Timer`
that beats against every refresh rate. A window-collection flag that stopped
covering other apps' fullscreen in Ventura. A coordinate flip that silently
misplaces the pet on any multi-display Mac. Nothing that stops the physics loop
when nobody can see it.

**v2 fixes those two lists and adds nothing else.**

---

## 2. Goals

1. **Motion that is correct on every display.** Vsync-locked, refresh-rate
   adaptive, frame-rate independent physics, device-pixel-aligned sprites.
2. **Art that reads as drawn.** Hue-shifted ramps, outline discipline, per-frame
   hold timing, independently phased layers.
3. **A creature, not a widget.** Cursor-contingent attention under 100 ms, and
   the Neko behavior loop that has outlasted every fancier competitor since 1989.
4. **Invisible when it should be.** Zero work when occluded. Under 1% CPU at
   rest. Respects Reduce Motion, Low Power, thermal pressure, screen sharing.
5. **Surfaces that match the engine.** Template menu bar icon, HIG-correct menus,
   a real Settings window, a first run that isn't indistinguishable from a crash.
6. **A distribution story that survives 2026.** Developer ID, notarized, stapled,
   updatable.
7. **Still zero permissions.** This is a constraint, not a goal we trade away.

---

## 3. Non-goals

These are decisions, not omissions. Each needs an ADR to reverse.

| Non-goal | Why |
| --- | --- |
| **No care/hunger/neglect loop** | The Tamagotchi effect is real and guilt-powered. A pet over someone's real work that can be neglected is an anxiety generator, and converts "I love this" into an eventual uninstall. See [ADR-0004](adr/0004-no-care-loop.md). |
| **No new species or skins** | v2 is about how the existing seven look and move. Adding an eighth before fixing the first seven is the wrong order. |
| **The pet never speaks** | No text bubbles, no advice, no jokes. Everything in body language. You cannot violate conversational etiquette if you never open a conversation — which sidesteps the entire failure mode that killed Clippy. |
| **No Accessibility permission** | Lower latency, but the prompt reads *"Pixel Pet wants to control your computer."* Catastrophic framing for a cosmetic app. Opt-in upgrade at most. |
| **No Mac App Store** | The sandbox breaks `CGWindowListCopyWindowInfo` outright, and an always-on-top overlay is review-risky. |
| **No network access, no analytics** | For a category historically associated with adware, "makes no network connections" is a feature. Keep it true and say so. |
| **No AI, no LLM, no assistant** | The pet has nothing to tell you. See "never speaks." |

---

## 4. Principles

**Whimsy in the content, rigour in the frame.** The pet may be as silly as you
like. The menu, the settings window, the ellipses, the About panel must be
indistinguishable from a serious utility. The contrast *is* the premium effect.

**Every delight decays and is dismissible.** Anything that fires more than once
a day needs an off switch and a rate limit.

**The pet yields.** It is a guest on someone's screen. When it would obstruct,
it moves. When someone else is looking, it hides.

**Prefer the fix that removes work over the fix that adds a setting.** A setting
is a decision handed back to the user because we couldn't make it.

**One-week test.** Live with a sound, an animation, or an idle break for a week
of real use. If it's still charming, ship it. If not, it's decoration.

---

## 5. Phases

Each phase is independently shippable and leaves the app in a better state than
it found it. Do not start a phase before its predecessor's exit criteria pass.

### Phase 0 — Foundations *(no user-visible change)*

Split the executable into a testable library plus a thin app shell, and stand up
the test target that currently doesn't exist.

- Create `PixelPetKit` library target + `PixelPet` executable target
- Move pure logic (state, palettes, ledge math, art) into the library
- Wire `Tests/PixelPetKitTests` against the library, with the existing
  `ledgeProvider` seam finally used
- Add golden-image test harness (see [TESTING.md](TESTING.md))
- CI: build + test on push

**Exit:** `swift test` runs and passes. No behavior change. Coverage on
`LedgeResolver` and `Geometry` above 80%.

### Phase 1 — The engine

The four bugs that are invisible on your own machine and obvious on everyone
else's.

- `Timer` → `DisplayLinkDriver` with `targetTimestamp` integration
- Frame-rate-independent physics (real `dt`, fixed-step accumulator)
- Single-source-of-truth coordinate flip in `Geometry`
- `.canJoinAllApplications` + `.stationary` + `.ignoresCycle`
- `PowerPolicy`: occlusion gating, thermal, low power, Reduce Motion
- Multi-display: stable display identity, hot-plug, disconnect migration

**Exit:** Pet is smooth on a 120 Hz display. Correct position with a secondary
display placed above the primary. `powermetrics` shows ~0 while occluded. Under
1% CPU idle, under 3% animating.

### Phase 2 — The art

- Master palette with hue-shifted five-step ramps per species
- Halo outline: dark silhouette + lit rim + contact shadow
- `SpriteGrid` offscreen rasterization at 1:1, integer-scale blit
- Layer decomposition with independent phase clocks
- Per-frame hold tables replacing the uniform 0.15 s tick
- Transition frames between states

**Exit:** Every sprite passes the three-background legibility test (white,
black, 50% noise) desaturated. No animation uses a uniform hold. Golden images
locked.

### Phase 3 — Aliveness

- `Attention`: cursor-contingent gaze under 100 ms
- Neko loop: chase → arrive → stare → groom → yawn → sleep → wake-startle
- `IdleDirector`: idle breaks on a randomized 8–20 s clock, rarity gradient
- Petting: click-and-hold lean
- Yield behavior: fade when overlapping the focused caret region
- Auto-hide on screen share, presentation, Focus

**Exit:** The pet visibly notices the cursor within 100 ms. Ten minutes of
observation produces at least three distinct unprompted behaviors.

### Phase 4 — The surfaces

- Template menu bar icon (1-bit pixel silhouette, `isTemplate`)
- Emoji stripped from every menu title; HIG capitalization and ellipses
- Settings window (`Settings` scene, `TabView`, grouped `Form`)
- First-run welcome: point at the menu bar, name the pet
- About panel; `applicationShouldHandleReopen`
- Sound: pooled `AVAudioPlayer`, pitch jitter, off by default
- Hand-drawn app icon at 1024 via Icon Composer

**Exit:** A fresh install on a clean account is comprehensible without
documentation. No emoji in any AppKit control.

### Phase 5 — Shipping

- Developer ID signing, Hardened Runtime, notarization, stapling
- Signed DMG + Homebrew cask; formula retired to legacy alias
- `SMAppService.mainApp` for launch at login
- Sparkle 2 with EdDSA appcast
- Landing page and README rewrite

**Exit:** Downloadable, double-clickable, no Gatekeeper warning, updates
in-place, appears in System Settings → Login Items under its own name.

### Phase 6 — Reach *(optional, post-1.0)*

- Sprite pack format + one-click import ([SPRITE-PACKS.md](SPRITE-PACKS.md))
- Transparent-background clip export
- Catppuccin / Gruvbox / Nord / Tokyo Night / Dracula recolors

These are shareability infrastructure, not polish. They are the engine behind
how Shimeji, Bongo Cat, and oneko actually spread — but they earn nothing until
Phases 1–4 make the pet worth sharing.

---

## 6. Budgets

Hard limits. A change that breaks one is not done.

| Budget | Limit | How measured |
| --- | --- | --- |
| CPU, idle/asleep | < 1% | Activity Monitor, 60 s average |
| CPU, animating | < 3% | Activity Monitor, 60 s average |
| CPU, occluded | ~0% | `powermetrics --samplers cpu_power` |
| Energy Impact | Never in "Using Significant Energy" | Battery menu, 12 h |
| Memory, resident | < 60 MB | Activity Monitor |
| App bundle | < 8 MB | `du -sh` |
| Cold launch to first frame | < 400 ms | Signposts |
| Gaze response latency | < 100 ms | Instrumented |
| Permissions requested | 0 | Fresh account install |
| Network connections | 0 | Little Snitch / `lsof` |

---

## 7. Risks

| Risk | Likelihood | Mitigation |
| --- | --- | --- |
| Homebrew disables non-Gatekeeper casks **Sept 1, 2026** | Certain | Phase 5 before then. Formulae are exempt today but the direction is one-way. |
| Layer-in-panel rewrite regresses perching | Medium | Golden-image + physics tests in Phase 0 land *before* Phase 1 touches motion. |
| 48×48 regrid is a full art redraw | High cost | Deferred to Phase 2 and gated behind ADR-0003. Ramps and outlines land first at 32×32 and carry over. |
| macOS 26.3 `NSWindow` custom-styleMask regressions | Low | Test the borderless panel on 26.3 specifically before Phase 1 exit. |
| Scope creep into features | High | The non-goals table. Adding to it requires an ADR. |

---

## 8. Open questions

- Does the pet default to *stationary* under Reduce Motion, or to slow linear
  motion? Leaning stationary — a moving desktop overlay is exactly the category
  the setting exists for.
- Does 48×48 ship in v2, or does v2 perfect 32×32 and defer the regrid? The
  ramp/outline/timing work is grid-independent and worth more. See ADR-0003.
- Name. "Pixel Pet" is a category label, not a product name. Naming the app
  after the pet is the stronger move, but it's a Phase 5 decision.
