# Launch — going public, and going paid

Owns: the one-time gate in front of the **first** release offered to strangers or
sold for money.

This is not the per-release checklist. [RELEASE.md §8](RELEASE.md#8-release-checklist)
owns cutting a build; [TESTING.md §7](TESTING.md#7-manual-checklist) owns the
fifteen-minute manual pass. Both still run. Everything here is a thing that has
to be true **once**, and that is currently false.

The order matters. Item 1 blocks most of the rest, and §7's store submission
cannot begin until §3 and §6 exist.

---

## 0. Where the app actually is

Measured, not assumed. Every claim below was checked against the working tree on
2026-08-26. Re-check it rather than trusting it; several rows are being worked on
concurrently.

| | State |
| --- | --- |
| Signing | `codesign` reports `Signature=adhoc`, `TeamIdentifier=not set` |
| Notarization | None |
| Architecture | `Mach-O thin (x86_64)` — **not universal** |
| Hardened Runtime | Off |
| Entitlements | No entitlements file exists in the repo |
| Bundle | 1.5 MB |
| Version | `VERSION="2.2.0"`, matching the newest tag — but `CFBundleVersion` and `CFBundleShortVersionString` are still the same string |
| Update path | None. Sparkle is planned, not present |
| Localisation | None. Every string is a Swift literal; no `NSLocalizedString`, no `.strings` |
| CI | In progress — a workflow is being added now |
| Privacy policy | Does not exist |
| Support URL | Does not exist |
| Licence | **No `LICENSE` file in the repo**, so the default is all rights reserved. Options are laid out in [LICENSING.md](LICENSING.md); `Formula/pixel-pet.rb` still declares `license "MIT"` |
| Reduce Motion | Read by `PowerPolicy`; nothing on the live path acts on it. Fix in progress |
| App icon | A bare `.icns` built by `Scripts/IconGenerator`; **no asset catalog** |
| Roster | Two pets ([ADR-0008](adr/0008-two-pet-roster.md)) |
| Sprite packs | Specified in [SPRITE-PACKS.md](SPRITE-PACKS.md), not implemented |

Two rows deserve a second look. **Version** is now consistent with the tag, but
`CFBundleVersion` and `CFBundleShortVersionString` are still one value used
twice — which works until the first time a version needs a second build, and
then it works never again. And **licence** is the row that gates a paid launch:
you cannot sell, or credibly open-source, something whose terms are undecided.

---

## 1. Identity — buy this first

Nothing else in this file can be finished without it, and it is the same $99
either way ([ADR-0006](adr/0006-developer-id-signing.md),
[ADR-0009](adr/0009-mac-app-store.md)).

- [ ] Enrol in the **Apple Developer Program** — $99/year, and it renews. Enrol
      as the legal entity that will appear on the App Store page, because
      changing that later is a support ticket, not a form. (Fee waivers exist for
      eligible nonprofits, accredited schools, and government entities shipping
      free apps. Worth two minutes to rule out.)
- [ ] Put the renewal date in a calendar. If it lapses, notarization stops *and*
      the Store listing disappears.
- [ ] Create the certificates. Direct build: **Developer ID Application** (and
      **Developer ID Installer** if a `.pkg` ever ships). Store build: **Mac App
      Distribution** and **Mac Installer Distribution** — the identities named
      `3rd Party Mac Developer Application/Installer`, or the unified
      **Apple Distribution** identity on a newer account.
- [ ] Create the App ID / bundle identifier in the developer portal. It must be
      `com.pixelpet.app` — the same string the app already ships, because
      `Preferences` keys and the existing `UserDefaults` domain hang off it.
- [ ] Reserve the app name in App Store Connect **before** finalising
      [store/listing.md](store/listing.md). Availability is first-come.
- [ ] Decide the name. [RELEASE.md §9](RELEASE.md#9-presentation) argues for
      naming the app after the pet; that decision is still open and it gets
      strictly more expensive after launch.

## 2. Signing and notarization

`Scripts/build-app.sh` currently ends with `codesign --force --deep --sign -`.
Four things are wrong with that line for a shipping build.

- [ ] **Real identity.** Replace `--sign -` with the Developer ID Application
      certificate. Ad-hoc means every rebuild is a different app, which is why
      the "Open at login" toggle — `SMAppService`, already wired in
      `Sources/PixelPet/Settings/Preferences.swift` — cannot be trusted today.
- [ ] **Drop `--deep`.** Apple deprecated it for signing. Sign nested code
      inside-out explicitly; there is currently no nested code, which makes now
      the cheap moment to stop relying on it.
- [ ] **Add `--options runtime`.** Hardened Runtime is a hard requirement for
      notarization and is off today. (It is *not* required for a Mac App Store
      build — notarization does not apply there — but keep it on in both, because
      two configurations that differ for no reason are two configurations that
      drift.)
- [ ] **Add `--timestamp`.** A signature without a secure timestamp stops
      validating when the certificate expires.
- [ ] **Universal binary.** `swift build -c release` with no `--arch` produces a
      binary for whatever machine built it — currently x86_64 only, which would
      run under Rosetta on every Mac sold since 2020. Add
      `--arch arm64 --arch x86_64` and verify with `lipo -info`.
- [ ] Notarize with `notarytool`, then `stapler staple` — **the app and the DMG
      both**, in that order.
- [ ] `spctl -a -vvv -t install` reports `source=Notarized Developer ID`.
- [ ] Download the DMG on a clean macOS VM, on a different network, and confirm
      **no Gatekeeper dialog of any kind**.

## 3. The things Apple will not accept a submission without

Every item in this section is mandatory for a submission, and none of it is
code. The first two are public URLs that do not exist yet; the rest are forms
that cannot be answered until someone decides who is selling this and under what
name.

- [ ] **Privacy policy at a stable public URL.** Text is drafted in
      [store/listing.md §10](store/listing.md). It must be reachable without a
      login, without a redirect chain, and it must stay up for as long as the app
      is listed.
- [ ] **Support URL at a stable public URL.** A page, not a `mailto:`. A GitHub
      issues page qualifies; a personal email address does not.
- [ ] An inbox a human actually reads, and a stated response expectation you can
      keep. This is the item most often skipped and most often regretted.
- [ ] **App Privacy questionnaire.** Required to submit. The answer is
      *"No, we do not collect data from this app"*, which ends the questionnaire
      in one click. That is the only answer the code supports — `grep` finds no
      `URLSession` and no networking of any kind in `Sources/`. Re-run that grep
      before every submission.
- [ ] **Age rating questionnaire.** Required; an unrated app cannot be published.
      4+ — no web views, no user-generated content, nothing to moderate. Note the
      tiers changed to 4+ / 9+ / 13+ / 16+ / 18+, so an older answer set does not
      carry over.
- [ ] **App Review contact** — name, email, and a phone number in international
      format. Mandatory, and it is a real phone number Apple may use.
- [ ] **EU Digital Services Act trader declaration.** Mandatory to distribute in
      the EU, and it makes your trader details public on the listing. If the app
      is sold, this is not optional and it is worth reading before choosing what
      legal entity §1 enrols as.
- [ ] **Export compliance.** `ITSAppUsesNonExemptEncryption` is absent from the
      generated `Info.plist`. The app uses no encryption, so declare it `false`
      and skip the annual self-classification report entirely.
- [ ] **Choose a licence and add the `LICENSE` file.** There is none, so the
      default is all rights reserved, while `Formula/pixel-pet.rb` publicly
      declares MIT. [LICENSING.md](LICENSING.md) lays out the options; the choice
      belongs in an ADR, and it blocks a paid launch rather than merely preceding
      one.
- [ ] Decide **free or paid, and settle it before the listing goes live.** The two
      decisions are the same decision: a permissive licence on public source means
      anyone can build the app for free, which is a legitimate model but not one
      to discover from the first review that points it out.
- [ ] Trademark search on the final name. "Pixel Pet" is generic enough to be
      both hard to protect and easy to collide with.

## 4. The update path

There isn't one. A user who installs the DMG today has no way to ever get a fix.

- [ ] **Sparkle 2 with an EdDSA-signed appcast** in the direct build
      ([RELEASE.md §5](RELEASE.md#5-updates)). This is the one sanctioned
      exception to CLAUDE.md's no-dependencies rule; it stays the only one.
- [ ] Private EdDSA key in CI secrets, never in the repo.
- [ ] **Sparkle is excluded from the App Store build.** Not a preference —
      guideline **2.4.5(vii)**: Store apps *"must use the Mac App Store to
      distribute updates; other update mechanisms are not allowed."*
- [ ] Split the version fields. `CFBundleShortVersionString` and
      `CFBundleVersion` are the same string today; Sparkle compares
      `CFBundleVersion`, so it has to be a monotonically increasing integer that
      never goes backwards.
- [ ] CI asserts the git tag matches `VERSION` in `Scripts/build-app.sh`. The
      drift in §0 is exactly the failure this catches.
- [ ] Prove an upgrade, don't assume it: install the previous version, publish
      the new one, and watch Sparkle apply it.
- [ ] Retire `brew services` from README and INSTALL.md. `SMAppService` is wired
      and has a Settings toggle; `brew services` writes a launchd plist for a CLI
      daemon, so the app never appears in System Settings → Login Items, which is
      the first place anyone looks to turn it off.

## 5. Accessibility

One item here is code and is being fixed now. The rest is verification, and it
overlaps [TESTING.md §7](TESTING.md#7-manual-checklist) on purpose — this is the
subset that has to pass before the app is offered to strangers, not just before a
phase exits.

- [ ] **Reduce Motion must visibly do something.** `PowerPolicy` reads
      `accessibilityDisplayShouldReduceMotion` and exposes it; nothing on the
      live path consumes it. Until a pet with Reduce Motion on stops travelling,
      **do not claim accessibility support anywhere in the listing** — see
      [store/listing.md §9](store/listing.md).
- [ ] Toggling Reduce Motion mid-session takes effect with no relaunch.
      `PowerPolicy` already re-reads it live and has a test for that; confirm the
      behaviour reaches the screen.
- [ ] VoiceOver announces the menu bar item by name and never announces a
      mystery window. `StatusIcon` sets an accessibility label and `StageView`
      sets `setAccessibilityElement(false)`; verify both with VoiceOver actually
      running.
- [ ] Every setting is reachable by keyboard alone, and ⌘, opens Settings.
- [ ] Menu bar icon is legible in light, dark, Increase Contrast, and Reduce
      Transparency.
- [ ] Everything the pet's own right-click menu offers is also in the menu bar
      menu, for anyone who cannot reliably land a pointer on a moving sprite. The
      size slider helps too — the default is 96 points — but it is not the answer
      on its own, because the target moves.

## 6. Localisation — including the decision not to

- [ ] Decide explicitly: **English only at launch is a legitimate choice.** Say
      so, rather than leaving it implied.
- [ ] If English only: set `CFBundleDevelopmentRegion` to `en`, and list exactly
      one language in App Store Connect. Claiming languages you have not shipped
      is a poor review waiting to happen.
- [ ] If localising later: extract strings **now**. Every user-facing string is
      a Swift literal in `Settings/`, `MenuBar/` and `Onboarding/`, and that set
      only grows. Wrapping them costs an afternoon today and a week after the
      Settings window fills up.
- [ ] Either way, the App Store description and screenshots are per-language.
      Localising the app without localising the listing wins nothing.

## 7. Store listing and assets

Copy is drafted in [store/listing.md](store/listing.md). What is missing is
everything visual.

- [ ] **App icon: a 512pt × 512pt @2x — i.e. 1024×1024 — icon, in an asset
      catalog.** A missing one is upload error `ITMS-90236`, and it is the item
      most likely to block the first upload, because this project has no asset
      catalog at all: `Scripts/build-app.sh` runs `IconGenerator` and `iconutil`
      to drop a bare `PixelPet.icns` into `Contents/Resources`. Generating the
      icon from the pet's own sprites is the right architecture and should stay —
      what has to change is the packaging step, either by compiling an asset
      catalog with `actool` or by building the Store target from an Xcode project.
      Settle this early; it is a build-system change, not a metadata field.
      (macOS icons may carry alpha, unlike iOS ones — that rule does not apply
      here.)
- [ ] **Screenshots.** Real desktop, cropped tight, showing the pet perched on an
      actual window — [RELEASE.md §9](RELEASE.md#9-presentation) is right that a
      mockup undersells this app, because the whole point is that it is on your
      real screen. No promotional text baked into the image, no other platform's
      device frame.
- [ ] **At least one screenshot, at most ten**, per language. Accepted macOS
      sizes are 16:10 only — **1280×800, 1440×900, 2560×1600, 2880×1800** — as
      `.png` or `.jpg` with **no alpha channel**. Export at 2880×1800 and let
      Apple downscale. Re-confirm the list at submission time; it is a spec Apple
      revises quietly.
- [ ] Same assets do double duty for the landing page. Build them once.
- [ ] **Hero loop under 5 MB**, above the fold on the landing page, showing a
      window being dragged with the pet riding it. This is the single asset that
      sells the mechanic.
- [ ] Optional but cheap once the hero loop exists: a **Mac app preview** on the
      Store page. Different spec — 1920×1080 landscape, 15–30 seconds, 30 fps, up
      to three per language. The same footage, recut.
- [ ] `LSApplicationCategoryType` in `Info.plist` — **absent entirely today** —
      set to match the primary category chosen in
      [store/listing.md §8](store/listing.md).
- [ ] README screenshots current. Right now README's "What it does" table still
      lists per-species Play/Eat/Groom wording and says the cat's menu says
      "Walk"; [ADR-0008](adr/0008-two-pet-roster.md) deleted
      `PetSpecies.actions` and those menu items. Shipped copy describing a menu
      that no longer exists must not survive into a store listing.
- [ ] INSTALL.md says macOS 13; `Package.swift` and `LSMinimumSystemVersion` say
      14. Pick 14 and fix the doc.

## 8. Pre-submission technical pass

Run after §1–§7, on the actual candidate build.

**Sandboxed build specifically** ([ADR-0009](adr/0009-mac-app-store.md))

- [ ] Entitlements file contains **exactly** `com.apple.security.app-sandbox` and
      nothing else. Every additional entitlement is a question at review and a
      line in the app's privacy story.
- [ ] Perching verified in the sandboxed build on a clean account:
      `WindowLedgeFinder` returns the same ledges it does unsandboxed.
- [ ] `SMAppService` login item registers and appears in System Settings from the
      sandboxed, Store-signed build — not just from the direct build.
- [ ] Custom-artwork path behaviour understood and documented: under the sandbox
      it resolves inside the app container, not
      `~/Library/Application Support/PixelPet/Assets`. Either the docs
      distinguish the two builds or the Store listing stays silent about the
      feature.
- [ ] **Mac App Store distribution provisioning profile embedded** in the
      bundle, and the submission built as a signed installer package with the
      installer identity — the Store does not take a DMG.
- [ ] Understand that the **distribution-signed build cannot be launched
      locally.** Smoke-test a Developer ID build of the identical commit, then
      upload the distribution build unrun. Note in the release log which commit
      was actually exercised.
- [ ] The app launches correctly from a copy in `/Applications`, not only from the
      build directory.

**Both builds**

- [ ] `CFBundleVersion` contains **only digits and periods** — one to three
      period-separated integers, so no `-dev`, no `-rc`, no git hash — and is
      higher than anything previously uploaded. Apple's own wording for macOS is
      *"increment the build version before you distribute a build."*
      `CFBundleShortVersionString` must also exceed the last approved version, or
      the upload fails with `ITMS-90062`. Uploads are one-way; a wasted build
      number is permanent, which is why the two keys cannot keep sharing one
      value.
- [ ] **No `com.apple.quarantine` extended attribute on any file in the bundle.**
      Apple has rejected macOS uploads carrying it since February 2025, and a
      bundle hand-assembled by a shell script is exactly where it survives —
      anything that ever passed through a browser or an unzip keeps the
      attribute. `xattr -cr` the bundle before signing.
- [ ] No private API use. `_AXUIElementGetWindow` is named and rejected in
      [ADR-0005](adr/0005-permission-free-window-observation.md) — confirm it
      never crept in behind an "opt-in precision perching" experiment.
- [ ] Built against a current SDK. Apple's published minimum-SDK requirement for
      2026 uploads names iOS, iPadOS, tvOS, visionOS and watchOS — **macOS is
      absent from that list**, so there is no specific number to hit beyond
      guideline 2.4.5(viii) (*"should run on the currently shipping OS and may not
      use deprecated … technologies"*). Check the week you submit anyway; this is
      the sort of gap Apple closes without warning.
- [ ] Validate the archive with Apple's own validator before uploading. It
      catches missing icon sizes and plist errors in seconds.
- [ ] `swift test` green; `Scripts/build-app.sh` assembles from clean.
- [ ] [TESTING.md §7](TESTING.md#7-manual-checklist) complete, including the
      fresh-install pass on a brand-new user account: **no permission prompt,
      ever**, and zero network connections under `lsof`.
- [ ] Performance budgets from [V2-PLAN §6](V2-PLAN.md#6-budgets) met — the
      listing quotes ~0.3% idle CPU and ~30 MB, so those numbers are now public
      claims and have to keep being true.

**Review-risk preparation**

- [ ] Write the reviewer note before submitting — up to 4,000 bytes, and use
      them. What the app does, why it draws over other windows, that it never
      takes focus, and that it requests no permissions and makes no network
      connections. A reviewer who has to guess what a floating cat is for is a
      reviewer who rejects it. This note is the only lever that actually moves the
      4.2 risk.
- [ ] Have a plan for a **4.2 Minimum Functionality** rejection, and for the
      4.3(b) reading that a well-established category needs *"a meaningfully
      different or improved experience."* Both are live
      ([ADR-0009](adr/0009-mac-app-store.md)); no guideline about always-on-top
      windows exists, so these two are the actual exposure. The answer is the
      reviewer note, the Settings window, and the permission-free perching
      mechanic — not a hastily added feature.
- [ ] **Launch at login must stay opt-in.** Guideline 2.4.5(iii) forbids code
      running at login *"without consent"*. The `SMAppService` toggle in Settings
      is already the correct shape; do not default it on.
- [ ] Nothing in 2.4.5 is violated by the rest of the app, but confirm rather than
      assume: single self-contained bundle, nothing installed in shared locations
      (ii); no licence screen, licence keys, or home-grown copy protection (vi);
      all localisation inside the one bundle (ix).
- [ ] No obvious technical problems on a multi-display rig — guideline 2.1(a).
      The reviewer's machine is the one place the coordinate-flip class of bug
      shows up, and a pet perching on nothing reads as a broken app rather than a
      display-geometry edge case.
- [ ] Keep the Dock tile. The app deliberately has no `LSUIElement`, so it has a
      Dock presence, a ⌘-Tab entry, a Settings window and an About panel. That is
      a more substantial-looking app than a menu-bar-only accessory, and it costs
      nothing.

## 9. Day one

- [ ] `CHANGELOG.md` has a real dated version heading, not `[Unreleased]`.
- [ ] Release notes written for users, in plain language, with a date.
- [ ] The two channels will be on different versions the first time you ship a
      hotfix, because one waits on review. Say that on the download page instead
      of holding the DMG back.
- [ ] Decide how you learn about crashes. There is no crash reporter and there
      should not be one — that is a network connection. Store builds surface
      Apple's own reports in App Store Connect; direct builds surface nothing, so
      the answer for those is "users tell you," which makes §3's support inbox
      load-bearing.
- [ ] Homebrew cask published against the notarized DMG, `Formula/pixel-pet.rb`
      retired per ADR-0006, and `brew uninstall --zap` verified to leave nothing
      behind.

---

## 10. Explicitly not blocking launch

Naming these keeps them from turning into a fifth week of pre-launch work.

| Deferred | Why it can wait |
| --- | --- |
| Sprite packs | Specified in [SPRITE-PACKS.md](SPRITE-PACKS.md), unimplemented, and Phase 6. It is the answer to "only two pets" — but it is a post-launch answer |
| More pets | [ADR-0008](adr/0008-two-pet-roster.md). Two that move correctly is the bet; adding a third to pad a feature list is the exact mistake that ADR was written to prevent |
| Localisation | §6 — a decision, not a gap |
| iCloud, sync, accounts | Would require the network connection the whole positioning rests on not having |
| Setapp | Worth revisiting once there is a paid tier and a price that has been tested |
