# Installing Pixel Pet

## For people installing it

```bash
brew tap 123yogin/pet https://github.com/123yogin/pixel-pet
brew install pixel-pet
pixel-pet &
```

To have the pet come back after every login:

```bash
brew services start pixel-pet
```

To remove it:

```bash
brew services stop pixel-pet
brew uninstall pixel-pet
brew untap 123yogin/pet
```

The formula builds from source on your own Mac. That takes a couple of minutes,
and in exchange there is **no Gatekeeper warning** — nothing was downloaded as a
prebuilt binary, so macOS has nothing to quarantine.

Requirements: macOS 13 (Ventura) or newer, and the Xcode Command Line Tools
(`xcode-select --install`), which Homebrew already needs anyway. A full Xcode
install is *not* required.

---

## For you, publishing it

The formula in [`Formula/pixel-pet.rb`](Formula/pixel-pet.rb) ships with a
placeholder `123yogin` and a dummy `sha256`. Three steps make it real.

### 1. Put the project on GitHub

```bash
cd "path/to/PET"
git init
git add .
git commit -m "Pixel Pet"
git branch -M main
git remote add origin https://github.com/123yogin/pixel-pet.git
git push -u origin main
```

### 2. Tag a release

```bash
git tag v1.0.0
git push origin v1.0.0
```

### 3. Stamp the formula

```bash
./Scripts/prepare-release.sh 123yogin 1.0.0
git add Formula/pixel-pet.rb
git commit -m "Formula for v1.0.0"
git push
```

That script downloads the tarball GitHub generated for the tag, computes its
`sha256`, and rewrites the `homepage`, `url`, `sha256`, and `head` lines. Anyone
can now run the two `brew` commands at the top of this file.

### Shipping a new version

Bump `VERSION` in [`Scripts/build-app.sh`](Scripts/build-app.sh), commit, then
repeat steps 2 and 3 with the new number. Users get it with `brew upgrade
pixel-pet`.

### Optional: a dedicated tap repository

The commands above tap this repository directly, which works because it has a
`Formula/` directory. If you would rather users typed the shorter

```bash
brew tap 123yogin/pet
brew install pixel-pet
```

then create a second GitHub repository named exactly `homebrew-pet` and copy
`Formula/pixel-pet.rb` into it. Homebrew expands `123yogin/pet` to
`github.com/123yogin/homebrew-pet` automatically.

---

## Building the app without Homebrew

```bash
./Scripts/build-app.sh
open build/PixelPet.app
```

This produces a complete, ad-hoc signed `PixelPet.app` in `build/`, with an icon
generated from the pet's own sprite art. Drag it to `/Applications` if you like.

## Custom artwork

Drop PNGs into `~/Library/Application Support/PixelPet/Assets` to override any
sprite. See [`Assets/README.md`](Assets/README.md) for the naming format. That
folder is checked before the app's built-in art, so an installed copy picks up
your drawings without rebuilding.
