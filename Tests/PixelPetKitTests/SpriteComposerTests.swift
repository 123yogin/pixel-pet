import Foundation
import Testing
@testable import PixelPetKit

// Two kinds of test here, deliberately separated.
//
// `SilhouetteTests` works on hand-built grids where every cell is stated in the
// test, because the outline rules are the part a future edit is most likely to
// "simplify" — and a wrong outline is a subtle, whole-app visual regression
// rather than a crash.
//
// `SpriteComposerTests` asserts properties across every (skin, state, frame)
// combination the animation tables can ask for. It cannot say a pose looks right —
// that is what golden images and eyes are for — but it can say no pose is empty, no
// rim is lit from below, and the palette discipline holds everywhere.

@Suite struct SilhouetteTests {

    /// A lone body cell is outlined at the sides and lit on top — and left open
    /// underneath, because that is the ground-contact row.
    @Test func lonelyBodyCellIsLitOnTopAndOpenUnderneath() {
        var grid = SpriteGrid(side: 5)
        grid.set(.base, x: 2, y: 2)

        // `minimumComponentArea: 1` so a one-cell fixture still counts as a body —
        // the speck threshold is exercised separately below.
        let out = grid.silhouetted(minimumComponentArea: 1)

        #expect(out.index(x: 2, y: 1) == .rim, "the cell above the body is the lit edge")
        #expect(out.index(x: 1, y: 2) == .ink)
        #expect(out.index(x: 3, y: 2) == .ink)
        #expect(out.index(x: 2, y: 2) == .base, "the body itself is never overwritten")
        #expect(out.index(x: 2, y: 3) == .transparent, "the ground-contact row must stay open")
    }

    /// docs/RENDERING.md §4 item 4. A dark line under a grounded shape makes it read
    /// as hovering, which is precisely the illusion the contact shadow exists to
    /// prevent — so the two must not fight each other.
    @Test func nothingIsOutlinedBelowTheLowestDrawnRow() {
        var grid = SpriteGrid(side: 8)
        grid.fill(x: 2, y: 2, width: 4, height: 3, index: PaletteIndex.base)

        let out = grid.silhouetted()
        let lowestDrawn = 4
        for x in 0..<out.side {
            for y in (lowestDrawn + 1)..<out.side {
                #expect(
                    out.index(x: x, y: y) == .transparent,
                    "outline at (\(x), \(y)) sits below the feet"
                )
            }
        }
        // The sides and top are still outlined.
        #expect(out.index(x: 1, y: 3) == .ink)
        #expect(out.index(x: 2, y: 1) == .rim)
    }

    /// Orthogonal only. A diagonal-only neighbour picking up an outline would round
    /// off every corner in the art and thicken the silhouette on slopes.
    @Test func diagonalNeighboursDoNotReceiveOutline() {
        var grid = SpriteGrid(side: 5)
        grid.set(.base, x: 2, y: 2)

        let out = grid.silhouetted(minimumComponentArea: 1)
        #expect(out.index(x: 1, y: 1) == .transparent)
        #expect(out.index(x: 3, y: 3) == .transparent)
    }

    /// The rule that keeps the outline one cell thick.
    ///
    /// The ported v1 art draws its own `ink` outline over most of each body. A pass
    /// that ringed *that* as well would produce a two-cell outline — 6 pt at the
    /// shipping size — which is the regression this test exists to catch.
    @Test func edgesTheArtAlreadyOutlinedAreNotOutlinedAgain() {
        var grid = SpriteGrid(side: 5)
        grid.set(.ink, x: 2, y: 2)

        let out = grid.silhouetted(minimumComponentArea: 1)
        #expect(out.index(x: 1, y: 2) == .transparent, "ink already covers this edge")
        #expect(out.index(x: 3, y: 2) == .transparent, "ink already covers this edge")
        #expect(out.index(x: 2, y: 3) == .transparent, "ink already covers this edge")
    }

    /// …but the lit rim still stacks on top of existing ink. The rim is a highlight
    /// sitting *on* the silhouette, not an alternative to it, so an art-drawn ink
    /// edge must still get its lit top.
    @Test func litRimStillStacksOnTopOfArtDrawnInk() {
        var grid = SpriteGrid(side: 5)
        grid.set(.ink, x: 2, y: 2)

        #expect(grid.silhouetted(minimumComponentArea: 1).index(x: 2, y: 1) == .rim)
    }

    /// Clipping, not wrapping. Art drawn flush to an edge loses its outline on that
    /// edge; it must not reappear on the opposite side of the sprite.
    @Test func outlineAtTheGridEdgeClipsRatherThanWraps() {
        var grid = SpriteGrid(side: 4)
        grid.set(.base, x: 0, y: 0)

        let out = grid.silhouetted(minimumComponentArea: 1)
        #expect(out.index(x: 3, y: 0) == .transparent, "wrapped around the x axis")
        #expect(out.index(x: 0, y: 3) == .transparent, "wrapped around the y axis")
        #expect(out.index(x: 1, y: 0) == .ink, "the in-bounds edge is still outlined")
    }

    /// One pass, not a flood fill. Outline cells must not seed further outline
    /// cells, or the silhouette would grow by a ring for every cell in the buffer.
    @Test func outlineDoesNotSeedMoreOutline() {
        var grid = SpriteGrid(side: 7)
        grid.set(.base, x: 3, y: 3)

        let out = grid.silhouetted(minimumComponentArea: 1)
        // Two cells away in every direction must still be empty.
        #expect(out.index(x: 3, y: 1) == .transparent)
        #expect(out.index(x: 3, y: 5) == .transparent)
        #expect(out.index(x: 1, y: 3) == .transparent)
        #expect(out.index(x: 5, y: 3) == .transparent)
    }

    @Test func anEmptyGridStaysEmpty() {
        #expect(SpriteGrid(side: 8).silhouetted().isEmpty)
    }

    // MARK: - The speck threshold

    /// A detached decoration stays bare.
    ///
    /// The octopus's sleepy bubbles are 2×2. Outlined, each became a 12-cell blob
    /// reading as a solid stick-and-ball welded to the mantle instead of two faint
    /// bubbles drifting away — which is what prompted the threshold.
    @Test func detachedSpecksAreNotOutlined() {
        var grid = SpriteGrid(side: 12)
        grid.fill(x: 8, y: 1, width: 2, height: 2, index: PaletteIndex.light)   // 4 cells

        let out = grid.silhouetted()
        #expect(out.index(x: 7, y: 1) == .transparent, "a 4-cell speck was outlined")
        #expect(out.index(x: 8, y: 0) == .transparent)
        // …and the speck itself is untouched.
        #expect(out.index(x: 8, y: 1) == .light)
    }

    /// The body still gets its outline in the same pass — the threshold must not be
    /// all-or-nothing for the grid.
    @Test func aBodyIsOutlinedEvenWhenASpeckIsPresent() {
        var grid = SpriteGrid(side: 12)
        grid.fill(x: 2, y: 5, width: 4, height: 4, index: PaletteIndex.base)    // 16 cells
        grid.fill(x: 9, y: 1, width: 2, height: 2, index: PaletteIndex.light)   // 4 cells

        let out = grid.silhouetted()
        #expect(out.index(x: 1, y: 5) == .ink, "the body lost its outline")
        #expect(out.index(x: 2, y: 4) == .rim, "the body lost its lit top")
        #expect(out.index(x: 8, y: 1) == .transparent, "the speck gained an outline")
    }

    /// Connectivity is four-way, matching the neighbour test. Two blobs touching only
    /// at a corner do not lend each other area — otherwise a speck could be promoted
    /// to a body by sitting diagonally against one.
    @Test func diagonalContactDoesNotMergeComponents() {
        var grid = SpriteGrid(side: 12)
        grid.fill(x: 2, y: 2, width: 3, height: 3, index: PaletteIndex.base)    // 9 cells
        grid.fill(x: 5, y: 5, width: 2, height: 2, index: PaletteIndex.light)   // 4, corner-touching

        let out = grid.silhouetted()
        #expect(out.index(x: 1, y: 2) == .ink, "the 9-cell body should be outlined")
        #expect(out.index(x: 7, y: 5) == .transparent, "the corner-touching speck was promoted")
    }
}

@Suite struct SpriteComposerTests {

    private let composer = SpriteComposer()

    /// Every frame `AnimationLibrary` can ask for, for every skin.
    private var allCombinations: [(skin: PetSkin, state: PetState, frame: Int)] {
        PetSkin.allCases.flatMap { skin in
            PetState.allCases.flatMap { state in
                (0..<8).map { (skin, state, $0) }
            }
        }
    }

    @Test func everyFrameOfEverySkinDrawsSomething() {
        for combo in allCombinations {
            let grid = composer.compose(skin: combo.skin, state: combo.state, frame: combo.frame)
            #expect(
                !grid.isEmpty,
                "\(combo.skin.rawValue)/\(combo.state.rawValue)/f\(combo.frame) composed an empty sprite"
            )
        }
    }

    @Test func gridSideMatchesTheDeferredThirtyTwo() {
        // 96 / 32 = 3.0 pt per cell. A side that does not divide the rendered box
        // into whole points makes adjacent cells different physical sizes, which
        // shimmers as the pet moves (ADR-0003).
        #expect(SpriteComposer.side == 32)
        #expect(96 % SpriteComposer.side == 0)
    }

    /// The rim means "body below me". If a rim cell ever has nothing beneath it the
    /// pet is lit from underneath, which fights both the `light` ramp step and the
    /// contact shadow's flat aspect.
    @Test func everyRimCellHasSomethingBeneathIt() {
        for combo in allCombinations {
            let grid = composer.compose(skin: combo.skin, state: combo.state, frame: combo.frame)
            for y in 0..<grid.side {
                for x in 0..<grid.side where grid.index(x: x, y: y) == .rim {
                    #expect(
                        grid.index(x: x, y: y + 1) != .transparent,
                        "\(combo.skin.rawValue)/\(combo.state.rawValue): rim at (\(x), \(y)) is lit from below"
                    )
                }
            }
        }
    }

    /// Prop indices may only appear in states that actually declare prop colors.
    /// Otherwise a prop cell would resolve to `PropColors.none` and render as a
    /// black smudge somewhere on the body.
    @Test func propCellsOnlyAppearWhereAPropIsDeclared() {
        let propIndices: Set<PaletteIndex> = [.propA, .propB, .propC]
        for combo in allCombinations {
            let grid = composer.compose(skin: combo.skin, state: combo.state, frame: combo.frame)
            let usesProp = grid.cells.contains { propIndices.contains(PaletteIndex(rawValue: $0) ?? .transparent) }
            guard usesProp else { continue }

            let declared = PropColors.forState(combo.state, species: combo.skin.species)
            #expect(
                declared != .none,
                "\(combo.skin.rawValue)/\(combo.state.rawValue) draws a prop but declares no prop colors"
            )
        }
    }

    /// Walking left is the mirror of walking right, so both must occupy the same
    /// number of cells — a mirror that clipped on one side would make the pet
    /// visibly narrower in one direction.
    @Test func walkingLeftAndRightCoverTheSameArea() {
        for skin in PetSkin.allCases {
            for frame in 0..<8 {
                let right = composer.compose(skin: skin, state: .walkingRight, frame: frame)
                let left = composer.compose(skin: skin, state: .walkingLeft, frame: frame)
                let rightDrawn = right.cells.filter { $0 != 0 }.count
                let leftDrawn = left.cells.filter { $0 != 0 }.count
                #expect(
                    rightDrawn == leftDrawn,
                    "\(skin.rawValue) f\(frame): \(rightDrawn) cells right vs \(leftDrawn) left"
                )
            }
        }
    }

    /// The eight-frame walk table drives four art poses, so the gait must complete
    /// exactly one cycle over the sequence rather than two. `frame % 4` here instead
    /// of `frame / 2 % 4` would double the leg speed against the hold table.
    @Test func theEightFrameWalkTableProducesOneGaitCycle() {
        let frames = (0..<8).map { composer.compose(skin: .orangeCat, state: .walkingRight, frame: $0) }

        // Frames pair up: 0-1, 2-3, 4-5, 6-7 share a pose.
        #expect(frames[0] == frames[1])
        #expect(frames[2] == frames[3])
        #expect(frames[4] == frames[5])
        #expect(frames[6] == frames[7])
        // And the four resulting poses are genuinely distinct, so the walk animates.
        #expect(Set([frames[0], frames[2], frames[4], frames[6]].map(\.cells)).count == 4)
    }

    /// Blink is driven by `Cadence`, not by the frame index. v1 tied it to
    /// `frameIndex % 2`, which locks blinking to the breath and reads as a mechanism.
    @Test func blinkIsIndependentOfTheFrameIndex() {
        let open = composer.compose(skin: .orangeCat, state: .idle, frame: 0, blink: false)
        let shut = composer.compose(skin: .orangeCat, state: .idle, frame: 0, blink: true)
        #expect(open != shut, "blink must change the sprite at a fixed frame index")
    }

    /// Poses that reach the extreme columns lose their outline there. That is a
    /// consequence of 32×32 and the reason ADR-0003 exists; this pins the current
    /// count so the regrid can be measured against it and so a *new* pose that
    /// sprawls off the grid shows up as a failure rather than as a silent clip.
    @Test func edgeClippedPosesStayWithinTheKnownBaseline() {
        var clipped = 0
        for combo in allCombinations {
            let grid = composer.compose(skin: combo.skin, state: combo.state, frame: combo.frame)
            guard let box = grid.boundingBox else { continue }
            // The bottom edge is excluded on purpose: the feet are meant to sit flush
            // with the ground, and an outline below them would lift the pet off it.
            if box.minX == 0 || box.minY == 0 || box.maxX == grid.side - 1 { clipped += 1 }
        }
        #expect(clipped == 24, "expected the known 24 sprawled poses, found \(clipped)")
    }

    @Test func footInsetIsMeasurableForEveryRestingPose() {
        // Anything the pet can stand in has to report where its feet are, or it
        // hovers above the ledge it is standing on.
        for skin in PetSkin.allCases {
            for state in [PetState.idle, .sitting, .sleeping, .walkingLeft, .walkingRight] {
                let grid = composer.compose(skin: skin, state: state, frame: 0)
                let inset = grid.footInsetCells
                #expect(inset >= 0 && inset < grid.side, "\(skin.rawValue)/\(state.rawValue) inset \(inset)")
            }
        }
    }
}
