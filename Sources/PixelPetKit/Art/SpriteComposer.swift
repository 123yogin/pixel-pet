import Foundation

// Sprite composition: (skin, state, frame) → a grid of palette indices.
//
// This is the v1 body art, moved onto the indexed pipeline rather than redrawn.
// The port was mechanical and deliberately so (ADR-0003 defers the 48×48 regrid):
// v1 already passed a `drawPix(x, y, w, h, color, facingRight)` closure into every
// species routine, so swapping the closure's colour parameter for a `PaletteIndex`
// and its body for a grid write moves a thousand lines of drawing onto hue-shifted
// ramps, outline discipline and contact shadows without touching a single pose.
//
// What that buys immediately, per docs/RENDERING.md:
//   * four-step hue-rotated ramps instead of seven flat colours per skin
//   * a dark `ink` silhouette plus a lit `rim`, applied after mirroring
//   * a real contact shadow, sized from the pose rather than the grid
//   * blink driven by `Cadence` instead of by the frame index
//
// What it does not buy, and why: the 2×3 eye with a specular glint and the
// 3→2→1 tapered tail both need pixels 32×32 does not have. Those are the
// ADR-0003 regrid, not this file.

// MARK: - The drawing primitive

/// Writes one axis-aligned run of cells.
///
/// Signature is `(x, y, width, height, index, facingRight)`, matching v1's closure
/// exactly so the ported artist code reads unchanged. Coordinates are **top-left
/// origin, y down** — which is what the v1 artists already used (v1 flipped to
/// Quartz's bottom-left origin inside the closure) and what `SpriteGrid` uses, so
/// there is no flip anywhere in this file.
public typealias PixelWriter = (Int, Int, Int, Int, PaletteIndex, Bool) -> Void

/// v1's palette field names mapped onto palette indices.
///
/// This type exists purely so the ported drawing code compiles unmodified:
/// `palette.main` still reads as `palette.main`, it just resolves to `.base` now.
/// The mapping is the one documented on `Palette`'s v1 compatibility shim.
///
/// One deliberate divergence from that shim: `white` resolves to `.glint` rather
/// than to `light`. v1's `white` was a near-white cream used for bibs, muzzles and
/// eye whites, and `light` is the lit plane of the skin's *own* hue — so a white
/// marking would come out tinted with the coat colour. `.glint` is the shared warm
/// off-white, which is what that art actually wanted.
struct ArtRoles {
    let main: PaletteIndex = .base
    let dark: PaletteIndex = .shadow1
    let chest: PaletteIndex = .light
    let pink: PaletteIndex = .accentA
    let eye: PaletteIndex = .accentB
    let white: PaletteIndex = .glint
    let outline: PaletteIndex = .ink
}

/// Everything a body-drawing routine needs to know about the current frame.
struct Pose {
    var facingRight: Bool = true
    /// Which beat of the gait cycle, 0...3. Only meaningful when `walking`.
    var step: Int = 0
    /// Whether this pose is part of a walk cycle.
    ///
    /// Separate from `step != 0` because beat 0 of a gait is a *contact* — legs at
    /// full stride — not a neutral stance. v1 conflated the two, which is why its
    /// walk began from a standing pose every cycle.
    var walking: Bool = false
    var bob: Int = 0
    var blink: Bool = false
    var stretch: Bool = false
    var groom: Bool = false
    var play: Bool = false
    var eat: Bool = false
    var happy: Bool = false
    var falling: Bool = false
    /// Second frame of a two-frame cycle — used to bounce props.
    var alt: Bool = false
}

extension Pose {

    /// Where the two alternating leg pairs sit on this beat of the gait.
    ///
    /// v1 phased the legs on `step % 2`, which makes beats 1 and 3 identical: the
    /// cycle came out as `stand → spread → opposite-spread → spread`, so one frame
    /// in four was a duplicate and the walk visibly stuttered. There is a test
    /// (`theEightFrameWalkTableProducesOneGaitCycle`) pinning all four as distinct.
    ///
    /// These are the four beats of an ordinary quadruped walk: two **contacts** at
    /// the extremes of the stride, and two **passes** where the legs cross. Both
    /// passes have the legs in the same horizontal place, so they are told apart the
    /// way a real gait tells them apart — by which pair is off the ground. That is
    /// also what makes the hold table meaningful: `AnimationLibrary.walk` gives the
    /// contacts 200 ms and the passes 180 ms, so weight *arriving* reads as heavier
    /// than legs swinging through.
    ///
    /// `reach` is the stride amplitude in cells. Kept as a parameter rather than a
    /// constant because stride length is one of the clearest ways two species read as
    /// different animals in motion rather than as two recolours.
    func gait(reach: Int) -> (offsetA: Int, offsetB: Int, liftA: Int, liftB: Int) {
        switch step % 4 {
        case 0:  return (-reach, reach, 0, 0)   // contact
        case 1:  return (0, 0, 1, 0)            // pair A swinging through, lifted
        case 2:  return (reach, -reach, 0, 0)   // the opposite contact
        default: return (0, 0, 0, 1)            // pair B swinging through, lifted
        }
    }
}

// MARK: - Prop palettes

public extension PropColors {

    /// The prop colours for a state, if it draws one.
    ///
    /// Values are v1's literals, preserved exactly — these are the only colours in
    /// the app that are not derived from a skin ramp, because a yarn ball is pink and
    /// a crab is red whatever colour the animal holding it is. Slot order matches the
    /// order each prop declares its locals in, which keeps the ported code honest.
    static func forState(_ state: PetState, species: PetSpecies) -> PropColors {
        switch (state, species) {
        // Bowl, bowl shadow, kibble.
        case (.eating, .cat):
            return PropColors(a: RGB(hex: 0x5994E0), b: RGB(hex: 0x3866AD), c: RGB(hex: 0x945C2E))
        // Yarn, yarn shadow. The third slot is unreachable for this prop.
        case (.playing, .cat):
            return PropColors(a: RGB(hex: 0xF26B85), b: RGB(hex: 0xC2425C), c: MasterPalette.ink)
        // Crab shell, shell shadow, eye.
        case (.eating, .octopus):
            return PropColors(a: RGB(hex: 0xEB5442), b: RGB(hex: 0xAD2E24), c: RGB(hex: 0x1A1414))
        // Juggled shell, shell shadow.
        case (.playing, .octopus):
            return PropColors(a: RGB(hex: 0xFAE6BD), b: RGB(hex: 0xDBA87A), c: MasterPalette.ink)
        default:
            return .none
        }
    }
}

// MARK: - Composer

/// Builds the grid for one frame. Pure over its arguments — no clocks, no AppKit,
/// no cache — which is what makes it golden-image testable.
public struct SpriteComposer: Sendable {

    /// 32×32, per the ADR-0003 deferral. The side has to divide the rendered box
    /// into whole points (96 / 32 = 3.0), or adjacent cells land at different
    /// physical sizes and the sprite shimmers as it moves. 34 would have given the
    /// outline a margin and 96 / 34 = 2.82, so it is not an option.
    public static let side = 32

    private static let roles = ArtRoles()

    public init() {}

    /// Compose one frame.
    ///
    /// `blink` is a parameter rather than a function of `frame` on purpose. v1 tied
    /// it to `frameIndex % 2`, which locks blinking to the breath cycle and makes it
    /// read as a mechanism; `Cadence` drives it on its own randomized clock so two
    /// blinks never land at the same point in a breath.
    public func compose(
        skin: PetSkin,
        state: PetState,
        frame: Int,
        blink: Bool = false
    ) -> SpriteGrid {
        var grid = SpriteGrid(side: Self.side)
        let species = skin.species

        // The v1 primitive, re-pointed at the grid. `facingRight` mirrors x here
        // rather than mirroring the finished grid, which matches v1 exactly and —
        // more importantly — means the outline/rim pass below runs on the *final*
        // orientation, so the lit edge stays lit from above instead of being
        // mirrored along with the body.
        let write: PixelWriter = { rawX, y, width, height, index, facingRight in
            let x = facingRight ? rawX : (Self.side - rawX - width)
            grid.fill(x: x, y: y, width: width, height: height, index: index)
        }

        // Props bounce on a two-frame cycle; the body's own frame count comes from
        // `AnimationLibrary`.
        let alt = frame % 2 == 1

        switch state {
        case .idle:
            drawPet(species: species, pix: write, palette: Self.roles, pose: Pose(blink: blink))

        case .walkingRight, .walkingLeft:
            // `AnimationLibrary.walk` is eight frames; this art has four poses. Two
            // timed frames per pose gives one gait cycle per 760 ms sequence rather
            // than two, and lands the doc's contacts (frames 0 and 4) on poses 0 and
            // 2 — the two contact poses of a four-step walk. Using `frame % 4` here
            // instead would run the legs at double speed.
            let step = (frame / 2) % 4
            // Weight arrives on the passes, not the contacts.
            let bob = (step == 1 || step == 3) ? 1 : 0
            drawPet(
                species: species,
                pix: write,
                palette: Self.roles,
                pose: Pose(
                    facingRight: state == .walkingRight,
                    step: step,
                    walking: true,
                    bob: bob,
                    blink: blink
                )
            )

        case .sitting:
            drawPetSitting(species: species, pix: write, palette: Self.roles, blink: blink)

        case .sleeping:
            // Eyes are shut, so `blink` is meaningless here; the breath drives the
            // only variation.
            drawPetSleeping(species: species, pix: write, palette: Self.roles, breath: alt)

        case .stretch:
            drawPet(species: species, pix: write, palette: Self.roles, pose: Pose(bob: 2, blink: true, stretch: true))

        case .groom:
            drawPet(species: species, pix: write, palette: Self.roles, pose: Pose(blink: blink, groom: true))

        case .playing:
            drawPet(species: species, pix: write, palette: Self.roles, pose: Pose(bob: alt ? -2 : 0, blink: blink, play: true, alt: alt))

        case .eating:
            drawPet(species: species, pix: write, palette: Self.roles, pose: Pose(bob: alt ? 1 : 0, blink: alt, eat: true, alt: alt))

        case .dragged, .falling:
            drawPet(species: species, pix: write, palette: Self.roles, pose: Pose(bob: -2, falling: true))

        case .landing:
            drawPet(species: species, pix: write, palette: Self.roles, pose: Pose(bob: 3, blink: true))

        case .happy:
            drawPet(species: species, pix: write, palette: Self.roles, pose: Pose(bob: alt ? -2 : 0, happy: true, alt: alt))
        }

        return grid.silhouetted()
    }

    private func drawPet(
        species: PetSpecies,
        pix: PixelWriter,
        palette: ArtRoles,
        pose: Pose
    ) {
        switch species {
        case .cat:     drawCat(pix: pix, palette: palette, pose: pose)
        case .octopus: drawOctopus(pix: pix, palette: palette, pose: pose)
        }
    }

    private func drawPetSitting(
        species: PetSpecies,
        pix: PixelWriter,
        palette: ArtRoles,
        blink: Bool
    ) {
        switch species {
        case .cat:     drawCatSitting(pix: pix, palette: palette, blink: blink)
        case .octopus: drawOctopusSitting(pix: pix, palette: palette, blink: blink)
        }
    }

    private func drawPetSleeping(
        species: PetSpecies,
        pix: PixelWriter,
        palette: ArtRoles,
        breath: Bool
    ) {
        switch species {
        case .cat:     drawCatSleeping(pix: pix, palette: palette, breath: breath)
        case .octopus: drawOctopusSleeping(pix: pix, palette: palette, breath: breath)
        }
    }


    // MARK: - Cat

    /// The cat, drawn to docs/RENDERING.md §8.
    ///
    /// ## What changed from v1, and why
    ///
    /// v1's cat had rectangular ears, a head *one and a half times* the height of its
    /// body, and a stub tail. §8 asks for pointed ear triangles at roughly a third of
    /// head height, a head:body of about 1:2, and a long tail in a shallow S tapering
    /// 3→2→1. The result read as a boxy bear rather than a cat, and it failed the
    /// section's own test: a solid black fill you cannot name.
    ///
    /// It is also drawn in **three-quarter view** rather than face-on. A cat seen
    /// head-on has no visible tail and no visible stride, so the two most
    /// cat-specific cues in the spec — the tail and the gait — had nowhere to live.
    /// Turning the body sideways and keeping the face toward the viewer gets both
    /// while still reading as a creature looking at you.
    ///
    /// ## Why there are almost no outline pixels here
    ///
    /// `SpriteGrid.silhouetted()` now adds the 1 px `ink` ring, the lit `rim` along
    /// top-facing edges, and the ground-contact exception (§4 items 1, 2 and 4) from
    /// the finished shape. So this function draws *body colour only*, and internal
    /// detail uses `shadow1`/`shadow2` — never `ink` — per §4 item 3. v1 drew its own
    /// outlines by hand, which is why its edges were inconsistent and why the
    /// silhouette pass had to be taught to avoid doubling them.
    private func drawCat(
        pix: PixelWriter,
        palette: ArtRoles,
        pose: Pose
    ) {
        let m = palette.main
        let d = palette.dark
        let c = palette.chest
        let p = palette.pink
        let e = palette.eye
        let w = palette.white
        let facingRight = pose.facingRight

        // Vertical anchors. The stretch pose lengthens the body rather than moving it,
        // so the feet stay planted while the spine extends.
        let bob = pose.bob
        // 7, not 6: the falling and dragged poses carry `bob: -2`, which at 6 put the
        // ear tips on row 1 and left the silhouette pass no row to outline them in.
        let headY = 7 + bob
        let torsoY = 13 + bob
        let feetY = 26

        // MARK: Tail — drawn first so the body overlaps its root
        //
        // A shallow S rising off the rump, tapering 3→2→1 (§8, and the universal rule
        // against 1 px appendages: it is 3 wide at the base and only reaches 1 at the
        // very tip). Roughly 0.9× the torso length, which is what makes it read as a
        // cat's tail rather than a dog's stub.
        // Held one cell clear of the grid edge: the silhouette pass needs a column to
        // put the outline in, and a tail flush to x=0 loses its edge on the left.
        let tailLift = pose.happy ? -2 : (pose.falling ? 2 : 0)
        pix(6, torsoY + 3 + tailLift, 3, 3, d, facingRight)
        pix(4, torsoY + tailLift, 3, 4, m, facingRight)
        pix(3, torsoY - 3 + tailLift, 2, 4, m, facingRight)
        pix(4, torsoY - 5 + tailLift, 2, 3, m, facingRight)
        pix(5, torsoY - 6 + tailLift, 1, 2, c, facingRight)

        // MARK: Torso
        //
        // Long and horizontal: 16 cells against a head of 8, which is the §8 ratio.
        // The stretch pose adds two cells of reach at the shoulder.
        let reach = pose.stretch ? 2 : 0
        pix(8 - reach, torsoY + 1, 17 + reach, 8, m, facingRight)
        pix(9 - reach, torsoY, 15 + reach, 1, m, facingRight)
        // Underside in shadow — a horizontal band, not a ring. Pillow shading is
        // explicitly banned by §8's universal rules.
        pix(9 - reach, torsoY + 7, 15 + reach, 2, d, facingRight)
        // Chest and belly catch the light from above-left.
        pix(10, torsoY + 1, 9, 2, c, facingRight)

        // MARK: Legs
        //
        // Four legs on the four-beat gait from `Pose.gait`. Front pair reads nearer,
        // so it sits one row lower and uses the base colour; the far pair is in shadow.
        let gait = pose.walking ? pose.gait(reach: 2) : (offsetA: 0, offsetB: 0, liftA: 0, liftB: 0)
        // Deeper torso, shorter legs. A cat's legs are a third of its standing height,
        // not half — and at 3 cells wide with 1-cell gaps the four of them merged into
        // one striped block once the silhouette pass filled the gaps with ink.
        let legTop = torsoY + 9

        func leg(_ x: Int, _ offset: Int, _ lift: Int, near: Bool) {
            let height = feetY - legTop - lift
            guard height > 0 else { return }
            pix(x + offset, legTop, 2, height, near ? m : d, facingRight)
            // Paw: one row, a shade lighter, so the foot reads as its own mass.
            pix(x + offset, feetY - lift, 2, 1, near ? c : d, facingRight)
        }

        if pose.falling {
            // Legs splayed and reaching — the one pose where all four are the same.
            leg(9, -1, 0, near: false)
            leg(13, -2, 0, near: true)
            leg(18, 1, 0, near: false)
            leg(22, 2, 0, near: true)
        } else if pose.groom {
            // Sitting back on the haunches with one foreleg raised to the face.
            leg(10, 0, 0, near: false)
            leg(20, 0, 0, near: true)
            pix(21, torsoY + 3, 2, 6, m, facingRight)
        } else {
            // Two cells wide, two clear between each pair.
            leg(9, gait.offsetA, gait.liftA, near: false)
            leg(13, gait.offsetB, gait.liftB, near: true)
            leg(18, gait.offsetB, gait.liftB, near: false)
            leg(22, gait.offsetA, gait.liftA, near: true)
        }

        // MARK: Head
        //
        // Eight rows, set forward over the shoulders. Kept slightly narrower than the
        // torso is deep so the neck reads without needing a drawn notch.
        pix(17, headY + 1, 10, 6, m, facingRight)
        pix(18, headY, 8, 1, m, facingRight)
        pix(18, headY + 7, 8, 1, d, facingRight)

        // MARK: Ears — pointed triangles, set wide
        //
        // Three rows against an eight-row head: §8's "≈ ⅓ of head height". Each is a
        // real triangle (3 → 2 → 1) rather than v1's 4×4 block, which is the single
        // clearest difference between reading as a cat and reading as a bear.
        let earY = headY - 3
        pix(17, earY + 2, 3, 1, m, facingRight)
        pix(17, earY + 1, 2, 1, m, facingRight)
        pix(17, earY, 1, 1, m, facingRight)
        pix(18, earY + 2, 1, 1, p, facingRight)

        pix(24, earY + 2, 3, 1, m, facingRight)
        pix(25, earY + 1, 2, 1, m, facingRight)
        pix(26, earY, 1, 1, m, facingRight)
        pix(25, earY + 2, 1, 1, p, facingRight)

        // MARK: Face
        //
        // Muzzle kept minimal per §8 — a cat's face is mostly eyes, and at this size
        // any modelled snout turns it into a dog.
        if pose.blink {
            // A closed eye is a line, and it sits where the *lower* lid was: a blink
            // that closes upward reads as a wink.
            pix(19, headY + 4, 2, 1, d, facingRight)
            pix(23, headY + 4, 2, 1, d, facingRight)
        } else {
            pix(19, headY + 3, 2, 2, e, facingRight)
            pix(23, headY + 3, 2, 2, e, facingRight)
            // The glint. §3 allows 1–2 px of `glint`, ever — this is where it goes,
            // because a specular in the eye is the strongest aliveness cue available.
            pix(19, headY + 3, 1, 1, w, facingRight)
            pix(23, headY + 3, 1, 1, w, facingRight)
        }

        // Nose, and the muzzle patch it sits on.
        pix(21, headY + 5, 2, 1, c, facingRight)
        pix(21, headY + 5, 1, 1, p, facingRight)

        // Whiskers in `shadow2`-adjacent tone, not ink (§4 item 3). Two per side, and
        // deliberately short: long whiskers at 32×32 become 1 px lines that vanish in
        // motion, which the universal rules forbid.
        pix(15, headY + 4, 2, 1, d, facingRight)
        pix(27, headY + 4, 2, 1, d, facingRight)

        // MARK: Pose extras
        if pose.eat {
            // 8 cells wide, so x + 8 must stay inside the grid with a column spare.\n            drawKibble(pix: pix, x: 22, y: feetY - 4, facingRight: facingRight)
            // Head dipped to the bowl.
            pix(18, headY + 8, 8, 1, d, facingRight)
        }

        if pose.play {
            // 6 cells wide.\n            drawYarnBall(pix: pix, x: 24, y: feetY - (pose.alt ? 7 : 4), facingRight: facingRight)
        }

        if pose.happy {
            // Cheeks flushed. The heart particle is the view's job, not the sprite's.
            pix(18, headY + 5, 1, 1, p, facingRight)
            pix(26, headY + 5, 1, 1, p, facingRight)
        }
    }

    /// Sitting, in the same three-quarter view as `drawCat`.
    ///
    /// Redrawn with the walk. v1 drew sitting and sleeping face-on while the walk was
    /// face-on too, so they matched; once the walk turned sideways they did not, and
    /// the pet appeared to swap species every time it sat down. Both states are in
    /// `PetSpecies.idleBehaviours`, so that happened constantly rather than rarely.
    ///
    /// The read is haunches down, forelegs vertical, chest lifted, tail curled around
    /// the near side — the pose a cat actually holds, and one that shares the head and
    /// ear construction with the walk so the two never look like different animals.
    private func drawCatSitting(
        pix: PixelWriter,
        palette: ArtRoles,
        blink: Bool
    ) {
        let m = palette.main
        let d = palette.dark
        let c = palette.chest
        let p = palette.pink
        let e = palette.eye
        let w = palette.white

        let headY = 6
        let feetY = 26

        // Tail curled forward along the ground on the near side, still tapering.
        pix(6, feetY - 1, 6, 2, d, true)
        pix(4, feetY - 3, 3, 3, m, true)
        pix(3, feetY - 6, 2, 4, m, true)
        pix(4, feetY - 8, 2, 3, c, true)

        // Haunches: the widest mass, low and to the rear.
        pix(8, feetY - 8, 9, 9, m, true)
        pix(9, feetY - 2, 7, 2, d, true)

        // Chest rising to the shoulders — narrower than the haunches, which is what
        // makes the pose read as sitting rather than as crouching.
        pix(16, feetY - 12, 8, 13, m, true)
        pix(17, feetY - 11, 6, 6, c, true)

        // Forelegs straight down, close together.
        pix(17, feetY - 3, 2, 4, m, true)
        pix(21, feetY - 3, 2, 4, d, true)
        pix(17, feetY, 2, 1, c, true)
        pix(21, feetY, 2, 1, d, true)

        // Head and ears, identical construction to the walk.
        pix(16, headY + 1, 10, 6, m, true)
        pix(17, headY, 8, 1, m, true)
        pix(17, headY + 7, 8, 1, d, true)

        let earY = headY - 3
        pix(16, earY + 2, 3, 1, m, true)
        pix(16, earY + 1, 2, 1, m, true)
        pix(16, earY, 1, 1, m, true)
        pix(17, earY + 2, 1, 1, p, true)

        pix(23, earY + 2, 3, 1, m, true)
        pix(24, earY + 1, 2, 1, m, true)
        pix(25, earY, 1, 1, m, true)
        pix(24, earY + 2, 1, 1, p, true)

        if blink {
            pix(18, headY + 4, 2, 1, d, true)
            pix(22, headY + 4, 2, 1, d, true)
        } else {
            pix(18, headY + 3, 2, 2, e, true)
            pix(22, headY + 3, 2, 2, e, true)
            pix(18, headY + 3, 1, 1, w, true)
            pix(22, headY + 3, 1, 1, w, true)
        }

        pix(20, headY + 5, 2, 1, c, true)
        pix(20, headY + 5, 1, 1, p, true)
        pix(14, headY + 4, 2, 1, d, true)
        pix(26, headY + 4, 2, 1, d, true)
    }

    /// Curled asleep, side on.
    ///
    /// A sleeping cat is a closed loop — nose tucked toward the tail, spine an arc,
    /// no legs visible. That silhouette is what says *asleep* without needing the
    /// `zZz` the view draws on top, and it is the reason this pose is a genuinely
    /// different shape rather than the walk with its eyes shut.
    ///
    /// `breath` lifts the whole mass by one cell. The hold table
    /// (`AnimationLibrary.sleeping`, ≈1.7 fps with the fall faster than the rise)
    /// carries the timing; this only has to supply the two extremes.
    private func drawCatSleeping(
        pix: PixelWriter,
        palette: ArtRoles,
        breath: Bool
    ) {
        let m = palette.main
        let d = palette.dark
        let c = palette.chest
        let p = palette.pink
        let e = palette.eye

        // One cell of rise and fall. Anchored at the bottom so the contact with the
        // ground never breaks — a sleeping pet that lifts off its shadow reads as
        // floating, however slightly.
        let top = breath ? 15 : 16
        let feetY = 26

        // The curled mass: a low dome, wider than it is tall.
        pix(6, top + 2, 20, feetY - top - 1, m, true)
        pix(7, top + 1, 18, 1, m, true)
        pix(9, top, 14, 1, m, true)
        // Underside and the shadowed rear half.
        pix(7, feetY - 1, 18, 2, d, true)
        pix(7, top + 3, 8, 4, d, true)

        // Flank catching the light along the top of the arc.
        pix(11, top + 2, 10, 3, c, true)

        // Tail wrapped around the front, tip resting against the nose — the detail
        // that closes the loop and makes the shape unmistakably a sleeping cat.
        pix(6, feetY - 4, 4, 3, d, true)
        pix(19, feetY - 4, 7, 3, m, true)
        pix(24, feetY - 6, 2, 3, m, true)
        pix(23, feetY - 7, 2, 2, c, true)

        // Head tucked low and forward, ears flat against it.
        pix(17, top + 4, 8, 6, m, true)
        pix(18, top + 3, 6, 1, m, true)
        // Flattened ears: two cells, no points. Ears pinned back is the second
        // strongest sleep cue after the curl.
        pix(18, top + 2, 2, 1, d, true)
        pix(22, top + 2, 2, 1, d, true)

        // Eyes closed — a line, always, since a sleeping cat never blinks open.
        pix(18, top + 7, 2, 1, e, true)
        pix(22, top + 7, 2, 1, e, true)
        // Nose.
        pix(20, top + 8, 2, 1, c, true)
        pix(20, top + 8, 1, 1, p, true)
    }

    // MARK: - Octopus

    /// Octopus silhouette: domed mantle, huge eyes low on the head, a webbed
    /// skirt, and eight arms fanning out beneath it. No legs, no tail.
    private func drawOctopus(
        pix: PixelWriter,
        palette: ArtRoles,
        pose: Pose
    ) {
        let m = palette.main
        let d = palette.dark
        let c = palette.chest
        let p = palette.pink
        let e = palette.eye
        let w = palette.white
        let o = palette.outline
        let facingRight = pose.facingRight

        let hY = 3 + pose.bob

        // Domed mantle
        pix(11, hY, 10, 1, o, facingRight)
        pix(9, hY + 1, 14, 1, o, facingRight)
        pix(8, hY + 2, 16, 1, o, facingRight)
        pix(7, hY + 3, 18, 9, o, facingRight)

        pix(11, hY + 1, 10, 1, m, facingRight)
        pix(10, hY + 2, 12, 1, m, facingRight)
        pix(8, hY + 3, 16, 8, m, facingRight)

        // Mottled skin
        pix(10, hY + 3, 2, 2, d, facingRight)
        pix(20, hY + 3, 2, 2, d, facingRight)
        pix(15, hY + 2, 2, 2, d, facingRight)

        // Big eyes set low on the mantle
        if pose.blink {
            pix(9, hY + 8, 5, 1, e, facingRight)
            pix(18, hY + 8, 5, 1, e, facingRight)
        } else {
            pix(9, hY + 6, 5, 4, w, facingRight)
            pix(18, hY + 6, 5, 4, w, facingRight)
            pix(10, hY + 7, 3, 2, e, facingRight)
            pix(19, hY + 7, 3, 2, e, facingRight)
            pix(10, hY + 7, 1, 1, w, facingRight)
            pix(19, hY + 7, 1, 1, w, facingRight)
        }

        pix(7, hY + 10, 2, 2, p, facingRight)
        pix(23, hY + 10, 2, 2, p, facingRight)

        // Beak
        pix(15, hY + 10, 2, 1, o, facingRight)

        // Webbed skirt joining the arms
        let tY = hY + 12
        pix(4, tY, 24, 3, o, facingRight)
        pix(5, tY + 1, 22, 2, m, facingRight)
        pix(5, tY + 1, 22, 1, d, facingRight)

        // Eight arms, alternating lengths so the fan looks natural
        let lengths = [4, 6, 5, 7, 7, 5, 6, 4]
        let armTop = tY + 3

        for (index, baseLength) in lengths.enumerated() {
            let x = 4 + index * 3
            var length = baseLength
            var curl = 0

            if pose.stretch {
                length = baseLength + 3
            } else if pose.falling {
                length = baseLength + 2
                curl = (index % 2 == 0) ? -1 : 1
            } else if pose.play {
                // Arms lifted and waving
                length = max(3, baseLength - 1)
                curl = (index % 2 == 0) ? -1 : 1
            } else if pose.walking {
                // An octopus crawls rather than walks, so its arms carry a travelling
                // wave instead of a gait: the curl runs around the ring of arms
                // one position per beat. A four-entry table (rather than v1's
                // `% 2`) is what makes beats 1 and 3 distinct — with two entries the
                // whole ring flipped back and forth in lockstep, which reads as a
                // shiver rather than as locomotion.
                let wave = [-1, 0, 1, 0]
                curl = wave[(index + pose.step) % wave.count]
            }

            pix(x, armTop, 2, length, m, facingRight)
            pix(x + curl, armTop + length, 2, 2, m, facingRight)
            pix(x + curl, armTop + length + 1, 2, 1, o, facingRight)

            // Suckers
            pix(x, armTop + 1, 1, 1, c, facingRight)
            if length > 4 { pix(x, armTop + 3, 1, 1, c, facingRight) }
        }

        if pose.groom {
            // One arm curled up the side of the mantle to buff its suckers
            pix(3, hY + 6, 4, 9, o, facingRight)
            pix(4, hY + 7, 2, 8, m, facingRight)
            pix(5, hY + 5, 4, 3, o, facingRight)
            pix(5, hY + 6, 3, 2, m, facingRight)
            pix(4, hY + 9, 1, 1, c, facingRight)
            pix(4, hY + 12, 1, 1, c, facingRight)
        }

        if pose.eat {
            drawCrab(pix: pix, x: 12, y: tY + 2, facingRight: facingRight)
        }

        if pose.play {
            drawShell(pix: pix, x: 2, y: hY + (pose.alt ? 1 : 5), facingRight: facingRight)
            drawShell(pix: pix, x: 25, y: hY + (pose.alt ? 5 : 1), facingRight: facingRight)
        }
    }

    private func drawOctopusSitting(
        pix: PixelWriter,
        palette: ArtRoles,
        blink: Bool
    ) {
        let m = palette.main
        let d = palette.dark
        let c = palette.chest
        let p = palette.pink
        let e = palette.eye
        let w = palette.white
        let o = palette.outline

        let hY = 6

        pix(11, hY, 10, 1, o, true)
        pix(9, hY + 1, 14, 1, o, true)
        pix(8, hY + 2, 16, 1, o, true)
        pix(7, hY + 3, 18, 9, o, true)

        pix(11, hY + 1, 10, 1, m, true)
        pix(10, hY + 2, 12, 1, m, true)
        pix(8, hY + 3, 16, 8, m, true)

        pix(10, hY + 3, 2, 2, d, true)
        pix(20, hY + 3, 2, 2, d, true)

        if blink {
            pix(9, hY + 8, 5, 1, e, true)
            pix(18, hY + 8, 5, 1, e, true)
        } else {
            pix(9, hY + 6, 5, 4, w, true)
            pix(18, hY + 6, 5, 4, w, true)
            pix(10, hY + 7, 3, 2, e, true)
            pix(19, hY + 7, 3, 2, e, true)
            pix(10, hY + 7, 1, 1, w, true)
            pix(19, hY + 7, 1, 1, w, true)
        }

        pix(7, hY + 10, 2, 2, p, true)
        pix(23, hY + 10, 2, 2, p, true)
        pix(15, hY + 10, 2, 1, o, true)

        // Arms coiled into a ring around the base
        let tY = hY + 12
        pix(3, tY, 26, 3, o, true)
        pix(4, tY + 1, 24, 2, m, true)
        pix(4, tY + 1, 24, 1, d, true)

        for index in 0..<6 {
            let x = 3 + index * 4
            pix(x, tY + 3, 5, 4, o, true)
            pix(x + 1, tY + 3, 3, 3, m, true)
            pix(x + 1, tY + 4, 1, 1, c, true)
        }
    }

    private func drawOctopusSleeping(
        pix: PixelWriter,
        palette: ArtRoles,
        breath: Bool
    ) {
        let m = palette.main
        let d = palette.dark
        let c = palette.chest
        let p = palette.pink
        let e = palette.eye
        let o = palette.outline

        let bY = breath ? 13 : 14

        // Mantle deflated into a low dome
        pix(9, bY, 14, 1, o, true)
        pix(7, bY + 1, 18, 1, o, true)
        pix(5, bY + 2, 22, 8, o, true)

        pix(9, bY + 1, 14, 1, m, true)
        pix(6, bY + 2, 20, 7, m, true)
        pix(6, bY + 2, 20, 2, d, true)

        // Closed, contented eyes
        pix(9, bY + 5, 4, 1, e, true)
        pix(19, bY + 5, 4, 1, e, true)

        pix(7, bY + 6, 2, 2, p, true)
        pix(23, bY + 6, 2, 2, p, true)
        pix(15, bY + 7, 2, 1, o, true)

        // Arms tucked into a flat ring
        pix(4, bY + 10, 24, 4, o, true)
        pix(5, bY + 11, 22, 2, m, true)
        for index in 0..<7 {
            pix(5 + index * 3, bY + 11, 1, 1, c, true)
        }

        // A sleepy bubble
        pix(26, bY - 2, 2, 2, c, true)
        pix(29, bY - 5, 2, 2, c, true)
    }

    // MARK: - Props

    private func drawKibble(
        pix: PixelWriter,
        x: Int,
        y: Int,
        facingRight: Bool
    ) {
        let bowl = PaletteIndex.propA
        let bowlDark = PaletteIndex.propB
        let kibble = PaletteIndex.propC

        pix(x, y + 1, 8, 2, kibble, facingRight)
        pix(x + 1, y, 2, 1, kibble, facingRight)
        pix(x + 5, y, 2, 1, kibble, facingRight)
        pix(x, y + 3, 8, 3, bowl, facingRight)
        pix(x + 1, y + 5, 6, 1, bowlDark, facingRight)
    }

    private func drawYarnBall(
        pix: PixelWriter,
        x: Int,
        y: Int,
        facingRight: Bool
    ) {
        let yarn = PaletteIndex.propA
        let yarnDark = PaletteIndex.propB

        pix(x + 1, y, 4, 1, yarnDark, facingRight)
        pix(x, y + 1, 6, 4, yarn, facingRight)
        pix(x + 1, y + 5, 4, 1, yarnDark, facingRight)
        pix(x + 1, y + 2, 4, 1, yarnDark, facingRight)
        pix(x + 2, y + 1, 1, 4, yarnDark, facingRight)
    }

    private func drawCrab(
        pix: PixelWriter,
        x: Int,
        y: Int,
        facingRight: Bool
    ) {
        let shell = PaletteIndex.propA
        let shellDark = PaletteIndex.propB
        let eye = PaletteIndex.propC

        pix(x + 1, y, 6, 4, shell, facingRight)
        pix(x, y + 1, 1, 2, shellDark, facingRight)
        pix(x + 7, y + 1, 1, 2, shellDark, facingRight)
        pix(x + 2, y + 1, 1, 1, eye, facingRight)
        pix(x + 5, y + 1, 1, 1, eye, facingRight)
        pix(x + 1, y + 4, 2, 1, shellDark, facingRight)
        pix(x + 5, y + 4, 2, 1, shellDark, facingRight)
    }

    private func drawShell(
        pix: PixelWriter,
        x: Int,
        y: Int,
        facingRight: Bool
    ) {
        let shell = PaletteIndex.propA
        let shellDark = PaletteIndex.propB

        pix(x + 1, y, 3, 1, shellDark, facingRight)
        pix(x, y + 1, 5, 3, shell, facingRight)
        pix(x + 2, y + 1, 1, 3, shellDark, facingRight)
        pix(x, y + 4, 5, 1, shellDark, facingRight)
    }
}
