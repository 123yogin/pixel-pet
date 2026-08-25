import Testing
@testable import PixelPetKit

/// The roster is a product decision, so it gets an assertion rather than a comment.
///
/// Two pets, one per species. This is not a count for its own sake: the whole point
/// of the trim is that every species has a genuinely distinct silhouette, which
/// stops being true the moment two skins share one. v1 had seven skins over four
/// species and three of those species shared the cat's body.
@Test func theRosterIsTwoPetsOnePerSpecies() {
    #expect(PetSkin.allCases.count == 2)
    #expect(PetSpecies.allCases.count == 2)

    let speciesPerSkin = PetSkin.allCases.map(\.species)
    #expect(Set(speciesPerSkin).count == speciesPerSkin.count, "two skins share a species silhouette")
    #expect(Set(speciesPerSkin) == Set(PetSpecies.allCases), "a species has no skin to draw it with")
}

/// The upgrade path for anyone who had a retired pet selected.
///
/// `PetSkin`'s raw values are the strings persisted in `UserDefaults`, so trimming
/// the roster means existing installs hold a name that no longer resolves. That has
/// to come back `nil` — which is what makes `PetEngine.savedSkin()`'s fallback to
/// `.orangeCat` fire instead of the app launching with no pet. Pinned because the
/// tempting "fix" is to add a `default:` somewhere that silently maps every unknown
/// name onto a real skin, which would also swallow genuinely corrupt preferences.
@Test func retiredSkinNamesNoLongerResolve() {
    for retired in [
        "Tuxedo Black Cat",
        "Shiba Inu Dog",
        "Capybara",
        "Cocoa Capybara",
        "Coral Octopus"
    ] {
        #expect(PetSkin(rawValue: retired) == nil, "\(retired) still resolves")
    }
}
