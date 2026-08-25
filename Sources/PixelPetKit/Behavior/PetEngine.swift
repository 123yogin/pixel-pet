import AppKit
import Combine

@MainActor
public final class PetEngine: ObservableObject {
    @Published public var state: PetState = .idle
    @Published public var skin: PetSkin = .orangeCat {
        didSet {
            guard skin != oldValue else { return }
            defaults.set(skin.rawValue, forKey: PetEngine.skinDefaultsKey)
        }
    }
    @Published public var frameIndex: Int = 0

    @Published public var position: CGPoint = .zero
    @Published public var petSize: CGFloat = 96.0
    @Published public var showHeartParticle: Bool = false

    /// When on, gravity is off and wherever the pet was last put becomes its floor.
    ///
    /// Not "freeze": the pet still wanders left and right along that height, sits,
    /// grooms and sleeps. Only the *vertical* is pinned. A pet that cannot move at all
    /// is a sticker, and the point of the mode is to choose where it lives, not to
    /// switch it off.
    ///
    /// Mutually exclusive with `perchOnWindows` in practice — landing on a window edge
    /// requires something to pull the pet down onto it — so the menu greys the perch
    /// item out while this is on rather than offering two settings that quietly
    /// cancel each other.
    @Published public var staysWherePut: Bool = false {
        didSet {
            guard staysWherePut != oldValue else { return }
            defaults.set(staysWherePut, forKey: PetEngine.stayPutDefaultsKey)
            if staysWherePut {
                // Adopt wherever it is right now as the new floor.
                anchorToCurrentPosition()
            } else {
                // Gravity is back: let it fall from wherever it was floating.
                windows.refresh()
            }
        }
    }

    /// Feet height the pet is pinned to while `staysWherePut` is on.
    ///
    /// Stored as the **feet** level rather than as the sprite's origin, because the
    /// foot inset differs per pose: a sleeping curl and a stretch have different
    /// amounts of empty canvas below them. Anchoring the origin would make the pet
    /// visibly rise and sink as it changed pose; anchoring the feet keeps them on the
    /// invisible line.
    private var anchorFeetY: CGFloat?

    /// When on, the pet treats the top edge of any window as solid ground.
    @Published public var perchOnWindows: Bool = true {
        didSet {
            guard perchOnWindows != oldValue else { return }
            defaults.set(perchOnWindows, forKey: PetEngine.perchDefaultsKey)
            windows.refresh()
        }
    }

    /// True while the eyes are shut. Driven by `BlinkCadence` on its own randomized
    /// clock, not by `frameIndex` — v1 blinked on `frameIndex % 2`, which locks
    /// blinking to the breath cycle and reads as a mechanism rather than a creature.
    @Published public var isBlinking: Bool = false

    /// Where the pet has decided to walk to, in window-origin x. `nil` means it is
    /// staying put. Internal so the wander tests can read the intent without waiting
    /// out the physics tick; nothing outside the engine writes it.
    private(set) var targetPositionX: CGFloat? = nil

    // MARK: Clocks
    //
    // v1 ran four `Timer`s — 0.15 s for frames, 0.03 s for physics, 0.35 s for the
    // window list, and a fresh random 8–16 s one for idle breaks. They drifted
    // against each other, none could be suspended coherently, and the 0.03 s one
    // beat against every refresh rate that is not 33⅓ Hz. There is now one tick
    // (`tick(dt:)`) with decimated consumers. ARCHITECTURE.md §3.

    private var frameClock = FrameClock(AnimationLibrary.sequence(for: .idle, species: .cat))
    /// The state `frameClock` is currently sequencing, so a state change can restart it.
    private var sequencedState: PetState = .idle
    private var blink = BlinkCadence(seed: 0x9E3779B97F4A7C15)

    /// Seconds until the next idle break, counted down in accumulated `dt`.
    private var untilIdleBreak: TimeInterval = Double.random(in: 8...16)

    // MARK: Physics

    private var velocity = CGVector(dx: 0, dy: 0)

    /// Points per second, squared.
    ///
    /// v1 added `1.8` to a velocity measured in points-per-tick on a 0.03 s timer,
    /// which is the same acceleration expressed in units that only hold at exactly
    /// 33⅓ Hz: `1.8 / 0.03² ≈ 2000`. Stated in real units, the fall looks identical
    /// on a 60 Hz panel and a 120 Hz one — which was the entire point of moving off
    /// the timer.
    private static let gravity: CGFloat = 2000

    /// Points per second. v1's `3.5` per 0.03 s tick is `3.5 / 0.03 ≈ 117`.
    private static let walkSpeed: CGFloat = 117

    /// The longest `dt` the engine will integrate in one go.
    ///
    /// After a sleep, a display reconfiguration, or a stalled main thread, `dt` can
    /// arrive as whole seconds. Integrating that literally teleports the pet through
    /// the floor and any ledge in between. Clamping means the pet resumes from where
    /// it was rather than from where it would have fallen to, which is both safer and
    /// what a viewer expects after waking a Mac.
    private static let maxStep: TimeInterval = 1.0 / 20

    // MARK: Subsystems
    //
    // v1 did all of this inline: its own coordinate flip, its own `support()`, its own
    // Euler integration, and a 0.35 s timer polling the whole window list. Each of
    // those now lives in a tested type, and the `ledgeProvider` seam that had zero
    // users for a year is gone — `WindowObserver` is the injection point now, and it
    // takes both its finder and its screen source as parameters.

    /// Perching math. Pure over its arguments; 13 tests.
    private let resolver = LedgeResolver()

    /// Fixed-step accumulator. The 1/120 s step is what makes a fall identical on
    /// every refresh rate *by construction* rather than by careful integration.
    private var integrator = Integrator()

    /// Display layout, with hot-plug handling.
    private let screenRegistry: ScreenRegistry

    /// Window list. Event-driven, plus a decimated poll of only the one window the
    /// pet is standing on.
    private let windows: WindowObserver

    /// The perched ledge as of the last sample, so a window that moves can carry the
    /// pet with it (`LedgeResolver.carried`).
    private var perchedLedge: WindowLedge?

    /// Called when the pet is clicked. Same reasoning as `onLanded`.
    public var onPetted: (() -> Void)?

    /// Called when the feet touch down. The app shell wires this to `SoundBoard`;
    /// the library cannot, because sound is AppKit and this is not the app target.
    /// v1 called `NSSound.beep()` here — the system *alert* sound, which means "you
    /// did something wrong" and is the wrong semantics for a cat landing.
    public var onLanded: (() -> Void)?

    private static let skinDefaultsKey = "PetSkin"
    private static let perchDefaultsKey = "PerchOnWindows"
    private static let stayPutDefaultsKey = "StaysWherePut"

    private let defaults: UserDefaults

    /// - Parameters:
    ///   - windows: where ledges come from. Injectable so the perching physics can be
    ///     exercised against a known desktop layout — which is the point ADR-0007 was
    ///     written to make. v1 had a `ledgeProvider` closure for exactly this and it
    ///     went unused for a year because nothing could import the module; this
    ///     replaces it with a seam that has real callers in `PerchingTests`.
    ///   - screens: the display layout. `ScreenRegistry(fixed:)` gives tests a
    ///     multi-display desktop without one attached.
    ///   - defaults: where preferences live. Injectable because reading
    ///     `UserDefaults.standard` from a library type makes every test share one
    ///     mutable global: a test that switched `staysWherePut` on left *every
    ///     subsequent* engine in the process with gravity disabled, and silently
    ///     changed the developer's own running copy of the app too. ARCHITECTURE.md §2
    ///     asks for this seam by name.
    public init(
        windows: WindowObserver = WindowObserver(),
        screens: ScreenRegistry = ScreenRegistry(),
        defaults: UserDefaults = .standard
    ) {
        self.windows = windows
        self.screenRegistry = screens
        self.defaults = defaults

        // Assigned after `defaults` exists rather than as property initialisers, which
        // could not see it. The `didSet` writes the same value straight back, which is
        // harmless and keeps the read and write paths in one place each.
        self.skin = Self.savedSkin(from: defaults)
        self.perchOnWindows = Self.savedPerchSetting(from: defaults)
        self.staysWherePut = defaults.bool(forKey: Self.stayPutDefaultsKey)
        setupInitialPosition()
        frameClock.restart(AnimationLibrary.sequence(for: state, species: skin.species))

        // A window the pet is standing on that moves should carry it, and one that
        // closes should drop it. Both arrive here.
        windows.onLedgesChanged = { [weak self] ledges in
            self?.ledgesDidChange(ledges)
        }
    }

    /// Carry the pet along with the window it is perched on.
    ///
    /// v1 did this inside its ledge timer by diffing window origins by hand. The
    /// arithmetic — including clamping the pet so its foot centre stays over the
    /// window's *new* bounds, rather than leaving it dangling in space — is
    /// `LedgeResolver.carried`, which has tests for the cases v1 got wrong.
    private func ledgesDidChange(_ ledges: [WindowLedge]) {
        guard state != .dragged,
              let before = perchedLedge,
              let after = ledges.first(where: { $0.windowNumber == before.windowNumber })
        else {
            perchedLedge = perchedLedge.flatMap { previous in
                ledges.first { $0.windowNumber == previous.windowNumber }
            }
            return
        }

        var carried = currentBody
        carried = resolver.carried(body: carried, from: before, to: after, petSize: petSize)
        if carried.position != position {
            position = carried.position
            // Travel orders were relative to the old spot, so drop them.
            targetPositionX = nil
        }
        perchedLedge = after
    }

    private static func savedSkin(from defaults: UserDefaults) -> PetSkin {
        guard let raw = defaults.string(forKey: skinDefaultsKey),
              let saved = PetSkin(rawValue: raw) else { return .orangeCat }
        return saved
    }

    /// Perching defaults to *on*, so an absent key is not the same as `false`.
    private static func savedPerchSetting(from defaults: UserDefaults) -> Bool {
        guard defaults.object(forKey: perchDefaultsKey) != nil else { return true }
        return defaults.bool(forKey: perchDefaultsKey)
    }

    public func setupInitialPosition() {
        // The registry, not `NSScreen.main`: main is wherever the key window is, which
        // changes as the user clicks between displays and has nothing to do with where
        // the pet should appear.
        guard let screen = screenRegistry.screens.first(where: { $0.frame.origin == .zero })
            ?? screenRegistry.screens.first else { return }
        let screenFrame = screen.visibleFrame
        let initialX = screenFrame.minX + (screenFrame.width - petSize) / 2
        self.position = CGPoint(x: initialX, y: screenFrame.minY - footInset)
    }

    // MARK: - Standing on things

    /// Empty space below the sprite's feet, so a surface height can be turned into a
    /// window origin that puts those feet exactly on the surface.
    ///
    /// Measured from the *current* pose, not from `.idle` as v1 did. A sleeping cat
    /// is a low curl and a stretching one is taller, so a single idle-derived inset
    /// left the pet floating in some poses and sunk into the ledge in others.
    private var footInset: CGFloat {
        guard let frame = SpriteRenderer.shared.frame(
            skin: skin,
            state: state,
            frame: frameIndex,
            blink: isBlinking
        ) else { return 0 }
        return CGFloat(frame.footInsetCells) * (petSize / CGFloat(frame.gridSide))
    }

    /// The current pose's foot inset, in points. Exposed for the perching tests,
    /// which have to assert where the *feet* ended up rather than where the sprite
    /// box did.
    var footInsetForTesting: CGFloat { footInset }

    /// Adopt the pet's current feet height as the invisible floor.
    ///
    /// Called when a drag ends and when the mode is switched on, so "where I put it"
    /// means the last place a human actually put it.
    public func anchorToCurrentPosition() {
        anchorFeetY = position.y + footInset
        velocity = CGVector(dx: 0, dy: 0)
        windows.setPerched(windowNumber: nil)
        perchedLedge = nil
    }

    /// The pet as the physics sees it.
    private var currentBody: Body {
        Body(position: position, velocity: velocity, size: petSize, footInset: footInset)
    }

    /// The screen the pet is actually on, which is not always the focused one.
    ///
    /// By greatest intersection area, via `Geometry` — the pet straddles two displays
    /// every time it walks across a seam, and "which screen owns it" has to stay
    /// stable while it does. `nil` means it overlaps no screen at all, which is
    /// precisely the state after a display is unplugged.
    private var currentScreen: ScreenInfo? {
        let box = CGRect(x: position.x, y: position.y, width: petSize, height: petSize)
        return Geometry.screen(bestFor: box, in: screenRegistry.screens)
            ?? screenRegistry.screens.first
    }

    // MARK: - The tick

    /// Advance everything by `dt` seconds. Called from `DisplayLinkDriver`, once per
    /// displayed frame, and nowhere else.
    ///
    /// Order matters: animation reads the state the *previous* tick left, then physics
    /// may change it, so a state entered this tick shows its first frame on the next
    /// one. That one-frame latency is invisible and it keeps the frame clock from
    /// being restarted twice in a tick.
    public func tick(dt: TimeInterval) {
        let step = min(max(dt, 0), Self.maxStep)
        guard step > 0 else { return }

        advanceAnimation(by: step)
        advancePhysics(by: step)
        // Decimation lives inside the observer, so there is one place that knows the
        // sample rate — and because it is driven from the display link, any condition
        // that slows the link slows the poll with it.
        windows.tick()
        advanceIdleScheduler(by: step)
    }

    private func advanceAnimation(by dt: TimeInterval) {
        if sequencedState != state {
            sequencedState = state
            frameClock.restart(AnimationLibrary.sequence(for: state, species: skin.species))
        }

        frameIndex = frameClock.advance(by: dt)

        // Eyes shut is independent of everything else, including whether the current
        // pose has a blink frame at all — the composer decides that.
        _ = blink.advance(by: dt)
        if blink.isBlinking != isBlinking { isBlinking = blink.isBlinking }

        // A non-looping sequence says where it hands off. Transients also have a
        // timeout in `enter(_:)`; whichever arrives first wins and the other becomes
        // a no-op, because both check the state they were entered from.
        if let next = frameClock.handoff, next != state {
            enter(next)
        }
    }

    private func advanceIdleScheduler(by dt: TimeInterval) {
        untilIdleBreak -= dt
        guard untilIdleBreak <= 0 else { return }
        untilIdleBreak = Double.random(in: 8...16)

        guard state != .dragged, state != .falling, targetPositionX == nil else { return }
        guard state == .idle || state == .sitting else { return }

        let species = skin.species
        // Sometimes go somewhere; otherwise do something where you are. Nothing else
        // in the app can start a walk — see `PetSpecies.wanderChance`.
        if Double.random(in: 0..<1) < species.wanderChance {
            wander()
        } else if let nextState = species.idleBehaviours.randomElement() {
            enter(nextState)
        }
    }

    private func advancePhysics(by dt: TimeInterval) {
        // Being dragged means the cursor owns the position; physics must not fight it.
        guard state != .dragged, let screen = currentScreen else { return }

        let visible = screen.visibleFrame
        let minX = visible.minX + 10
        let maxX = visible.maxX - petSize - 10
        let floorY = visible.minY

        // The window list is only consulted when perching is on, and only ever from
        // the cached snapshot — a synchronous WindowServer round trip inside the frame
        // would show up as a dropped frame.
        let ledges = (perchOnWindows && !staysWherePut) ? windows.currentLedges() : []

        var body = currentBody
        let events: [PhysicsEvent]

        if staysWherePut {
            // One line does the whole mode: hand the integrator a floor at the anchor
            // instead of at the desktop. Its standing branch then holds the pet there
            // and never reaches the airborne branch, so nothing else — walking,
            // wandering, poses, the frame clock — has to know this mode exists.
            let anchor = anchorFeetY ?? (position.y + footInset)
            events = integrator.advance(&body, dt: dt, ground: anchor, groundWindow: nil)
        } else {
            events = integrator.advance(&body, dt: dt) { [resolver] probe in
                resolver.support(for: probe, floorY: floorY, ledges: ledges)
            }
        }

        position = body.position
        velocity = body.velocity

        for event in events {
            switch event {
            case let .landed(surfaceY, window):
                // The animation hands itself back to idle: `AnimationLibrary.landing`
                // is non-looping with `then: .idle`, so the 0.3 s `asyncAfter` v1 used
                // is gone and the timing lives in the hold table with everything else.
                state = .landing
                onLanded?()
                windows.setPerched(windowNumber: window)
                perchedLedge = window.flatMap { number in
                    ledges.first { $0.windowNumber == number }
                }
                _ = surfaceY

            case .leftGround:
                // Walked off an edge, or the window underneath went away.
                state = .falling
                targetPositionX = nil
                windows.setPerched(windowNumber: nil)
                perchedLedge = nil

            case .settled:
                // A correction, not a landing: no sound, no state change.
                break
            }
        }

        // Airborne means no walking; the integrator owns y until the feet are down.
        guard state != .falling else { return }

        if let targetX = targetPositionX {
            let distance = targetX - position.x
            // This tick's travel, in points. The arrival test is against the same
            // number rather than a fixed constant: at 120 Hz a step is half what it
            // is at 60 Hz, and a fixed threshold would make the pet stop short on
            // fast displays and overshoot on slow ones.
            let step = Self.walkSpeed * dt

            if abs(distance) <= step {
                position.x = targetX
                targetPositionX = nil
                state = .idle
            } else {
                position.x = min(max(position.x + (distance > 0 ? step : -step), minX), maxX)
                state = distance > 0 ? .walkingRight : .walkingLeft
            }
        }
    }

    // MARK: - Behaviour

    /// Enter a state, stopping any travel first and scheduling a return to idle
    /// for the states that are meant to play out and finish.
    ///
    /// Internal, not public: the right-click menu used to call this for each of six
    /// pose commands, and those are gone. The pet chooses its own poses now, so the
    /// only callers are the idle scheduler and the physics loop.
    func enter(_ newState: PetState) {
        targetPositionX = nil
        state = newState

        guard newState.isTransient else { return }

        let duration: Double = (newState == .eating) ? 4.0 : 3.0
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self = self, self.state == newState else { return }
            self.state = .idle
        }
    }

    /// Set off across the desktop under the pet's own steam.
    ///
    /// The distance is deliberately variable and often short. A pet that always
    /// crosses the same span reads as patrolling a track; one that sometimes takes
    /// three steps and sometimes crosses half the screen reads as having somewhere
    /// it felt like going. The floor of 60 pt is there because a walk shorter than
    /// about a body width never resolves into a recognisable gait cycle — it just
    /// looks like a twitch.
    /// Point the pet at an x coordinate. Test-only seam: production code reaches
    /// locomotion exclusively through `wander()`, so there is no public way to steer
    /// the pet — which is the whole point of ADR-0008's menu trim.
    func setTargetForTesting(_ x: CGFloat) {
        targetPositionX = x
    }

    /// Internal rather than private so tests can drive it directly — waiting out the
    /// scheduler's 8–16 s beat would make the suite unusable. Deliberately not
    /// `public`: nothing outside the engine may tell the pet where to go, which is
    /// the whole point of removing the walk commands.
    func wander() {
        guard let screen = currentScreen else { return }
        let frame = screen.visibleFrame
        let minX = frame.minX + 10
        let maxX = frame.maxX - petSize - 10
        guard maxX > minX else { return }

        let distance = CGFloat.random(in: 60...320)
        let goRight = Bool.random()
        let target = goRight
            ? min(maxX, position.x + distance)
            : max(minX, position.x - distance)

        // Refuse a walk that the screen edge has clamped down to a twitch, and stay
        // in whatever pose we were in rather than stuttering against the wall.
        guard abs(target - position.x) >= 60 else { return }

        targetPositionX = target
        state = target > position.x ? .walkingRight : .walkingLeft
    }

    /// The click reaction.
    public func triggerHappy() {
        targetPositionX = nil
        state = .happy
        showHeartParticle = true
        onPetted?()

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            self?.showHeartParticle = false
            self?.state = .idle
        }
    }

    /// Put the pet back somewhere it can definitely be seen.
    ///
    /// The escape hatch, and the reason it survived the menu trim: a display unplug
    /// can leave the pet at coordinates that map to no screen at all, and an
    /// `.accessory` app with no Dock tile has no other way back.
    public func resetToCenter() {
        targetPositionX = nil
        velocity = CGVector(dx: 0, dy: 0)
        windows.setPerched(windowNumber: nil)
        perchedLedge = nil
        anchorFeetY = nil
        guard let screen = currentScreen ?? screenRegistry.screens.first else { return }
        let frame = screen.visibleFrame
        position = CGPoint(x: frame.midX - petSize / 2, y: frame.minY - footInset)
        state = .idle
    }
}
