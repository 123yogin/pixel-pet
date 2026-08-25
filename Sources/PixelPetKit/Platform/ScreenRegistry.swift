import AppKit

/// The live display list, cached and change-notified.
///
/// AppKit stops here. Everything above this layer sees `ScreenInfo` values, which
/// is what lets behaviour and physics be tested against a five-monitor rig that
/// does not exist.
@MainActor
public final class ScreenRegistry: @MainActor ScreenSource {

    /// `NSApplication.didChangeScreenParametersNotification` arrives in bursts —
    /// waking a Mac attached to a dock posts it several times in a few hundred
    /// milliseconds as each display negotiates mode, scale, and arrangement
    /// separately. Rebuilding on the first one hands out a snapshot describing a
    /// half-configured desktop, and every intermediate rebuild drags the pet to a
    /// new screen. 300 ms comfortably outlasts an observed burst while staying
    /// under the threshold where a user would notice the pet reacting late.
    private static let coalesceInterval: Duration = .milliseconds(300)

    /// Cached snapshot. `NSScreen.screens` is a bridged system call, and the
    /// physics loop asks for the display list up to 120 times a second; the whole
    /// point of a registry is that it answers from memory and only rebuilds when
    /// the desktop actually changed.
    public private(set) var screens: [ScreenInfo]

    /// Fired after a settled reconfiguration. The app needs this to migrate the pet
    /// when the screen it was standing on is gone — nothing else notices that the
    /// pet's coordinates now map to no display.
    public var onChange: (([ScreenInfo]) -> Void)?

    /// Written once during `init` on the main actor and read once in `deinit`,
    /// which cannot be main-actor isolated. There is no window in which the two
    /// can race.
    private nonisolated(unsafe) var observer: (any NSObjectProtocol)?
    private var coalesceTask: Task<Void, Never>?

    /// Live registry: seeds from `NSScreen` and tracks reconfiguration.
    public init() {
        self.screens = Self.snapshot()
        self.observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Hopping to the main actor rather than asserting isolation costs a
            // turn of the run loop, which is free next to a 300 ms coalesce.
            Task { @MainActor in self?.scheduleRefresh() }
        }
    }

    /// Fixed registry for tests and previews: no observers, no `NSScreen`, no
    /// dependency on what is physically plugged into the machine running the suite.
    public init(fixed screens: [ScreenInfo]) {
        self.screens = screens
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: - Identity

    /// A display identifier that survives a reboot.
    ///
    /// Nothing else about a display does. `NSScreen.screens` **order changes across
    /// reboots** and across sleep/wake, so an index persisted on Monday points at a
    /// different monitor on Tuesday. `localizedName` is worse than useless on the
    /// common two-identical-monitors desk, where both report the same string. Even
    /// the `CGDirectDisplayID` in `ScreenInfo.id` is only stable for the lifetime of
    /// a connection. The display UUID is the only thing that is stable, so it is the
    /// only thing that may be written to disk.
    public nonisolated func persistentID(for screen: ScreenInfo) -> String? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(screen.id)?.takeRetainedValue() else {
            return nil
        }
        return CFUUIDCreateString(nil, uuid) as String
    }

    // MARK: - Refresh

    /// Rebuild now, skipping the coalesce window. For wake handling, where the
    /// caller already knows the desktop settled.
    public func refreshNow() {
        coalesceTask?.cancel()
        coalesceTask = nil
        apply(Self.snapshot())
    }

    private func scheduleRefresh() {
        coalesceTask?.cancel()
        coalesceTask = Task { [weak self] in
            try? await Task.sleep(for: Self.coalesceInterval)
            guard !Task.isCancelled, let self else { return }
            self.coalesceTask = nil
            self.apply(Self.snapshot())
        }
    }

    private func apply(_ new: [ScreenInfo]) {
        // A burst that resolves back to the arrangement we already had is the norm
        // on wake; staying quiet keeps the app from migrating a pet that never
        // lost its footing.
        guard new != screens else { return }
        screens = new
        onChange?(new)
    }

    // MARK: - NSScreen bridging

    private static func snapshot() -> [ScreenInfo] {
        NSScreen.screens.compactMap(info(from:))
    }

    private static func info(from screen: NSScreen) -> ScreenInfo? {
        // The only documented route from NSScreen to a CGDirectDisplayID. A screen
        // without one is mid-disconnect and has no usable geometry, so drop it
        // rather than invent an id.
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return ScreenInfo(
            id: number.uint32Value,
            frame: screen.frame,
            visibleFrame: screen.visibleFrame,
            backingScaleFactor: screen.backingScaleFactor,
            maximumFramesPerSecond: screen.maximumFramesPerSecond
        )
    }
}
