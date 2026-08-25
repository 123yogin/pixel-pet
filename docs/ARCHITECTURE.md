# Architecture — v2

## 1. The problem with v1's shape

v1 is a single executable target. Everything — sprite math, ledge physics,
palette construction, AppKit windows, menu wiring — lives in one module that
cannot be imported. That has three consequences:

1. **Nothing is testable.** `Tests/PETTests/PETTests.swift` imports a module
   named `PET` that doesn't exist (the module is `PixelPet`), and `Package.swift`
   declares no test target anyway. The file has never compiled.
2. **`PetEngine` is four objects wearing one coat.** It owns the behavior state
   machine, the physics integrator, the window observer, and the persistence
   layer, plus four `Timer`s. Changing any one of those risks the others.
3. **Pure logic is trapped behind AppKit.** `support(footCenterX:feetY:floorY:)`
   is a pure function over ledges — exactly the thing you want a test for — but
   it can only be reached through a class whose `init` calls `NSScreen.main`.

`PetEngine` already carries the seam that proves the author saw this coming:

```swift
public var ledgeProvider: () -> [WindowLedge] = { WindowLedgeFinder.currentLedges() }
```

That injection point exists and is used exactly zero times. v2 makes it load-bearing.

## 2. Target shape

Two targets: a library with no app lifecycle, and a thin shell that owns AppKit.

```
Sources/
├── PixelPetKit/                    ← library, testable, no NSApplication
│   ├── Core/
│   │   ├── PetState.swift          state enum, transience, movement
│   │   ├── PetSpecies.swift        species, actions, idle repertoire
│   │   ├── PetSkin.swift           skin → species → palette identity
│   │   └── Preferences.swift       UserDefaults-backed, protocol-fronted
│   ├── Time/
│   │   ├── FrameClock.swift        variable-hold sequencer
│   │   ├── PhaseClock.swift        independent per-layer clocks
│   │   └── Cadence.swift           randomized intervals (blink, twitch, idle)
│   ├── Behavior/
│   │   ├── BehaviorMachine.swift   state graph + transitions + guards
│   │   ├── IdleDirector.swift      idle breaks, rarity gradient
│   │   ├── Attention.swift         cursor contingency, gaze vector
│   │   └── Yielding.swift          when to fade, hide, or move away
│   ├── Physics/
│   │   ├── Body.swift              position, velocity, foot inset
│   │   ├── Integrator.swift        fixed-step accumulator
│   │   ├── Spring.swift            critically damped follow
│   │   ├── Ledge.swift             WindowLedge value type
│   │   └── LedgeResolver.swift     support/perch/step-up math — pure
│   ├── Art/
│   │   ├── Palette.swift           master palette, ramp construction
│   │   ├── SpriteGrid.swift        48×48 index buffer
│   │   ├── SpriteComposer.swift    layer composition → grid
│   │   ├── SpriteCache.swift       bounded LRU, CGImage
│   │   ├── PackLoader.swift        custom sprite packs
│   │   └── Species/
│   │       ├── CatArtist.swift
│   │       └── OctopusArtist.swift
│   └── Platform/
│       ├── Geometry.swift          ★ the only coordinate flip in the codebase
│       ├── ScreenRegistry.swift    stable display identity, hot-plug
│       ├── WindowObserver.swift    event-driven + targeted polling
│       ├── DisplayLinkDriver.swift vsync-locked tick
│       └── PowerPolicy.swift       occlusion, thermal, low power, reduce motion
│
└── PixelPet/                       ← executable, owns AppKit and lifecycle
    ├── main.swift
    ├── AppDelegate.swift
    ├── Stage/
    │   ├── PetPanel.swift          NSPanel host
    │   ├── PetLayer.swift          CALayer the sprite actually lives in
    │   └── HitMask.swift           per-pixel input routing
    ├── MenuBar/
    │   ├── MenuBarController.swift
    │   ├── StatusIcon.swift        template image, state-driven
    │   └── PetMenu.swift           shared menu builder
    ├── Settings/
    │   ├── SettingsScene.swift
    │   └── Panes/
    ├── Onboarding/
    │   └── WelcomeWindow.swift
    └── Audio/
        └── SoundBoard.swift        pooled AVAudioPlayer, pitch jitter

Tests/
└── PixelPetKitTests/
    ├── LedgeResolverTests.swift
    ├── GeometryTests.swift
    ├── FrameClockTests.swift
    ├── BehaviorMachineTests.swift
    ├── PaletteTests.swift
    └── GoldenImageTests.swift
```

**The rule that keeps this honest:** `PixelPetKit` must not import `AppKit` for
anything but geometry types. If a file in the library needs `NSApplication`,
`NSScreen`, `NSWindow`, or `NSEvent`, it is in the wrong target. The only
exceptions are `Platform/`, which exists precisely to quarantine those, and the
art code's use of `CoreGraphics`.

## 3. Data flow

One direction. The display link drives everything; nothing else schedules work.

```
DisplayLinkDriver          (vsync, targetTimestamp)
        │
        ▼
   PowerPolicy.shouldTick  ── no ──▶ (suspend; zero work)
        │ yes
        ▼
   Attention.update(cursor)         ─┐
   WindowObserver.sample()           │  inputs
   Integrator.advance(dt)            │
        │                            │
        ▼                            │
   BehaviorMachine.advance(dt) ◀─────┘
        │  emits (state, phase, transition)
        ▼
   FrameClock.frame(for: state, elapsed)
        │  emits frame index + hold remaining
        ▼
   SpriteComposer.compose(species, skin, state, frame, phases, gaze)
        │  cache hit? ──▶ CGImage
        ▼
   PetLayer.contents = image
   PetLayer.position = Geometry.snapped(body.position)
```

Three properties fall out of this:

- **One clock.** v1 had four `Timer`s at 0.15 s, 0.03 s, 0.35 s, and a random
  8–16 s. They drift against each other and none can be suspended coherently.
  v2 has one tick with decimated consumers (`WindowObserver` samples every 6th
  tick; `IdleDirector` counts down in seconds of accumulated `dt`).
- **Suspension is a single decision.** `PowerPolicy` is the only thing that can
  stop the loop, so "did we stop everything?" has one answer.
- **Rendering is a pure function of state.** `compose()` takes a value and
  returns an image. That is what makes golden-image tests possible.

## 4. Threading

| Work | Thread | Why |
| --- | --- | --- |
| Display link callback | Main | Touches `CALayer`, must not hop |
| Physics, behavior, frame clock | Main | Microseconds of work; hopping costs more |
| Sprite composition (cache miss) | Main | Bounded: ~90 unique frames per species, warmed at launch |
| Sprite cache warming | `.utility` queue, at launch | Removes first-frame hitches |
| Window enumeration | `.utility` serial queue | IPC to WindowServer; must never block the display link |
| Pack loading, file I/O | `.utility` queue | Disk |
| Audio | `AVAudioPlayer` internal | Preloaded, `prepareToPlay()` called |

**The hard rule:** `WindowObserver` never blocks the tick. It publishes its last
good sample; the tick reads whatever is there. A stale ledge for one frame is
invisible. A blocked tick is not.

## 5. The seams that matter

Each of these exists so a test can replace the world.

```swift
public protocol LedgeSource      { func currentLedges() -> [WindowLedge] }
public protocol ScreenSource     { var screens: [ScreenInfo] { get } }
public protocol CursorSource     { var location: CGPoint { get } }
public protocol Clock            { var now: TimeInterval { get } }
public protocol PowerState       { var shouldAnimate: Bool { get }
                                   var reduceMotion: Bool { get } }
```

`LedgeResolver`, `Integrator`, and `BehaviorMachine` take these as
dependencies and touch no globals. In production `AppDelegate` injects the
AppKit-backed implementations; in tests, fixtures.

This is the fix for the orphaned test file: the tests import `PixelPetKit`,
construct a `LedgeResolver` over a fixed desktop layout, and assert on perching
math without a running app.

## 6. Rendering: why a layer, not a window

v1 calls `setFrame` on the panel every physics tick — 30 window-geometry changes
per second, each an IPC round trip to WindowServer, each (since Sonoma)
synchronized to vsync.

v2 separates the two:

- **The `CALayer` moves every frame.** Pure compositing, handled by the render
  server without a round trip through our process.
- **The `NSPanel` moves rarely.** It is sized to roughly 4× the sprite bounds
  and only repositions when the pet approaches its edge — a few times per
  second, coarsely.

The tempting alternative — one transparent full-screen window — is rejected.
A 14" Retina backing store is ~95 MB *per display*, and a transparent surface
recompositing every frame is measurably expensive. A small panel gets
layer-smooth motion with a tiny backing store. See
[PLATFORM.md](PLATFORM.md#2-the-stage) for the panel/layer contract.

## 7. Migration map

| v1 file | Becomes | Notes |
| --- | --- | --- |
| `main.swift` | `PixelPet/main.swift` | Unchanged |
| `AppDelegate.swift` | `PixelPet/AppDelegate.swift` | Gains dependency wiring |
| `PetState.swift` | `Kit/Core/PetState+PetSpecies+PetSkin` | Split by type; logic unchanged |
| `PetEngine.swift` | `Kit/Behavior/*` + `Kit/Physics/*` + `Kit/Platform/*` | **Dissolved.** See below |
| `PetPanel.swift` | `PixelPet/Stage/PetPanel` + `PetLayer` + `HitMask` | Menu building moves out |
| `PetSpriteView.swift` | `PixelPet/Stage/PetLayer.swift` | SwiftUI host replaced by a layer |
| `PetSkinMenu.swift` | `PixelPet/MenuBar/PetMenu.swift` | Absorbs the panel's menu code |
| `MenuBarManager.swift` | `PixelPet/MenuBar/MenuBarController` + `StatusIcon` | |
| `WindowLedges.swift` | `Kit/Physics/Ledge` + `Kit/Platform/WindowObserver` + `Geometry` | The flip moves to `Geometry` |
| `PixelArtGenerator.swift` | `Kit/Art/*` | 1,024 lines → composer + 4 artists + palette |

**`PetEngine` dissolves into:**

| Current responsibility | Moves to |
| --- | --- |
| `@Published state`, `enter()`, transient timeouts | `BehaviorMachine` |
| `scheduleIdleActions()` | `IdleDirector` |
| `updatePhysics()`, gravity, `velocityY` | `Integrator` + `Body` |
| `support()`, `stepUpTolerance`, perch selection | `LedgeResolver` |
| `refreshLedges()`, `perchedWindowNumber` ride-along | `WindowObserver` + `PerchTracker` |
| `savedSkin()`, `savedPerchSetting()` | `Preferences` |
| Four `Timer`s | `DisplayLinkDriver` + decimation |
| `footInset` caching | `SpriteCache` |

Nothing in that table is a rewrite. It is the same math, moved somewhere it can
be tested and suspended.

## 8. Sequencing

Phase 0 does the move with **no behavior change** — same constants, same
physics, same sprites, verified by golden images captured *before* the move.
Every later phase then changes one subsystem at a time against a test suite that
already exists.

Doing it in the other order — improving the art or the timing first, then
restructuring — means the restructure has no safety net and every regression
looks like an art change.

## 9. Dependencies

None, still. No SPM dependencies in `PixelPetKit`. The app shell gains exactly
one, in Phase 5:

- **Sparkle 2** — auto-update. Justified because without it, a user who installs
  outside Homebrew has no update path at all.

Anything else needs an ADR.
