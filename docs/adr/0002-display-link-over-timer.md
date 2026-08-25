# 0002. Display link over Timer, and drop macOS 13

**Status:** Accepted
**Date:** 2026-08-15

## Context

v1 drives animation and physics from `Timer.publish(every: 0.03)` and
`Timer.publish(every: 0.15)`. Four independent problems:

1. **33.3 ms divides into no refresh rate.** 60 Hz is 16.67 ms, 120 Hz is 8.33 ms.
   The pet holds for two refreshes, then two, then one — irregular judder.
2. **`Timer` is a run-loop timer, not vsync-locked**, and macOS coalesces timers
   for power, adding jitter on top of the beat.
3. **Sonoma synchronizes window modifications to vsync**, so each `setFrame`
   waits for the next refresh and amplifies (1). `NSDisableScreenUpdates` and
   `CATransaction` no longer suppress this.
4. **Fixed `dt = 0.03` against a variable real interval** causes drift and makes
   the pet's speed depend on system load.

On a ProMotion Mac the pet runs at 30 fps next to 120 Hz system UI, which is very
visible and reads as "cheap" before a user can articulate why.

The correct API is `NSView.displayLink(target:selector:)`, which is **macOS 14+**.
`CVDisplayLink` — the pre-14 equivalent — is deprecated as of 14.

## Decision

Use `NSView.displayLink(target:selector:)`, integrating against
`targetTimestamp`, with a fixed-step accumulator for physics.

**Raise the deployment target to macOS 14.**

## Alternatives considered

**Keep `Timer`, tune the interval to 1/60.** Fixes nothing on 120 Hz displays,
still not vsync-locked, still coalesced. Trades one wrong constant for another.

**`CVDisplayLink` to keep macOS 13.** Deprecated, and it gives up the property
that makes this change worth most: a view-attached `CADisplayLink` follows the
view across displays, retargets to each display's refresh rate, and **suspends
itself when the view isn't on a display**. That last one is half of our energy
fix.

**Both, behind an availability check.** Two motion paths means two sets of timing
bugs, and the macOS 13 path would be the untested one. For a decorative app the
complexity isn't earned.

**`NSWindow.animator()`.** Right for discrete A→B transitions with a timing
function; wrong for a continuous simulation.

## Consequences

- **We drop macOS 13 (Ventura).** Ventura shipped in 2022; by v2's release the
  supported band is 14/15/26. For a cosmetic app on hardware that gets free OS
  upgrades, this is an acceptable trade. Update `Package.swift`,
  `Formula/pixel-pet.rb` (`depends_on macos: :ventura` → `:sonoma`), and the
  README requirements line together — a mismatch there is a support burden.
- Physics must become frame-rate independent, which is a real change, not a
  mechanical one. Covered by `IntegratorTests` and `FrameClockTests`.
- We get ProMotion support, automatic multi-display retargeting, and
  auto-suspension for free — none of which we would have built deliberately.
