import Testing

@testable import PixelPetKit

/// These tests encode a craft argument, not an implementation detail.
///
/// The palettes they guard could be replaced tomorrow with `base * 0.7` and the app
/// would still run, still show a pet, and still pass every other test in this suite.
/// It would just look like programmer art again — which is precisely the failure
/// RENDERING.md §1.2 was written about, and precisely the kind of regression that
/// arrives disguised as a simplification. So the rules from §3.2 are assertions with
/// their reasoning attached: anyone who flattens the ramps gets a build failure that
/// explains what they threw away.
@Suite struct PaletteTests {

    // MARK: - Helpers

    /// Shortest angular distance between two hues, in degrees.
    private static func hueRotation(_ a: Double, _ b: Double) -> Double {
        var delta = abs(a - b).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta = 360 - delta }
        return delta
    }

    private static func isMonotonic(_ values: [Double]) -> Bool {
        zip(values, values.dropFirst()).allSatisfy { $0 <= $1 }
            || zip(values, values.dropFirst()).allSatisfy { $0 >= $1 }
    }

    // MARK: - Ramp rules

    /// **Proves: the ramps rotate hue, they don't just dim.**
    ///
    /// The single most diagnostic difference between drawn and generated pixel art.
    /// §3.2 asks for ~18–20° per step; the floor here is 12° because that is roughly
    /// where the rotation stops being visible at 48×48 and the ramp collapses back
    /// into a brightness gradient with extra steps.
    ///
    /// Runs on all seven skins, including the two low-saturation ones, because those
    /// are exactly where a "this hue shift isn't doing anything, let's drop it" edit
    /// looks most reasonable and is most wrong.
    @Test func rampsAreHueShifted() {
        for (skin, palette) in MasterPalette.allPalettes {
            let hues = palette.ramp.map(\.hsb)

            for step in 0..<(hues.count - 1) {
                // Hue is undefined at zero saturation, so the rotation claim is only
                // meaningful if every rung carries some chroma. `noPureBlackOrWhite`
                // covers the endpoints; this covers the premise of this test.
                #expect(
                    hues[step].s > 0.01 && hues[step + 1].s > 0.01,
                    "\(skin.rawValue): a ramp step is fully desaturated, so its hue carries no information"
                )

                let rotation = Self.hueRotation(hues[step].h, hues[step + 1].h)
                #expect(
                    rotation >= 12,
                    """
                    \(skin.rawValue): only \(String(format: "%.1f", rotation))° between ramp steps \
                    \(step) and \(step + 1). Shadows must rotate cool and highlights warm — \
                    a value-only ramp is what makes v1 read as generated. See RENDERING.md §3.2.
                    """
                )
            }
        }
    }

    /// **Proves: saturation peaks mid-ramp instead of tracking brightness.**
    ///
    /// A monotonic saturation curve means saturation is just following brightness,
    /// which produces the two classic failures at once: a washed-out, chalky shadow
    /// at one end and a screaming high-saturation highlight at the other. Real ramps
    /// are most colorful in the middle and give up chroma at both extremes.
    @Test func saturationPeaksMidRamp() {
        for (skin, palette) in MasterPalette.allPalettes {
            let saturations = palette.ramp.map(\.hsb.s)

            #expect(
                !Self.isMonotonic(saturations),
                """
                \(skin.rawValue): saturation runs monotonically \
                (\(saturations.map { String(format: "%.2f", $0) }.joined(separator: " → "))). \
                It must peak mid-ramp — see RENDERING.md §3.2.
                """
            )

            let peak = saturations.firstIndex(of: saturations.max()!)!
            #expect(
                peak != 0 && peak != saturations.count - 1,
                "\(skin.rawValue): saturation peaks at an end of the ramp (index \(peak)), not the middle"
            )
        }
    }

    /// **Proves: the ramp reads as a ramp.**
    ///
    /// Strictly increasing, so no two rungs are interchangeable and the shading
    /// describes a consistent light direction. Non-strict ordering would let a
    /// clamped dark skin quietly collapse `shadow1` onto `shadow2`, leaving the AO
    /// with nothing to sit against.
    @Test func brightnessIsMonotonic() {
        for (skin, palette) in MasterPalette.allPalettes {
            let brightness = palette.ramp.map(\.hsb.b)
            let ordered = zip(brightness, brightness.dropFirst()).allSatisfy { $0 < $1 }

            #expect(
                ordered,
                """
                \(skin.rawValue): brightness is not strictly increasing across \
                shadow2 → shadow1 → base → light \
                (\(brightness.map { String(format: "%.2f", $0) }.joined(separator: " → "))).
                """
            )
        }
    }

    /// **Proves: nothing bottoms out or blows out.**
    ///
    /// Pure black has no hue to relate to the rest of the palette and reads as a hole
    /// against a dark wallpaper; pure white leaves the glint nowhere to go, since the
    /// specular has to out-value the lit plane it sits on.
    @Test func noPureBlackOrWhite() {
        #expect(MasterPalette.ink.hex != 0x000000, "ink must be a hue-shifted near-black, not #000000")
        #expect(MasterPalette.ink.hsb.s > 0.15, "ink must carry enough hue to belong to the ramps")
        #expect(MasterPalette.glint.hex != 0xFFFFFF, "glint must be a warm off-white, not #FFFFFF")

        for (skin, palette) in MasterPalette.allPalettes {
            for (role, color) in palette.allOpaqueRoles {
                let isBlack = color.r == 0 && color.g == 0 && color.b == 0
                let isWhite = color.r == 1 && color.g == 1 && color.b == 1
                #expect(!isBlack, "\(skin.rawValue).\(role) is pure black")
                #expect(!isWhite, "\(skin.rawValue).\(role) is pure white")
            }

            // The ramp specifically must stay off both rails in HSB terms too, which
            // is stricter than "not exactly #000000" and is what §3.2 actually asks.
            for (step, color) in palette.ramp.enumerated() {
                let hsb = color.hsb
                #expect(hsb.b > 0 && hsb.b < 1, "\(skin.rawValue): ramp step \(step) has brightness \(hsb.b)")
                #expect(hsb.s > 0 && hsb.s < 1, "\(skin.rawValue): ramp step \(step) has saturation \(hsb.s)")
            }
        }
    }

    // MARK: - Family resemblance

    /// **Proves: the seven skins are one set, not seven assets.**
    ///
    /// A shared outline and a shared specular are what make a sprite sheet look
    /// art-directed. The moment someone gives one skin its own "better" ink, the set
    /// starts to look assembled from stock.
    @Test func inkAndGlintAreSharedAcrossSkins() {
        for (skin, palette) in MasterPalette.allPalettes {
            #expect(palette.ink == MasterPalette.ink, "\(skin.rawValue) uses a private ink")
            #expect(palette.glint == MasterPalette.glint, "\(skin.rawValue) uses a private glint")
            #expect(palette.castShadow == MasterPalette.castShadow, "\(skin.rawValue) uses a private cast shadow")
        }

        #expect(
            MasterPalette.castShadow.alpha == MasterPalette.castShadowAlpha,
            "the contact shadow must stay translucent — an opaque one reads as a second sprite"
        )
        #expect(MasterPalette.castShadow.rgb == MasterPalette.ink)
    }

    /// **Proves: every role earns its slot.**
    ///
    /// Ten roles are only worth their complexity if they are ten different colors. Two
    /// rungs collapsing onto each other means a shading pass that does nothing — and it
    /// happens silently, because the sprite still renders.
    ///
    /// The 0.05 separation floor is set by the tightest legitimate pair in the set:
    /// the tuxedo cat's `base` and `rim` sit 0.057 apart, because a charcoal body and a
    /// violet lit edge genuinely live in the same dark neighborhood. Anything closer
    /// than that is a collapse, not a design choice.
    @Test func everyPaletteHasDistinctColors() {
        for (skin, palette) in MasterPalette.allPalettes {
            let roles = palette.allOpaqueRoles

            for i in 0..<roles.count {
                for j in (i + 1)..<roles.count {
                    let a = roles[i], b = roles[j]
                    #expect(
                        a.color != b.color,
                        "\(skin.rawValue): \(a.name) and \(b.name) are the same color (\(a.color.hexString))"
                    )

                    let separation = a.color.distance(to: b.color)
                    #expect(
                        separation >= 0.05,
                        """
                        \(skin.rawValue): \(a.name) \(a.color.hexString) and \(b.name) \(b.color.hexString) \
                        are only \(String(format: "%.3f", separation)) apart — too close to read as \
                        separate roles at 48×48.
                        """
                    )
                }
            }
        }
    }

    // MARK: - Legibility

    /// **Proves: the pet holds up on an unknown wallpaper.**
    ///
    /// RENDERING.md §4 states the requirement as value contrast, because hue
    /// relationships break against a photograph and value relationships mostly don't.
    /// So the assertions are on WCAG relative luminance, not on HSB brightness — which
    /// scores pure blue and pure yellow identically and would pass a sprite that is
    /// invisible in practice.
    ///
    /// **A finding worth recording, since it shaped how this test is written.** The
    /// obvious formulation — *every* palette's `base` and `light` must sit at least
    /// 0.20 luminance from both white and black — is not satisfiable by this skin set,
    /// and shouldn't be. Measured `base` luminances:
    ///
    /// | Skin | L(base) | L(light) |
    /// | --- | --- | --- |
    /// | Orange Calico Neko | 0.302 | 0.707 |
    /// | Violet Octopus | **0.181** | 0.425 |
    ///
    /// The bolded skin is the dark stress case §3.3 names in advance, and it fails a
    /// 0.20-from-black floor on `base` by construction: a deep violet body whose local
    /// color clears that floor is a lilac one. Raising it would delete the skin rather
    /// than fix it. The honest requirement — and the one §4 actually argues for — is
    /// that *the sprite* always presents both a dark value and a light value, so
    /// something on every boundary contrasts no matter the background. That is what is
    /// asserted below, and it is a stronger claim than the naive one because it also
    /// constrains the distance between the rungs.
    ///
    /// (The table was longer when the roster was seven skins; the two dark cases that
    /// most stressed this rule — Tuxedo Black Cat and Cocoa Capybara, both at L 0.088
    /// — went with the roster trim. The floors they justified are still the reason the
    /// thresholds below sit where they do, and are what a re-added dark skin has to
    /// clear.)
    @Test func spritesStayLegibleOnAnyBackground() {
        for (skin, palette) in MasterPalette.allPalettes {
            let baseLuminance = palette.base.relativeLuminance
            let lightLuminance = palette.light.relativeLuminance
            let shadow2Luminance = palette.shadow2.relativeLuminance

            // Against a white document: the body's local color must be clearly darker.
            #expect(
                1.0 - baseLuminance >= 0.20,
                """
                \(skin.rawValue): base \(palette.base.hexString) has luminance \
                \(String(format: "%.3f", baseLuminance)) — too close to white to read on a light background.
                """
            )

            // Against a dark terminal: the lit plane must be clearly brighter. This is
            // the constraint that sets the brightness floor on the dark skins — the
            // violet octopus's base sits at 0.74 brightness rather than near-black for
            // exactly this reason, and it clears the bar with 0.425 against 0.20.
            #expect(
                lightLuminance >= 0.20,
                """
                \(skin.rawValue): light \(palette.light.hexString) has luminance \
                \(String(format: "%.3f", lightLuminance)) — it will disappear on a dark background. \
                Raise the skin's base brightness rather than lowering this threshold; see RENDERING.md §4.
                """
            )

            // And the shading itself has to be readable, not just the extremes: if the
            // lit plane and the ambient occlusion are within 0.20, the volume is flat
            // and the ramp is decorative.
            #expect(
                lightLuminance - shadow2Luminance >= 0.20,
                """
                \(skin.rawValue): only \(String(format: "%.3f", lightLuminance - shadow2Luminance)) \
                luminance between shadow2 and light. The ramp must describe volume.
                """
            )
        }
    }

    /// **Proves: `ink` and `glint` bracket every skin.**
    ///
    /// The outline is the darkest thing in the sprite and the specular is the
    /// brightest — that ordering is what lets §4's outline stack work without knowing
    /// the wallpaper. `shadow2` in particular must not out-black the outline, or the
    /// silhouette stops reading as the outermost edge.
    @Test func inkIsDarkestAndGlintIsBrightest() {
        for (skin, palette) in MasterPalette.allPalettes {
            for (role, color) in palette.allOpaqueRoles where role != "ink" {
                #expect(
                    color.relativeLuminance > palette.ink.relativeLuminance,
                    "\(skin.rawValue): \(role) \(color.hexString) is darker than ink"
                )
            }
            for (role, color) in palette.allOpaqueRoles where role != "glint" {
                #expect(
                    color.relativeLuminance < palette.glint.relativeLuminance,
                    "\(skin.rawValue): \(role) \(color.hexString) is brighter than glint"
                )
            }
            #expect(
                palette.rim.relativeLuminance > palette.ink.relativeLuminance,
                "\(skin.rawValue): the lit rim must be a step *up* from ink or it is not a rim"
            )
        }
    }

    // MARK: - Color conversion

    /// **Proves: hex is a lossless authoring format.**
    /// Palettes are reviewed as hex tables; a lossy round trip would mean the reviewed
    /// value and the rendered value are different colors.
    @Test func hexRoundTrips() {
        let samples: [UInt32] = [0x000000, 0xFFFFFF, 0x241C2B, 0xF7F2E8, 0xE08A46, 0x123456, 0xABCDEF]
        for hex in samples {
            #expect(RGB(hex: hex).hex == hex, "\(String(format: "#%06X", hex)) did not survive the round trip")
        }

        for (_, palette) in MasterPalette.allPalettes {
            for (_, color) in palette.allOpaqueRoles {
                #expect(RGB(hex: color.hex).hex == color.hex)
            }
        }
    }

    /// **Proves: the HSB conversion the ramp rules are stated in is actually correct.**
    /// Every assertion above is measured through `hsb`; if that conversion were wrong,
    /// the whole suite would be self-consistently wrong.
    @Test func hsbRoundTrips() {
        for hue in stride(from: 0.0, to: 360.0, by: 17.0) {
            for saturation in [0.08, 0.34, 0.65, 0.94] {
                for brightness in [0.12, 0.44, 0.72, 0.97] {
                    let color = RGB(h: hue, s: saturation, b: brightness)
                    let result = color.hsb
                    #expect(abs(result.h - hue) < 1e-9, "hue \(hue) → \(result.h)")
                    #expect(abs(result.s - saturation) < 1e-9, "saturation \(saturation) → \(result.s)")
                    #expect(abs(result.b - brightness) < 1e-9, "brightness \(brightness) → \(result.b)")
                }
            }
        }

        // Hue wraps rather than clamping, and achromatic colors report no hue —
        // the two edge cases the ramp arithmetic relies on when it rotates past 0°.
        #expect(RGB(h: 370, s: 0.5, b: 0.5) == RGB(h: 10, s: 0.5, b: 0.5))
        #expect(RGB(h: -20, s: 0.5, b: 0.5) == RGB(h: 340, s: 0.5, b: 0.5))
        #expect(RGB(h: 200, s: 0, b: 0.5).hsb.s == 0)
    }

    // MARK: - Constructor and shim

    /// **Proves: `ramp` is the single source of the rules.**
    /// Each skin's palette must be exactly what the constructor produces from its
    /// base — no hand-touched rungs, because a hand-touched rung is one that no longer
    /// obeys the rules the rest of this suite asserts.
    @Test func palettesComeFromTheRampConstructor() {
        for (skin, palette) in MasterPalette.allPalettes {
            let rebuilt = MasterPalette.ramp(base: palette.base)
            #expect(rebuilt.shadow2 == palette.shadow2, "\(skin.rawValue): shadow2 was hand-tuned off the ramp")
            #expect(rebuilt.shadow1 == palette.shadow1, "\(skin.rawValue): shadow1 was hand-tuned off the ramp")
            #expect(rebuilt.light == palette.light, "\(skin.rawValue): light was hand-tuned off the ramp")
            #expect(rebuilt.base == palette.base)
            #expect(palette.rim == MasterPalette.rim(towardBaseHueOf: palette.base))
        }
    }

    /// **Proves: `PixelArtGenerator` can be repointed without a rewrite.**
    /// The v1 field names keep working during integration; the shim is the seam that
    /// lets the ramp change land before the drawing code is restructured.
    @Test func v1ShimMapsOntoTheNewRamp() {
        let palette = MasterPalette.palette(for: .orangeCat)
        #expect(palette.v1Main == palette.base)
        #expect(palette.v1Dark == palette.shadow1)
        #expect(palette.v1Chest == palette.light)
        #expect(palette.v1Pink == palette.accentA)
        #expect(palette.v1Eye == palette.accentB)
        #expect(palette.v1White == palette.glint)
        #expect(palette.v1Outline == palette.ink)
    }

    /// **Proves: every skin is covered.** A new `PetSkin` case must not fall through
    /// to a default palette — it should be a compile error, and this catches the
    /// version of that mistake where someone adds a `default:` to silence it.
    @Test func everySkinHasItsOwnPalette() {
        let palettes = PetSkin.allCases.map { MasterPalette.palette(for: $0) }
        #expect(palettes.count == PetSkin.allCases.count)

        // Stated against the roster size rather than a literal: the claim is "no two
        // skins share a base", and hard-coding the count means every roster change
        // fails this test for a reason unrelated to what it is testing.
        let bases = Set(palettes.map(\.base))
        #expect(
            bases.count == PetSkin.allCases.count,
            "two skins share a base color, so they are recolors of each other"
        )
    }
}
