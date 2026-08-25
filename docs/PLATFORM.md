# Platform — v2

Owns: the frame driver, the stage (panel + layer), coordinates, displays, input,
energy, and permissions.

---

## 1. The frame driver

### Why v1 is janky

Four independent causes, all in `PetEngine.startTimers()`:

1. **33.3 ms divides into no refresh rate.** 60 Hz is 16.67 ms; 120 Hz is 8.33 ms.
   A 30 ms tick beats against both — the pet holds for 2 refreshes, then 2, then
   1. Irregular judder that reads as "cheap" even though the average looks fine.
2. **`Timer.publish` is a run-loop timer, not vsync-locked.** macOS coalesces
   timers for power, adding jitter on top of the beat frequency.
3. **Sonoma synchronizes window modifications to vsync.** Each `setFrame` now
   effectively waits for the next refresh, which amplifies (1). Note that
   `NSDisableScreenUpdates` and `CATransaction` no longer suppress this the way
   they did pre-14.
4. **Fixed `dt = 0.03` while the real interval varies** → positional drift and
   speed that changes with system load.

Plus: on a ProMotion Mac the pet runs at 30 fps beside 120 Hz system UI, which is
extremely visible.

### The replacement

```swift
displayLink = view.displayLink(target: self, selector: #selector(step(_:)))
displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: 30,
                                                       maximum: 120,
                                                       preferred: 120)
displayLink.add(to: .main, forMode: .common)   // .common survives menu tracking
```

`NSView.displayLink(target:selector:)` (macOS 14+) deprecates the whole
`CVDisplayLink` family. Prefer the **most specific** element — the view — because
the returned `CADisplayLink` then follows the view across displays, adapts to each
display's refresh rate, and **suspends itself when the view isn't on a display**.
That last property is a free energy fix a `Timer` can never provide, and it's
half the reason for this change.

**Integrate against `targetTimestamp`, not `timestamp`.** `timestamp` is when the
*last* frame was shown; `targetTimestamp` is when the frame you're computing
*will* be shown. Using the wrong one leaves you permanently one frame behind.

```swift
let dt = link.targetTimestamp - lastTargetTimestamp
lastTargetTimestamp = link.targetTimestamp
```

Never hardcode `preferredFramesPerSecond = 60`.

### Fixed-step physics

Variable `dt` into an Euler integrator produces different trajectories at
different refresh rates — the pet would fall faster on a 60 Hz display than a
120 Hz one. Use an accumulator with a fixed step:

```swift
accumulator += min(dt, 0.25)          // clamp: don't simulate a 10-minute sleep
while accumulator >= fixedStep {      // fixedStep = 1.0/120
    integrate(fixedStep)
    accumulator -= fixedStep
}
```

The clamp matters: after display sleep or app suspension, `dt` can be enormous,
and without it the pet fast-forwards through a thousand steps in one frame.

**`NSWindow.animator()` is the wrong tool here.** `NSAnimationContext` is for
discrete A→B transitions with a timing function — right for a one-shot "hop back
to the perch," wrong for a continuous simulation. Also set
`window.animationBehavior = .none` so AppKit doesn't inject implicit window
animations underneath you.

---

## 2. The stage

### Panel configuration

```swift
styleMask:            [.borderless, .nonactivatingPanel]
isFloatingPanel       = true
becomesKeyOnlyIfNeeded = true
hidesOnDeactivate     = false
isOpaque              = false
backgroundColor       = .clear
hasShadow             = false
level                 = .floating
animationBehavior     = .none
isExcludedFromWindowsMenu = true
collectionBehavior    = [.canJoinAllSpaces, .canJoinAllApplications,
                         .stationary, .ignoresCycle]
```

`.nonactivatingPanel` is the one that matters most for feel: clicking the pet
**does not steal focus** from whatever app the user is in.

### Collection behavior — v1 is two versions stale

`[.canJoinAllSpaces, .fullScreenAuxiliary]` was correct for 10.7–12. On macOS 13+
it is incomplete: **`.fullScreenAuxiliary` only joins your *own* app's fullscreen
window**, not other apps'.

The modern flag is **`.canJoinAllApplications`** (macOS 13+). Apple's own
description names its purpose: *"Use this collection behavior for floating windows
and system overlays."* It is **mutually exclusive** with `.primary` and
`.auxiliary` — set exactly one.

Also add:
- `.stationary` — don't get scaled or moved by Mission Control/Exposé.
- `.ignoresCycle` — skip in ⌘\` cycling.

Note `.transient` is already the default for any window whose level ≠ `.normal`,
so a `.floating` pet is already hidden in Mission Control. That's correct; don't
fight it.

### Levels

`.normal`(0) < `.floating`(3) < `.modalPanel`(8) < `.dock`(20) < `.mainMenu`(24)
< `.statusBar`(25) < `.popUpMenu`(101) < `.screenSaver`(1000)

- **`.floating` is the default.** Above normal windows, below the Dock and menu
  bar. If the pet is meant to walk along the Dock, `.floating` clips it.
- **`.statusBar` as an opt-in** "walks over the Dock" setting.
- **Never `.popUpMenu` or `.screenSaver`.** They cover open menus, Spotlight,
  notifications, and the Force Quit dialog. That is the line between charming and
  malware-adjacent.
- `kCGDesktopWindowLevel - 1` is a legitimate optional "pet lives behind your
  windows" mode, and it's dramatically cheaper because it's almost always
  occluded.

### Panel vs. layer

v1 calls `setFrame` on the panel every physics tick — 30 window-geometry changes
per second, each an IPC round trip to WindowServer.

v2 splits them:

- **The `CALayer` moves every frame.** Pure compositing; the render server handles
  it without a round trip through our process.
- **The `NSPanel` is ~4× the sprite bounds and moves rarely** — only when the pet
  approaches its edge, a few times per second, coarsely, via `setFrameOrigin`
  (not `setFrame`; the size never changes, so avoid the relayout) inside a
  `CATransaction` with actions disabled.

**Rejected: one transparent full-screen window.** A 14" Retina backing store is
~95 MB *per display*, and a transparent surface recompositing every frame is
measurably expensive — one Apple-silicon measurement showed roughly 8× the GPU
power of an opaque equivalent. A small panel gets layer-smooth motion with a tiny
backing store.

---

## 3. Input

### Click-through comes free — don't break it

AppKit already does **per-pixel transparency hit testing** on borderless,
non-opaque windows. Clicks on transparent pixels pass through; clicks on opaque
pixels hit the window. Sprite-shaped click-through, for nothing.

**The trap:** explicitly setting `ignoresMouseEvents = false` — i.e. assigning the
property its own default value — **disables** the per-pixel behavior and makes the
whole rect swallow clicks. Never touch the property unless you mean `true`.

Preconditions: `isOpaque = false`, `backgroundColor = .clear`, and a genuinely
transparent backing store. With `NSHostingView` this is where it usually breaks,
because **SwiftUI hit testing is shape-based, not pixel-based** — a `Color.clear`
background still eats clicks. v2 drops the `NSHostingView` for the sprite in
favor of a plain layer-hosting `NSView`, which removes the problem at the source.

### The deterministic path

Because there's a known Sonoma regression where transparent windows stop passing
clicks after repeated `setNeedsDisplay:`, v2 does not rely on the implicit
behavior:

- Steady state: `ignoresMouseEvents = true` — the panel is fully input-transparent.
- `NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved])` — **global mouse
  monitors need no Accessibility permission** (only keyboard ones do).
- Test the cursor against a cached alpha mask of the current sprite frame
  (`HitMask`, derived from the `SpriteGrid` — we already have the coverage data).
- Flip `ignoresMouseEvents = false` only while over an opaque cell.

### Hover and cursor

`NSTrackingArea` with `[.mouseEnteredAndExited, .mouseMoved, .cursorUpdate,
.activeAlways, .inVisibleRect]`.

**`.activeAlways` is mandatory** — the default `.activeInKeyWindow` never fires
for a non-key overlay panel. Re-add in `updateTrackingAreas()`.

Cursor: implement `cursorUpdate(with:)` → `NSCursor.pointingHand.set()`. More
reliable than `addCursorRect(_:cursor:)` for non-activating panels.

### Dragging

`window.performDrag(with: event)` hands dragging to WindowServer — perfectly
smooth and free. v1's manual `setFrameOrigin` in `mouseDragged` works but
duplicates what the system already does better.

---

## 4. Coordinates and displays

### The flip bug

`WindowLedges.swift:34` uses `NSScreen.screens.first?.frame.maxY` as the flip
reference. That is right only by accident:

- **`NSScreen.main`** is the screen containing the key window / keyboard focus.
- **The global coordinate origin** belongs to the screen whose `frame.origin` is
  `(0,0)` — the one with the menu bar.

These are different screens whenever the user's focus is on a secondary display.
Any flip written against `.main` — or against `screens[0]` without checking — is
wrong on multi-display setups.

```swift
enum Geometry {
    /// The only Quartz↔AppKit conversion in the codebase.
    static func appKitRect(fromQuartz r: CGRect, screens: [ScreenInfo]) -> CGRect {
        let originY = screens.first { $0.frame.origin == .zero }?.frame.maxY
                   ?? screens[0].frame.maxY
        return CGRect(x: r.origin.x,
                      y: originY - r.origin.y - r.height,
                      width: r.width, height: r.height)
    }
}
```

Filtering on `frame.origin == .zero` is more robust than trusting index 0. **Test
it with a display stacked *above* the primary** (negative Quartz y) — that
arrangement breaks every naive implementation, and it's why this gets its own
test file.

### Display identity and hot-plug

- **Never persist a screen index.** `NSScreen.screens` order changes across
  reboots, and `localizedName` is ambiguous with identical monitors. Persist
  `deviceDescription[NSScreenNumber] → CGDisplayCreateUUIDFromDisplayID`.
- **Debounce `NSApplication.didChangeScreenParametersNotification` ~300 ms** — it
  fires in bursts.
- **Handle scale-factor changes**: `NSWindow.didChangeBackingPropertiesNotification`
  → reset `layer.contentsScale` recursively. Without it, pixel art goes blurry or
  double-size when the pet crosses from Retina to a 1× external.
- **Re-validate on wake.** People undock while asleep, and `NSScreen` doesn't
  always update its count promptly on connect.
- **Migrate on disconnect.** If the pet's screen vanishes, move it to a surviving
  screen and clamp into `visibleFrame`. Today it would sit at coordinates that map
  to no display.
- **Notch:** a pet walking the top edge needs `NSScreen.safeAreaInsets` and
  `auxiliaryTopLeftArea` / `auxiliaryTopRightArea`.
- Use `visibleFrame`, not `frame`, for floor and bounds — it excludes the menu bar
  and Dock.

---

## 5. Energy

v1 runs three loops forever: 30 fps physics, a 0.35 s window poll, and 30
geometry changes per second — including while the screen is asleep, locked, or
covered by a fullscreen game.

Apple's Energy Efficiency Guide is unambiguous: *"if no part of the window is
visible, your app should halt all work performed in that window."*

**`PowerPolicy` gates everything, in priority order:**

1. **Occlusion — the highest-leverage single change.**
   `NSWindow.didChangeOcclusionStateNotification`. `occlusionState` is a
   **bitfield** — test with `contains(.visible)`, never `==`. This one
   notification covers fullscreen games, display sleep, lock screen, and other
   Spaces. Invalidate the display link and stop polling entirely.
2. **Display link auto-suspend** — free, as long as it's attached to the view.
3. **Idle throttling.** A sleeping pet needs 2 fps, not 120. Drop
   `preferredFrameRateRange` to `CAFrameRateRange(minimum: 5, maximum: 15,
   preferred: 8)`.
4. **Low power mode.** `ProcessInfo.isLowPowerModeEnabled` +
   `.NSProcessInfoPowerStateDidChange`. Halve the frame rate, drop particles.
5. **Thermal.** `ProcessInfo.thermalState` + `thermalStateDidChangeNotification`.
   Reduce frame rate at `.serious` / `.critical`.
6. **Sleep/wake.** `NSWorkspace`: `willSleepNotification`, `didWakeNotification`,
   `screensDidSleepNotification`, `screensDidWakeNotification`, plus
   `sessionDidResignActiveNotification` for fast user switching.
7. **Lock/screensaver.** `DistributedNotificationCenter`:
   `com.apple.screenIsLocked`, `com.apple.screenIsUnlocked`,
   `com.apple.screensaver.didstart/didstop`. Undocumented but stable and
   universally used. Occlusion covers most of this; treat these as belt-and-braces,
   mainly for muting sound.

**Do not take activity assertions.** No `ProcessInfo.beginActivity`, and
absolutely no `.idleSystemSleepDisabled`. A decorative pet has no business
defeating App Nap or preventing sleep.

**Targets:** under 1% CPU idle, under 3% animating, ~0 while occluded. Users judge
this by Activity Monitor's Energy tab; appearing once under "Using Significant
Energy" in the battery menu is fatal for a cosmetic app.

---

## 6. Permissions

**Pixel Pet requests nothing, and that is a feature worth protecting.**

`kCGWindowBounds`, `kCGWindowNumber`, `kCGWindowLayer`, `kCGWindowOwnerPID` and
`kCGWindowAlpha` require **no permission at all**. Only `kCGWindowName` — the
title — triggers Screen Recording, and only since macOS 14. Perching needs bounds
only.

| Approach | Permission | Latency | Idle cost | Verdict |
| --- | --- | --- | --- | --- |
| `CGWindowListCopyWindowInfo` (all windows) | **none** | poll interval | moderate, constant | Keep, but stop polling blindly |
| `CGWindowListCreateDescriptionFromArray([id])` | **none** | poll interval | very low | **Use while perched** |
| `AXObserver` + `kAXWindowMovedNotification` | **Accessibility** | ~instant | ~0 | Prompt is a dealbreaker |
| `SCShareableContent` | **Screen Recording** | async, slow | n/a | Absurd price for bounds |

The Accessibility prompt reads *"Pixel Pet wants to control your computer using
accessibility features."* For a cosmetic app that is catastrophic framing —
see [ADR-0005](adr/0005-permission-free-window-observation.md). It also requires a
private symbol to map AX windows to `CGWindowID`, and AX calls **block** on
unresponsive apps.

### The v2 observation architecture

1. **Don't poll at all when not perched.**
2. **Trigger re-enumeration from events**, not a clock: `NSWorkspace`
   `didActivateApplicationNotification`, `didLaunchApplicationNotification`,
   `didTerminateApplicationNotification`, `activeSpaceDidChangeNotification`.
3. **While perched, poll only the one window** via
   `CGWindowListCreateDescriptionFromArray([perchedWindowID])`, decimated off the
   display link (every 6th tick ≈ 10–20 Hz). Lower latency than v1's 0.35 s, a
   fraction of the allocations, and it stops automatically when the display link
   suspends.
4. **Spring-smooth the perch target.** Feed the sampled position into a
   critically-damped spring driving the pet at full refresh rate. This is the trick
   that makes a 10 Hz sample *look* event-driven — Accessibility-quality smoothness
   with zero permissions.
5. Run enumeration on a serial `.utility` queue. **Never block the display link.**

Offer Accessibility as an *optional* "precision perching" upgrade behind explicit
opt-in, gated on `AXIsProcessTrustedWithOptions`, degrading gracefully.

---

## 7. Accessibility

- **`accessibilityDisplayShouldReduceMotion`** — see
  [ANIMATION.md](ANIMATION.md#8-reduce-motion). A moving desktop overlay is
  exactly the category this setting exists for; the pet should arguably default to
  stationary when it's on.
- **`accessibilityDisplayShouldReduceTransparency`** — for any HUD or settings
  chrome using `NSVisualEffectView`, fall back to a solid material.
- **Observe, don't poll or cache.**
  `NSWorkspace.accessibilityDisplayOptionsDidChangeNotification`. These aren't
  reliably KVO-able, and "requires a restart to notice" is a documented bug
  pattern that shipped in real browsers.
- **VoiceOver:** the overlay is decorative — `setAccessibilityElement(false)` and
  `isExcludedFromWindowsMenu = true` so VO doesn't announce a mystery window. But
  since the pet is *clickable*, don't strand VO users: **every pet action must
  also exist in the `NSStatusItem` menu**, which is accessible for free. That's
  the clean split.

---

## 8. Launch at login

`SMAppService.mainApp.register()` / `.unregister()` (macOS 13+).
`SMLoginItemSetEnabled` is deprecated and needs a bundled helper.

**`brew services` is simply wrong for this** — it writes launchd plists for CLI
daemons, so the app never appears under the user's name in System Settings →
Login Items, which is exactly where people go to turn it off.

Gotchas:

- **Error 78** when the app isn't properly located and signed — running from
  `~/Downloads` or DerivedData. This is another reason ad-hoc signing hurts: it
  makes launch-at-login flaky in precisely the way that reads as "broken app."
- **Status mapping is asymmetric.** When a user disables the item in System
  Settings, `status` becomes **`.notFound`**, not `.notRegistered`. Map `.enabled`
  → on and *everything else* → off, and re-read on every settings appearance
  rather than caching.
- Handle `.requiresApproval` by deep-linking to
  `SMAppService.openSystemSettingsLoginItems()`.
- Only ever call `register()` from an explicit user toggle.

---

## 9. Version-dependent notes

| Thing | Version |
| --- | --- |
| `NSView.displayLink(target:selector:)` | macOS 14+. `CVDisplayLink` deprecated in 14. **This is why v2 drops macOS 13.** |
| `.canJoinAllApplications` | macOS 13+, mutually exclusive with `.primary`/`.auxiliary` |
| `SMAppService` | macOS 13+ |
| `NSMenuItem.sectionHeader(title:)` | macOS 14+ |
| `NSView` no longer clips to bounds by default | Changed in Sonoma; `clipsToBounds` back-deploys to 10.9 |
| `setFrame` synchronized to vsync | Changed in Sonoma |
| `kCGWindowName` requires Screen Recording | Since macOS 14. Bounds still free. |
| Control-click Gatekeeper bypass removed | macOS 15 |
| Homebrew disables non-Gatekeeper casks | **2026-09-01** — see [RELEASE.md](RELEASE.md) |

**Test specifically on macOS 26.3**: there are reports of `NSWindow` with custom
`styleMask` behaving erratically (unresizable / non-responsive) in the 26.3 RC,
affecting HUD- and OSD-style apps. Our borderless panel is in that family.
