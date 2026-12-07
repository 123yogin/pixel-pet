# Pixel Pet

A native macOS desktop companion built with Swift and AppKit that walks your screen, perches on open windows without requesting system permissions, and renders every sprite procedurally in code.

[![CI](https://github.com/123yogin/pixel-pet/actions/workflows/ci.yml/badge.svg)](https://github.com/123yogin/pixel-pet/actions/workflows/ci.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)
![Swift 6](https://img.shields.io/badge/Swift-6-orange)

## Features

- **Procedural pixel-art rendering:** All sprites are generated at runtime through an indexed grid and hue-shifted color ramps (`SpriteComposer`, `MasterPalette`, `SpriteGrid`, `ContactShadow`) with silhouette outlines, top-edge rim highlights, pose-sized contact shadows, and an LRU `CGImage` cache (`SpriteRenderer`). No image files are checked into the repository; `Scripts/build-app.sh` also generates and embeds `PixelPet.icns` from the sprite pipeline at build time via `IconGenerator` and `iconutil`.
- **Two distinct companions:** Switch between **Orange Calico Neko** and **Violet Octopus** (`PetSkin`) from the menu bar, pet context menu, or Settings window. Each species has its own animations, idle repertoire, and wander frequency (`PetSpecies`).
- **Autonomous behavior & tactile physics:** The pet wanders across the desktop, sits, stretches, grooms, plays, eats, sleeps, and blinks on a randomized clock (`PetEngine`, `FrameClock`, `BlinkCadence`). Drag and flick it to throw it with smoothed cursor velocity and ground friction (`Integrator`), click it to trigger a happy reaction, or enable **Stay Where I Put It** to pin it at any height with gravity disabled.
- **Permission-free window perching:** Reads only window bounds, layer, alpha, and owner PID via `CGWindowListCopyWindowInfo` (`WindowLedgeFinder`, `WindowObserver`)—never window titles—so macOS never prompts for Screen Recording or Accessibility permissions. Perched pets ride along as windows move and drop when they close, across multi-display setups (`ScreenRegistry`, `Geometry`).
- **Vsync-locked & energy-aware:** Driven by a single `NSView.displayLink` (`DisplayLinkDriver`) coupled to `PowerPolicy`, which throttles when idle and suspends animation completely during window occlusion, system or display sleep, screen lock, screensaver, and inactive user sessions, while respecting Low Power Mode, thermal pressure, and Reduce Motion (`accessibilityDisplayShouldReduceMotion`).
- **Zero-steal floating stage:** Renders inside a `.nonactivatingPanel` (`PetPanel`) using Core Animation layers (`PetLayer`) and a bitset alpha mask (`HitMask`) so transparent pixels pass clicks through to underlying apps and the pet never steals window focus.
- **Native macOS controls:** Includes a template menu-bar status icon (`StatusIcon`, `MenuBarManager`) that dims while sleeping and pulses on state changes, a shared context/status menu (`PetMenu`), a first-launch welcome flow (`WelcomeWindowController`), a SwiftUI Settings window (`SettingsWindowController`) with Launch at Login (`SMAppService.mainApp`), and haptic feedback (`SoundBoard`). Makes no network connections and collects no analytics.

## Tech stack

- **Language & Build:** Swift 6 (`swift-tools-version: 6.0`), Swift Package Manager (`Package.swift`), zero third-party package dependencies
- **Apple Frameworks:** AppKit, SwiftUI, CoreGraphics, QuartzCore, Combine, AVFoundation, CoreAudio, ServiceManagement
- **Testing:** Swift Testing (`PixelPetKitTests` test target in `Tests/PixelPetKitTests/`)
- **Tooling & CI:** Shell build/test/release scripts (`Scripts/`), `IconGenerator` + `iconutil` for `.icns` app icon generation, `codesign` (ad-hoc signing), Homebrew formula (`Formula/pixel-pet.rb`), GitHub Actions on `macos-15` (`.github/workflows/ci.yml`)

## Architecture

```mermaid
flowchart LR
    DL[DisplayLinkDriver] -->|vsync dt| ENG[PetEngine]
    PP[PowerPolicy] -->|shouldAnimate and rate| DL
    PP -->|reduceMotion| ENG
    WO[WindowObserver and ScreenRegistry] -->|ledges and screens| ENG
    ENG -->|position and state| PANEL[PetPanel and StageView]
    SR[SpriteRenderer] -->|CGImage and HitMask| PANEL
    ENG -->|land and pet events| SB[SoundBoard]
    ENG -->|awake and state| MB[MenuBarManager]
    PREFS[Preferences] <-->|sync| APP[AppDelegate]
    APP --> ENG
    APP --> PANEL
    SETTINGS[Settings and Welcome Windows] <--> PREFS
```

The codebase separates a pure, testable core library (`PixelPetKit`) from a thin AppKit shell (`PixelPet`), plus a build-time `IconGenerator` executable target that renders the `.icns` app icon directly from the pet's sprite pipeline.

## Project structure

```text
.
├── .github/workflows/
│   └── ci.yml                 # macOS-15 Swift Testing + .app bundle CI workflow
├── Assets/
│   └── README.md              # Custom PNG naming convention documentation
├── Formula/
│   └── pixel-pet.rb           # Homebrew formula (builds from source)
├── Scripts/
│   ├── IconGenerator/         # Generates PixelPet.iconset from PixelPetKit sprites
│   ├── build-app.sh           # Builds & ad-hoc signs build/PixelPet.app (--universal optional)
│   ├── prepare-release.sh     # Stamps Formula/pixel-pet.rb with tag tarball sha256
│   └── test.sh                # Runs Swift Testing suite (handles CLT & full Xcode paths)
├── Sources/
│   ├── PixelPet/              # AppKit shell: AppDelegate, Stage, MenuBar, Settings, Onboarding, Audio
│   └── PixelPetKit/           # Core library: Art, Behavior, Core, Physics, Platform, Time
├── Tests/
│   └── PixelPetKitTests/      # Unit, physics, perching, cadence, power, and sprite tests
├── docs/                      # Architecture specs, design system, release guide, and ADRs
├── Package.swift              # SwiftPM manifest (macOS 14+, Swift 6.0)
└── run.sh                     # Runs `swift run PixelPet`
```

## Run locally

### Prerequisites

- macOS 14 (Sonoma) or newer
- Xcode Command Line Tools (`xcode-select --install`) or full Xcode with a Swift 6 toolchain
- No environment variables or `.env` files are required.

### Run tests

Use `./Scripts/test.sh` rather than plain `swift test` so Swift Testing framework search and runtime paths are configured cleanly when using Xcode Command Line Tools alone:

```bash
./Scripts/test.sh
```

### Run directly from source

```bash
./run.sh
# or directly via SwiftPM:
swift run PixelPet
```

### Build and launch the `.app` bundle

```bash
./Scripts/build-app.sh
open build/PixelPet.app
```

To build a universal (`arm64` + `x86_64`) bundle:

```bash
./Scripts/build-app.sh build --universal
```

### Install via Homebrew (builds from source)

```bash
brew tap 123yogin/pet https://github.com/123yogin/pixel-pet
brew install pixel-pet
pixel-pet &
```

Optionally register it as a background service across logins:

```bash
brew services start pixel-pet
```

For full installation and release instructions, see [INSTALL.md](INSTALL.md) and [docs/](docs/).
