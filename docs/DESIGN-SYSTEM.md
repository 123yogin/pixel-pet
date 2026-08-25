# Design system — v2

Owns: everything the user touches that isn't the pet. Menu bar, menus, settings,
onboarding, sound, app icon, motion, and voice.

**The governing principle: whimsy in the content, rigour in the frame.** The pet
may be as silly as you like. The menu, the settings window, the ellipses, the
About panel must be indistinguishable from a serious utility. The contrast *is*
the premium effect. Apple's own framing: delight is *"not confetti or flourishes
— it's the natural result of getting everything else right."*

---

## 1. Menu bar icon

**The emoji is the loudest amateur signal in the app.** `button.title = "🐾"`
can't tint, can't invert for dark menu bars, can't dim when inactive, ignores
Reduce Transparency, and renders at a different optical weight than every
neighbouring system icon.

### Specification

| Property | Value | Why |
| --- | --- | --- |
| Asset | Single PDF or SVG, or 1×/2× PNG pair | Vector or exact-scale only |
| Glyph size | **16×16 pt** | Matches the optical weight of system icons |
| Working area | 22 pt tall | Fixed, regardless of bar height |
| Bar height | **Never hardcode** | 24 pt since Big Sur; notched Macs run 27–43 pt |
| Padding | None beyond vertical centring | |
| `isTemplate` | `true` | Alpha-only; the system tints for light/dark, active/inactive, per display |
| `accessibilityDescription` | `"Pixel Pet"` | An unlabelled status item is a VoiceOver dead end |
| `autosaveName` | `"PixelPetStatusItem"` | Position persists across launches |
| `behavior` | `.removalAllowed` | ⌘-drag off the bar; observe removal via KVO |
| Length | `.squareLength` | Fixed glyph, no text |

Build shading from **opacity of a single black**, not greys. Apple's convention is
**35% opacity for a disabled/inactive state** — use exactly that for "pet is
asleep."

### The artwork

SF Symbols (`pawprint.fill`) is the *fallback*, not the destination. The premium
move is a **1-bit pixel silhouette of your own pet**, drawn on a 16×16 grid and
exported as a template PDF. Your pet is the brand; a stock pawprint isn't — and
pixel art is the one style that genuinely benefits from template rendering,
because it's already 1-bit.

### Animation

Animate **on state change only** — fed, woke, went to sleep — settling within
about a second, then holding a static frame. A permanently animating menu bar
icon reads as a screensaver, burns CPU, and is the top reason people uninstall
menu bar toys. Ship it as a setting, default on for state changes, off for idle.

### Known bug to design around

`isVisible = false` then `true` re-inserts the item at the far left, losing the
user's ordering. **Do not build a hide/show toggle on `isVisible`.** Hide the
*pet*, not the status item.

---

## 2. Menus

### Strip every emoji from every title

Not a matter of taste — three concrete failures:

1. Emoji render in the color emoji font at a fixed size, breaking the menu's
   optical rhythm and the text baseline.
2. They don't dim with a disabled item, don't invert on highlight, and ignore
   Increase Contrast. A disabled `🍖 Feed` shows a full-color steak next to grey
   text.
3. VoiceOver reads the emoji name before the command: *"meat on bone, Feed."*

### HIG rules v1 currently breaks

| Rule | v1 | v2 |
| --- | --- | --- |
| Title-style capitalization | `Toggle Visibility` ✓ | keep |
| Ellipsis only when a dialog follows | absent | `Settings…` yes, `Feed` no |
| Real `…` character (U+2026) | — | never three periods |
| Verb-first, base form | mostly ✓ | keep |
| ⌘, for Settings | absent | **mandatory** — muscle memory on every Mac |
| Shortcuts only for frequent commands | `v`, `w`, `s`, `q` on everything | keep ⌘Q, drop the rest |
| One submenu level max | ✓ | keep |
| Grouping via separators | ✓ | keep, tighten |

### Icons in menus: all or none

macOS 26 added icons throughout system menus and got hammered for it — identical
icons for different actions, increased visual search time for low-vision users,
and at least one respected developer stripping them back out. Apple's own line:
*"Don't display an icon if you can't find one that clearly represents the menu
item. Not all menu items need an icon."*

**Rule: icon zero items in a group, or every item in it.** A partial scatter
produces a ragged left edge, which is the thing that actually reads as sloppy.

**Recommendation for Pixel Pet: no icons on commands.** One image only — the
pet's current sprite, on the header row.

### Target structure

```
┌─ [16pt sprite]  Whiskers                        ← NSMenuItem.view, disabled
│                 Orange Calico Neko              ← secondary color subtitle
├────────────────────────────────────────
│  Choose Pet                            ▸
├────────────────────────────────────────
│  Follow Mouse Pointer
│  Walk Left
│  Walk Right
├────────────────────────────────────────
│  Stretch & Yawn                                 ← species-worded, unchanged
│  Wash Paw & Face
│  Chase the Yarn
│  Crunch Some Kibble
│  Sit Down
│  Curl Up & Sleep
├────────────────────────────────────────
│  Sit on Nearest Window
│  Perch on Window Edges                 ✓
│  Quiet Mode
├────────────────────────────────────────
│  Reset Position
│  Settings…                            ⌘,
│  About Pixel Pet
├────────────────────────────────────────
│  Quit Pixel Pet                       ⌘Q
└────────────────────────────────────────
```

Use `NSMenuItem.sectionHeader(title:)` (macOS 14+) where a labelled section
helps — it renders in the correct system style, which hand-rolled disabled-item
headers never do.

The species-specific action wording (`PetSpecies.actions`) is the single best
piece of craft already in v1. Keep it exactly.

**Every pet action must exist here**, because this menu is the accessible path
for VoiceOver users who cannot click a decorative overlay.

---

## 3. Settings

v1 has none, and past two toggles that's the tell.

| Rule | Spec |
| --- | --- |
| Name | **"Settings"**, not "Preferences" (macOS 13+) |
| Shortcut | ⌘, |
| Window title | The current tab's name |
| Traffic lights | Close only — **disable** minimize and zoom, don't remove them |
| Buttons | **None.** No Save/Cancel/OK. Changes apply immediately |
| Modality | Modeless, always |
| Transparency | None — no vibrancy behind settings |
| Width | ~520 pt; height follows content |
| Escape | Does **not** close (it's a regular window, not transient UI) |
| Tab memory | Restores the last-viewed tab |
| Pane resize | Animated — **skipped under Reduce Motion** |
| Phrasing | Positive only: "Play sounds", never "Don't play sounds" |
| Helper text | 11 pt, secondary label color, below the control |

```swift
Settings {
    TabView {
        Tab("General", systemImage: "gearshape")       { GeneralPane() }
        Tab("Pet",     systemImage: "pawprint")        { PetPane() }
        Tab("Sound",   systemImage: "speaker.wave.2")  { SoundPane() }
        Tab("About",   systemImage: "info.circle")     { AboutPane() }
    }
    .frame(width: 520)
}
```

`Form` + `.formStyle(.grouped)` inside each pane produces the modern
System-Settings-like inset rows. `gearshape` for General is first; `gearshape.2`
for Advanced is last. **Set `preferredContentSize` or auto-layout** or the window
silently fails to show — the most common bug in this area.

### Contents

**General** — Launch at login · Show pet on desktop · Perch on window edges ·
Walk over the Dock · Quiet Mode · Check for updates

**Pet** — Pet name · Choose pet · Size · Menu bar icon style · Animate menu bar
icon on state changes · Reset position

**Sound** — Play sounds (default **off**) · Volume · Haptic feedback

**About** — Icon at 128 pt, name, version + build, one-line description, credits,
links. `NSApp.orderFrontStandardAboutPanel(options:)` with `.credits` as an
`NSAttributedString` gets 80% of this natively and looks better than a bespoke
half-styled window.

---

## 4. First run

**The defining problem:** the user double-clicks and *nothing appears*. No Dock
bounce, no window, no Dock icon. To a first-time user that is indistinguishable
from a crash.

One welcome window, ~600×420, shown once:

1. **Point at the menu bar.** An illustration of the top-right menu bar with the
   pet's glyph highlighted, plus copy: *"Whiskers lives up here. Click the paw in
   your menu bar any time."* Pair it with a **live one-time pulse of the actual
   status item** — two gentle scale pulses over ~0.6 s — so the user's eye goes to
   the real thing, not a picture of one.
2. **Ask for a name.** A text field prefilled with a good default. Four seconds,
   and it converts "an app" into "my pet." It's also the cheapest possible fix for
   the exact failure that killed Clippy: *"he never learned their names or
   preferences."*
3. **Skip is always visible.** No account, no email, no tour carousel, no gating.

Then never show it again. And handle `applicationShouldHandleReopen` — launching
an already-running `LSUIElement` app from Finder or Spotlight must pulse the
status item, not silently no-op.

---

## 5. Sound

### Why `NSSound.beep()` must go

It plays the user's chosen **system alert sound**. Semantically that means *"you
did something wrong or impossible."* A pet that beeps reads as a malfunction, not
a chirp. It's also user-remappable (so you don't know what it sounds like), tied
to alert volume rather than yours, and unmixable.

v1 calls it on landing, on perching, and on every click. That's three separate
error sounds during normal, successful use.

### The replacement

- **2–4 bespoke samples**, 80–150 ms, roughly −18 to −24 dBFS, energy
  concentrated 500 Hz–2 kHz, low frequencies filtered out (they don't reproduce
  on laptop speakers), leading silence stripped, **natural fade rather than a
  hard cut**. Ship as mono CAF in the bundle.
- **Pooled, preloaded `AVAudioPlayer`s with `prepareToPlay()` called.** A single
  player restarting is the #1 cause of "my sound effects sound broken."
- **Randomize pitch ±4% per play.** Repeated identical samples are what make a
  sound feel robotic; a tiny jitter fixes it almost entirely.
- A pixel app earns a **chiptune-adjacent** chirp — that's on-brand, and matching
  the sound to the app's character is Apple's own guidance. Soft and short; 8-bit
  does not mean loud or harsh.

### Policy

| | |
| --- | --- |
| **Default** | Off. Onboarding may offer to turn it on. |
| **Plays on** | Direct user action only (petting, feeding). At most one proactive event type, rate-limited. |
| **Never plays on** | Idle animation, menu open/close, hover, launch, quit, any recurring timer |
| **Rate limit** | Never the same sound twice within 2 s; never a proactive sound more than once per 30 min |
| **Silenced when** | Quiet Mode, screen locked, screensaver, occluded, output volume 0 |

macOS has no `AVAudioSession`, so we cannot accidentally duck the user's music.
Good.

### Haptics

`NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)`
on Force Touch trackpads. `.alignment` is correct for the drag-snap when the pet
lands on a ledge. **Only on user-initiated actions, always with visual feedback,
always on the same frame** — as little as 10 ms of desync between sound and
haptic measurably changes the perception.

---

## 6. Motion

Springs, not easing curves — springs preserve velocity across interruption and
retargeting; easing curves jerk to a halt when interrupted.

| Use | Value |
| --- | --- |
| Default when unsure | `.spring(duration: 0.5, bounce: 0)` |
| General UI feedback | `.snappy(duration: 0.25)` |
| Brisk, slightly lively | `bounce: 0.15` |
| Noticeably playful | `bounce: 0.3` |
| Ceiling | **Never above 0.4** — beyond that reads as cartoonish |
| Button press feedback | ~100 ms ease-out, on pointer-**down**, not release |

Rules: enter and exit along the same path; never lock input during a transition;
always animate from the current presentation value, not from the target; never
block UI waiting for a spring to settle.

**Reserve the one bouncy moment** (`bounce: 0.3`) for a direct reaction like
being petted. Everything else stays at 0–0.15.

**The pet itself does not use springs for sprite animation.** Pixel art with
smooth interpolation looks wrong — the pet's motion is frame-based with
deliberate uneven timing (see [ANIMATION.md](ANIMATION.md)). Springs are for the
chrome: menus, popovers, settings panes, the status item pulse, and the perch
smoothing.

---

## 7. App icon

**Stop generating it from the sprite.** The problem isn't pixel art — pixel art
icons can be superb. The problem is that a generated icon has no optical
corrections, and optical corrections are 90% of what makes an icon look designed.

| Rule | Spec |
| --- | --- |
| Canvas | 1024×1024, from the current Apple Design Resources template |
| Structure | Layers, back-to-front, **maximum four groups** |
| Export | SVG where possible; text converted to outlines |
| **Strip before export** | Blurs, shadows, specular, opacity, translucency, background colors/gradients |
| Apply instead | In Icon Composer — the system composites its own |
| Do not export | The canvas mask; the system applies it |
| Verify | **default / dark / mono** — mono is where indie icons fall apart |
| Test at | 32×32 in the actual Dock, and on white, black, and a photo |

**Three groups for Pixel Pet:** (1) background — flat or two-stop gradient in one
signature color, applied in Icon Composer; (2) the pet, flat color; (3) one small
accent offset for depth. Nothing else.

**Redraw the pet, don't export it.** Take the in-app sprite as *reference*, then
draw a dedicated 1024 version with chunkier proportions, 2–3 details dropped,
optical centring (a big-headed pet sits 2–4% above mathematical centre), and
thicker strokes so it survives 32×32. Sketch at 32×32 on a strict grid first,
then scale up — which for pixel art is a natural fit, not a compromise.

macOS 26 forces the rounded-rect mask on Mac icons, so **silhouette is no longer
available as a differentiator**. Differentiation must come from a distinctive
background color and a bold, high-contrast foreground shape that survives mono.

`Scripts/IconGenerator/main.swift` is retired to a `--preview` utility. It stays
useful for checking that a sprite reads at icon sizes; it stops being the source
of truth.

---

## 8. Color

Pick **one signature color** and use it everywhere — icon background, website
accent, screenshot backdrops, the highlight in the welcome window, the Settings
accent. Color consistency across surfaces is the cheapest and strongest brand
signal available.

The sprite palettes ([RENDERING.md](RENDERING.md#3-palettes)) are separate and
must not be reused as UI color. Sprite ramps are built for legibility on
arbitrary wallpaper; UI color is built for a known background.

---

## 9. Voice

- **The pet never speaks.** No text bubbles, no advice, no jokes.
- **The app speaks plainly.** A control says exactly what happens: "Publish", then
  "Published."
- **Errors explain what went wrong and how to fix it.** No apologies, no vagueness.
- **Positive phrasing in settings**: "Play sounds," never "Don't play sounds."
- **Platform-correct nouns**: "menu bar," never "system tray" or "taskbar."
- **Specific beats clever.**

---

## 10. Cheap vs. premium — the checklist

| Surface | Cheap (v1) | Premium (v2) |
| --- | --- | --- |
| Menu bar icon | Emoji 🐾 | 16 pt template PDF, `isTemplate`, labelled |
| Menu titles | `🪟 Sit on Nearest Window` | `Sit on Nearest Window` |
| Ellipses | Absent | Real `…`, only before a dialog |
| Settings | None | `Settings` scene, grouped `Form`, close-only |
| First run | Nothing visibly happens | Welcome window, status item pulse, name the pet |
| Relaunch | Silent no-op | Pulses the icon |
| Feedback sound | `NSSound.beep()` (the *error* sound) | 80–150 ms bespoke sample, off by default |
| Haptics | None | `.generic` on the same frame as visual + audio |
| App icon | Generated from a 16×16 sprite | Hand-drawn at 1024, mono verified |
| Motion | Default easing | Springs, `bounce` ≤ 0.3, interruptible |
| Reduce Motion | Ignored | Honored everywhere |
| About | Absent | Standard panel with version, build, credits |
