import AVFoundation
import Foundation

/// Owns the app's active voice audio session for the lifetime of a conversation.
///
/// Every voice path acquires one lease when it starts and releases it when its
/// microphone and playback have stopped. The session is configured and
/// activated once, when the first lease is acquired, and deactivated only after
/// the last lease is released. Short cues never acquire or reconfigure the
/// session themselves, so they cannot change the active route or category.
@MainActor
enum VoiceAudioSession {
    enum Profile: Equatable {
        case standardVoice
        case realtime
    }

    struct Lease: Hashable, Sendable {
        let id = UUID()
    }

    private static var leases: Set<UUID> = []
    private static var currentProfile: Profile?

    static var isActive: Bool { !leases.isEmpty }

    static func acquire(_ profile: Profile) throws -> Lease {
        #if os(iOS) || os(watchOS)
        let session = AVAudioSession.sharedInstance()
        if leases.isEmpty || currentProfile != profile {
            #if os(watchOS)
            // watchOS has no receiver to route away from, so `.defaultToSpeaker`
            // is unavailable; Bluetooth HFP arrives in watchOS 11.
            var options: AVAudioSession.CategoryOptions = [.mixWithOthers]
            if #available(watchOS 11.0, *) {
                options.insert(.allowBluetoothHFP)
            }
            let mode: AVAudioSession.Mode = profile == .realtime ? .voiceChat : .default
            try session.setCategory(.playAndRecord, mode: mode, options: options)
            #else
            switch profile {
            case .standardVoice:
                try session.setCategory(
                    .playAndRecord,
                    mode: .default,
                    options: [.defaultToSpeaker, .allowBluetoothHFP, .mixWithOthers]
                )
            case .realtime:
                try session.setCategory(
                    .playAndRecord,
                    mode: .voiceChat,
                    options: [.defaultToSpeaker, .allowBluetoothHFP, .mixWithOthers]
                )
            }
            #endif
            try session.setActive(true)
            currentProfile = profile
        } else {
            // Reassert activation in case an interruption deactivated the
            // session while a lease was still held.
            try session.setActive(true)
        }
        #else
        if leases.isEmpty || currentProfile != profile {
            currentProfile = profile
        }
        #endif
        let lease = Lease()
        leases.insert(lease.id)
        return lease
    }

    /// Reasserts the active session after an interruption without changing its
    /// category or route.
    static func ensureActive() throws {
        guard !leases.isEmpty else { return }
        #if os(iOS) || os(watchOS)
        try AVAudioSession.sharedInstance().setActive(true)
        #endif
    }

    static func release(_ lease: Lease) {
        guard leases.remove(lease.id) != nil else { return }
        guard leases.isEmpty else { return }
        currentProfile = nil
        #if os(iOS) || os(watchOS)
        try? AVAudioSession.sharedInstance().setActive(
            false,
            options: .notifyOthersOnDeactivation
        )
        #endif
    }
}

enum VoiceConversationCue: Hashable {
    case started
    case ended
}

/// Plays the short start/end conversation cues through the currently active
/// voice session without touching `AVAudioSession` configuration or activation.
@MainActor
enum VoiceCuePlayer {
    private static let resourceNames: [VoiceConversationCue: String] = [
        .started: "voice_chime_start",
        .ended: "voice_chime_end",
    ]

    private static var player: AVAudioPlayer?
    private static var wavCache: [VoiceConversationCue: Data] = [:]
    private static var generation = 0

    /// Reserves a cue slot for a delayed end cue. Starting a newer cue or
    /// reserving another slot invalidates older reservations.
    static func reserve() -> Int {
        generation += 1
        return generation
    }

    static func play(
        _ cue: VoiceConversationCue,
        reservation: Int? = nil,
        respectSetting: Bool = true
    ) async {
        if let reservation {
            guard reservation == generation else { return }
        } else {
            generation += 1
        }
        guard VoiceAudioSession.isActive else {
            #if DEBUG
            print("[NuiVoice] cue skipped: session inactive")
            #endif
            return
        }
        if respectSetting {
            let enabled = NuiPreferences.defaults
                .object(forKey: "nui.voiceModeChime") as? Bool ?? true
            guard enabled else { return }
        }
        player?.stop()
        player = nil
        guard let data = wavData(for: cue),
              let player = try? AVAudioPlayer(data: data)
        else {
            #if DEBUG
            print("[NuiVoice] cue failed to create player")
            #endif
            return
        }
        player.volume = 0.85
        let prepared = player.prepareToPlay()
        self.player = player
        let started = player.play()
        #if DEBUG
        print(
            "[NuiVoice] cue cue=\(cue) " +
                "prepared=\(prepared) started=\(started) speaking=\(player.isPlaying) " +
                "volume=\(player.volume) duration=\(player.duration)"
        )
        #endif
        guard started else {
            if self.player === player {
                self.player = nil
            }
            return
        }
        let deadline = ContinuousClock.now
            + .milliseconds(Int((player.duration * 1000).rounded()) + 150)
        // Wait briefly for the route to begin rendering before treating a
        // not-yet-playing state as a failed cue.
        let startDeadline = ContinuousClock.now + .milliseconds(120)
        while self.player === player,
              !player.isPlaying,
              ContinuousClock.now < startDeadline,
              !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(5))
        }
        while self.player === player,
              player.isPlaying,
              ContinuousClock.now < deadline,
              !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #if DEBUG
        print(
            "[NuiVoice] cue finished cue=\(cue) stillCurrent=\(self.player === player) " +
                "wasPlaying=\(player.isPlaying)"
        )
        #endif
        if self.player === player {
            player.stop()
            self.player = nil
        }
    }

    static func cancel() {
        generation += 1
        player?.stop()
        player = nil
    }

    private static func wavData(for cue: VoiceConversationCue) -> Data? {
        if let cached = wavCache[cue] {
            return cached
        }
        guard let name = resourceNames[cue],
              let url = Bundle.main.url(forResource: name, withExtension: "wav"),
              let data = try? Data(contentsOf: url)
        else {
            return nil
        }
        wavCache[cue] = data
        return data
    }
}
