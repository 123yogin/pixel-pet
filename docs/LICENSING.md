# Licensing — the options

Owns: nothing yet. **This document does not choose a licence.** It sets out four
options and what each one costs, so that the choice is made once, deliberately,
and recorded.

**Status:** open. The repository has no `LICENSE` file.

**Who decides:** the copyright holder. Whoever implements the choice should record
it as an ADR in [adr/](adr/) and replace this document's status line with the
outcome.

---

## 1. The situation today, in three facts

1. **There is no `LICENSE` file.** GitHub therefore reports no licence, and the
   default applies: all rights reserved. Nobody has permission to use, modify or
   redistribute the code, whatever the repository's visibility suggests.
2. **`Formula/pixel-pet.rb` declares `license "MIT"`.** That line is public, is on
   the tag people install from, and is machine-readable — `brew info pixel-pet`
   prints it.
3. **Every build stamps the same claim into the app.** `Scripts/build-app.sh`
   writes `NSHumanReadableCopyright` as `MIT licensed` into `Info.plist`, so the
   assertion is inside the bundle on every installed Mac, not just in the
   repository.

So the project currently tells a reader two incompatible things: the formula and
the app say MIT, and the absence of a licence file says all rights reserved.

**That contradiction is a bug regardless of which option below is chosen.** Every
option therefore has the same first step: make the claim true, or retract it
loudly. Retracting it silently — deleting the `license` line and saying nothing —
is the one move to avoid, because it leaves the people who already relied on the
claim unable to tell what happened.

---

## 2. Five things that are true whatever you choose

**A licence, once given, is not taken back.** A copyright licence granted for a
copy already distributed keeps working for that copy. Anyone who took v2.2.0 while
the formula said MIT has a strong argument — reliance on a public assertion by the
copyright holder — that they hold MIT terms for that code. Plan on the basis that
**v2.2.0 and everything before it is MIT in practice**, and that this is not
recoverable. What is still fully yours to decide is the terms of every *future*
version.

**You cannot un-publish.** The tag tarball, GitHub's fork network, `brew`'s
download cache, third-party mirrors, and archival crawlers all hold copies.
`curzel-it/bit-therapy` is the category's own worked example: the repository URL
404s today while the App Store product sells, and the source is still on other
people's disks and in forks. Taking source down changes what is *newly* available.
It does not repossess what is out.

**Sole authorship is the asset, and it is the easiest one to lose.** As the only
copyright holder you can relicense future versions, dual-licence, or sell the
whole thing outright. That ends the first time someone else's code is merged
without inbound terms that let you relicense it. If any monetisation is on the
table, an inbound policy has to land *before* the first outside pull request, not
after.

**There is no art licence separate from the code licence.** This is the fact that
makes the decision different here than for a typical Mac utility. Every sprite is
produced by `PixelPetKit` at runtime — the palette ramps in `MasterPalette`, the
pose geometry in `SpriteComposer`, the hold tables in `AnimationLibrary`
([RENDERING.md](RENDERING.md), [ANIMATION.md](ANIMATION.md)). There is no `Assets/`
folder to withhold and no binary blob to keep back. **Whatever licence covers the
code hands over the artwork with it**, in editable form, along with the craft
decisions the v2 pass exists to make.

**The licence is not what stops a free rebuild, and it is not the payment
mechanism either.** Someone who wants the app without paying has to build it, sign
it, keep it building against next year's SDK, and do without updates and support.
What converts instead is a notarised, double-clickable, self-updating build
([ADR-0006](adr/0006-developer-id-signing.md)) and a store listing
([ADR-0009](adr/0009-mac-app-store.md), which reverses the old App Store non-goal
and makes the Store a second channel behind the direct download) — both Phase 5,
neither gated on the licence. Payment and permission are separable: a paid Mac App
Store listing is compatible with every option below, MIT included. **So a licence
change with nothing from Phase 5 behind it alters the legal posture and earns
nothing.**

---

## 3. The four options at a glance

| | A. MIT everything | B. Source-available, noncommercial | C. Split: Kit permissive, app proprietary | D. Close the source |
| --- | --- | --- | --- | --- |
| Existing MIT claim | Becomes true | Must be corrected | Partly true, needs precision | Must be corrected |
| Readable and self-buildable | Yes | Yes | Kit only | No |
| Someone may ship a paid clone | Yes | No | Yes, of the art | No |
| Sprite-pack contributions | Easiest | Needs inbound terms | Easy, against the Kit | Format still works |
| Keeps `brew` formula viable | Yes | Yes, in your own tap | Yes | No — forces a cask |
| Reversible later | No | Yes, for future versions | Yes, for future versions | Yes |
| OSI open source | Yes | No | Kit only | No |

---

## 4. Option A — MIT everything

Add the MIT text as `LICENSE` and be done.

**What it permits.** Anyone may use, modify, sell and relicense the code, with
attribution and no warranty. Including: build it, rename it, put it on Gumroad,
undercut you. Including: lift `MasterPalette` and `SpriteComposer` into an
unrelated product.

**What it forecloses.** Exclusivity, permanently and irreversibly. It also
forecloses a future relicence in practice as soon as contributions arrive: inbound
MIT code cannot be relicensed by you, so a later switch to proprietary terms means
either rewriting those contributions or getting every contributor's agreement.
MIT is the one option on this list that is genuinely one-way.

**v2.2.0 and the formula claim.** Nothing to reconcile — the claim becomes
accurate, retroactively consistent, and no announcement is needed. This is the
only option with zero cleanup.

**Community sprite packs.** The best possible story. Contributors face no unusual
terms, packs carry their own `license` field
([SPRITE-PACKS.md §4](SPRITE-PACKS.md)), and nothing about your licence constrains
what a pack author may do.

**Monetisation that survives it.** Donations, paid notarised builds and updates,
a paid pack marketplace, support — the "sell convenience, not permission" model.
Real, but it is a tip jar with extra steps, and it caps out low.

---

## 5. Option B — source-available, noncommercial

Publish everything, readable and buildable, under terms that permit personal and
noncommercial use only. Candidates: **PolyForm Noncommercial 1.0.0** (short,
plain-language, the closest thing to a standard here — draft in
`LICENSE-NONCOMMERCIAL.candidate`), the **Fair Source** family, or a
time-delayed licence such as **FSL** or **BUSL** that converts to Apache-2.0 or
MIT after two to four years.

**What it permits.** Reading, auditing, building for yourself, patching, forking
for noncommercial purposes, and — the point — verifying the "no permissions, no
network" claims that this category lives or dies on. It forbids selling it or
using it commercially, so a paid clone is a licence violation rather than a
lawful competitor.

**What it forecloses.** OSI "open source" status, and with it inclusion in
`homebrew-core`, most Linux-style distribution channels, and some corporate
allow-lists. GitHub will label the repository "other". Expect a portion of the
audience to treat "not open source" as a betrayal and say so publicly — the
category has a long memory for this.

**The awkward edge.** Under noncommercial terms, a developer installing a desktop
toy on a company-owned Mac is outside the licence, and companies are exactly the
population that pays without complaint. The standard fix is **dual licensing**:
PolyForm Noncommercial for everyone plus a cheap flat commercial licence for
business use. That is also the shape that turns option B into actual revenue,
rather than merely blocking clones.

**v2.2.0 and the formula claim.** Both need explicit handling. `license "MIT"` in
the formula becomes wrong the moment a different licence file lands, so it changes
in the same commit; `NSHumanReadableCopyright` in `Scripts/build-app.sh` changes
with it. And because v2.2.0 went out under an MIT assertion, the honest framing is
"**v2.2.0 and earlier remain MIT; from v2.3.0 the terms are X**" — stated in
[CHANGELOG.md](../CHANGELOG.md) and the README, not implied. That sentence costs
nothing and is the difference between a relicence and a perceived rug-pull.

**Community sprite packs.** Workable but needs a written inbound rule. Two parts:
contributed *code* needs terms that let you keep dual-licensing (a one-paragraph
CLA, or "inbound = outbound plus a licence to me to relicense"); contributed
*art*, if you intend to bundle it in a paid build, must not itself be
noncommercial — require CC-BY or CC0 for anything shipped, and leave
`CC-BY-NC` packs as third-party downloads users install themselves.

---

## 6. Option C — split the licence

`PixelPetKit` permissive (MIT or Apache-2.0), `Sources/PixelPet` proprietary. The
open-core shape, and the one the package layout already invites, since
[ADR-0007](adr/0007-library-app-split.md) drew that boundary for you.

**Read §2 again before choosing this one.** The boundary the split would defend is
not where the value is. `PixelPetKit` contains the palettes, the sprite composer,
the animation hold tables, the behaviour machine, the ledge maths and the physics —
that is the product, and the art in particular. The proprietary half would be the
AppKit shell: a borderless panel, a menu, a status item, a hit mask. **Making the
Kit permissive gives away the artwork and keeps the plumbing.** The split protects
almost nothing unless you invert it and move the palettes and composer into the
app target, which directly fights ADR-0007's reason for existing — those are the
pure, testable parts, and they are where the 229 tests point.

**What it permits.** A pack author, a port to another platform, or a research
reader can work against the Kit without touching your app. It reads as a good
citizen while retaining the shipped product.

**What it forecloses.** Little on the shell side, and the art on the Kit side. It
also imposes an ongoing tax: every file must have an unambiguous home, every PR
needs its licence side checked, and "which licence covers this function I am about
to move" becomes a recurring question. Split licences leak when nobody is
policing the line.

**v2.2.0 and the formula claim.** Same cleanup as option B, plus precision: the
formula's `license` field describes what `brew` builds — the app — so it becomes
the proprietary/source-available identifier, with the Kit's permissive licence
stated separately in the README and in `Sources/PixelPetKit/LICENSE`. Two licence
files, two headers, one clearly documented boundary, or this option is worse than
either neighbour.

**Community sprite packs.** Genuinely the best of the four for *code*
contributions around the format: pack tooling, validators and importers all live
against the permissive Kit, and contributors never touch the proprietary shell.

---

## 7. Option D — close the source

Make the repository private (or leave a stub with README, issues and releases),
keep no public licence, sell notarised builds.

**What it permits.** Full commercial freedom, no relicensing question, no
contributor rights to track, no clone lawfully compiled from your code. It is
what the category incumbent did.

**What it forecloses.** Everything the public repository currently buys you: the
"audit it yourself" answer to *why should I trust a desktop overlay*, which for
this category is the strongest sales argument the project has and is
[V2-PLAN §2](V2-PLAN.md#2-goals)'s stated position; drive-by contributions; the
ADR trail as a public artefact; and the option of ever going back with the same
goodwill.

**It also breaks the current distribution path.** The Homebrew formula compiles
from source on the user's Mac — that is precisely why there is no Gatekeeper
warning today ([INSTALL.md](../INSTALL.md)). No public source, no formula. You
move to a cask with a signed DMG, which collides head-on with the deadline in
[RELEASE.md §1](RELEASE.md#1-there-is-a-deadline): Homebrew disables casks that
fail Gatekeeper checks on **2026-09-01**. The App Store channel
([ADR-0009](adr/0009-mac-app-store.md)) is unaffected — a Store listing needs no
public source — so closing the source costs the formula, not every channel.
**Option D is still only available after notarisation is done, not before.**
Sequencing, not preference.

**v2.2.0 and the formula claim.** The most delicate of the four. v2.2.0 stays
public in forks and caches under an MIT assertion nobody can withdraw, so closing
the source produces exactly the bit-therapy situation: a live product beside a
freely licensed snapshot of an earlier version. That is survivable — the snapshot
ages out fast once Phases 1–5 land on top of it — but it should be a decision, not
a discovery.

**Community sprite packs.** Better than it sounds. Packs are a *runtime* format:
a folder of PNGs plus a manifest, loaded from
`~/Library/Application Support/PixelPet/Assets` with no source access needed
([SPRITE-PACKS.md](SPRITE-PACKS.md)). A closed app can still have an open art
ecosystem, which is the one thing procedural rendering plus a pack format buys you
that a normal closed app cannot have. What you lose is code contributions,
including to the loader those authors depend on.

---

## 8. What actually decides it

In rough order of how much each answer narrows the list:

1. **Is the revenue a paid app, or donations and support?** A paid app rules out
   option A in substance. Donations make A the cheapest honest answer.
2. **Is the public repository part of the pitch?** If "audit it yourself, it asks
   for nothing and phones nowhere" is the sales line, D removes the proof.
3. **Do you want outside contributions, and of what kind?** Art through the pack
   format needs no source access at all. Code contributions need inbound terms
   before the first PR, under every option except A.
4. **Is Phase 5 done?** Notarisation gates D outright and is what makes B or C
   earn anything.
5. **How much cleanup are you willing to do publicly?** A, none. B and C, one
   commit plus one honest paragraph. D, all of that plus a distribution change.

## 9. What this document deliberately does not do

It does not pick. It also does not touch the two places the current claim lives —
`Formula/pixel-pet.rb` and `Scripts/build-app.sh` — because editing either is
implementing a decision, and the decision has not been made.

Two draft licence files sit at the repository root, named so that neither is in
force: `LICENSE-MIT.candidate` and `LICENSE-NONCOMMERCIAL.candidate`. Activating
one means filling in its copyright line, deleting its `DRAFT` header, and renaming
it to `LICENSE`. Options C and D need more than a rename — see their sections.
