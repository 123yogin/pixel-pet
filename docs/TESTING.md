# Testing — v2

---

## 1. Where things stand

**163 tests across 10 suites, all passing.** Run them with `./Scripts/test.sh`.

Before Phase 0 there were none. `Tests/PETTests/PETTests.swift` had never
compiled — it did `@testable import PET` while the module was named `PixelPet`,
and `Package.swift` declared no test target, so `swift test` never tried.

### Running the suite

**Use `./Scripts/test.sh`, not `swift test` directly.**

Swift Testing ships inside the Command Line Tools, but when full Xcode is absent
SwiftPM puts neither `Testing.framework` nor `lib_TestingInterop.dylib` on the
compile, link, or runtime paths. Plain `swift test` fails with `no such module
'Testing'`, and adding only `-F` gets you a clean build that then dies in `dlopen`.
The script supplies both search paths and both rpaths, and short-circuits to plain
`swift test` when full Xcode is installed. Pass through any flags:

```bash
./Scripts/test.sh                          # everything
./Scripts/test.sh --filter Geometry        # one suite
./Scripts/test.sh --scratch-path /tmp/x    # isolated build dir
```

### Current coverage

| Suite | Tests | Covers |
| --- | ---: | --- |
| `GeometryTests` | 24 | The coordinate flip, across 7 display arrangements |
| `LedgeResolverTests` | 13 | Perching, step-up, ride-along, narrow windows |
| `IntegratorTests` | 9 | Frame-rate independence, sleep/wake clamping, events |
| `SpringTests` | 7 | Convergence, damping, stability at 10 Hz |
| `FrameClockTests` | 13 | Tick-rate independence, catch-up clamping, handoff |
| `CadenceTests` | 12 | Seeded determinism, blink distribution |
| `AnimationLibraryTests` | 16 | Hold tables, the no-uniform-timing guard |
| `BehaviorMachineTests` | ~20 | Every transition guard, the sleep ladder |
| `IdleDirectorTests` | ~10 | Rarity gradient over a simulated week |
| `AttentionTests` | ~10 | The 100 ms gaze latency budget |
| `PaletteTests` | 12 | Ramp rules — hue shift, saturation curve, legibility |
| `SpriteGridTests` | 13 | Compositing, mirroring, foot inset |
| `PowerPolicyTests` | 12 | Occlusion bitfield, rate bands, live Reduce Motion |

`PetEngine`'s `ledgeProvider` seam — built for testing and used zero times in
v1 — is now the pattern the whole `Physics/` layer follows.

---

## 2. Strategy

The library/app split in [ARCHITECTURE.md](ARCHITECTURE.md) exists mostly for
this. Everything worth testing is a pure function over values; everything that
isn't lives in the app shell and is verified by hand.

| Layer | Tested how | Target |
| --- | --- | --- |
| `LedgeResolver`, `Geometry`, `Integrator`, `Spring` | Unit, pure | > 90% |
| `FrameClock`, `BehaviorMachine`, `IdleDirector`, `Attention` | Unit, injected clock + seeded RNG | > 85% |
| `Palette`, `SpriteComposer`, artists | Golden images | Every (skin, state, frame) |
| `PackLoader` | Fixture packs, valid and hostile | Every validation rule |
| `PowerPolicy`, `WindowObserver` | Unit against fake notifications | Behavior, not AppKit |
| `PetPanel`, menus, settings | **Manual checklist** (§7) | — |

**Not chasing a coverage number.** The goal is that the four Phase-1 bug classes
— coordinate flips, frame-rate dependence, state transitions, suspension — cannot
silently regress.

---

## 3. The test targets

```swift
.testTarget(
    name: "PixelPetKitTests",
    dependencies: ["PixelPetKit"],
    resources: [.copy("Fixtures")]
)
```

Swift Testing (`import Testing`), matching the existing stub's intent.

```
Tests/PixelPetKitTests/
├── GeometryTests.swift
├── LedgeResolverTests.swift
├── IntegratorTests.swift
├── FrameClockTests.swift
├── BehaviorMachineTests.swift
├── AttentionTests.swift
├── PaletteTests.swift
├── PackLoaderTests.swift
├── GoldenImageTests.swift
└── Fixtures/
    ├── Golden/               ← reference PNGs, checked in
    ├── Packs/                ← valid + deliberately broken
    └── Layouts/              ← desktop layouts as JSON
```

---

## 4. The tests that matter most

### 4.1 Geometry — the flip

This is the bug most likely to be shipped and least likely to be noticed on the
developer's own machine.

```swift
@Test func flipUsesOriginScreenNotMainScreen() {
    // Primary at (0,0) 1920×1080. Secondary ABOVE it at (0,1080).
    // A window on the secondary at Quartz y=100 must land in the upper screen,
    // not 100pt from the top of the primary.
}
```

Layout fixtures to cover, each as JSON in `Fixtures/Layouts/`:

| Layout | Catches |
| --- | --- |
| Single display | Baseline |
| Secondary to the right | Nothing — this is the one that always passes |
| **Secondary above primary** | Negative Quartz y. Breaks naive implementations. |
| Secondary below primary | Reversed sign |
| Secondary left of primary (negative x) | X-origin assumptions |
| Mixed scale (2× primary, 1× secondary) | Backing-scale conflation |
| Primary is *not* `screens[0]` | The `NSScreen.main` confusion directly |

### 4.2 LedgeResolver — perching

Directly ports v1's `support(footCenterX:feetY:floorY:)` and the perch selection
in `commandPerchOnNearestWindow()`, both of which are pure and currently
unreachable from a test.

- Picks the highest ledge at or below the feet
- Respects `stepUpTolerance` — steps up 4 pt, walks past 5
- Falls to `floorY` when no ledge supports the x
- Overlapping windows: the topmost wins
- **A window narrower than the pet centres the pet on it** (v1 handles this; keep
  it)
- Walking off the right edge of a ledge begins a fall
- The perched window disappearing begins a fall
- The perched window moving carries the pet, clamped to the new bounds

### 4.3 FrameClock — frame-rate independence

The property that makes the whole v2 motion story true:

```swift
@Test func animationSpeedIsIndependentOfTickRate() {
    // Same sequence advanced by 120 × (1/120)s and by 60 × (1/60)s
    // must land on the same frame index.
}

@Test func longDtSnapsInsteadOfFastForwarding() {
    // A 30-second dt (machine woke) must not run 200 frames.
}
```

Plus: hold sequencing, loop wrap, non-looping `then`.

### 4.4 BehaviorMachine — the guards

Every guard in [ANIMATION.md](ANIMATION.md#52-guards) gets a test, because each
one is a rule that would otherwise be enforced by scattered `if` statements:

- No idle break while dragged, falling, or under a user command
- No blink during sleep or a transient
- No transient interleaving
- **Every transient returns to `idle`** — assert over all of them, not one
- `perchOnWindows == false` disables ledge-driven transitions

### 4.5 Attention — the latency assertion

```swift
@Test func gazeRespondsWithin100ms() {
    // Scripted cursor jump; advance the clock in 1/120s steps;
    // assert the gaze offset changed within 12 ticks.
}
```

This is the one behavioral guarantee in the app with a number attached, from the
contingency research. It gets a test so it can't quietly rot.

### 4.6 Palette — the ramp rules

```swift
@Test func rampsAreHueShifted()      // ≥12° rotation between adjacent steps
@Test func saturationPeaksMidRamp()  // not monotonic
@Test func brightnessIsMonotonic()
@Test func noPureBlackOrWhite()
@Test func inkIsSharedAcrossSpecies()
```

These are cheap and they encode the argument. If someone later "simplifies" a
palette back to `base × 0.7`, the build fails with a message that explains why
that's wrong.

---

## 5. Golden images

The safety net that makes the Phase 0 restructure safe and the Phase 2 art change
reviewable.

**Process:**

1. **Before Phase 0 touches anything**, render every `(skin, state, frame)` at
   96 pt and write PNGs to `Fixtures/Golden/`. That's 7 × 13 × 4 = 364 images,
   ~2 MB.
2. `GoldenImageTests` re-renders and compares byte-exact.
3. Phase 0 must produce **zero** differences. That is its exit criterion.
4. Phase 2 will produce differences everywhere — that's the point. Regenerate
   deliberately with `swift run golden-update`, and **review the diff frame by
   frame** before committing. A wall of "everything changed" with no review is how
   art regressions ship.

Also generate a **contact sheet** — all frames of one skin on one PNG — as a build
artifact. It's the fastest way to spot a broken frame, and it's the review
surface for Phase 2.

**Legibility test**, automated, run over every golden image:

```swift
@Test func everySpriteReadsOnEveryBackground() {
    // Desaturate; composite on white, black, and 50% noise.
    // Assert ≥20% RMS value contrast against each.
}
```

This is the "any wallpaper" requirement from
[RENDERING.md](RENDERING.md#4-outline-strategy--the-any-wallpaper-problem) turned
into a gate. The dark skins — Tuxedo, Cocoa, Violet — are the ones that will fail
first.

---

## 6. Performance budgets

Enforced by hand at phase exits, not in CI — CI machines are too noisy for
microbenchmarks.

| Budget | Limit | Measured by |
| --- | --- | --- |
| CPU, idle | < 1% | Activity Monitor, 60 s |
| CPU, animating | < 3% | Activity Monitor, 60 s |
| CPU, occluded | ~0% | `powermetrics --samplers cpu_power,gpu_power` |
| Memory | < 60 MB | Activity Monitor |
| Cold launch → first frame | < 400 ms | `os_signpost` |
| Sprite cache miss | < 2 ms | `os_signpost` |
| Window enumeration | < 5 ms, off-main | `os_signpost` |
| Bundle size | < 8 MB | `du -sh` |

`powermetrics` is the trustworthy source; `ioreg`-derived numbers are misleading
for anything with a foreground view.

Add `os_signpost` intervals around the tick, composition, and window enumeration
so Instruments traces are readable without instrumenting them each time.

---

## 7. Manual checklist

Everything AppKit-shaped. Run at each phase exit; the whole thing takes about
fifteen minutes.

**Displays**
- [ ] Second display **above** the primary — pet lands on the right ledges
- [ ] Second display with a different scale factor — sprite stays crisp crossing over
- [ ] Disconnect the display the pet is on — it migrates, doesn't vanish
- [ ] Sleep, undock, wake — pet is somewhere valid
- [ ] Notched MacBook — pet walks the top edge without clipping

**Spaces and modes**
- [ ] Another app's fullscreen — pet appears (this is the `.canJoinAllApplications` fix)
- [ ] Stage Manager on — pet doesn't participate in layout
- [ ] Mission Control — pet is hidden, doesn't get scaled
- [ ] Switch Spaces — pet follows
- [ ] Screen saver, lock, unlock — suspends and resumes

**Input**
- [ ] Clicking a transparent pixel hits the app underneath
- [ ] Clicking the sprite doesn't steal focus from a text editor mid-typing
- [ ] Right-click menu opens at the cursor
- [ ] Drag is smooth and doesn't fight the physics
- [ ] Cursor becomes a pointing hand over the sprite only

**Energy**
- [ ] `powermetrics` shows ~0 while occluded by a fullscreen window
- [ ] Low Power Mode reduces the frame rate
- [ ] Doesn't appear in "Using Significant Energy" after a working day

**Accessibility**
- [ ] Reduce Motion — pet stops travelling, still breathes
- [ ] Toggling Reduce Motion mid-session takes effect **without a restart**
- [ ] VoiceOver doesn't announce a mystery window
- [ ] Every pet action is reachable from the menu bar menu

**Chrome**
- [ ] Menu bar icon correct in light, dark, and Reduce Transparency
- [ ] Icon position survives a relaunch
- [ ] ⌘, opens Settings from the menu
- [ ] Relaunching from Finder pulses the status item
- [ ] No emoji in any AppKit control

**Fresh install**
- [ ] Clean user account: no permission prompts, ever
- [ ] Welcome window appears once and never again
- [ ] Little Snitch / `lsof`: zero network connections

---

## 8. CI

GitHub Actions on `macos-latest`:

```yaml
- swift build -c release
- swift test
- ./Scripts/build-app.sh          # the bundle must actually assemble
- ./Scripts/validate-packs.sh     # reference packs stay valid
```

Not in CI: performance budgets (too noisy) and the manual checklist (can't be).

Add golden-image comparison to CI **only** once it's stable across macOS minor
versions — CoreGraphics rasterization can shift between releases, and a golden
suite that fails on an OS update trains people to ignore it.
