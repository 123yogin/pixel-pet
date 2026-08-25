import AppKit

/// Where ledges come from, without ever asking the user for anything.
///
/// **The permission constraint, stated once so it can't be eroded by accident:**
/// the only window keys this file reads are `kCGWindowBounds`, `kCGWindowNumber`,
/// `kCGWindowLayer`, `kCGWindowOwnerPID` and `kCGWindowAlpha`. Those require **no
/// permission at all**. `kCGWindowName` — the window *title* — triggers Screen
/// Recording as of macOS 14, so we never ask for it, and nothing here may ever
/// start. Same for the two obvious "improvements": `AXObserver` would give instant
/// perch tracking for the price of a prompt reading *"Pixel Pet wants to control
/// your computer using accessibility features"*, and `SCShareableContent` would
/// give bounds for the price of Screen Recording. Requesting nothing is the moat —
/// see docs/adr/0005 — and it is far easier to keep than to regain.
///
/// ## What this replaces
///
/// v1 asked WindowServer for a dictionary describing *every* on-screen window,
/// three times a second, forever — including while the pet was asleep and the
/// screen was off, and including while the pet was standing on the desktop floor
/// where no window can possibly matter. The cost was constant and the latency was
/// still 350 ms, which is exactly the number a user feels when they drag a window
/// and the pet lags behind.
///
/// v2 splits the problem in two (docs/PLATFORM.md §6):
///
/// - **Not perched → no polling at all.** The desktop floor doesn't move.
/// - **The world changing** (apps launching, quitting, activating, Spaces
///   switching) triggers a full re-enumeration from a *notification*, not a clock.
/// - **Perched → poll the one window** the pet is standing on, decimated off the
///   display link. Lower latency than v1, a fraction of the allocations, and it
///   stops automatically when the display link suspends itself.
@MainActor
public final class WindowObserver: @MainActor LedgeSource {

    /// Every sixth display-link tick: ~20 Hz on a 120 Hz display, ~10 Hz on 60 Hz.
    /// Deriving the rate from the link rather than from a timer is deliberate —
    /// under any condition that slows the link (idle throttling, low power, thermal,
    /// occlusion) the poll slows or stops with it, with no second thing to remember
    /// to switch off.
    private static let ticksPerSample = 6

    /// Minimum believable perch, matching `WindowLedgeFinder`. Duplicated rather
    /// than shared because the single-window path can't reuse a whole-list filter.
    /// `nonisolated`: read from the background enumeration as well as the main-thread
    /// perch poll. They are constants, so sharing them across both is safe.
    private nonisolated static let minimumWidth: CGFloat = 90
    private nonisolated static let minimumHeight: CGFloat = 50
    private nonisolated static let minimumAlpha: Double = 0.15

    /// Full enumeration. Runs off the main thread, so it must not touch
    /// main-thread-only state — which is why the screen layout is passed *in* rather
    /// than read from `NSScreen` inside it.
    private let finder: @Sendable ([ScreenInfo]) -> [WindowLedge]

    /// Displays, for the Quartz→AppKit flip on the single-window path. The one
    /// conversion in the codebase lives in `Geometry`; this file supplies it a
    /// screen list and does no coordinate arithmetic of its own.
    private let screens: @MainActor () -> [ScreenInfo]

    /// One window by id — the decimated perch poll.
    ///
    /// Injectable for the same reason `finder` is, and it was not, which made the
    /// perch poll a hole straight through the seam: with a fixture list installed the
    /// poll still asked the real window server about a window number that only existed
    /// in the fixture, got `nil`, concluded the window had closed, and dropped the pet
    /// off a ledge it had just landed on — six ticks after landing, every time. In
    /// production it worked, which is exactly why it survived.
    private let singleWindow: @Sendable (Int, [ScreenInfo]) -> WindowLedge?

    /// The last good sample. Reads answer from here, always, immediately.
    private var ledges: [WindowLedge] = []

    private var perchedWindowNumber: Int?
    private var tickCount = 0

    /// Serial and `.utility`: enumeration is background work whose result is stale
    /// the moment it lands anyway, so it has no business competing with rendering.
    private let queue = DispatchQueue(label: "com.pixelpet.window-observer", qos: .utility)
    private var enumerationInFlight = false
    private var enumerationPending = false

    public var onLedgesChanged: (([WindowLedge]) -> Void)?

    private nonisolated(unsafe) var observers: [any NSObjectProtocol] = []

    public init(
        finder: @escaping @Sendable ([ScreenInfo]) -> [WindowLedge] = { WindowLedgeFinder.currentLedges(screens: $0) },
        screens: @escaping @MainActor () -> [ScreenInfo] = { WindowObserver.liveScreens() },
        singleWindow: @escaping @Sendable (Int, [ScreenInfo]) -> WindowLedge? = { WindowObserver.ledge(forWindowNumber: $0, screens: $1) },
        observeWorkspace: Bool = true
    ) {
        self.finder = finder
        self.screens = screens
        self.singleWindow = singleWindow

        // The first enumeration is synchronous, deliberately and unconditionally.
        //
        // `refresh()` is async, so relying on it here left a window at launch — a few
        // milliseconds, but several frames — in which the observer reported *no*
        // ledges and the pet fell straight through any window under it. And when
        // `observeWorkspace` was false this `guard` skipped the initial refresh
        // entirely, so a caller that only wanted to opt out of workspace notifications
        // silently got an observer that never reported a single window. That is the
        // shape of bug `PerchingTests` exists to catch, and it caught this one.
        //
        // One `CGWindowListCopyWindowInfo` on the main thread at startup costs a few
        // milliseconds, once, before the first frame is drawn.
        ledges = finder(screens())

        guard observeWorkspace else { return }
        installObservers()
    }

    deinit {
        let center = NSWorkspace.shared.notificationCenter
        for token in observers { center.removeObserver(token) }
    }

    // MARK: - Reading

    /// The cached snapshot. Never a fetch: this is called from inside the frame and
    /// a synchronous round trip to WindowServer there would show up as a dropped
    /// frame, which is far more visible than a ledge that is one sample out of date.
    public func currentLedges() -> [WindowLedge] { ledges }

    // MARK: - Perch

    /// Tell the observer which window the pet is standing on. `nil` — the pet is on
    /// the desktop floor, or falling — switches polling off entirely.
    public func setPerched(windowNumber: Int?) {
        guard perchedWindowNumber != windowNumber else { return }
        perchedWindowNumber = windowNumber
        // Restart the decimation count so a fresh perch samples promptly instead of
        // inheriting up to five ticks of another window's phase.
        tickCount = 0
    }

    // MARK: - The tick

    /// Called from the display link. Decimation happens here rather than at the call
    /// site so there is exactly one place that knows the sample rate.
    public func tick() {
        // Rule one: not perched, no polling. Nothing else in this class runs on a
        // clock, so this branch is the whole idle cost of window observation.
        guard perchedWindowNumber != nil else { return }

        tickCount += 1
        guard tickCount % Self.ticksPerSample == 0 else { return }
        samplePerchedWindow()
    }

    /// One window, by id. `CGWindowListCreateDescriptionFromArray` asks WindowServer
    /// about exactly the window we care about instead of asking it to describe the
    /// desktop; this is the difference between a poll we can afford at 20 Hz and one
    /// we couldn't afford at 3 Hz.
    private func samplePerchedWindow() {
        guard let number = perchedWindowNumber else { return }

        guard let updated = singleWindow(number, screens()) else {
            // The window closed, minimised, or dropped below the size we consider a
            // perch. Stop polling a window that no longer exists, drop it from the
            // snapshot so the physics finds the floor, and re-read the world.
            perchedWindowNumber = nil
            let remaining = ledges.filter { $0.windowNumber != number }
            publish(remaining)
            refresh()
            return
        }

        guard let index = ledges.firstIndex(where: { $0.windowNumber == number }) else {
            publish(ledges + [updated])
            return
        }
        guard ledges[index] != updated else { return }

        var next = ledges
        next[index] = updated
        publish(next)
    }

    // MARK: - Full enumeration

    /// Re-read every window. Triggered by events, never by a clock.
    public func refresh() {
        // A serial queue would run these back to back anyway; collapsing them means
        // a burst of six app-activation notifications costs one enumeration and one
        // stale-by-milliseconds result, not six.
        guard !enumerationInFlight else {
            enumerationPending = true
            return
        }
        enumerationInFlight = true

        let finder = self.finder
        // Snapshot the displays here, on the main thread, and hand them to the
        // background enumeration. `NSScreen` is main-thread-only and the flip needs a
        // layout, so this is the one safe order.
        let layout = screens()
        queue.async { [weak self] in
            let result = finder(layout)
            Task { @MainActor in
                guard let self else { return }
                self.enumerationInFlight = false
                self.publish(result)
                if self.enumerationPending {
                    self.enumerationPending = false
                    self.refresh()
                }
            }
        }
    }

    private func installObservers() {
        let center = NSWorkspace.shared.notificationCenter
        // The four events that actually change the set of windows on screen. A
        // window being *dragged* is not among them — that's what the perched poll is
        // for, and it only matters for the one window the pet is standing on.
        let names: [Notification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification
        ]

        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
            observers.append(token)
        }
    }

    private func publish(_ new: [WindowLedge]) {
        guard new != ledges else { return }
        ledges = new
        onLedgesChanged?(new)
    }

    // MARK: - Quartz

    /// The permission-free key set, and nothing else. Adding `kCGWindowName` here
    /// would cost the app its "requests nothing" claim for a string we have no use
    /// for.
    /// `nonisolated` and `public`: it is pure over its arguments — it takes the screen
    /// layout in rather than reading `NSScreen` — so it is safe off the main thread,
    /// which is where the enumeration queue calls it from.
    public nonisolated static func ledge(forWindowNumber number: Int, screens: [ScreenInfo]) -> WindowLedge? {
        guard let raw = CGWindowListCreateDescriptionFromArray([UInt32(number)] as CFArray),
              let entries = raw as? [[String: AnyObject]],
              let entry = entries.first else { return nil }

        // A window that changed layer (moved to a floating level) or faded out is no
        // longer something to stand on, same as if it had closed.
        if let layer = entry[kCGWindowLayer as String] as? Int, layer != 0 { return nil }
        if let alpha = entry[kCGWindowAlpha as String] as? Double, alpha < minimumAlpha { return nil }

        guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: boundsDict),
              bounds.width >= minimumWidth,
              bounds.height >= minimumHeight else { return nil }

        return WindowLedge(
            windowNumber: number,
            minX: bounds.minX,
            maxX: bounds.maxX,
            // Quartz measures y downward from the menu-bar screen's top edge; a ledge
            // is a line, so the flip takes no height. `Geometry` owns this conversion
            // precisely so no second, subtly-wrong copy of it appears in a file like
            // this one.
            y: Geometry.appKitY(fromQuartzY: bounds.minY, screens: screens)
        )
    }

    /// Minimal `NSScreen` bridge for the flip reference. Only `frame` is read, so
    /// the rest of `ScreenInfo` is filled with values the flip cannot observe;
    /// callers that need real display metadata pass a `ScreenRegistry` snapshot in.
    public static func liveScreens() -> [ScreenInfo] {
        NSScreen.screens.map { screen in
            ScreenInfo(
                id: (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0,
                frame: screen.frame,
                visibleFrame: screen.visibleFrame,
                backingScaleFactor: screen.backingScaleFactor,
                maximumFramesPerSecond: screen.maximumFramesPerSecond
            )
        }
    }
}
