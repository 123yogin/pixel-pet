# 0006. Developer ID over ad-hoc signing and the Homebrew formula

**Status:** Accepted
**Date:** 2026-08-15

## Context

v1 ships via a Homebrew **formula** that builds from source on the user's Mac and
signs the result ad-hoc (`codesign --sign -`). The reasoning in `INSTALL.md` is
sound as far as it goes: nothing was downloaded as a prebuilt binary, so macOS
has nothing to quarantine, so there is no Gatekeeper warning and no Apple
Developer account is needed.

Three things undermine it.

**1. The identity problem.** TCC grants and `SMAppService` login-item
registrations are keyed to the signing identity. With ad-hoc signing, every
rebuild is a *different app*: login-at-login goes flaky (`SMAppServiceErrorDomain
Code=78`), and any permission a user grants resets on update. This is a
recurring, visible "janky app" signal that has nothing to do with the code — and
it's part of why v1 routes launch-at-login through `brew services` instead of the
correct API.

**2. The Homebrew clock.** Homebrew 5.0.0 (Nov 2025) deprecated
`--no-quarantine`, and casks failing Gatekeeper checks will be **disabled on
2026-09-01**. Formulae are explicitly exempt today — so v1's approach genuinely
still works. But Homebrew's Acceptable Casks policy already forbids software that
requires Gatekeeper to be bypassed, and the direction is one-way.

**3. The audience.** Requiring Homebrew and a Swift toolchain, plus a multi-minute
build, caps the audience at developers, puts no `.app` in `/Applications`, and
provides no update path.

## Decision

Buy a Developer ID Application certificate. Sign with Hardened Runtime, notarize
with `notarytool`, staple, ship a signed and notarized DMG from GitHub Releases,
and publish a **cask** pointing at it.

Keep `Formula/pixel-pet.rb` for one release cycle as a legacy alias, then retire
it.

## Alternatives considered

**Keep the formula indefinitely.** Free, works today, and is a genuinely clever
reading of the rules. But it's policy-fragile, it doesn't fix the identity
problem, and it makes the app developer-only. The Gatekeeper workaround was
always the *second*-most important thing the signature does.

**Ad-hoc signing plus "here's how to right-click and open."** macOS 15 removed
the Control-click → Open bypass. Users now have to launch, fail, then go to
System Settings → Privacy & Security → Open Anyway. Asking someone to do that for
a desktop pet is asking them to not install it.

**Mac App Store.** Would handle signing and updates entirely. Rejected in
[V2-PLAN.md](../V2-PLAN.md#3-non-goals): the sandbox breaks
`CGWindowListCopyWindowInfo` outright, which is the perching feature.

**Self-signed certificate.** Not trusted by Gatekeeper. Solves nothing.

## Consequences

- **$99/year, ongoing.** For a free app this is a real cost with no revenue
  against it. It is still the highest-leverage spend available here, because it
  fixes distribution, TCC persistence, and launch-at-login in one move.
- Notarization adds a few minutes to each release and a dependency on Apple's
  service being up. Automate it in CI so it isn't a manual gate.
- Release requires secrets — certificate, app-specific password, Sparkle EdDSA
  key. They live in CI secrets, never in the repo.
- The `.app` finally lands in `/Applications` like a normal Mac app, with a real
  update path (Sparkle) and a working login item.
- If the certificate ever lapses, releases stop until it's renewed. Calendar it.
