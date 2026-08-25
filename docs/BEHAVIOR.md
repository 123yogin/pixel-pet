# Behavior — v2

Owns: attention, the idle director, rarity, yielding, and the rules that keep the
pet from becoming Clippy.

---

## 1. What "alive" actually requires

The animacy-perception literature tests exactly this question — what makes a
*simple shape* read as alive — and the answer is narrower than intuition
suggests. The strongest impressions come from **self-propulsion combined with
spatiotemporal contingency**. Perception of animacy is fast, automatic, and
stimulus-driven; it happens below deliberation, which is why cheap cues work.

Ranked by impact per unit of effort:

| # | Cue | Effort | Why it's here |
| --- | --- | --- | --- |
| 1 | **Gaze tracks the cursor** | Two pixel offsets | Contingency is the strongest cue; gaze is the cheapest way to express it |
| 2 | **Chase, arrive, and settle** | State machine | Human sensitivity to *pursuit* specifically is unusually acute — we detect it under heavy visual noise |
| 3 | **Breathing at rest** | One frame | A still sprite reads as an image; a breathing sprite reads as a creature |
| 4 | **Non-constant velocity** | Physics tuning | Sudden changes in direction *and speed* increase animacy. Upward motion against gravity reads as more animate than downward |
| 5 | **Squash & stretch** | Two frames | Non-rigid deformation spontaneously elicits *animal* descriptions where rigid motion does not (Michotte, 1946) |
| 6 | **A sleep ladder** | Two states | The pet gets tired *because* you stopped. Free narrative every time you come back |
| 7 | **Reacts to your actual work** | Input monitor | Converts a decoration into a witness |
| 8 | **Rare behaviors** | Content | Drives sharing more than aliveness — see §5 |
| 9 | **Petting** | Two frames | Disproportionate emotional return |

---

## 2. Attention

**The single highest impact-to-effort change in the entire app.**

```swift
struct Gaze {
    /// Discrete pixel offset applied to the eye layer. Each ∈ {-1, 0, 1}.
    let dx: Int
    let dy: Int
    /// Whether the head turn frame is engaged.
    let headTurned: Bool
}

final class Attention {
    func update(cursor: CGPoint, petCenter: CGPoint, dt: TimeInterval) -> Gaze
}
```

### The latency requirement is hard

Contingency has a time window. The effect breaks down past roughly **140 ms** of
delay, at which point "it noticed me" collapses into "it's animating on a timer."

**Budget: under 100 ms from cursor movement to rendered eye offset.** That means:

- Gaze is computed in the display-link tick, not on a decimated sub-clock.
- Gaze-varied sprites are pre-warmed in the cache (9 offsets × the idle/sit
  frames), so a look never waits on rasterization.
- Gaze is **not** smoothed through the spring used for body position. Eyes snap;
  bodies ease.

### Behavior

- **Idle, sitting, drowsy:** eyes track continuously. Beyond ~35° off-axis, the
  head-turn frame engages and the eyes re-center relative to the new head pose.
- **Walking:** eyes look in the direction of travel, except during a "glance"
  idle break.
- **Sleeping:** no tracking. Cursor movement within ~120 pt triggers the
  wake-startle instead.
- **Dragged, falling:** no tracking; the pet has other concerns.
- **Cursor idle > 8 s:** gaze drifts off the cursor to a random nearby point.
  Constant staring is unnerving; looking away and back is what makes it read as
  attention rather than as a lock.

A pet whose eyes follow you is the difference between software and a creature,
and it costs two pixels.

---

## 3. The Neko loop

Neko has survived since 1989 across PC-98, Mac, NeXTSTEP, BeOS, OS/2, Palm,
iPhone, Android and Arduino on one behavior chain. It has outlasted every fancier
competitor. Adopt it:

```
  cursor moves ──▶ chase ──▶ catch up ──▶ stare (2–5 s)
                                              │
                    ┌─────────────────────────┘
                    ▼
               scratch / groom ──▶ yawn ──▶ drowsy ──▶ sleep
                    ▲                                    │
                    └────── wake-startle ◀───────────────┘
                              (cursor moves)
```

v1 already has `commandFollowMouse()`. What's missing is everything after the
arrival: today it just sets `state = .sitting` and stops. The arrival, the stare,
the groom, the yawn, and the sleep ladder are the parts that make it a creature
rather than a cursor-follower.

**Timings:**

| Step | Duration | Note |
| --- | --- | --- |
| Chase | Until within 10 pt | Speed derived from the walk cycle, not tuned separately |
| Arrival | 1 deceleration transition | Never snap to a stop |
| Stare | `random(2…5 s)` | Gaze locked to cursor |
| Idle wander | 20–90 s | `IdleDirector` runs here |
| Drowsy | After 90 s of no cursor movement nearby | Half-lid, ears back |
| Sleep | 20 s after drowsy | Full sleep loop + Zzz |
| Wake-startle | On cursor within 120 pt | Ears first, then head, then body |

---

## 4. IdleDirector

v1 picks uniformly from `PetSpecies.idleBehaviours` every 8–16 s. That's a good
skeleton with two problems: the distribution is flat, so nothing is ever
surprising, and it can fire mid-command because the guard only checks a few
states.

v2 adds a **rarity gradient** — what people screenshot is not the app, it's *a
thing their pet did*, and rarity is what makes a clip worth posting.

| Tier | Cadence | Examples |
| --- | --- | --- |
| Common | Every 20–90 s | Stretch, groom, sit, shift weight, glance around, ear flick |
| Uncommon | ~Daily | Chase an invisible bug, roll over, knock something off the ledge (cat); ink a tiny puff, re-stack a pebble (octopus) |
| Rare | ~Weekly | Octopus climbs the window edge and drops. Cat sits in a box that wasn't there. |

Rare behaviors are the app's word-of-mouth engine and they cost a few sprites
each. Ship at least one per species.

**Selection rules:**

- Weighted random, not uniform. Recently-played behaviors are suppressed for a
  cooldown so the pet doesn't groom four times in a row.
- Species-appropriate only. `PetSpecies.idleBehaviours` already encodes this and
  should stay the source of truth.
- Never fire while dragged, falling, executing a user command, or within 2 s of
  a state transition.
- Rare-tier behaviors additionally require the pet to be visible and un-occluded
  — a once-a-week moment that plays behind a fullscreen window is wasted.

---

## 5. Yielding

**The pet is a guest on someone's screen.** This is the section that keeps it
from being uninstalled in week three.

| Situation | Response |
| --- | --- |
| Overlaps the focused window's text caret region | Fade to ~25% opacity, or walk away, after 400 ms |
| Screen sharing or recording active | Hide entirely, silently |
| Fullscreen presentation | Hide entirely, silently |
| Focus / Do Not Disturb | Quiet mode: no sound, no rare behaviors |
| Occluded | Suspend all work (this is also the energy fix) |
| Screen locked | Hide, mute, suspend |

**Focus/DND has no public API.** State lives in files whose format changes
between releases, and the private-notification route is fragile. Do not use it.
Instead ship a **Quiet Mode** toggle plus an **App Intent**, so users can build
"When Work Focus turns on → enable Quiet Mode" in Shortcuts Automations. Zero
private API, and it's the sanctioned path.

**Detecting screen sharing:** `CGDisplayStreamCreate` observers and the presence
of screen-capture clients are unreliable across versions. The robust-enough
signal is `NSWorkspace` running-application checks for known conferencing apps
plus an explicit user toggle. When uncertain, prefer hiding.

---

## 6. The annoyance rules

Clippy is the canonical failure in this exact category, and it is unusually well
documented — an insider postmortem from the person who shipped Office, a Stanford
thesis, and a Microsoft Research paper analyzing 1,148 Clippy memes. The
diagnosis is consistent: Clippy lacked interpersonal intelligence and acted as a
**disruptive mediator between the user and their task**. Nass's own line is the
sharpest: *"No matter how long users worked with Clippy, he never learned their
names or preferences."*

BonziBuddy's recorded sin was simpler: it "kept popping up and obscuring things
you needed to see," and it was hard to remove.

**These are absolutes. Violating one is a bug, not a trade-off.**

1. **Never occlude what is being read or typed.** See §5.
2. **Never take focus.** No modals, no dialogs, no tooltips, no alerts. The pet is
   observable, not addressable. `.nonactivatingPanel` stays — petting the cat
   mid-sentence must not yank focus out of the user's editor.
3. **Never interrupt to be helpful.** The pet has no advice. Zero productivity
   suggestions, zero "looks like you're…". The inference layer that would justify
   an interruption does not exist and never will.
4. **The pet is mute.** No text bubbles, no jokes, no writing. Everything in body
   language. You cannot violate conversational etiquette if you never open a
   conversation.
5. **Silent by default**, and never on first launch.
6. **Dismissible in one gesture**, instantly re-summonable, reappearing exactly
   where it was. Like putting the cat outside — not a settings expedition.
7. **Never touch input.** Do not steal the cursor, intercept clicks, or consume
   keystrokes. Desktop Goose steals your cursor and that's fine, because Goose is
   an explicit ten-minute prank. A pet you want kept for a year must be strictly
   non-consuming.
8. **No guilt, no decay, no notifications about the pet.** The pet never sends a
   push. The pet never dies. The pet is never disappointed in you. See
   [ADR-0004](adr/0004-no-care-loop.md).
9. **Never childish in a serious context.** A cutesy tone clashing with serious
   work is a documented Clippy failure mode. Rule 4 handles most of this.
10. **Visibly cheap to run.** In this category, low CPU is a stated purchase
    criterion. A pet that spins a fan is a pet that gets uninstalled.

---

## 7. Reacting to the user's work

The cue that converts a decoration into a witness — and the one place where
restraint matters most, because it's adjacent to everything Clippy did wrong.

**Allowed** (ambient, non-interrupting, no inference about intent):

- Perks up / looks toward the keyboard during sustained fast typing
- Settles and drowses when the machine has been idle
- Notices the pet's own perch window closing, and reacts to the fall

**Not allowed:**

- Reading window titles (would require Screen Recording — see
  [PLATFORM.md](PLATFORM.md#6-permissions))
- Reading, classifying, or reacting to *content*
- Reacting to specific applications by name
- Anything that would make a user wonder what the pet can see

**Global keyboard monitoring requires Accessibility permission**, which is a
non-goal. Use `CGEventSource.secondsSinceLastEventType` for idle detection
instead — it needs no permission and gives you the aggregate signal without ever
seeing a keystroke. That covers the drowse and the wake, which are the two that
matter.

---

## 8. Petting

Click-and-hold. The pet leans toward the cursor and half-closes its eyes; on
release it returns over 2–3 frames. Two frames of art, disproportionate return.

Structure it as **windup → build → release**, and **reverse the playback if the
user lets go early** — that's what communicates reversibility and makes the
interaction feel physical rather than triggered.

v1's `mouseDown` currently fires `triggerHappy()` immediately, which includes an
`NSSound.beep()` and a heart particle. Both change:
- Happy becomes the *release* of a held pet, not the response to a click.
- The beep goes away entirely (see [DESIGN-SYSTEM.md](DESIGN-SYSTEM.md#5-sound)).
- The heart stays, but rate-limited — once per 30 s at most.

---

## 9. Testing

`BehaviorMachine` and `IdleDirector` take a `Clock` and a seeded RNG, so:

- Behavior sequences are deterministic under test.
- "Never fires while dragged" is an assertion, not a hope.
- Cooldowns and rarity weights are verifiable over a simulated week.
- The Neko loop can be driven end to end in milliseconds.

`Attention` takes a `CursorSource`, so gaze can be tested against a scripted
cursor path — including the latency assertion, which is the one that matters most.
