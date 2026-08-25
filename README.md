# 🐾 Pixel Pet

A tiny pixel-art companion that lives on your Mac desktop. It walks around,
naps, plays, and will happily sit on the top edge of any window you have open.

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

Full details, including how to publish your own build, are in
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

## What it does

Every species has the actions that animal actually has:

| | Play | Eat | Groom |
| --- | --- | --- | --- |
| Cat | Chase the Yarn | Crunch Some Kibble | Wash Paw & Face |
| Octopus | Juggle Some Shells | Crack Open a Crab | Polish the Suckers |

The wording follows the animal: the cat's menu says **Walk**, the octopus's says
**Crawl**. Left alone, each drifts into its own habits — a cat stretches and
pounces, an octopus unfurls its arms and polishes its suckers.

## Sitting on windows

Drag the pet over any window and drop it: it falls and lands squarely on the
title bar. Walk it off the end and it drops to whatever is below. Move the
window and the pet rides along. Close the window and it falls.

Turn it off any time with **Perch on Window Edges** in the right-click menu.

This reads only window *positions*, never their contents or titles, so macOS
never asks you for a Screen Recording permission.

## Controls

There are four, on purpose.

- **Drag** the pet anywhere.
- **Click** it for a happy reaction.
- **Right-click** it to switch pet, toggle perching, reset its position, or quit.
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

## Building from source

```bash
./Scripts/build-app.sh
open build/PixelPet.app
```

Requires macOS 14+ and the Xcode Command Line Tools. Everything is drawn in
code — there are no image files to ship, and the app icon is generated from the
pet's own sprites at build time.

## What's next

v2 is a craft pass: two pets, rendered and integrated properly, rather than seven
rendered roughly. No new features. The plan, the target architecture, and the
decisions behind them are in [docs/](docs/), starting with
[docs/V2-PLAN.md](docs/V2-PLAN.md).
