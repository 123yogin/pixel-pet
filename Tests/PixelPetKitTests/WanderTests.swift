import AppKit
import Testing
@testable import PixelPetKit

/// Autonomous locomotion is the newest thing in the engine and the least protected
/// by the rest of the suite, because it is the *replacement* for a feature that used
/// to be a menu item. If it regresses, the pet does not crash or look wrong — it
/// simply stops going anywhere, which is easy to mistake for "it's just idling".
@Suite struct WanderTests {

    /// A fresh, empty defaults domain per engine, so no test can reconfigure another
    /// — or the developer's own installed copy of the app.
    private static func isolatedDefaults() -> UserDefaults {
        let name = "PixelPetTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// The reason `wanderChance` exists at all: nothing in the idle repertoire can
    /// start a walk, so if the engine's own wander path breaks there is no other
    /// route to locomotion.
    @Test func noIdleBehaviourCanStartAWalk() {
        for species in PetSpecies.allCases {
            for behaviour in species.idleBehaviours {
                #expect(
                    !behaviour.isMoving,
                    "\(species.rawValue) lists \(behaviour.rawValue) as an idle pose, but it is a movement state"
                )
            }
        }
    }

    /// Every species must actually wander sometimes, and never always — a pet that
    /// only ever walks never settles into a pose, and one that never walks is
    /// furniture.
    @Test func everySpeciesWandersSometimesButNotAlways() {
        for species in PetSpecies.allCases {
            #expect(species.wanderChance > 0, "\(species.rawValue) would never move")
            #expect(species.wanderChance < 1, "\(species.rawValue) would never rest")
        }
    }

    /// The species difference is meant to be legible without being told: a cat
    /// crosses the desktop, an octopus lurks.
    @Test func theCatWandersMoreThanTheOctopus() {
        #expect(PetSpecies.cat.wanderChance > PetSpecies.octopus.wanderChance)
    }

    @MainActor
    @Test func wanderSetsAWalkingStateAndATarget() {
        let engine = PetEngine(defaults: Self.isolatedDefaults())
        engine.resetToCenter()

        // Repeated because direction and distance are random; one call could pick a
        // distance the screen edge clamps away, which `wander` correctly declines.
        var walked = false
        for _ in 0..<40 {
            engine.resetToCenter()
            engine.wander()
            if engine.state.isMoving { walked = true; break }
        }
        #expect(walked, "40 attempts from the centre of the screen produced no walk")
    }

    /// A walk must head the way the pet is facing. The two used to be set by separate
    /// menu items, so nothing previously guaranteed they agreed.
    @MainActor
    @Test func theFacingMatchesTheDirectionOfTravel() {
        let engine = PetEngine(defaults: Self.isolatedDefaults())

        for _ in 0..<60 {
            engine.resetToCenter()
            let startX = engine.position.x
            engine.wander()
            guard engine.state.isMoving else { continue }

            // `wander` has set a target; the state says which way it intends to go.
            switch engine.state {
            case .walkingRight:
                #expect(engine.targetPositionX ?? startX > startX, "walking right toward a target on the left")
            case .walkingLeft:
                #expect(engine.targetPositionX ?? startX < startX, "walking left toward a target on the right")
            default:
                break
            }
        }
    }

    /// Never a twitch. A walk shorter than roughly a body width never resolves into a
    /// recognisable gait cycle, and against a screen edge the clamp can produce one.
    @MainActor
    @Test func aWanderIsNeverShorterThanAGaitCycleCanShow() {
        let engine = PetEngine(defaults: Self.isolatedDefaults())

        for _ in 0..<60 {
            engine.resetToCenter()
            let startX = engine.position.x
            engine.wander()
            guard let target = engine.targetPositionX else { continue }
            #expect(abs(target - startX) >= 60, "wandered only \(Int(abs(target - startX))) pt")
        }
    }

    /// Pinned against the edge, `wander` declines rather than setting a target it
    /// would immediately arrive at — and it must leave the pose alone when it does.
    @MainActor
    @Test func aPetAgainstTheEdgeDeclinesToWander() {
        let engine = PetEngine(defaults: Self.isolatedDefaults())
        guard let screen = NSScreen.main else { return }

        engine.enter(.sitting)
        // Hard against the right edge, where every rightward walk clamps to nothing.
        engine.position.x = screen.visibleFrame.maxX - engine.petSize - 10

        for _ in 0..<40 {
            let before = engine.state
            engine.wander()
            if !engine.state.isMoving {
                #expect(engine.state == before, "declined the walk but changed the pose anyway")
            }
        }
    }
}
