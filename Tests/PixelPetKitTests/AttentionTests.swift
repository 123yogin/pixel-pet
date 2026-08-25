import CoreGraphics
import Foundation
import Testing
@testable import PixelPetKit

// docs/BEHAVIOR.md §2. The latency test below is the only behavioural guarantee
// in the app with a number attached, which is exactly why it gets a test: gaze
// latency is the kind of thing that rots into a timer one refactor at a time
// and nobody notices until the pet stops feeling alive.

private let petCenter = CGPoint(x: 500, y: 500)
/// 120 Hz — the fastest display the pet can be asked to keep up with, and so the
/// tick the budget has to be met in.
private let tick: TimeInterval = 1.0 / 120.0

@Test func gazeRespondsWithin100ms() {
    let clock = ManualClock()
    var attention = Attention(clock: clock)

    // Settle with the cursor dead ahead.
    _ = attention.update(cursor: CGPoint(x: 700, y: 500), petCenter: petCenter, state: .idle, dt: tick)
    clock.advance(by: tick)
    let settled = attention.update(cursor: CGPoint(x: 700, y: 500), petCenter: petCenter, state: .idle, dt: tick)

    // Then jump it behind and above the pet — a look that has to change.
    let jumped = CGPoint(x: 260, y: 760)
    var ticks = 0
    var elapsed: TimeInterval = 0
    var changed = false

    while ticks < 12 {
        clock.advance(by: tick)
        elapsed += tick
        ticks += 1
        if attention.update(cursor: jumped, petCenter: petCenter, state: .idle, dt: tick) != settled {
            changed = true
            break
        }
    }

    #expect(changed, "gaze never reacted — contingency is gone and with it the illusion")
    // Contingency breaks down past ~140 ms; the budget is set inside that at 100 ms.
    #expect(elapsed < Attention.latencyBudget)
    #expect(Attention.latencyBudget < Attention.contingencyBreakdown)
    // Measurable in production too, not just from the outside.
    #expect(attention.lastGazeChangeTime - attention.lastCursorMoveTime < Attention.latencyBudget)
}

@Test func gazeIsNotSmoothedThroughASpring() {
    let clock = ManualClock()
    var attention = Attention(clock: clock)
    _ = attention.update(cursor: petCenter, petCenter: petCenter, state: .idle, dt: tick)

    // Eyes snap, bodies ease: one tick reaches the full diagonal offset, with
    // none of the intermediate a spring would have produced. 30° up and ahead —
    // inside the head-turn threshold, so this is the eyes doing all of it.
    let offset = attention.update(
        cursor: CGPoint(x: petCenter.x + 173, y: petCenter.y + 100),
        petCenter: petCenter,
        state: .idle,
        dt: tick
    )
    #expect(offset.dx == 1)
    #expect(offset.dy == 1)
    #expect(offset.headTurned == false)
}

@Test func sleepingDoesNotTrackAndAsksToBeStartledInstead() {
    let clock = ManualClock()
    var attention = Attention(clock: clock)

    _ = attention.update(cursor: CGPoint(x: 900, y: 500), petCenter: petCenter, state: .sleeping, dt: tick)
    // Cursor moves, but a long way off: the pet sleeps on.
    let far = attention.update(cursor: CGPoint(x: 880, y: 500), petCenter: petCenter, state: .sleeping, dt: tick)
    #expect(far == .centered, "a sleeping animal that follows you with its eyes is a horror-film beat")
    let startledByDistantCursor = attention.takeWakeStartle()
    #expect(startledByDistantCursor == false)

    // Within ~120 pt it wakes instead of watching.
    let near = attention.update(cursor: CGPoint(x: 560, y: 500), petCenter: petCenter, state: .sleeping, dt: tick)
    #expect(near == .centered)
    let startled = attention.takeWakeStartle()
    let startledTwice = attention.takeWakeStartle()
    #expect(startled)
    #expect(startledTwice == false, "the startle should be consumed once")
}

@Test func draggedAndFallingDoNotTrack() {
    let clock = ManualClock()
    var attention = Attention(clock: clock)

    for state in [PetState.dragged, .falling] {
        _ = attention.update(cursor: CGPoint(x: 900, y: 900), petCenter: petCenter, state: state, dt: tick)
        let offset = attention.update(cursor: CGPoint(x: 100, y: 100), petCenter: petCenter, state: state, dt: tick)
        #expect(offset == .centered, "\(state) tracked the cursor; the pet has other concerns")
    }
}

@Test func walkingLooksInTheDirectionOfTravel() {
    let clock = ManualClock()
    var attention = Attention(clock: clock)

    // Cursor behind, but the pet is going the other way and looks where it goes.
    _ = attention.update(cursor: CGPoint(x: 100, y: 500), petCenter: petCenter, state: .walkingRight, dt: tick)
    let right = attention.update(cursor: CGPoint(x: 90, y: 500), petCenter: petCenter, state: .walkingRight, dt: tick)
    #expect(right == GazeOffset(dx: 1, dy: 0))

    let left = attention.update(cursor: CGPoint(x: 900, y: 500), petCenter: petCenter, state: .walkingLeft, dt: tick)
    #expect(left == GazeOffset(dx: -1, dy: 0))
}

@Test func headTurnEngagesPastThirtyFiveDegrees() {
    let clock = ManualClock()
    var attention = Attention(clock: clock)

    func look(atDegrees degrees: CGFloat) -> GazeOffset {
        let radians = degrees * .pi / 180
        let cursor = CGPoint(
            x: petCenter.x + cos(radians) * 200,
            y: petCenter.y + sin(radians) * 200
        )
        return attention.update(cursor: cursor, petCenter: petCenter, state: .idle, dt: tick)
    }

    // The pet faces +x by default, so these angles are straight off its nose.
    _ = look(atDegrees: 0)
    #expect(look(atDegrees: 0).headTurned == false)
    #expect(look(atDegrees: 30).headTurned == false)
    #expect(look(atDegrees: 50).headTurned, "eyes alone can't sell 50° off-axis")

    // Right behind it: the head can only cover so much, so the eyes take the
    // rest — a look back over the shoulder.
    let behind = look(atDegrees: 175)
    #expect(behind.headTurned)
    #expect(behind.dx == -1)

    // Just past the threshold the head does all the work and the eyes re-centre
    // relative to the new pose.
    #expect(look(atDegrees: 45).dx == 0)
}

@Test func gazeDriftsAfterEightSecondsOfCursorStillness() {
    let clock = ManualClock()
    var attention = Attention(clock: clock)
    let parked = CGPoint(x: 900, y: 500)

    _ = attention.update(cursor: parked, petCenter: petCenter, state: .idle, dt: tick)
    let locked = attention.update(cursor: parked, petCenter: petCenter, state: .idle, dt: tick)
    #expect(locked == GazeOffset(dx: 1, dy: 0))

    // Seven seconds of stillness: still watching.
    for _ in 0..<70 {
        clock.advance(by: 0.1)
        _ = attention.update(cursor: parked, petCenter: petCenter, state: .idle, dt: 0.1)
    }
    #expect(attention.isDrifting == false)
    #expect(attention.offset == locked)

    // Past eight, the eyes wander. Constant staring is unnerving; looking away
    // and back is what makes it read as attention rather than as a lock.
    var wandered = false
    for _ in 0..<300 {
        clock.advance(by: 0.1)
        if attention.update(cursor: parked, petCenter: petCenter, state: .idle, dt: 0.1) != locked {
            wandered = true
        }
    }
    #expect(attention.isDrifting)
    #expect(wandered, "the pet stared without blinking for half a minute")

    // …and comes straight back the moment the cursor moves.
    clock.advance(by: tick)
    let returned = attention.update(
        cursor: CGPoint(x: parked.x + 40, y: parked.y), petCenter: petCenter, state: .idle, dt: tick
    )
    #expect(attention.isDrifting == false)
    #expect(returned == GazeOffset(dx: 1, dy: 0))
}

@Test func aCursorOnTopOfThePetLeavesTheEyesAlone() {
    let clock = ManualClock()
    var attention = Attention(clock: clock)
    _ = attention.update(cursor: petCenter, petCenter: petCenter, state: .sitting, dt: tick)
    // No direction to look in, so no jitter between neighbouring offsets.
    let offset = attention.update(
        cursor: CGPoint(x: petCenter.x + 2, y: petCenter.y), petCenter: petCenter, state: .sitting, dt: tick
    )
    #expect(offset == .centered)
}
