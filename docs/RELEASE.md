# Release — v2

Owns: signing, notarization, distribution, versioning, updates.

---

## 1. There is a deadline

**Homebrew will disable every `homebrew-cask` cask that fails Gatekeeper checks
on 2026-09-01.** Homebrew 5.0.0 (November 2025) already deprecated
`--no-quarantine` and `HOMEBREW_CASK_OPTS=--no-quarantine`, on the stated grounds
that Homebrew "does not wish to easily provide circumvention to macOS security
features."

**Formulae are explicitly exempt** — the Homebrew project lead confirmed the
change affects casks only, "not formulae, whether built from source or using
bottles." So `Formula/pixel-pet.rb` genuinely still works as a Gatekeeper
workaround today.

But: Homebrew's own Acceptable Casks policy already states software "must not
require System Integrity Protection or Gatekeeper to be disabled or bypassed,"
and the direction of travel is one-way. A formula whose entire purpose is to
build a GUI `.app` in order to dodge Gatekeeper is on borrowed time.

---

## 2. The real cost of ad-hoc signing

It isn't Gatekeeper. It's **identity**.

TCC permission grants and `SMAppService` login-item registrations are keyed to
the signing identity. With `codesign --sign -`, **every rebuild is a different
app**:

- Login-at-login registration goes flaky — `SMAppServiceErrorDomain Code=78` is
  the classic symptom, and it also fires when the app isn't in a stable location.
- Any future permission the user grants resets on update.
- The app can't be reliably allow-listed by anything.

That produces a recurring, visible "this app is janky" signal that has nothing to
do with the code. It is, quietly, one of the reasons the launch-at-login story
currently routes through `brew services` instead of the correct API.

Separately: **macOS 15 removed the Control-click → Open bypass**. Users of
unsigned apps now hit a dead end and must go to System Settings → Privacy &
Security → "Open Anyway" *after* a failed launch.

---

## 3. The target pipeline

A Developer ID certificate is **the single highest-leverage $99 in this project**.
It fixes distribution, TCC persistence, and launch-at-login in one move.

```
swift build -c release --arch arm64 --arch x86_64      # universal
  ↓
assemble PixelPet.app  (Scripts/build-app.sh)
  ↓
codesign --force --options runtime --timestamp \
         --sign "Developer ID Application: NAME (TEAMID)" \
         PixelPet.app
  ↓
xcrun notarytool submit PixelPet.zip \
      --keychain-profile "notary" --wait
  ↓
xcrun stapler staple PixelPet.app
  ↓
build PixelPet.dmg     (background image + /Applications symlink)
  ↓
codesign the DMG  →  notarize the DMG  →  staple the DMG
  ↓
GitHub Release  +  Homebrew cask  +  Sparkle appcast
```

Sign the app, notarize the app, *then* build the DMG, then sign and notarize the
DMG. Skipping the inner staple means a user who copies the app out of a mounted
DMG has an unstapled app.

**Hardened Runtime is required for notarization.** Entitlements we need: none
beyond the defaults. We use no JIT, no unsigned memory, no library validation
exceptions, no network, no camera, no microphone. Keep the entitlements file
empty and say so in the README — for a category historically associated with
adware, that's a selling point.

---

## 4. Distribution channels

| Channel | Status | Notes |
| --- | --- | --- |
| **Signed DMG from GitHub Releases** | Primary | The premium indie standard |
| **Homebrew cask** | Primary | Points at the notarized DMG |
| `Formula/pixel-pet.rb` | Legacy alias | Keep one release cycle, then retire |
| **Mac App Store** | **Rejected** | The sandbox breaks `CGWindowListCopyWindowInfo` outright, and an always-on-top overlay is review-risky |
| Setapp | Later, maybe | Only worth it with a paid tier |

### The cask

```ruby
cask "pixel-pet" do
  version "2.0.0"
  sha256 "..."
  url "https://github.com/123yogin/pixel-pet/releases/download/v#{version}/PixelPet-#{version}.dmg"
  name "Pixel Pet"
  desc "Pixel-art desktop pet that perches on your windows"
  homepage "https://github.com/123yogin/pixel-pet"

  depends_on macos: ">= :sonoma"      # macOS 14 — see ADR-0002
  app "PixelPet.app"

  zap trash: [
    "~/Library/Application Support/PixelPet",
    "~/Library/Preferences/com.pixelpet.app.plist",
    "~/Library/Caches/com.pixelpet.app",
  ]
end
```

The `zap` stanza matters more than it looks — "hard to uninstall" is one of the
two things BonziBuddy is actually remembered for, and this category inherits that
suspicion by default.

---

## 5. Updates

**Sparkle 2** with EdDSA appcast signing.

Justified as the app's only dependency: without it, a user who installs from a
DMG has no update path at all. That's not a minor gap — it means every bug you
fix stays shipped forever for most of your users.

- Generate an EdDSA key pair; the private key never enters the repo.
- `SUFeedURL` → a static appcast on GitHub Pages.
- Sign each release with `sign_update`.
- **Check for updates is a manual menu item, plus an opt-in automatic check** —
  never an automatic download, and never a modal on launch.
- Publish release notes **with dates, in plain language**. A visible, dated
  changelog is one of the strongest premium signals in indie Mac software.

---

## 6. Versioning

Semantic-ish, with the pragmatic Mac reading:

- **Major** — a change that breaks sprite packs or drops an OS version
- **Minor** — new pets, new behaviors, new settings
- **Patch** — fixes

`CFBundleShortVersionString` is the human version (`2.0.0`);
`CFBundleVersion` is a monotonically increasing build number. Sparkle compares
`CFBundleVersion`, so it must never go backwards.

`VERSION` in `Scripts/build-app.sh` stays the single source of truth. Add a CI
check that the git tag matches it — a release tagged `v2.0.1` that ships a bundle
claiming `2.0.0` is the kind of thing nobody notices until an update won't apply.

---

## 7. Launch at login

`SMAppService.mainApp` — see [PLATFORM.md](PLATFORM.md#8-launch-at-login).

**Remove `brew services` from all documentation.** It writes launchd plists for
CLI daemons, so the app never appears under the user's name in System Settings →
Login Items, which is exactly where people go to turn it off. Telling users to
manage a GUI app that way is teaching them a broken mental model.

The `service do` block comes out of the formula when the formula is retired.

---

## 8. Release checklist

**Pre-flight**
- [ ] `swift test` green
- [ ] Manual checklist in [TESTING.md](TESTING.md#7-manual-checklist) complete
- [ ] Performance budgets met
- [ ] Golden images reviewed, not just regenerated
- [ ] Version bumped in `Scripts/build-app.sh`; tag matches
- [ ] `CHANGELOG.md` written in plain language, with a date
- [ ] Tested on the **oldest** supported macOS, not just the newest
- [ ] Tested on Apple silicon **and** Intel if the binary is universal

**Build**
- [ ] Universal binary
- [ ] Hardened Runtime, `--timestamp`, Developer ID
- [ ] `codesign --verify --deep --strict --verbose=2` clean
- [ ] `spctl -a -vvv -t install` → `accepted, source=Notarized Developer ID`
- [ ] Notarized and stapled — **app and DMG both**

**Verify like a user**
- [ ] Download the DMG on a **clean macOS VM**, on a different network
- [ ] Double-click: **no Gatekeeper warning at all**
- [ ] Drag to /Applications, launch: pet appears, no permission prompts
- [ ] Launch at login toggles on and appears in System Settings
- [ ] Sparkle finds and applies the previous → current update
- [ ] `brew install --cask pixel-pet` works end to end
- [ ] `brew uninstall --zap` leaves nothing behind

**Publish**
- [ ] GitHub Release with notes and the DMG
- [ ] Cask updated with the new sha256
- [ ] Sparkle appcast signed and pushed
- [ ] README screenshots current

---

## 9. Presentation

**The name.** "Pixel Pet" is a category label, not a product name — it's
descriptive, SEO-crowded, and reads like a genre. Premium indie Mac apps use
short, concrete, ownable nouns: Things, Bear, Craft, Ice, Shottr, Rectangle.
**Naming the app after the pet** and using "a pixel pet that lives on your
desktop" as the tagline is the stronger move: the name becomes the character, the
description does the explaining. Decide before 2.0; renaming after has a cost.

**The hero asset** is a short loop of the *actual* desktop — cropped tight,
showing the pet perching on a real window as the user drags it. Not a mockup, not
a device frame. Under 5 MB, above the fold.

**Publish the credibility facts explicitly**, because for this category they are
the sale:

> Native Swift. Universal binary. Notarized. **Requests no permissions. Makes no
> network connections. No analytics.** 6 MB. Under 1% CPU.

Every one of those is true and checkable, and each one answers a specific
suspicion people have about desktop pets.

**README order:** icon → one-line description → hero loop above the fold →
Install → what it does → Requirements → Custom pets → Building from source →
License. Only badges that mean something.
