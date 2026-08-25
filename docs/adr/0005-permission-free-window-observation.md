# 0005. Stay permission-free

**Status:** Accepted
**Date:** 2026-08-15

## Context

Perching needs to know where windows are. v1 polls
`CGWindowListCopyWindowInfo` every 0.35 s and reads only `kCGWindowBounds`,
`kCGWindowNumber`, `kCGWindowLayer`, `kCGWindowOwnerPID`, and `kCGWindowAlpha`.

**None of those require any permission.** Only `kCGWindowName` — the window
title — triggers Screen Recording, and only since macOS 14.

So Pixel Pet currently prompts for nothing. On a fresh macOS account it just
runs. In a category historically associated with adware, that is not a minor
detail.

The polling itself is wasteful, though: a synchronous IPC round trip to
WindowServer returning a dictionary for *every* on-screen window, three times a
second, forever — including while the pet is asleep and the screen is off.

The obvious fix is the Accessibility API. `AXObserver` with
`kAXWindowMovedNotification` gives near-instant latency and roughly zero idle
cost.

## Decision

**Stay permission-free.** Keep `CGWindowList`, and fix the cost with
architecture instead of permissions:

1. Don't poll at all when not perched.
2. Trigger re-enumeration from `NSWorkspace` app activate/launch/terminate and
   space-change notifications.
3. While perched, poll **only the perched window** via
   `CGWindowListCreateDescriptionFromArray([id])`, decimated off the display link
   (~10–20 Hz).
4. Feed the sample into a critically-damped spring driving position at full
   refresh rate.

Step 4 is the one that makes this work: **spring smoothing makes a 10 Hz sample
look event-driven.** We get Accessibility-quality smoothness without the prompt.

## Alternatives considered

**Accessibility API.** The prompt reads *"Pixel Pet wants to control your
computer using accessibility features."* For an app whose entire function is to
draw a cat, that framing is catastrophic — it's indistinguishable from what a
keylogger asks for, and the user has no way to evaluate the difference. It also
requires the private `_AXUIElementGetWindow` to map AX windows to `CGWindowID`,
and AX calls **block** on unresponsive apps (Electron and Java are notorious),
so it needs its own thread and messaging timeouts.

Offered later as an **opt-in** "precision perching" upgrade, gated on
`AXIsProcessTrustedWithOptions`, degrading gracefully when absent. Opt-in is
fine; default is not.

**ScreenCaptureKit / `SCShareableContent`.** Requires Screen Recording, which on
Sequoia came with periodic re-prompting. An absurd price for window bounds.

**Keep polling everything, just slower.** Reduces the cost without removing it,
and increases perch latency — which is the thing users actually feel when they
drag a window and the pet lags behind.

## Consequences

- Perch tracking has ~50–100 ms of sample latency, hidden by the spring. Dragging
  a window very fast may show the pet trailing slightly. Acceptable, and arguably
  reads as weight.
- We must never add a feature that needs window titles. Reacting to *which* app
  is focused, or what a window is called, is off the table — and it should be
  anyway, per [BEHAVIOR.md](../BEHAVIOR.md#7-reacting-to-the-users-work): a user
  should never have to wonder what the pet can see.
- Keyboard-activity detection uses
  `CGEventSource.secondsSinceLastEventType` (no permission), not an event tap
  (Accessibility). That gives us idle detection without ever seeing a keystroke.
- **"Requests no permissions" becomes a headline claim.** It's true, checkable,
  and answers the specific suspicion this category attracts. Protect it — this is
  the moat, and it's easier to keep than to regain.
