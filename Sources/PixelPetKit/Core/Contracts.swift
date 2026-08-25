import CoreGraphics
import Foundation

// The shared surface every PixelPetKit subsystem codes against.
//
// These exist so that behaviour, physics, and art can be exercised without a
// running app: production wires the AppKit-backed implementations in
// `Platform/`, tests supply fixtures. See docs/ARCHITECTURE.md §5.
//
// Nothing in this file may import AppKit.

// MARK: - Screens

/// A snapshot of one display, in AppKit coordinates (origin bottom-left).
public struct ScreenInfo: Equatable, Sendable {
    /// `CGDirectDisplayID`. Stable for the lifetime of a connection; use the
    /// display UUID for anything that must survive a reboot.
    public let id: UInt32
    public let frame: CGRect
    /// Excludes the menu bar and Dock. This is the pet's floor and bounds.
    public let visibleFrame: CGRect
    public let backingScaleFactor: CGFloat
    public let maximumFramesPerSecond: Int

    public init(
        id: UInt32,
        frame: CGRect,
        visibleFrame: CGRect,
        backingScaleFactor: CGFloat = 2.0,
        maximumFramesPerSecond: Int = 60
    ) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.backingScaleFactor = backingScaleFactor
        self.maximumFramesPerSecond = maximumFramesPerSecond
    }
}

public protocol ScreenSource {
    /// Index order is not meaningful. Never persist a position in this array.
    var screens: [ScreenInfo] { get }
}

// MARK: - Windows

public protocol LedgeSource {
    func currentLedges() -> [WindowLedge]
}

// MARK: - Input

public protocol CursorSource {
    /// AppKit screen coordinates.
    var location: CGPoint { get }
}

// MARK: - Time

/// Injected so behaviour and animation are deterministic under test.
public protocol Clock {
    /// Monotonic seconds. Only differences are meaningful.
    var now: TimeInterval { get }
}

public struct SystemClock: Clock {
    public init() {}
    public var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
}

/// Advances only when a test tells it to.
public final class ManualClock: Clock {
    public private(set) var now: TimeInterval
    public init(start: TimeInterval = 0) { self.now = start }
    public func advance(by seconds: TimeInterval) { now += seconds }
}

// MARK: - Power

/// Everything that can legitimately tell the pet to do less work.
public protocol PowerState {
    /// False when occluded, screen-locked, asleep, or otherwise unseen.
    /// When this is false the caller must do *no* work at all.
    var shouldAnimate: Bool { get }
    /// `NSWorkspace.accessibilityDisplayShouldReduceMotion`.
    var reduceMotion: Bool { get }
    /// The frame-rate range the driver should request right now.
    var preferredFrameRate: ClosedRange<Int> { get }
}

public struct AlwaysOnPowerState: PowerState {
    public init() {}
    public var shouldAnimate: Bool { true }
    public var reduceMotion: Bool { false }
    public var preferredFrameRate: ClosedRange<Int> { 30...120 }
}

// MARK: - Animation values

/// One frame of a sequence and how long it is held.
///
/// Variable holds are the whole point: pixel art cannot ease spatially, so
/// slow-in/slow-out exists *only* as uneven frame durations.
/// See docs/ANIMATION.md §1.
public struct Frame: Equatable, Sendable {
    public let index: Int
    public let holdMS: Int

    public init(index: Int, holdMS: Int) {
        self.index = index
        self.holdMS = holdMS
    }
}

public struct FrameSequence: Equatable, Sendable {
    public let frames: [Frame]
    public let loops: Bool
    /// Where a non-looping sequence hands off. `nil` = the caller decides.
    public let then: PetState?

    public init(frames: [Frame], loops: Bool, then: PetState? = nil) {
        self.frames = frames
        self.loops = loops
        self.then = then
    }

    /// Convenience for a sequence whose holds are listed in order.
    public init(holds: [Int], loops: Bool, then: PetState? = nil) {
        self.init(
            frames: holds.enumerated().map { Frame(index: $0.offset, holdMS: $0.element) },
            loops: loops,
            then: then
        )
    }

    public var totalDurationMS: Int { frames.reduce(0) { $0 + $1.holdMS } }

    /// True when every frame is held for the same duration — the signature of
    /// mechanical-looking animation. Asserted against in tests.
    public var isUniformlyTimed: Bool {
        guard let first = frames.first else { return true }
        return frames.count > 1 && frames.allSatisfy { $0.holdMS == first.holdMS }
    }
}

// MARK: - Gaze

/// Discrete pixel offset applied to the eye layer, plus whether the head-turn
/// pose is engaged. Kept small and hashable so gaze-varied sprites stay cacheable.
public struct GazeOffset: Hashable, Sendable {
    public let dx: Int      // -1, 0, 1
    public let dy: Int      // -1, 0, 1
    public let headTurned: Bool

    public static let centered = GazeOffset(dx: 0, dy: 0, headTurned: false)

    public init(dx: Int, dy: Int, headTurned: Bool = false) {
        self.dx = max(-1, min(1, dx))
        self.dy = max(-1, min(1, dy))
        self.headTurned = headTurned
    }
}
