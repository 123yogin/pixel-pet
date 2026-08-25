# 🐾 Pixel Pet

A tiny pixel-art companion that lives on your Mac desktop. It wanders about,
sits, plays, grooms itself, and will happily perch on the top edge of any window
you have open.

[![CI](https://github.com/123yogin/pixel-pet/actions/workflows/ci.yml/badge.svg)](https://github.com/123yogin/pixel-pet/actions/workflows/ci.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)
![Swift 6](https://img.shields.io/badge/Swift-6-orange)
![Permissions requested: 0](https://img.shields.io/badge/permissions%20requested-0-brightgreen)

<!-- ─────────────────────────────────────────────────────────────────────────
     SCREENSHOT / DEMO PLACEHOLDER — nothing is committed here yet.

     Replace this whole comment block with:

         ![Pixel Pet perching on a window](docs/images/hero.gif)

     What the asset should be, per docs/RELEASE.md §9: a short loop of a real
     desktop, cropped tight, showing the pet being dragged onto a window and
     landing on its title bar. Not a mockup, not a device frame. Under 5 MB, and
     it belongs above the fold — this position.
     ───────────────────────────────────────────────────────────────────────── -->

> **Screenshot / demo GIF goes here** — see the comment above for what to record.

Native Swift and AppKit, no dependencies. **Requests no macOS permissions. Makes
no network connections. No analytics.** Every sprite is drawn procedurally in
code, so the app ships no image files at all: **1.5 MB** of bundle, ~**0.3%** CPU
while idle, **28–40 MB** resident, **229** tests.

## Install

```bash
brew tap 123yogin/pet https://github.com/123yogin/pixel-pet
brew install pixel-pet
pixel-pet &
```

Want it back after every login?

```bash
brew services start pixel-pet
```

The formula builds from source on your own Mac, which is why there is no
Gatekeeper warning — nothing arrives as a prebuilt binary, so macOS has nothing
to quarantine. Full details, including how to publish your own build, are in
[INSTALL.md](INSTALL.md).

## The pets

Two, each with its own body — a cat and an octopus.

| Pet | Skin |
| --- | --- |
| 🐱 Cat | Orange Calico Neko |
| 🐙 Octopus | Violet Octopus |

Pick one from the menu bar (🐾) or by right-clicking the pet. Your choice is
remembered between launches.

Two rather than seven on purpose. The earlier roster had four species sharing
three bodies — the dog was drawn with the cat's — so every pose improvement had to
be made four times and the two animals with genuinely distinct silhouettes got a
quarter of the attention each. A cat walks on four legs with ears and a tail; an
octopus crawls on eight arms with none of those. Polishing that pair teaches you
something a wider roster can reuse.
([ADR-0008](docs/adr/0008-two-pet-roster.md))

## What it does

Left alone, it gets on with its own day: crosses the desktop, sits down,
stretches, grooms, plays. Nothing prompts any of it, and there is no way to
command it — the pose commands were removed precisely because the pet was going
to strike those poses anyway.

The two pets differ in how they move, not just in colour. The cat walks a
four-beat quadruped cycle and crosses the desktop often; the octopus crawls on a
travelling wave through its arms and mostly settles somewhere and stays. That is
meant to be legible after a few minutes of watching, without anyone being told.

The pet never speaks. No text, no bubbles, no advice, and nothing to dismiss —
everything it has to say is in how it moves. It cannot be neglected either: there
is no hunger, no care loop, and nothing that dies if you ignore it
([ADR-0004](docs/adr/0004-no-care-loop.md)).

## Sitting on windows

Drag the pet over any window and drop it: it falls and lands squarely on the
title bar. Walk it off the end and it drops to whatever is below. Move the
window and the pet rides along. Close the window and it falls.

Turn it off any time with **Perch on Window Edges** in the right-click menu.

This reads only window *positions*, never their contents or titles, so macOS
never asks you for a Screen Recording permission.
([ADR-0005](docs/adr/0005-permission-free-window-observation.md))

## Controls

There are four, on purpose.

- **Drag** the pet anywhere.
- **Click** it for a happy reaction.
- **Right-click** it to switch pet, turn on "Stay Where I Put It", toggle
  perching, reset its position, or quit.
- **Menu bar 🐾** for the same, plus hiding the pet.

You cannot tell the pet to sit, groom, stretch or walk, and that is deliberate — it
does all of that on its own. The menu used to carry fourteen items, six of which
commanded a pose the pet was about to strike anyway. A companion you have to
operate is a puppet.

## Putting it where you want it

Turn on **Stay Where I Put It** and gravity switches off: drop the pet anywhere and
that height becomes its floor. It still wanders left and right along it, sits,
grooms and sleeps there — only the falling stops.

Window perching needs gravity to work, so that item greys out while this is on.

## Your own artwork

Drop PNGs into `~/Library/Application Support/PixelPet/Assets` to replace any
sprite. Naming format is in [Assets/README.md](Assets/README.md). No rebuild
needed — that folder is checked before the built-in art.

## Requirements

macOS 14 (Sonoma) or newer, and the Xcode Command Line Tools
(`xcode-select --install`), which Homebrew already needs. A full Xcode install is
**not** required. macOS 14 is the floor because the display link that keeps motion
smooth on 120 Hz screens arrived there
([ADR-0002](docs/adr/0002-display-link-over-timer.md)).

## Building from source

```bash
./Scripts/build-app.sh          # complete, ad-hoc signed PixelPet.app in build/
open build/PixelPet.app
```

```bash
./Scripts/test.sh               # 229 tests
```

Use `./Scripts/test.sh` rather than `swift test`: SwiftPM leaves Swift Testing off
the search and runtime paths when only the Command Line Tools are installed, and
the script supplies them. The app icon is generated from the pet's own sprites at
build time, so it can never drift from the art. Both scripts are what
[CI](.github/workflows/ci.yml) runs on every push.

## What's next

v2 is a craft pass: two pets, rendered and integrated properly, rather than seven
rendered roughly. No new features. The plan, the target architecture, and the
decisions behind them are in [docs/](docs/), starting with
[docs/V2-PLAN.md](docs/V2-PLAN.md).

## Licence

**Undecided, and deliberately not yet claimed here.** There is no `LICENSE` file
in this repository, which means the default applies: copyright is reserved. Note
that `Formula/pixel-pet.rb` currently declares `license "MIT"` — that claim is not
yet backed by a licence file, and reconciling the two is an open item, not a
statement of terms. The options and their consequences are laid out in
[docs/LICENSING.md](docs/LICENSING.md).
