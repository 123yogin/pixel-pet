import Foundation
import CoreGraphics

public enum PetState: String, CaseIterable, Identifiable, Sendable {
    case idle
    case walkingLeft
    case walkingRight
    case sitting
    case sleeping
    case stretch
    case groom
    case playing
    case eating
    case dragged
    case falling
    case landing
    case happy

    public var id: String { rawValue }

    public var isMoving: Bool {
        self == .walkingLeft || self == .walkingRight
    }

    /// States that play out and then hand back to `.idle` on their own.
    public var isTransient: Bool {
        self == .playing || self == .eating || self == .happy || self == .landing
    }
}

/// The body shape a skin is drawn with. Palettes vary per skin, silhouettes and
/// behaviour vary per species.
///
/// Two species, deliberately.
///
/// v1 shipped four (cat, dog, capybara, octopus) across seven skins, and three of
/// those four shared one body: the dog was drawn with `drawCat`, and the two
/// capybara skins were the same barrel in two colours. A roster that wide is a
/// liability while the art is still being brought up to standard — every pose
/// improvement had to be made four times, and the two species that actually have
/// distinct silhouettes got a quarter of the attention each.
///
/// A cat and an octopus are the two that read as genuinely different animals: one
/// walks on four legs with ears and a tail, the other crawls on eight arms with
/// none of those. Anything learned polishing the pair transfers to a wider roster
/// later; polishing four half-finished animals transfers nowhere.
public enum PetSpecies: String, CaseIterable, Identifiable, Sendable {
    case cat
    case octopus

    public var id: String { rawValue }

    public var emoji: String {
        switch self {
        case .cat: return "🐱"
        case .octopus: return "🐙"
        }
    }

    /// Picked from at random when the pet is left alone.
    ///
    /// Note what is *not* in here: walking. Locomotion is not a pose the scheduler
    /// can simply enter — a walk needs somewhere to walk *to* — so wandering is its
    /// own path in `PetEngine`, chosen alongside these. See `wanderChance`.
    /// Sleeping and eating are in here because otherwise they are **dead states**.
    ///
    /// This is a regression the roster trim caused and nothing caught. Before
    /// ADR-0008 the capybara was the only species that listed `.sleeping` and
    /// `.eating`; retiring it removed the sole entry point for both, so the pet
    /// could never sleep and never eat — while the sprites, the kibble bowl and
    /// the crab all still existed and were still being maintained. The README
    /// claimed the pet "naps" for the entire time that was untrue.
    ///
    /// Listed once each rather than repeated: `randomElement()` weights by
    /// occurrence, so a duplicate entry is how this array expresses "more often",
    /// and sleep should be the *least* frequent thing an idle pet does. A real
    /// rest ladder — drowsy, then asleep, then startled awake — belongs in
    /// `BehaviorMachine`, which has one and is not wired up yet.
    public var idleBehaviours: [PetState] {
        switch self {
        case .cat:     return [.stretch, .groom, .sitting, .idle, .playing, .eating, .sleeping]
        case .octopus: return [.groom, .idle, .playing, .sitting, .stretch, .eating, .sleeping]
        }
    }

    /// How often an idle beat becomes a walk somewhere rather than a pose in place.
    ///
    /// This exists because the menu used to. v1 had no autonomous locomotion at all:
    /// `idleBehaviours` holds only stationary poses, so the pet moved horizontally
    /// **only** when a human picked "Walk Left", "Walk Right" or "Follow Mouse
    /// Pointer" from the right-click menu. Removing those items — they made a
    /// companion into a puppet with a remote control — would have left a pet that
    /// never crosses the desktop, which is the one thing the product promises.
    ///
    /// A cat wanders more than an octopus: 45% against 25%. An octopus is a lurker
    /// that settles on a rock and stays, and the difference is meant to be legible
    /// after a few minutes of watching without anyone being told about it.
    public var wanderChance: Double {
        switch self {
        case .cat:     return 0.45
        case .octopus: return 0.25
        }
    }

}

/// A skin is a palette identity on top of a species silhouette.
///
/// One per species right now, which makes the type look redundant — it is kept
/// separate on purpose. `PetSkin` is what `MasterPalette` is keyed on and what a
/// sprite pack will declare, so it is the seam that lets a recolour ship without
/// touching the art or the behaviour. Collapsing it into `PetSpecies` would have to
/// be undone by the first added palette.
///
/// The two survivors were chosen for their ramps, not just their species. Orange
/// carries the hue rotation furthest — a ginger base at H27 with shadows swinging
/// to H345 and highlights to H47 — whereas the tuxedo and cocoa palettes both
/// bottom out against `MasterPalette.minBrightness` and lose a rung. Violet sits
/// far enough from orange on the wheel that the two pets never read as recolours
/// of each other.
public enum PetSkin: String, CaseIterable, Identifiable, Sendable {
    case orangeCat = "Orange Calico Neko"
    case violetOctopus = "Violet Octopus"

    public var id: String { rawValue }

    public var species: PetSpecies {
        switch self {
        case .orangeCat: return .cat
        case .violetOctopus: return .octopus
        }
    }

    public var emoji: String { species.emoji }
}
