# Animation — v2

Owns: frame clocks, hold tables, the state graph, transitions.

---

## 1. The single most important change in v2

v1 advances every animation on one timer:

```swift
animTimer = Timer.publish(every: 0.15, ...)   // frameIndex = (frameIndex + 1) % 4
```

That is 6.7 fps for everything, held uniformly. Two consequences:

- **It's below the professional band.** 8 fps is the smooth minimum for character
  animation, 10–12 is the sweet spot, effects want 20–25.
- **Uniform holds are the loudest amateur tell.** Pixel art cannot ease
  *spatially* — there is no sub-pixel position to interpolate. So **slow-in and
  slow-out exist only as variable frame holds.** A metronomic sprite reads as a
  GIF; an unevenly-held one reads as animation.

This is the highest perceived-quality gain per line of code in the project, and
it costs one data structure.

---

## 2. FrameClock

```swift
struct Frame {
    let index: Int
    let holdMS: Int
}

struct FrameSequence {
    let frames: [Frame]
    let loops: Bool
    /// Where to go when a non-looping sequence finishes. nil = caller decides.
    let then: PetState?
}

final class FrameClock {
    /// Advance by real elapsed time; returns the current frame index.
    /// Handles multi-frame catch-up if a tick was long (e.g. after wake).
    func advance(by dt: TimeInterval) -> Int
    func restart(_ sequence: FrameSequence)
}
```

Driven by accumulated `dt` from the display link, **not** by tick count — so the
animation runs at the same speed on 60 Hz and 120 Hz, and survives a dropped
frame without visibly stuttering.

Clamp catch-up: if `dt` exceeds ~250 ms (app was suspended, machine woke), snap
to the sequence start rather than fast-forwarding through twelve frames.

---

## 3. Hold tables

Every number below has a reason. Deviating is fine; deviating silently is not.

| State | Frames | Holds (ms) | Loop | Rationale |
| --- | ---: | --- | --- | --- |
| `idle` | 4 | 380, 160, 300, 160 | ✓ | Slow inhale, fast settle. Gravity reads faster than the rise. |
| `walkingLeft/Right` | 8 | 95 × 8 | ✓ | ≈10.5 fps. Locked to stride — see §6. |
| `sitting` (enter) | 3 | 80, 55, 130 | — | Anticipate, drop, overshoot |
| `sitting` (loop) | 4 | 700, 250, 550, 250 | ✓ | Tail flick on frame 2, 40% of loops |
| `sleeping` | 4 | 900, 320, 750, 320 | ✓ | ≈1.7 fps. Deeper breath than awake. |
| `stretch` | 7 | 90, 70, 60, **280**, 110, 140, 200 | — | The long hold at full extension is the whole pose |
| `groom` | 6 | 75, 75, 190, 75, 75, 230 | ×2–3 | Fast lick, hold |
| `eating` | 6 | 70, 70, 150, 70, 70, 240 | ✓ | Chomp-chomp-swallow rhythm |
| `playing` | 8 | 80, 70, 60, 120, 70, 60, 90, 150 | ✓ | Exaggerated arcs |
| `dragged` | 2 | 110, 110 | ✓ | Pose additionally driven by drag velocity |
| `falling` | 2 | 130, 130 | ✓ | Stretched; ears and tail trail upward |
| `landing` | 4 | 60, 85, 110, 150 | — | Squash, recover, **overshoot**, settle |
| `happy` | 8 | 90, 60, 55, 110, 55, 60, 90, 180 | ✓ | Anticipation crouch first |

**Overlay sequences** — these run on their own clocks, not the body's:

| Overlay | Frames | Holds (ms) | Cadence |
| --- | ---: | --- | --- |
| Blink | 3 | 55, 90, 55 | `random(2.5…6.5 s)`; double-blink 14% of the time |
| Ear twitch | 2 | 80, 80 | `random(6…14 s)`, idle and sleep only |
| Zzz particle | 4 | 300 × 4 | Continuous during `sleeping`, phase-offset from body |
| Dust puff | 4 | 40 × 4 | One-shot on `landing` — 25 fps, effects run fast |

---

## 4. The animation principles, and where each one lives

Pixel art at this size gets its expressiveness from timing and layering, not from
drawing more frames.

| Principle | Implementation |
| --- | --- |
| **Anticipation** | A counter-move *away* from the destination. Sit begins with the rear rising and the head dipping. One frame converts a change into a readable action. |
| **Squash & stretch** | Landing squashes to −3 px tall / +2 px wide. It should look too extreme when paused — the eye registers the energy without consciously seeing the distortion. |
| **Overshoot & settle** | Every arrival overshoots. Landing: squash → recover → **+1 px past neutral** → neutral. Skipping the overshoot is what makes landings feel dead. |
| **Follow-through** | Ears and tail arrive one frame *after* the body. Free, via phase offset. |
| **Overlapping action** | Layers on independent clocks — see [RENDERING.md](RENDERING.md#5-layer-decomposition). |
| **Slow in / slow out** | Variable holds. There is no other mechanism at this resolution. |
| **Arcs** | Zzz particles and thrown props travel on arcs. Straight-line motion reads as a piston. |
| **Secondary action** | Tail sway, ear flick, blink — all on clocks that never sync with the body. |

---

## 5. The state graph

v1's `PetState` enum stays; what changes is that transitions become explicit
instead of assignments.

```
                    ┌──────────────────────────────┐
                    ▼                              │
  ┌────────┐   ┌────────┐   ┌─────────┐      ┌──────────┐
  │ idle   │◀─▶│ sitting│──▶│ drowsy  │─────▶│ sleeping │
  └────────┘   └────────┘   └─────────┘      └──────────┘
     │  ▲                                          │
     │  │        wake-startle (cursor moves) ◀─────┘
     ▼  │
  ┌──────────────┐        ┌─────────┐
  │ walking L/R  │───────▶│ falling │──▶ landing ──▶ idle
  └──────────────┘        └─────────┘
     │                        ▲
     │  ┌──────────┐          │
     └─▶│ dragged  │──────────┘
        └──────────┘

  Transients (auto-return to idle): stretch, groom, playing, eating, happy
```

`drowsy` is new — the intermediate that makes the sleep ladder read as fatigue
rather than as a switch. See [BEHAVIOR.md](BEHAVIOR.md#3-the-neko-loop).

### 5.1 Transition frames are mandatory

**Snapping directly from one loop to another is the #1 state-machine tell.** v1
does this everywhere: `state = newState`, and the sprite changes on the next
frame.

Every state pair that a user can observe gets an explicit transition sequence:

| From → To | Frames | Holds (ms) | What happens |
| --- | ---: | --- | --- |
| `idle` → `sitting` | 3 | 80, 55, 130 | Rear rises + head dips (anticipation), rear falls 3 px + body squashes, settle with tail whip |
| `sitting` → `idle` | 3 | 70, 60, 110 | Weight forward, rear lifts, overshoot |
| `sitting` → `drowsy` | 2 | 400, 400 | Eyes to half-lid, ears fold back |
| `drowsy` → `sleeping` | 3 | 350, 300, 500 | Head lowers, body sags 1 px, eyes close |
| `sleeping` → `idle` | 4 | 60, 90, 140, 200 | **Startle**: ears snap up first, then head, then body |
| any → `falling` | 1 | — | Immediate; gravity has no manners |
| `landing` → `idle` | — | — | Already a transient sequence |
| walking ↔ `idle` | 2 | 90, 90 | Deceleration/acceleration pose |

The startle out of sleep is worth the extra frame: ears responding *before* the
head is a specific, recognizable cue that an animal has been woken.

### 5.2 Guards

`BehaviorMachine` refuses transitions rather than letting callers force state:

- No idle break while `dragged`, `falling`, or executing a user command.
- No blink during `sleeping` or during a one-shot transient.
- No new transient while a transient is running — queue or drop, never interleave.
- `perchOnWindows == false` disables ledge-driven state changes entirely.

v1's `enter()` uses a `DispatchQueue.asyncAfter` closure that checks
`self.state == newState` before reverting — workable, but it leaks a timer per
call and can't be tested. Replace with sequence completion driven by the frame
clock.

---

## 6. Walk cycle

8 frames, quadruped, treated as two sets of biped legs.

- **Gait:** lateral sequence. The back leg pair leads the front pair by **2 frames**
  (a quarter cycle). Not a diagonal trot — at this size a trot reads as a bug.
- **Stride equality:** front and back legs must travel the *same integer distance*.
  If they differ, the body appears to stretch and contract like an accordion.
- **Body:** rises 1 px on the two pass frames, rests on the two contact frames,
  drops 1 px on the two down frames. Total excursion 2 px.
- **Head:** bobs half the body's amount — moves on only 2 of the 8 frames — and
  lags by one frame.
- **Tail:** 2 px lateral sway, phase-offset 2 frames from the body bob; tip trails
  the base by one more.
- **Ears:** 1 px flop on the down frames only.
- **Contact:** one `shadow2` pixel of ambient occlusion under the planted foot.

**Lock locomotion speed to the cycle.** Foot sliding is the loudest amateur tell
in a walk. If the cycle is 8 × 95 ms = 760 ms and the stride carries the pet 16
sprite-pixels, the body must move exactly 16 sprite-pixels per 760 ms — and it
should move in whole sprite-pixel steps, not smoothly.

This makes `speed` a *derived* value, not a tunable:

```swift
var walkSpeedPointsPerSecond: CGFloat {
    (strideCells * pointsPerCell) / (cycleDurationMS / 1000)
}
```

v1's `speed: CGFloat = 3.5` (points per 0.03 s tick) becomes an output of the
animation, not an input to the physics. Changing walk speed means changing the
hold table.

**Octopus exception:** it crawls, not walks. 6 frames, arms lifting and planting
in a travelling wave with each arm's phase offset by one frame, plus a floating
bob at idle. `PetSpecies.travelVerb` already says "Crawl" — now the animation
agrees.

---

## 7. Sub-pixel animation

For motion smaller than one pixel, **move colors, not pixels.** Lighten the
outline where a form pushes toward the light, darken it where it recedes. The
silhouette is unchanged, but the sprite appears to move less than a full pixel.

Concretely, in the idle breath: on the inhale frame, promote the top row of the
back from `base` to `light`, and demote one belly row from `light` to `base`.

This is what Metal Slug and Castlevania do, and it's the reason a professional
idle can breathe visibly without the outline ever shifting. It is also the only
way to get a *small* breath — a 1 px bob is already the maximum, and on some
species it's too much.

---

## 8. Reduce Motion

`accessibilityDisplayShouldReduceMotion` is not a suggestion for a moving desktop
overlay — that is precisely the category the setting exists for.

| Behavior | Normal | Reduce Motion |
| --- | --- | --- |
| Locomotion | Walks, falls, perches | **Stationary.** Stays where placed. |
| Sprite animation | Full | Idle breathing + blink only |
| Landing squash | Yes | Skipped |
| Idle breaks | Yes | Reduced rate, no travel |
| Zzz / dust particles | Yes | Static or omitted |
| Window ride-along | Yes | Yes — it's the window moving, not the pet |

Observe `NSWorkspace.accessibilityDisplayOptionsDidChangeNotification`. Do not
poll and do not cache the value at launch; users toggle it mid-session, and an
app that requires a restart to notice is a documented bug pattern.

---

## 9. Testing

- `FrameClockTests` — hold sequencing, loop wrap, non-looping `then`, catch-up
  clamping after a long `dt`.
- `BehaviorMachineTests` — every guard, every transition, and the invariant that
  a transient always returns to `idle`.
- Golden images — one per (skin, state, frame). See [TESTING.md](TESTING.md).
- **A test that no hold table is uniform.** It sounds silly; it's the exact
  regression that would silently undo the most valuable change in v2.
