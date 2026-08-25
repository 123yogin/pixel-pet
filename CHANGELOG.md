# Changelog

Notable changes to Pixel Pet. Format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow
[semantic versioning](https://semver.org/) as described in
[docs/RELEASE.md](docs/RELEASE.md#6-versioning).

Written for the people who use the app, not for the people who wrote it.

## [Unreleased] — v2

The craft pass. No new features. Full plan in
[docs/V2-PLAN.md](docs/V2-PLAN.md).

### Breaking — the roster is now two pets
- **Only the cat and the octopus remain.** Retired: Tuxedo Black Cat, Shiba Inu
  Dog, Capybara, Cocoa Capybara, Coral Octopus. Four species shared three bodies —
  the dog was literally drawn with the cat's — so every pose fix had to be made
  four times and the two animals with genuinely distinct silhouettes each got a
  quarter of the attention. Two pets is what makes bringing the art up to standard
  affordable.
- If you had a retired pet selected, the app falls back to Orange Calico Neko on
  next launch rather than starting with no pet.

### Changed — the controls
- **The right-click menu went from fourteen items to four:** choose pet, perch on
  window edges, reset position, quit. The menu bar adds "Hide Pet".
- Removed: the six pose commands (Stretch, Groom, Play, Eat, Sit, Sleep) — four of
  them were poses the pet already strikes on its own; Walk Left / Walk Right, which
  dragging already does; "Sit on Nearest Window", which perching already does; and
  a disabled row that repeated the pet's name above its own checkmark.
- Removed **Follow Mouse Pointer**, which never followed anything: it walked to the
  cursor once and sat down. It also switched gravity off while active, so a perched
  pet snapped to the floor instead of falling.
- **New:** the pet now wanders the desktop by itself. It never did before — every
  horizontal move came from a menu item, so a pet left alone stayed exactly where it
  was. Cats wander more than octopuses.

### Added
- **Stay Where I Put It.** Gravity off: drop the pet anywhere and that height becomes
  its floor. It still wanders horizontally, sits and sleeps there — only the falling
  stops. Off by default; "Perch on Window Edges" greys out while it is on, because
  landing on a window edge needs something to pull the pet down onto it.

### Fixed — perching and falling
- **The pet no longer falls off a window six ticks after landing on it.** The
  decimated perch poll asked the window server about the window directly instead of
  going through the same source as the rest of the window list; against any injected
  layout it concluded the perch had closed and dropped the pet. It worked in
  production, which is exactly why it survived a year.
- **Fixed the pet landing in the wrong place on multi-display Macs.** The Quartz→
  AppKit coordinate flip was anchored to the first element of an unordered screen
  array — correct on a laptop by accident, wrong the moment a second display sits
  above the primary. It is now anchored to the screen at the coordinate origin.
- **Windows are solid from the first frame.** The initial window enumeration was
  asynchronous, so for a few frames at launch the pet fell through anything under it.
- The foot position is now measured from the pose the pet is actually in. A single
  idle-derived value left it floating in some poses and sunk into the ledge in others.
- The window list is no longer read on a background thread via `NSScreen`, which is
  main-thread-only.

### Changed — motion
- **One vsync-locked clock replaces four drifting `Timer`s.** Motion is now smooth
  on 120 Hz displays instead of a 30 Hz timer beating against the refresh rate, and
  the pet does no work at all when it is behind a fullscreen window or the screen is
  locked.
- **Animation timing is per-frame instead of a flat 0.15 s for everything.** A
  breath rises slower than it falls; a walk holds its contacts longer than its
  passes; a stretch pauses at full extension. This is the change that stops the
  animation reading as mechanical.
- **Blinking runs on its own randomized clock** rather than on the frame counter, so
  it no longer lands at the same point in every breath.
- **Physics is frame-rate independent.** A drop now lands at the same instant on any
  display; previously the same fall covered ~5% more ground at 30 Hz than at 120 Hz.
- Idle CPU is down from ~2.7% to ~0.6%, and resident memory from ~55 MB to ~28 MB.

### Changed — the art
- **The cat has been redrawn.** It had rectangular ears, a head one and a half times
  the height of its body, and a stub tail; it read as a boxy bear. It now has pointed
  ear triangles, a head:body of about 1:2, a long tail tapering 3→2→1 in a shallow S,
  and four legs that read as four legs. Sitting and sleeping were redrawn to match —
  they were still face-on, so the pet appeared to change species whenever it sat.
- Hue-shifted four-step colour ramps per skin, replacing seven flat colours
- A dark silhouette outline with a lit rim along every top-facing edge, so the pet
  reads against any wallpaper
- Real contact shadows, hard-edged and sized from the pose rather than the sprite box
- **Fixed:** the walk stuttered. Every species phased its legs so that two of the
  four gait beats were identical; the cycle now has two contacts and two passes,
  told apart by which pair of legs is off the ground.
- Detached decorations (the octopus's sleepy bubbles) no longer get a heavy outline

### Planned — Phase 0, foundations
- Split into a testable `PixelPetKit` library and a thin app shell
  ([ADR-0007](docs/adr/0007-library-app-split.md))
- First working test suite, including golden-image rendering tests

### Planned — Phase 1, the engine
- Vsync-locked, refresh-rate-adaptive motion — smooth on ProMotion displays
  ([ADR-0002](docs/adr/0002-display-link-over-timer.md))
- Frame-rate-independent physics
- **Fixed:** the pet landing in the wrong place on multi-display Macs
- **Fixed:** the pet not appearing over other apps' fullscreen windows
- Stops doing any work when it can't be seen; respects Low Power and thermal
  pressure
- Handles displays being connected, disconnected, and rearranged

### Planned — Phase 2, the art
- Hue-shifted colour ramps and proper outline discipline, so the pet reads
  clearly against any wallpaper
- Contact shadows, so it sits on surfaces instead of floating over them
- Per-animation frame timing — no more uniform 6.7 fps for everything
- Independently animated ears, tail, and eyes
- The dog gets its own body instead of being a recoloured cat

### Planned — Phase 3, aliveness
- The pet watches your cursor
- A proper sleep ladder: gets drowsy, falls asleep, startles awake
- Occasional unprompted behaviours, including rare ones
- Petting — click and hold
- Gets out of the way when it would cover what you're reading

### Planned — Phase 4, the surfaces
- A real menu bar icon that adapts to light and dark
- A Settings window
- A first launch that tells you where the pet went
- Sound that isn't the system error beep, off by default

### Planned — Phase 5, shipping
- Signed and notarized — no Gatekeeper warnings
  ([ADR-0006](docs/adr/0006-developer-id-signing.md))
- Proper launch-at-login that appears in System Settings
- In-app updates

### Breaking
- **Requires macOS 14 or later** (was macOS 13). Needed for the display-link API
  that fixes motion smoothness — see
  [ADR-0002](docs/adr/0002-display-link-over-timer.md).

---

## [1.0.0] — 2026-08-14

First release.

### Added
- Seven pets across four species: Orange Calico Neko, Tuxedo Black Cat, Shiba Inu
  Dog, Capybara, Cocoa Capybara, Violet Octopus, Coral Octopus
  *(trimmed to two in v2 — see Unreleased)*
- Every sprite drawn in code — no image files ship with the app
- Perching: drop the pet on any window and it lands on the title bar, rides along
  when the window moves, and falls when the window closes
- Species-appropriate actions — a cat chases yarn, an octopus cracks open a crab
- Walking, following the cursor, sitting, sleeping, grooming, stretching, eating
- Drag the pet anywhere; click it for a reaction; right-click for the full menu
- Menu bar item for visibility, perching, and quitting
- Custom artwork support: drop PNGs in
  `~/Library/Application Support/PixelPet/Assets` to replace any sprite
- App icon generated from the pet's own sprite art at build time
- Homebrew formula that builds from source, avoiding Gatekeeper warnings

### Known issues
- The pet can land in the wrong place on multi-display setups
- Doesn't appear over other applications' fullscreen windows
- Motion is capped at 30 fps and judders on 120 Hz displays
- Keeps running its animation loop even when completely hidden
- The Shiba Inu is drawn with the cat's body *(retired in v2)*
