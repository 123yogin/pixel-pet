import Foundation

/// The hold tables. This is a data file; the numbers are the product.
///
/// Every entry is transcribed from docs/ANIMATION.md §3 and §5.1, and every
/// entry carries the reason it is shaped the way it is. The doc's own rule
/// applies to edits here: *deviating is fine; deviating silently is not.*
///
/// The one thing that must never happen to this file is a table becoming
/// uniform. Pixel art cannot ease spatially — there is no sub-pixel position to
/// interpolate — so slow-in and slow-out exist **only** as uneven frame holds.
/// `AnimationLibraryTests.noHoldTableIsUniform()` is the guard on that.
public enum AnimationLibrary {

    // MARK: - Body states

    /// The looping or one-shot sequence for a state, per species.
    ///
    /// Species mostly share body timing — a cat and a capybara breathe at
    /// roughly the same rate, and inventing per-species numbers without a reason
    /// is how a hold table turns into noise. The octopus is the documented
    /// exception (§6): it crawls rather than walks, and it floats rather than
    /// stands, so its locomotion and its idle are genuinely different motions.
    public static func sequence(for state: PetState, species: PetSpecies) -> FrameSequence {
        switch state {
        case .idle:
            return species == .octopus ? octopusFloat : idle
        case .walkingLeft, .walkingRight:
            return species == .octopus ? octopusCrawl : walk
        case .sitting:   return sittingLoop
        case .sleeping:  return sleeping
        case .stretch:   return stretch
        case .groom:     return groom
        case .eating:    return eating
        case .playing:   return playing
        case .dragged:   return dragged
        case .falling:   return falling
        case .landing:   return landing
        case .happy:     return happy
        }
    }

    /// Slow inhale, fast settle. The rise takes 380 ms and the fall 300 ms
    /// because gravity reads faster than the rise — a symmetric breath looks
    /// pumped rather than drawn. The two 160 ms frames are the turnarounds at
    /// each end of the travel, held just long enough to register as a pause.
    public static let idle = FrameSequence(holds: [380, 160, 300, 160], loops: true)

    /// ≈10.5 fps, and 8 × 95 ms = **760 ms** per cycle — the number §6 derives
    /// locomotion speed from, so the total is load-bearing and must not drift.
    ///
    /// The doc lists 95 × 8. Held literally that is a metronome, and a metronomic
    /// walk is exactly the tell this subsystem exists to remove: real gait spends
    /// longer on contact (weight arriving) than on the pass (leg swinging
    /// through). Frames 0 and 4 are the contacts at 105 ms, frames 2 and 6 the
    /// passes at 85 ms, and the four in-betweens keep the nominal 95 ms. The
    /// cycle still totals 760 ms, so stride locking is untouched.
    public static let walk = FrameSequence(
        holds: [105, 95, 85, 95, 105, 95, 85, 95],
        loops: true
    )

    /// Tail flick on frame 2 — the two long holds are the pet simply sitting
    /// there, and the short ones are the flick and its return. A sit that
    /// animates evenly looks like it is being operated.
    public static let sittingLoop = FrameSequence(holds: [700, 250, 550, 250], loops: true)

    /// ≈1.7 fps. A sleeping breath is deeper *and* slower than an awake one, and
    /// it keeps idle's asymmetry: the chest falls faster than it rises.
    public static let sleeping = FrameSequence(holds: [900, 320, 750, 320], loops: true)

    /// The 280 ms hold at full extension **is** the stretch. Everything before it
    /// is the wind-up and everything after is the recovery; if that frame is not
    /// noticeably longer than its neighbours the pose never registers and the
    /// whole action reads as a twitch.
    public static let stretch = FrameSequence(
        holds: [90, 70, 60, 280, 110, 140, 200],
        loops: false,
        then: .idle
    )

    /// Fast lick, hold. Twice: 75/75 flick, then 190 ms of contact — the pause is
    /// where the grooming actually looks like grooming.
    ///
    /// The doc marks this "×2–3". Repeat count is behaviour's decision, not the
    /// clock's, so the sequence plays once and the behaviour layer calls
    /// `FrameClock.restart()` for each extra pass.
    public static let groom = FrameSequence(
        holds: [75, 75, 190, 75, 75, 230],
        loops: false,
        then: .idle
    )

    /// Chomp-chomp-swallow. Two quick bites at 70 ms, the 150 ms is the jaw
    /// working, and the 240 ms tail is the swallow — the rhythm is the reason
    /// this reads as eating rather than as a mouth opening and closing.
    public static let eating = FrameSequence(holds: [70, 70, 150, 70, 70, 240], loops: true)

    /// Exaggerated arcs. The 60 ms frames are the fast part of each arc and the
    /// 150 ms is the recovery beat before the next one — play with no recovery
    /// beat reads as vibration.
    public static let playing = FrameSequence(
        holds: [80, 70, 60, 120, 70, 60, 90, 150],
        loops: true
    )

    /// Held while the user is dragging; the pose is additionally driven by drag
    /// velocity, so this table only supplies the idle sway underneath.
    ///
    /// The doc lists 110/110. Two equal holds make the sway a square wave that
    /// beats against the user's own hand movement; 125/95 keeps the 220 ms cycle
    /// but gives the hanging pose the longer hold, which is where a dangled
    /// animal actually spends its time.
    public static let dragged = FrameSequence(holds: [125, 95], loops: true)

    /// Stretched, ears and tail trailing upward. The doc lists 130/130; as with
    /// `dragged` the total (260 ms) is preserved and the stretched pose takes the
    /// longer hold, because the trail is what sells the speed and the trail is
    /// what lives in that frame.
    public static let falling = FrameSequence(holds: [145, 115], loops: true)

    /// Squash, recover, **overshoot**, settle. 60 ms of squash is deliberately
    /// almost too fast to see — the eye registers the energy without consciously
    /// reading the distortion — and the 150 ms settle is the longest hold because
    /// arriving is the part the viewer is waiting for. Skipping the overshoot is
    /// what makes landings feel dead (§4).
    public static let landing = FrameSequence(
        holds: [60, 85, 110, 150],
        loops: false,
        then: .idle
    )

    /// Anticipation crouch first: 90 ms of gathering before the 60/55 burst.
    /// The 180 ms tail is the landing beat that keeps a repeated bounce from
    /// turning into a buzz.
    public static let happy = FrameSequence(
        holds: [90, 60, 55, 110, 55, 60, 90, 180],
        loops: true
    )

    // MARK: - Octopus

    /// §6's octopus exception. `PetSpecies.travelVerb` already says "Crawl";
    /// this is the animation agreeing with it.
    ///
    /// 6 frames, arms lifting and planting in a travelling wave with each arm
    /// offset by one frame. The wave repeats every 3 frames, so the table is one
    /// half-wave stated twice: 135 ms while the planted arms take the weight and
    /// haul the body forward, then 100/90 for the reach, which is unweighted and
    /// therefore quick. 650 ms per cycle — slower than the quadruped walk over
    /// the same stride, which is exactly what "crawl" should look like.
    public static let octopusCrawl = FrameSequence(
        holds: [135, 100, 90, 135, 100, 90],
        loops: true
    )

    /// The floating bob §6 asks for. Same 4-frame breath shape as `idle`, but
    /// slower and far less asymmetric: an octopus is neutrally buoyant, so it has
    /// no gravity snap on the way down and the fall is nearly as slow as the rise.
    public static let octopusFloat = FrameSequence(holds: [420, 200, 360, 200], loops: true)

    // MARK: - Transitions

    /// The sequence to play between two states, or `nil` when the change should
    /// simply cut.
    ///
    /// **Snapping directly from one loop to another is the #1 state-machine
    /// tell** (§5.1). v1 does `state = newState` everywhere and the sprite
    /// changes on the next frame; every pair a user can actually observe gets
    /// three frames of intent instead.
    ///
    /// `nil` is a real answer, not a gap: `any → falling` is deliberately
    /// immediate because gravity has no manners, and `landing → idle` needs
    /// nothing because landing is already a one-shot that hands off.
    public static func transition(
        from: PetState,
        to: PetState,
        species: PetSpecies
    ) -> FrameSequence? {
        switch (from, to) {
        case (.idle, .sitting):
            // Rear rises and head dips (anticipation, 80), rear falls 3 px and
            // the body squashes (55 — the drop is the fast part), settle with a
            // tail whip on the long 130.
            return FrameSequence(holds: [80, 55, 130], loops: false, then: .sitting)

        case (.sitting, .idle):
            // Weight forward, rear lifts, overshoot. Shorter than sitting down
            // because standing up is powered and sitting down is mostly gravity.
            return FrameSequence(holds: [70, 60, 110], loops: false, then: .idle)

        case (.sitting, .sleeping):
            // §5.1 routes this through `drowsy` — eyes to half-lid and ears fold
            // back (400/400), then head lowers, body sags 1 px, eyes close
            // (350/300/500). `PetState` has no `drowsy` case, so the two rows are
            // played as one sequence; the slowing holds are what read as fatigue
            // rather than as a switch being thrown.
            return FrameSequence(holds: [400, 400, 350, 300, 500], loops: false, then: .sleeping)

        case (.sleeping, .idle):
            // The startle, and worth its extra frame: **ears snap up first**
            // (60), then the head (90), then the body (140), then settle (200).
            // Ears responding before the head is a specific, recognisable cue
            // that an animal has been woken.
            return FrameSequence(holds: [60, 90, 140, 200], loops: false, then: .idle)

        case (.idle, .walkingLeft), (.idle, .walkingRight):
            return FrameSequence(holds: walkRamp(species), loops: false, then: to)

        case (.walkingLeft, .idle), (.walkingRight, .idle):
            return FrameSequence(holds: walkRamp(species), loops: false, then: .idle)

        default:
            return nil
        }
    }

    /// The acceleration / deceleration pose, 2 frames.
    ///
    /// Quadrupeds get the doc's 90/90: it is a two-pose ramp, not an eased move,
    /// and the two poses genuinely carry equal weight. The octopus does not plant
    /// a decelerating foot — the travelling wave has to run out of the arms — so
    /// its ramp is front-loaded, with the long hold where the wave is still
    /// unwinding.
    private static func walkRamp(_ species: PetSpecies) -> [Int] {
        species == .octopus ? [120, 90] : [90, 90]
    }

    // MARK: - Overlays

    // These run on their own clocks, never the body's. Phase independence is the
    // point: a blink that lands on the same frame of every breath reads as one
    // mechanism driving both (§4, overlapping action).

    /// 3 frames, 55/90/55. The lids travel fast and the shut frame gets the hold,
    /// because a blink is read from its closed moment. Cadence lives in
    /// `BlinkCadence`.
    public static let blink = FrameSequence(holds: [55, 90, 55], loops: false)

    /// One-shot on `landing`. 4 frames at 40 ms is 25 fps — **effects run fast**.
    /// A puff of dust that animates at the body's 10 fps looks like part of the
    /// pet instead of a thing that happened to it. Uniform on purpose: the puff
    /// has no pose to hold, it only expands and thins.
    public static let dustPuff = FrameSequence(holds: [40, 40, 40, 40], loops: false)

    /// Continuous during `sleeping`, phase-offset from the body. 300 ms × 4 is
    /// slow enough to read as drifting; the particle's *path* is an arc (§4), and
    /// the arc — not the timing — is what keeps it from reading as a piston.
    public static let zzz = FrameSequence(holds: [300, 300, 300, 300], loops: true)
}
