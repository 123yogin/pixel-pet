import AppKit
import AVFoundation
import CoreAudio
import CoreGraphics

/// Sound and haptics.
///
/// ## Why `NSSound.beep()` had to go
///
/// v1 called it on landing, on perching, and on every click. `NSSound.beep()`
/// plays the user's chosen **system alert sound**, and the alert sound has a
/// meaning: *you did something wrong or impossible.* v1 therefore played three
/// separate error sounds during completely normal, successful use. It is also
/// user-remappable (so we have no idea what it sounds like on any given Mac),
/// tied to alert volume rather than ours, and unmixable with anything.
///
/// The replacement is short bespoke samples — 80–150 ms, roughly −18 to −24
/// dBFS, energy in the 500 Hz–2 kHz band where laptop speakers actually
/// reproduce, low end filtered out, leading silence stripped, natural fade
/// rather than a hard cut. Chiptune-adjacent, because the app is pixel art and
/// matching the sound to the app's character is the whole game; 8-bit does not
/// mean loud or harsh.
///
/// macOS has no `AVAudioSession`, so none of this can duck the user's music. One
/// entire category of misbehaviour we get to skip.
@MainActor
public final class SoundBoard {

    public enum Cue: String, CaseIterable, Sendable {
        case land
        case perch
        case pet
        case wake

        /// Resource base name. Files are looked up in the bundle; see
        /// `resolveURL` for why a missing file is not an error.
        var resourceName: String {
            switch self {
            case .land: return "pp_land"
            case .perch: return "pp_perch"
            case .pet: return "pp_pet"
            case .wake: return "pp_wake"
            }
        }

        /// Only user-initiated cues get a haptic, and each gets the one that
        /// means what happened.
        var haptic: NSHapticFeedbackManager.FeedbackPattern? {
            switch self {
            // The drag-snap onto a window edge is an alignment event in the
            // literal sense the pattern was designed for.
            case .perch: return .alignment
            case .pet: return .generic
            case .land, .wake: return nil
            }
        }
    }

    /// Off by default. Onboarding may offer to turn it on; nothing else may.
    public var enabled: Bool

    /// 0…1, applied per play rather than baked into the players, so dragging the
    /// slider in Settings takes effect on the very next chirp.
    public var volume: Float

    /// Mirrors Quiet Mode. Kept as a property rather than read from
    /// `Preferences` at play time so the engine can silence the board for
    /// reasons of its own — occlusion, screen sharing, a presentation.
    public var quietMode: Bool

    public var hapticsEnabled: Bool

    /// Never the same cue twice inside this window. Two `land` chirps 40 ms
    /// apart is not twice the charm, it is a stutter, and a bouncing pet
    /// generates exactly that pattern.
    private static let minimumInterval: TimeInterval = 2.0

    /// Three players per cue, all preloaded. **A single `AVAudioPlayer` being
    /// stopped and restarted is the number one cause of "my sound effects sound
    /// broken"** — `currentTime = 0; play()` on a still-draining player clips the
    /// attack and occasionally drops the sound entirely. Round-robin across a
    /// small pool and the problem disappears.
    private static let poolDepth = 3

    private var players: [Cue: [AVAudioPlayer]] = [:]
    private var nextPlayerIndex: [Cue: Int] = [:]
    private var lastPlayed: [Cue: TimeInterval] = [:]

    public init(
        enabled: Bool = false,
        volume: Float = 0.6,
        quietMode: Bool = false,
        hapticsEnabled: Bool = true
    ) {
        self.enabled = enabled
        self.volume = volume
        self.quietMode = quietMode
        self.hapticsEnabled = hapticsEnabled
        preloadAll()
    }

    /// Convenience: take the current values from the settings store.
    public convenience init(preferences: Preferences) {
        self.init(
            enabled: preferences.soundEnabled,
            volume: Float(preferences.soundVolume),
            quietMode: preferences.quietMode,
            hapticsEnabled: preferences.hapticsEnabled
        )
    }

    // MARK: - Playing

    /// Fires the haptic and the sound together.
    ///
    /// Deliberately one call, not two: as little as 10 ms of desync between a
    /// haptic and its sound measurably changes how the event is perceived, so
    /// they are never scheduled separately. The caller is expected to be doing
    /// the visual on this same frame — a haptic with no visual is a phantom.
    public func play(_ cue: Cue) {
        // Haptics are independent of the sound switch: a user who turns sounds
        // off has not asked for their trackpad to go dead. They are still gated
        // by Quiet Mode, which means "stop reacting to me".
        if hapticsEnabled, !quietMode, let pattern = cue.haptic {
            NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        }

        guard shouldPlaySound(cue) else { return }
        guard let player = nextPlayer(for: cue) else {
            // No sample on disk. Degrade to **silence**, never to
            // `NSSound.beep()` — falling back to the alert sound would reinstate
            // exactly the bug this class exists to remove, and it would do it on
            // the machines where the bundle is incomplete, which are the ones
            // least able to explain what they're hearing.
            return
        }

        lastPlayed[cue] = CACurrentMediaTime()

        player.volume = max(0, min(1, volume))
        // ±4% pitch jitter. Repeated byte-identical samples are what make a
        // sound feel robotic; this much variance is inaudible as pitch and
        // completely removes the machine-gun quality.
        player.rate = Float.random(in: 0.96...1.04)
        player.currentTime = 0
        player.play()
    }

    /// Pull the current values from the settings store — call after the user
    /// changes something in Settings.
    public func sync(with preferences: Preferences) {
        enabled = preferences.soundEnabled
        volume = Float(preferences.soundVolume)
        quietMode = preferences.quietMode
        hapticsEnabled = preferences.hapticsEnabled
    }

    // MARK: - Gating

    private func shouldPlaySound(_ cue: Cue) -> Bool {
        guard enabled else { return false }
        guard !quietMode else { return false }

        // Nobody is there. A pet chirping at a locked screen is a pet chirping
        // in an empty room, or worse, in a meeting.
        guard !Self.isScreenLocked else { return false }

        // The user has already said "no sound" with the volume key. Playing at
        // volume 0 costs nothing but decoding, so this is politeness plus
        // battery rather than correctness — but it is also the difference
        // between an app that notices and one that doesn't.
        guard !Self.systemOutputIsSilent else { return false }

        if let last = lastPlayed[cue], CACurrentMediaTime() - last < Self.minimumInterval {
            return false
        }
        return true
    }

    private static var isScreenLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session["CGSSessionScreenIsLocked"] as? Bool) == true
            || (session["CGSSessionScreenIsLocked"] as? Int) == 1
    }

    /// Reads the default output device's main volume. Devices that don't expose
    /// a scalar volume (many USB interfaces, most HDMI outputs) fail the query,
    /// and a failed query means "we don't know" — which must resolve to *allow*,
    /// not to mute, or the pet goes permanently silent on that hardware.
    private static var systemOutputIsSilent: Bool {
        var deviceID = AudioDeviceID(0)
        var deviceSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        var deviceAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &deviceAddress,
            0,
            nil,
            &deviceSize,
            &deviceID
        ) == noErr else { return false }

        var volume = Float32(0)
        var volumeSize = UInt32(MemoryLayout<Float32>.size)
        var volumeAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &volumeAddress),
              AudioObjectGetPropertyData(
                deviceID,
                &volumeAddress,
                0,
                nil,
                &volumeSize,
                &volume
              ) == noErr else { return false }

        return volume <= 0.0001
    }

    // MARK: - Loading

    private func preloadAll() {
        for cue in Cue.allCases {
            guard let url = Self.resolveURL(for: cue) else { continue }
            var pool: [AVAudioPlayer] = []
            for _ in 0..<Self.poolDepth {
                guard let player = try? AVAudioPlayer(contentsOf: url) else { continue }
                // `enableRate` must be set *before* `prepareToPlay()`; setting it
                // afterwards silently does nothing.
                player.enableRate = true
                player.volume = max(0, min(1, volume))
                // Decodes and primes the hardware now, at launch, rather than on
                // the first frame the pet lands — which is a frame that already
                // has physics and a sprite swap in it.
                player.prepareToPlay()
                pool.append(player)
            }
            if !pool.isEmpty {
                players[cue] = pool
                nextPlayerIndex[cue] = 0
            }
        }
    }

    /// There are no audio files in the repository yet.
    ///
    /// That is deliberate and it is why every lookup here is a `guard let` that
    /// ends in `return` rather than a `try!` or a fallback beep: the class is
    /// fully wired, and until the samples land the app is simply silent. Adding
    /// `pp_land.caf` and friends to the bundle is the whole of the remaining
    /// work — no code changes.
    private static func resolveURL(for cue: Cue) -> URL? {
        // CAF first: mono CAF is what we intend to ship. The others are here so
        // a designer can drop a WAV in and hear it without a build change.
        let extensions = ["caf", "aiff", "aif", "wav", "m4a"]
        for ext in extensions {
            if let url = Bundle.main.url(forResource: cue.resourceName, withExtension: ext, subdirectory: "Sounds") {
                return url
            }
            if let url = Bundle.main.url(forResource: cue.resourceName, withExtension: ext) {
                return url
            }
        }
        return nil
    }

    private func nextPlayer(for cue: Cue) -> AVAudioPlayer? {
        guard let pool = players[cue], !pool.isEmpty else { return nil }
        let index = nextPlayerIndex[cue] ?? 0
        nextPlayerIndex[cue] = (index + 1) % pool.count
        return pool[index]
    }
}
