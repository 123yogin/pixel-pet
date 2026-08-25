# Mac App Store listing — draft copy

Owns: the App Store Connect metadata text, and the privacy policy the submission
requires a URL for.

**Status:** draft. Nothing here is submitted. Gated on
[ADR-0009](../adr/0009-mac-app-store.md) and the checklist in
[LAUNCH.md](../LAUNCH.md).

---

## 1. The positioning, and the one it is not

The incumbent in this category ships 100+ pets. Pixel Pet ships two
([ADR-0008](../adr/0008-two-pet-roster.md)). **Do not compete on pet count** —
that comparison is lost before it starts, and every word spent on the roster
invites it.

The honest angle is **craft and cost**, and every claim in it is checkable:

| Claim | Actual |
| --- | --- |
| Bundle size | 1.5 MB |
| Idle CPU | ~0.3% |
| Resident memory | ~28–40 MB |
| Permissions requested | 0 |
| Network connections | 0 |
| Accounts, sign-in, subscriptions | none |
| Image files shipped | none — every sprite is drawn in code |

That set answers the specific suspicion this category attracts. A shopper
comparing two desktop pets cannot evaluate whether 100 sprites are good sprites,
but they *can* read "asks for no permissions" and "makes no network
connections" and know exactly what it means.

**The rule for every field below: never claim a feature the app does not have.**
Two claims are deliberately absent because they are not true yet — see §9.

---

## 2. App name — 2 to 30 characters

> **Pixel Pet**

9 characters. Leaves room, which matters because
[RELEASE.md §9](../RELEASE.md#9-presentation) is right that "Pixel Pet" is a
category label rather than a product name, and that decision is still open. If
the app is renamed after the pet before submission, this field changes and the
subtitle carries the category instead:

> **Whiskers** — subtitle: *"A pixel pet for your windows"*

Either way the name field must be **checked for availability on the Store before
anything else in this file is finalised.** "Pixel Pet" is a plausible collision,
and a name change after launch costs the URL and the reviews.

---

## 3. Subtitle — 30 characters

> **A pixel pet for your windows**

28 characters. It says what the app is and what makes it different in one line,
and "windows" is the hook — perching is the mechanic nothing else in the category
has permission-free.

Alternates, all within 30:

| Subtitle | Chars | Note |
| --- | --- | --- |
| `A pixel pet for your windows` | 28 | **Preferred** |
| `It sits on your window edges` | 28 | More concrete, less searchable |
| `Zero permissions. Two pets.` | 27 | Leads with the moat; reads defensive |
| `A cat that walks your desktop` | 29 | Loses the octopus and the perching |

Do not put "cat" in the subtitle. Half the roster is not a cat.

---

## 4. Promotional text — 170 characters

Editable without a new build or a new review, so this is the field that carries
anything time-sensitive.

> A cat or an octopus walks your desktop and perches on the top edge of your
> windows. No permissions. No network. No account. The whole app is 1.5 MB.

148 characters, so there is room to add a line for a sale or a new pet without
rewriting it. Four short sentences, because this renders in a narrow column at
the top of the page.

---

## 5. Description — 4,000 characters

Opens with the mechanic, because that is the thing someone has to picture before
they care about anything else. The credibility facts come second and are stated
flatly — no adjectives, because the numbers are the argument.

> A tiny pixel-art animal lives on your desktop. It wanders, sits, grooms,
> yawns and falls asleep on its own. Drop it on a window and it lands on the
> title bar, rides along when you move the window, and drops to whatever is
> below when you close it.
>
> There are two pets: an orange calico cat and a violet octopus. The cat walks
> on four legs. The octopus crawls on eight arms. They are drawn as two
> different animals rather than one animal in two colours, which is the whole
> reason there are two of them and not twenty.
>
> **It asks for nothing.**
>
> No permission prompts, on a fresh Mac or any other kind. Perching works by
> reading where windows are — never what is in them, never what they are called
> — so macOS never has cause to ask you for Screen Recording or Accessibility.
> There is no account, no sign-in, and no network connection of any kind. You
> can verify that last one yourself with Little Snitch or Activity Monitor.
>
> **It costs nothing to run.**
>
> The whole app is 1.5 MB, because there are no image files in it — every frame
> of every animation is drawn in code at launch. It idles at roughly a third of
> one percent of one CPU core and around 30 MB of memory, and it stops working
> entirely when something covers it up.
>
> **It stays out of the way.**
>
> The pet never takes keyboard focus, so clicking it will not interrupt what you
> are typing. Clicking a transparent pixel goes through to whatever is
> underneath. It never speaks — no text, no bubbles, no advice, no tips. And
> there is nothing to feed: it cannot be neglected, it never gets sad, and it
> does not die.
>
> **What you can change**
>
> • Which pet, and what it is called
> • How big it is
> • Whether it perches on window edges
> • Stay Where I Put It — gravity off, so the height you drop it at becomes its
>   floor
> • Whether it walks over the Dock
> • Quiet Mode, which silences it and stops it doing anything you did not ask
>   for
> • Sounds, off by default
> • A menu bar paw, in pixel art or as a system symbol
> • Open at login
>
> **Requirements**
>
> macOS 14 or later. Apple silicon and Intel.
>
> Native Swift and AppKit. No frameworks bundled, no analytics, no ads, no
> tracking, no in-app purchases.

That draft is about 2,100 characters, roughly half the allowance. The headroom
is deliberate — an App Store description is read on a phone-width column and the
field's limit is not a target.

Notes on wording that is load-bearing:

- *"It asks for nothing"* is the headline, and it is a
  [decision](../adr/0005-permission-free-window-observation.md), not a
  coincidence. Say it early and say it plainly.
- *"it cannot be neglected … does not die"* is [ADR-0004](../adr/0004-no-care-loop.md)
  as a selling point. In a category built on guilt, the absence is the feature,
  and shoppers who have owned a Tamagotchi recognise it instantly.
- *"two of them and not twenty"* addresses the roster gap head-on in one clause
  and moves on. Do not expand it into a paragraph; a defence that long reads as
  an apology.
- Apple's description field does not render Markdown. The bold headings above
  are plain lines in the submitted text and the bullets are literal `•`.

---

## 6. Keywords — 100 **bytes**, comma-separated

Apple's limit is stated in bytes, not characters, which only matters if a keyword
ever stops being plain ASCII. Apple already indexes the app name and the
subtitle, so **no keyword here repeats a word from either**, and spaces after
commas are wasted bytes.

```
desktop pet,pixel art,cat,octopus,neko,shimeji,menu bar,companion,cute,retro,animation,mascot,idle
```

98 bytes. Reasoning for the non-obvious ones:

- **neko** and **shimeji** — what people who already want this thing search for.
  They are the two names the category actually has.
- **mascot** — the second-highest-volume phrasing after "desktop pet."
- No "free" (Apple disallows price in keywords), no competitor names, no
  "widget" (it is not a widget, and the mismatch hurts conversion more than the
  impressions help).

---

## 7. What's New — first release, 4,000 characters

Apple requires this field for every version *after* the first, so the initial
submission can leave it blank. Ship one anyway; a dated, plain-language history
is one of the strongest premium signals in indie Mac software, and starting it at
version one costs nothing.

> First release on the Mac App Store.
>
> Pixel Pet has been available directly from its website for a while. This is
> the same app: two pets, no permissions, no network, 1.5 MB.
>
> If you are coming from the direct download, everything carries over except
> automatic updates, which the App Store now handles instead.

That last line is the honest version of a real difference — the App Store build
has no Sparkle in it. See [ADR-0009](../adr/0009-mac-app-store.md).

---

## 8. Supporting metadata

| Field | Value | Note |
| --- | --- | --- |
| Primary category | Entertainment | Where the category incumbent sits |
| Secondary category | Utilities | Menu-bar app; picks up a different browse surface |
| `LSApplicationCategoryType` | `public.app-category.entertainment` | **Apple requires the macOS primary category to match this build setting.** Absent from `Scripts/build-app.sh` entirely today |
| Age rating | 4+ | Required — an unrated app cannot be published. Tiers are now 4+ / 9+ / 13+ / 16+ / 18+ |
| Copyright | `2026 Yogin Parmar` | Format is year then name; Apple adds the © itself. Must agree with `NSHumanReadableCopyright` in the bundle |
| Content rights | No third-party content | True: every sprite is generated by our own code |
| SKU | `pixelpet-mac` | Internal only, never shown, and permanent — pick one you can live with |
| App Privacy | Data Not Collected | See §10 |
| Privacy policy URL | **Required** | Does not exist yet |
| Support URL | **Required** | Must lead to real contact information. Does not exist yet |
| Marketing URL | Optional | The landing page, once there is one |
| EU trader status | Declaration required | Mandatory for EU distribution, and it publishes trader details on the listing |
| Price | To be decided | See [LAUNCH.md](../LAUNCH.md); the copy above works free or paid |

---

## 9. What this copy withholds, and the one claim it gets ahead of

**Reduce Motion.** `PowerPolicy` reads
`accessibilityDisplayShouldReduceMotion`, and nothing on the live path acts on
it yet. Until a pet with Reduce Motion on visibly stops travelling, the listing
must not mention accessibility, and the App Store Connect accessibility
declarations must not claim it. Add both in the same release that lands the fix.

**Custom artwork.** README documents dropping PNGs into
`~/Library/Application Support/PixelPet/Assets`. Under the App Store build's
sandbox that path resolves inside the app's container instead, so the documented
instruction is wrong for this build specifically. The feature returns to the
listing when [SPRITE-PACKS.md](../SPRITE-PACKS.md) ships a real import.

Both are omissions on purpose. Re-check this section before every submission —
the failure mode is copy that stays true only until someone deletes the feature
it describes.

**And one claim the draft makes ahead of the build.** The Requirements line says
*"Apple silicon and Intel."* `Scripts/build-app.sh` currently produces a
single-architecture binary, so that is true only once the universal-binary item
in [LAUNCH.md §2](../LAUNCH.md) is done. Either ship universal or cut the
sentence; do not ship the sentence.

---

## 10. Privacy policy

App Store Connect requires a **publicly reachable privacy policy URL** for every
app, including one that collects nothing. Host this at a stable URL — GitHub
Pages is fine — and never behind a redirect that could break.

The App Privacy questionnaire — itself mandatory to submit — is answered with
*"No, we do not collect data from this app"*, which ends it immediately and
displays as **Data Not Collected** on the product page. That is not a
convenience; it is the only answer this app's code supports, because the code
makes no network calls at all.

> ### Pixel Pet — Privacy Policy
>
> *Last updated: 25 August 2026*
>
> **Pixel Pet does not collect any data about you.**
>
> Not your name, not your email, not an identifier, not anonymised statistics,
> not crash reports, and not a count of how often you open it. There is nothing
> to opt out of, because there is nothing collecting.
>
> **Pixel Pet makes no network connections.**
>
> The app contains no networking code. It never contacts a server — not ours,
> not anyone's — so nothing about your use of it can leave your Mac, and the app
> works identically with no internet connection at all.
>
> **What is stored, and where**
>
> Your settings — which pet you picked, what you named it, how big it is, and
> the switches you flipped — are saved in macOS's standard preferences on your
> own Mac. They stay on that Mac. They are not synced, backed up by us, or
> visible to us. Deleting the app removes them.
>
> **Permissions**
>
> Pixel Pet requests no macOS permissions. To sit on the edge of a window it
> reads where windows are on screen, using a system API that requires no
> permission and returns only position and size. It does not read window
> contents, window titles, screenshots, keystrokes, or anything you type.
>
> **Third parties**
>
> There are none. No analytics service, no advertising, no crash reporter, no
> third-party frameworks bundled in the app.
>
> **Children**
>
> Because the app collects nothing from anyone, it collects nothing from
> children.
>
> **Changes**
>
> If this ever stops being true, this page changes first and the change is dated
> here. Any version of the app that starts collecting anything will say so in
> its release notes, in plain language, before you install it.
>
> **Contact**
>
> <support email or URL>

Two things about that last paragraph. It is a commitment, so honour it. And the
contact line is a **second mandatory field** — App Store Connect requires a
support URL as well as a privacy URL, and the two must both resolve at
submission time. Neither exists today.
