import Foundation
import Testing
@testable import PixelPetKit

/// Every state the art supports must have a route into it.
///
/// This suite exists because 229 tests missed the obvious. ADR-0008 retired the
/// capybara, which was the only species whose `idleBehaviours` listed `.sleeping`
/// and `.eating` — so both states lost their sole entry point and became
/// unreachable. Nothing failed. The sprites stayed, the kibble bowl and the crab
/// stayed, the sleeping pose was even *redrawn* afterwards, and the README went on
/// claiming the pet naps. A pet that cannot sleep is not a caught bug, it is a
/// quieter pet, which is exactly the kind of regression no assertion was watching
/// for.
///
/// The lesson generalises past this app: when a roster shrinks, the thing to test
/// is not that the survivors still work but that nothing *else* silently lost its
/// only caller.
@Suite struct StateReachabilityTests {

    /// States the idle scheduler is responsible for entering.
    ///
    /// Everything else has a different, non-negotiable route: locomotion comes from
    /// `wander()`, `.dragged` from the cursor, `.falling` and `.landing` from the
    /// integrator's own events, `.happy` from a click, and `.idle` is where every
    /// non-looping sequence hands back to. Those cannot go missing without something
    /// visibly breaking; the poses below can, and did.
    private static let poseStates: Set<PetState> = [
        .sitting, .sleeping, .stretch, .groom, .playing, .eating
    ]

    /// The one that would have caught the regression.
    @Test func everyPoseStateIsReachableForEverySpecies() {
        for species in PetSpecies.allCases {
            let repertoire = Set(species.idleBehaviours)
            let unreachable = Self.poseStates.subtracting(repertoire)
            #expect(
                unreachable.isEmpty,
                """
                \(species.rawValue) can never enter: \
                \(unreachable.map(\.rawValue).sorted().joined(separator: ", ")). \
                Those poses are drawn and maintained but no code path reaches them.
                """
            )
        }
    }

    /// The inverse mistake: a repertoire that lists a state the scheduler must not
    /// enter directly. `enter(.walkingLeft)` sets the state with no destination, so
    /// the pet plays a walk animation on the spot forever.
    @Test func noSpeciesListsAStateTheSchedulerCannotHandle() {
        for species in PetSpecies.allCases {
            for behaviour in species.idleBehaviours {
                #expect(!behaviour.isMoving, "\(species.rawValue) lists the movement state \(behaviour.rawValue)")
                #expect(behaviour != .dragged, "\(species.rawValue) lists .dragged, which only the cursor sets")
                #expect(behaviour != .falling, "\(species.rawValue) lists .falling, which only physics sets")
                #expect(behaviour != .landing, "\(species.rawValue) lists .landing, which only physics sets")
            }
        }
    }

    /// Every state has to be drawable, whatever route reaches it — including the ones
    /// only physics enters. A state with no sprite renders as nothing at all.
    @Test func everyStateComposesASprite() {
        let composer = SpriteComposer()
        for skin in PetSkin.allCases {
            for state in PetState.allCases {
                let grid = composer.compose(skin: skin, state: state, frame: 0)
                #expect(!grid.isEmpty, "\(skin.rawValue)/\(state.rawValue) draws nothing")
            }
        }
    }

    /// And every state has to have timing. A missing hold table would fall back to
    /// something uniform, which is the defect the whole animation subsystem exists to
    /// remove.
    @Test func everyStateHasANonUniformHoldTable() {
        for species in PetSpecies.allCases {
            for state in PetState.allCases {
                let sequence = AnimationLibrary.sequence(for: state, species: species)
                #expect(!sequence.frames.isEmpty, "\(species.rawValue)/\(state.rawValue) has no frames")
                #expect(
                    !sequence.isUniformlyTimed,
                    "\(species.rawValue)/\(state.rawValue) is uniformly timed — pixel art cannot ease spatially, so uneven holds are the only slow-in/slow-out available"
                )
            }
        }
    }

    /// The props are the tell that a state matters. A prop drawn for an unreachable
    /// state is maintained art nobody can ever see — which is precisely what the
    /// kibble bowl and the crab were.
    @Test func everyDeclaredPropBelongsToAReachableState() {
        for species in PetSpecies.allCases {
            let reachable = Set(species.idleBehaviours)
            for state in PetState.allCases {
                let props = PropColors.forState(state, species: species)
                guard props != .none else { continue }
                #expect(
                    reachable.contains(state) || !Self.poseStates.contains(state),
                    "\(species.rawValue) declares prop colours for \(state.rawValue), which it can never enter"
                )
            }
        }
    }
}
