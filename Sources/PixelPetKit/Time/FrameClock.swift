import Foundation

/// Plays a `FrameSequence` against real elapsed time.
///
/// The clock is driven by accumulated `dt` from the display link, **not** by a
/// tick count. That single choice is what makes the animation run at the same
/// speed on a 60 Hz panel and a 120 Hz one, and what lets it survive a dropped
/// frame without visibly stuttering — a missed tick just makes the next `dt`
/// bigger, and the clock lands in exactly the same place. See docs/ANIMATION.md §2.
///
/// It is a value type on purpose: the owner (a layer, an overlay, the body)
/// keeps its own copy, so nothing can accidentally share a phase. Two pets, or
/// the body and its tail, never sync unless someone asks them to.
public struct FrameClock: Sendable {
    /// Past this much elapsed time in one `advance`, catching up frame by frame
    /// is the wrong answer.
    ///
    /// A `dt` this large does not mean the animation is behind — it means the
    /// app was suspended, the machine slept, or the display link was throttled
    /// while occluded. Fast-forwarding would rip through a dozen frames in one
    /// redraw, which reads as a glitch, and for a long stall it would burn real
    /// CPU replaying frames nobody saw. Snapping to the start of the sequence is
    /// both cheaper and truer: the pet simply begins its idle again.
    /// docs/ANIMATION.md §2 puts the line at ~250 ms.
    public static let catchUpLimit: TimeInterval = 0.25

    public private(set) var sequence: FrameSequence

    /// Position within `sequence.frames` — *not* the sprite frame number.
    /// `Frame.index` is what the renderer wants; the two coincide for sequences
    /// built with `FrameSequence(holds:)` but are free to diverge for a
    /// sequence that reuses a sprite frame at two points in the cycle.
    private var cursor: Int
    private var timeInFrame: TimeInterval
    private var stopped: Bool

    public init(_ sequence: FrameSequence) {
        self.sequence = sequence
        self.cursor = 0
        self.timeInFrame = 0
        // An empty sequence has nothing to play, so it is over before it starts.
        self.stopped = sequence.frames.isEmpty
    }

    /// The sprite frame the renderer should draw right now.
    public var currentFrame: Int {
        guard sequence.frames.indices.contains(cursor) else { return 0 }
        return sequence.frames[cursor].index
    }

    /// True once a non-looping sequence has held its last frame for its full
    /// duration. Always false while a looping sequence is running — a loop has
    /// no end to report.
    public var isFinished: Bool { !sequence.loops && stopped }

    /// Where the caller should go now that the sequence is over. `nil` while the
    /// sequence is still playing, and `nil` when the sequence declines to say —
    /// `FrameSequence.then == nil` means "the caller decides".
    public var handoff: PetState? { isFinished ? sequence.then : nil }

    /// Swap in a new sequence and start it from the top.
    public mutating func restart(_ sequence: FrameSequence) {
        self.sequence = sequence
        self.cursor = 0
        self.timeInFrame = 0
        self.stopped = sequence.frames.isEmpty
    }

    /// Replay the current sequence from the top. Used for the sequences the
    /// behaviour layer repeats a random number of times — groom runs 2–3 times
    /// (docs/ANIMATION.md §3) and that count belongs to behaviour, not here.
    public mutating func restart() {
        restart(sequence)
    }

    /// Advance by real elapsed seconds. Returns the sprite frame index to draw.
    @discardableResult
    public mutating func advance(by dt: TimeInterval) -> Int {
        guard !sequence.frames.isEmpty else { return 0 }
        // A non-positive dt is either a duplicate callback or a clock that went
        // backwards. Neither is a reason to move the animation.
        guard dt > 0 else { return currentFrame }

        if dt > Self.catchUpLimit {
            cursor = 0
            timeInFrame = 0
            stopped = false
            return currentFrame
        }

        guard !stopped else { return currentFrame }

        timeInFrame += dt

        // Multi-frame catch-up. One 30 Hz tick (33 ms) already spans most of a
        // 40 ms dust-puff frame, and a hitched 200 ms tick spans five of them,
        // so stepping only one frame per call would make effects run slow
        // exactly when the machine is busy — the worst possible time to also
        // look wrong.
        while timeInFrame >= holdSeconds(at: cursor) {
            timeInFrame -= holdSeconds(at: cursor)

            if cursor + 1 < sequence.frames.count {
                cursor += 1
            } else if sequence.loops {
                cursor = 0
            } else {
                // Non-looping sequences rest on their last frame. The caller
                // reads `isFinished` / `handoff` and decides what comes next;
                // the clock never changes state on its own.
                stopped = true
                timeInFrame = 0
                break
            }
        }

        return currentFrame
    }

    /// Holds are authored in whole milliseconds. The `max(1,)` is a guard, not a
    /// policy: a zero or negative hold would spin the catch-up loop forever, and
    /// a data typo should cost one wrong frame, not a hang.
    private func holdSeconds(at index: Int) -> TimeInterval {
        guard sequence.frames.indices.contains(index) else { return .greatestFiniteMagnitude }
        return TimeInterval(max(1, sequence.frames[index].holdMS)) / 1000
    }
}
