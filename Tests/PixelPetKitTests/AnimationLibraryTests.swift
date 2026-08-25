import Foundation
import Testing
@testable import PixelPetKit

@Suite struct AnimationLibraryTests {

    /// Every body sequence the app can actually play.
    private var everyBodySequence: [(PetState, PetSpecies, FrameSequence)] {
        PetState.allCases.flatMap { state in
            PetSpecies.allCases.map { species in
                (state, species, AnimationLibrary.sequence(for: state, species: species))
            }
        }
    }

    /// The mandatory transitions from docs/ANIMATION.md §5.1.
    private static let mandatoryTransitions: [(PetState, PetState)] = [
        (.idle, .sitting),
        (.sitting, .idle),
        (.sleeping, .idle),
        (.idle, .walkingLeft),
        (.idle, .walkingRight),
        (.walkingLeft, .idle),
        (.walkingRight, .idle)
    ]

    // MARK: - The regression this whole subsystem exists to prevent

    /// v1 held every frame for 150 ms and every sprite read as a GIF. Pixel art
    /// cannot ease spatially — there is no sub-pixel position to interpolate — so
    /// slow-in and slow-out exist *only* as uneven frame holds.
    ///
    /// It sounds like a trivial test. It is the exact regression that would
    /// silently undo the most valuable change in v2, and nothing else would fail.
    @Test func noHoldTableIsUniform() {
        for (state, species, sequence) in everyBodySequence {
            #expect(
                sequence.isUniformlyTimed == false,
                "\(species.rawValue) \(state.rawValue) is uniformly timed — it will read as a GIF"
            )
        }
    }

    @Test func everySequenceHasAtLeastOneFrame() {
        for (state, species, sequence) in everyBodySequence {
            #expect(sequence.frames.isEmpty == false, "\(species.rawValue) \(state.rawValue)")
            #expect(sequence.totalDurationMS > 0)
        }
    }

    /// A non-looping sequence that does not say where it goes leaves the pet
    /// frozen on its last frame — v1's `asyncAfter` bug, minus the timer leak.
    @Test func everyNonLoopingSequenceHandsOff() {
        for (state, species, sequence) in everyBodySequence where !sequence.loops {
            #expect(sequence.then != nil, "\(species.rawValue) \(state.rawValue) has nowhere to go")
        }
    }

    /// Nothing should hold for less than a 25 fps effect frame or longer than a
    /// sleeping breath; either extreme means a units mistake (seconds for
    /// milliseconds, or the reverse).
    @Test func everyHoldIsPlausible() {
        for (state, species, sequence) in everyBodySequence {
            for frame in sequence.frames {
                #expect(frame.holdMS >= 40, "\(species.rawValue) \(state.rawValue)")
                #expect(frame.holdMS <= 1000, "\(species.rawValue) \(state.rawValue)")
            }
        }
    }

    // MARK: - The tables themselves

    @Test func bodyHoldTablesMatchTheDoc() {
        #expect(AnimationLibrary.idle.frames.map(\.holdMS) == [380, 160, 300, 160])
        #expect(AnimationLibrary.sittingLoop.frames.map(\.holdMS) == [700, 250, 550, 250])
        #expect(AnimationLibrary.sleeping.frames.map(\.holdMS) == [900, 320, 750, 320])
        #expect(AnimationLibrary.stretch.frames.map(\.holdMS) == [90, 70, 60, 280, 110, 140, 200])
        #expect(AnimationLibrary.groom.frames.map(\.holdMS) == [75, 75, 190, 75, 75, 230])
        #expect(AnimationLibrary.eating.frames.map(\.holdMS) == [70, 70, 150, 70, 70, 240])
        #expect(AnimationLibrary.playing.frames.map(\.holdMS) == [80, 70, 60, 120, 70, 60, 90, 150])
        #expect(AnimationLibrary.landing.frames.map(\.holdMS) == [60, 85, 110, 150])
        #expect(AnimationLibrary.happy.frames.map(\.holdMS) == [90, 60, 55, 110, 55, 60, 90, 180])
    }

    /// docs/ANIMATION.md §6 derives locomotion speed from the cycle length:
    /// 8 × 95 ms = 760 ms. The walk table redistributes those holds between
    /// contact and pass frames, but the total is load-bearing — change it and
    /// the pet's feet start sliding.
    @Test func walkCycleTotalStillMatchesTheStrideBudget() {
        #expect(AnimationLibrary.walk.frames.count == 8)
        #expect(AnimationLibrary.walk.totalDurationMS == 760)
        #expect(AnimationLibrary.walk.loops)
    }

    /// The two-frame states keep the doc's cycle length while giving the resting
    /// pose the longer hold — equal holds would make the sway a square wave.
    @Test func twoFrameStatesKeepTheirDocumentedCycleLength() {
        #expect(AnimationLibrary.dragged.totalDurationMS == 220)   // doc: 110 + 110
        #expect(AnimationLibrary.falling.totalDurationMS == 260)   // doc: 130 + 130
    }

    /// The transients that loop until behaviour times them out, versus the
    /// one-shots that end on their own.
    @Test func loopFlagsMatchTheDoc() {
        for species in PetSpecies.allCases {
            for state in [PetState.idle, .walkingLeft, .walkingRight, .sitting,
                          .sleeping, .eating, .playing, .dragged, .falling, .happy] {
                #expect(AnimationLibrary.sequence(for: state, species: species).loops, "\(state)")
            }
            for state in [PetState.stretch, .groom, .landing] {
                let sequence = AnimationLibrary.sequence(for: state, species: species)
                #expect(sequence.loops == false, "\(state)")
                #expect(sequence.then == .idle)
            }
        }
    }

    // MARK: - Species

    /// `PetSpecies.travelVerb` says "Crawl"; §6 says 6 frames of travelling
    /// wave. This is the animation agreeing with both.
    @Test func theOctopusCrawlsInsteadOfWalking() {
        let crawl = AnimationLibrary.sequence(for: .walkingLeft, species: .octopus)
        #expect(crawl.frames.count == 6)
        #expect(crawl.loops)
        #expect(crawl != AnimationLibrary.walk)

        // ...and the same crawl in both directions.
        #expect(AnimationLibrary.sequence(for: .walkingRight, species: .octopus) == crawl)

        // Everyone else walks.
        for species in PetSpecies.allCases where species != .octopus {
            #expect(AnimationLibrary.sequence(for: .walkingLeft, species: species) == AnimationLibrary.walk)
        }
    }

    /// Neutral buoyancy: the octopus idle has no gravity snap, so its fall is
    /// nearly as slow as its rise.
    @Test func theOctopusFloatsAtIdle() {
        let float = AnimationLibrary.sequence(for: .idle, species: .octopus)
        #expect(float != AnimationLibrary.idle)
        #expect(float.totalDurationMS > AnimationLibrary.idle.totalDurationMS)
    }

    // MARK: - Transitions

    /// Snapping directly from one loop to another is the #1 state-machine tell
    /// (§5.1), so these are not optional.
    @Test func mandatoryTransitionsExist() {
        for species in PetSpecies.allCases {
            for (from, to) in Self.mandatoryTransitions {
                let transition = AnimationLibrary.transition(from: from, to: to, species: species)
                #expect(transition != nil, "\(species.rawValue) \(from.rawValue) → \(to.rawValue)")
                #expect(transition?.frames.isEmpty == false)
            }
        }
    }

    @Test func transitionHoldsMatchTheDoc() {
        let species = PetSpecies.cat
        #expect(
            AnimationLibrary.transition(from: .idle, to: .sitting, species: species)?
                .frames.map(\.holdMS) == [80, 55, 130]
        )
        #expect(
            AnimationLibrary.transition(from: .sitting, to: .idle, species: species)?
                .frames.map(\.holdMS) == [70, 60, 110]
        )
        #expect(
            AnimationLibrary.transition(from: .idle, to: .walkingLeft, species: species)?
                .frames.map(\.holdMS) == [90, 90]
        )
    }

    /// Ears snap up (60), then the head (90), then the body (140), then settle
    /// (200). Ears responding *before* the head is the cue that reads as "woken".
    @Test func theWakeStartleRunsEarsFirst() {
        let startle = AnimationLibrary.transition(from: .sleeping, to: .idle, species: .cat)
        #expect(startle?.frames.map(\.holdMS) == [60, 90, 140, 200])
        // Strictly accelerating holds would be a ramp; this is a snap that
        // settles, so the first frame must be the shortest.
        #expect(startle?.frames.first?.holdMS == startle?.frames.map(\.holdMS).min())
    }

    /// Every transition ends somewhere, and it ends where it was going.
    @Test func everyTransitionHandsOffToItsDestination() {
        for species in PetSpecies.allCases {
            for (from, to) in Self.mandatoryTransitions {
                guard let transition = AnimationLibrary.transition(from: from, to: to, species: species)
                else { continue }
                #expect(transition.loops == false)
                #expect(transition.then == to, "\(from.rawValue) → \(to.rawValue)")
            }
        }
    }

    /// `nil` is a real answer, not a gap. Falling is immediate because gravity
    /// has no manners, and landing is already a one-shot that hands off.
    @Test func statesThatShouldCutHaveNoTransition() {
        for species in PetSpecies.allCases {
            for from in PetState.allCases {
                #expect(AnimationLibrary.transition(from: from, to: .falling, species: species) == nil)
            }
            #expect(AnimationLibrary.transition(from: .landing, to: .idle, species: species) == nil)
        }
    }

    /// The octopus has no foot to plant, so its walk ramp damps rather than
    /// stops — the one place the species parameter changes a transition today.
    @Test func theOctopusWalkRampIsFrontLoaded() {
        let octopus = AnimationLibrary.transition(from: .walkingLeft, to: .idle, species: .octopus)
        let cat = AnimationLibrary.transition(from: .walkingLeft, to: .idle, species: .cat)
        #expect(octopus != cat)
        #expect((octopus?.frames.first?.holdMS ?? 0) > (octopus?.frames.last?.holdMS ?? 0))
    }

    // MARK: - Overlays

    /// §3's overlay table. These run on their own clocks, never the body's.
    @Test func overlaySequencesMatchTheDoc() {
        #expect(AnimationLibrary.blink.frames.map(\.holdMS) == [55, 90, 55])
        #expect(AnimationLibrary.blink.loops == false)

        // Effects run at 25 fps — a puff that animates at the body's 10 fps looks
        // like part of the pet rather than something that happened to it.
        #expect(AnimationLibrary.dustPuff.frames.map(\.holdMS) == [40, 40, 40, 40])
        #expect(AnimationLibrary.dustPuff.loops == false)

        #expect(AnimationLibrary.zzz.frames.map(\.holdMS) == [300, 300, 300, 300])
        #expect(AnimationLibrary.zzz.loops)
    }

    /// The overlays are exempt from `noHoldTableIsUniform`, and deliberately so:
    /// a dust puff has no pose to hold, it only expands and thins, and the zzz
    /// gets its life from its arc rather than from its timing. Stated here so
    /// the exemption is a decision on the record rather than an oversight.
    @Test func effectOverlaysAreTheDocumentedExceptionToTheUniformityRule() {
        #expect(AnimationLibrary.dustPuff.isUniformlyTimed)
        #expect(AnimationLibrary.zzz.isUniformlyTimed)
        #expect(AnimationLibrary.blink.isUniformlyTimed == false)
    }

    // MARK: - Integration

    /// The one-shots really do finish and really do hand off, played through the
    /// clock at a realistic frame rate rather than asserted on the table.
    @Test func oneShotSequencesPlayToCompletionAndHandOff() {
        for species in PetSpecies.allCases {
            for state in [PetState.stretch, .groom, .landing] {
                let sequence = AnimationLibrary.sequence(for: state, species: species)
                var clock = FrameClock(sequence)
                var elapsed: TimeInterval = 0

                while elapsed < 5.0 && !clock.isFinished {
                    clock.advance(by: 1.0 / 60.0)
                    elapsed += 1.0 / 60.0
                }

                #expect(clock.isFinished, "\(species.rawValue) \(state.rawValue) never finished")
                #expect(clock.handoff == .idle)
                // Within a couple of frames of the authored duration.
                #expect(abs(elapsed - TimeInterval(sequence.totalDurationMS) / 1000) < 0.05)
            }
        }
    }
}
