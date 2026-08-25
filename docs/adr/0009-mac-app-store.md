# 0009. Ship on the Mac App Store as a second channel

**Status:** Accepted, deferred to Phase 5
**Date:** 2026-08-25

## Context

[V2-PLAN §3](../V2-PLAN.md#3-non-goals) lists as a non-goal:

> **No Mac App Store** — The sandbox breaks `CGWindowListCopyWindowInfo`
> outright, and an always-on-top overlay is review-risky.

[ADR-0006](0006-developer-id-signing.md) and
[RELEASE.md §4](../RELEASE.md#4-distribution-channels) both repeat the first
clause as settled fact. It is the load-bearing half — perching *is* the app, so a
sandbox that breaks window enumeration ends the conversation before review risk
is even reached.

**The first half is false.** It was never measured; it was inherited. Measured on
this machine, macOS 26, against a build of this app:

- A test binary carrying `com.apple.security.app-sandbox`, inside a real `.app`
  bundle, enumerated **all 14 on-screen windows with full `kCGWindowBounds`** —
  the same 14 total and the same 3 at layer 0 as the unsandboxed baseline.
- Running this app's own `WindowLedgeFinder` predicate over that list — layer 0,
  not self, alpha ≥ 0.15, at least 90 × 50 pt — produced **the same 2 perchable
  ledges** sandboxed and unsandboxed. Not "a window list": the actual output the
  perching feature consumes, identical.
- Negative control, because a sandbox that is silently inert proves nothing: the
  same sandboxed process was **denied** reading `~/Desktop`, and macOS created a
  real container at `~/Library/Containers/`. The sandbox was on and enforcing.
- The whole `PixelPet.app`, sandboxed, with its panel on screen: **0.4% CPU,
  29.2 MB resident** — inside the [§6 budgets](../V2-PLAN.md#6-budgets).

The confusion is traceable. `kCGWindowName` — the window *title* — was present
for only 1 of 14 windows in both runs, because since macOS 14 titles are gated
behind Screen Recording. That gate is real, it is widely written about, and it is
what gets remembered as "the sandbox breaks `CGWindowList`." This app has never
read `kCGWindowName`, and [ADR-0005](0005-permission-free-window-observation.md)
forbids it from ever starting — which is precisely why the gate does not apply
to it. The
one API that would have made the Store impossible is the one we already decided
never to call.

Independently corroborating: a shipping Mac App Store window manager documents
that `CGWindowList` is sandbox-legal, and that what the sandbox actually blocks
is cross-app **Accessibility** calls. Pixel Pet reads bounds and never moves
another app's window, so it does not touch that boundary either — again by a
decision already taken in ADR-0005.

**The second half of the non-goal is not addressed by any of this.** None of
these measurements say anything about whether App Review accepts a borderless,
always-on-top, non-activating panel drawn over other applications' windows.
That risk is unchanged, unmeasured, and cannot be measured without submitting.

It is also, on inspection, a differently shaped risk than the non-goal implies.
A full-text search of the current App Review Guidelines finds **no rule about
drawing over other applications** — not under "overlay", not under "on top", not
under "floating". The nearest neighbours are:

- **4.2 Minimum Functionality** — *"If your App doesn't provide some sort of
  lasting entertainment value or adequate utility, it may not be accepted."*
  This is the real exposure, and it is a judgement call, not a checklist.
- **4.3(b) Spam** — Apple will not accept new entries in a well-established
  category *"unless they offer a meaningfully different or improved experience."*
  Desktop pets are not on Apple's named list, but the reasoning transfers.
- **2.5.9** — apps that *"alter or disable … native user interface elements or
  behaviors"* are rejected. A non-activating panel alters nothing, and
  non-negotiable #4 in CLAUDE.md is precisely the defence, but a hostile reading
  exists.

So there is nothing to *comply* with. There is only a reviewer forming an
opinion, which is worse in one specific way: no amount of engineering closes it
in advance. What closes it is a reviewer note and a finished app.

What can be said about it is a comparable: **Pets Therapy** (App Store ID
1575542220) — the category incumbent, ~100 pets — ships sandboxed and notarized
on the Mac App Store with a 4.8 rating. It is the same premise, the same overlay
behaviour, and the same category, already through review and still there. That is
not a guarantee for our binary. It is direct evidence that the *category* is
accepted, which is a materially different claim from "review-risky" as an
absolute.

The remaining question is cost, and the answer is smaller than it looks:
**ADR-0006 already committed the $99/year.** A single Apple Developer Program
membership covers both the Developer ID certificate we are buying anyway and Mac
App Store distribution. The Store's marginal cost is therefore not the
membership; it is App Review latency on every update — Apple reviews *every*
update, and reports 90% of submissions reviewed in under 24 hours, which is fast
on average and unpredictable in the individual case — plus mandatory sandboxing
and a 15–30% commission on anything sold.

## Decision

**The Mac App Store is no longer a non-goal.** Pixel Pet ships there as a
*second* channel, alongside — never instead of — the notarized DMG from
ADR-0006.

1. **One codebase, two build configurations.** The App Store build differs from
   the direct build by an entitlements file, a signing identity, a provisioning
   profile, and the absence of Sparkle. No `#if` in behaviour code. If a feature
   ever needs to differ, that is a signal to drop the feature, not to fork the app.
   The Sparkle exclusion is not a preference: guideline **2.4.5(vii)** says Mac
   App Store apps *"must use the Mac App Store to distribute updates; other
   update mechanisms are not allowed."*
2. **`com.apple.security.app-sandbox` is the only entitlement.** No file-access
   temporary exceptions, no network, no hardware. The evidence above says
   perching needs nothing more, and an entitlements file with exactly one line in
   it is the strongest possible version of the ADR-0005 claim — it is now
   *enforced by the OS*, not merely asserted by us. It also empties a whole
   submission form: App Store Connect's App Sandbox section asks for
   justification only of **temporary exception** entitlements, and we have none
   to justify.
3. **Direct download stays primary.** It gets the update path (Sparkle), the
   Homebrew cask, and same-day releases. The Store gets discovery, payment, and
   the trust badge — and takes App Review latency in exchange.
4. **Sequenced after Phase 5, not before.** Developer ID, notarization and a
   working `SMAppService` login item are prerequisites, not parallel work.
   Submitting before the app is a clean, signed, stapled, updatable Mac app is
   submitting the review risk *and* the polish risk at once.
5. **The submission is gated on the checklist in [LAUNCH.md](../LAUNCH.md).**
   Two of its items are non-negotiable Apple requirements the project currently
   has no answer to at all: a hosted privacy policy URL and a support URL.

This ADR **amends** ADR-0006 and RELEASE.md §4, both of which cite the
now-disproven sandbox claim as the reason for rejecting the Store. Their actual
decision — buy Developer ID, notarize, ship a DMG — is unaffected and still
correct; only the reasoning about the Store is withdrawn.

## Alternatives considered

**Keep the non-goal.** Cheapest, and now indefensible on its stated grounds. A
non-goal is a decision, and a decision resting on a factual claim that has been
measured false has to be re-taken rather than inherited. Keeping it would also
mean keeping the sentence in three files, where the next person to read it
inherits the same wrong belief.

**Store only; retire the DMG.** Apple handles signing, notarization, payment,
updates and refunds, and Sparkle stops being a dependency — which would let
CLAUDE.md's "no new SPM dependencies" rule stay unbroken. Rejected on control:
every bug fix would wait on review, a rejection would leave users with no way to
get the app at all, and the sandbox container would silently relocate the custom
artwork folder that INSTALL.md documents. Single-channel distribution also hands
Apple a veto over a free app's existence.

**Store first, before Developer ID.** Tempting, because Apple's signing would
make the $99 do double duty immediately and skip the notarization pipeline
entirely. Rejected because it inverts the risk: the first thing a brand-new
account submits, in the highest-risk guideline area, should not be the *only*
way to get the app. Also loses the Homebrew audience, which is the current
audience.

**Setapp instead.** Already in RELEASE.md as "later, maybe." Better revenue per
user than a $5 one-off and no App Review, but it is a curated pipeline with its
own submission bar, a much smaller audience, and no free tier — so it answers
monetisation without answering discovery. Not mutually exclusive; just not first.

**Wait for someone else to prove the overlay is reviewable.** The comparable
above is that proof, to the extent it can exist outside a submission. Waiting
longer buys no new information.

## Consequences

**Good.**

- The App Store is the answer to discovery, which is this project's actual
  bottleneck. Two pets against an incumbent's hundred loses a feature comparison
  and wins a "why is this 1.5 MB and asking for nothing" comparison — and the
  Store page is the only place that second comparison gets made in front of
  someone who was not already sent a GitHub link.
- It is the only channel with a payment mechanism the owner does not have to
  build, host, or support.
- **The sandbox makes the zero-permissions claim machine-checkable.** Today
  "requests no permissions" is a promise backed by code review. Under an
  entitlements file with one line, it is backed by the kernel — and the App
  Privacy label states it on the product page in Apple's words rather than ours.
- The `.app` gets a stable team-signed identity, so TCC grants and the login item
  survive updates. ADR-0006 buys that too; this reinforces it.
- Reviewing the app against the guidelines forces the Phase 4 surfaces to be
  finished honestly. "Comprehensible without documentation" is a Phase 4 exit
  criterion and roughly also guideline 4.2's bar.

**Bad, and accepted.**

- **Every update waits on App Review.** Typically under 48 hours, occasionally
  much worse, and never predictable. A hotfix ships to the DMG immediately and to
  the Store when Apple says so, which means the two channels will routinely be on
  different versions. Document that; do not try to hide it by holding releases
  back.
- **The overlay review risk is real and this ADR does not retire it.** Rejection
  under guideline 4.2 or on "draws over other apps" grounds is a live outcome. The
  mitigation is that it costs a submission, not a rewrite — the direct channel
  keeps working either way, which is exactly why it stays primary.
- **The sandbox relocates the custom artwork folder.** A sandboxed build reads
  `~/Library/Containers/com.pixelpet.app/Data/Library/Application Support/PixelPet/Assets`,
  not `~/Library/Application Support/PixelPet/Assets`. So the same one-line
  instruction in README and INSTALL.md is wrong for exactly one of the two builds.
  [SPRITE-PACKS.md](../SPRITE-PACKS.md) has to grow a real import — an
  `NSOpenPanel` grant, which the sandbox does honour — before the Store build can
  claim custom artwork at all. Until it does, the Store listing must not mention
  the feature.
- **Two build configurations is two things to keep working**, and the one that
  breaks is always the one nobody runs locally. It needs a CI job, not a habit.
- **Apple takes 15–30%** of anything the Store sells, on top of the membership.
- **The Store artefact is a different artefact.** Mac App Store submissions go up
  as a signed installer package (`3rd Party Mac Developer Installer`, or the
  unified `Apple Distribution` identity), not the DMG the direct channel ships,
  and a distribution-signed build **cannot be launched locally** — it is
  upload-only. So the binary that goes to Apple is, structurally, the one nobody
  can smoke-test. Testing happens on a Developer ID build of the same commit,
  which is a gap, not a solution.
- One thing this does *not* cost: notarization. It applies to apps distributed
  outside the Store; App Review is the Store's equivalent step. Hardened Runtime
  likewise is a Developer ID requirement, not a Store one — keep it on anyway,
  since the direct build needs it and divergence for its own sake is how the two
  configurations drift.
- **The membership becomes load-bearing twice over.** If it lapses, the DMG stops
  being notarizable *and* the Store listing goes away. ADR-0006 says calendar it;
  now it matters more.
- Age rating, App Privacy answers, screenshots at fixed resolutions, and a
  hosted privacy policy are all mandatory metadata the project has none of. That
  work is real and it is not code. It is [LAUNCH.md](../LAUNCH.md).
