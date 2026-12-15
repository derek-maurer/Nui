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
        case preview
    }

    struct Lease: Hashable, Sendable {
        let id = UUID()
    }

    private static var leases: Set<UUID> = []
    private static var currentProfile: Profile?

    static var isActive: Bool { !leases.isEmpty }

    static func acquire(_ profile: Profile) throws -> Lease {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if leases.isEmpty || currentProfile != profile {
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
            case .preview:
                // Settings previews never need the microphone and should not
                // switch a Bluetooth headset from A2DP to HFP call routing.
                try session.setCategory(
                    .playback,
                    mode: .default,
                    options: [.mixWithOthers]
                )
            }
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

    /// Adds a lease for the Settings preview. If a voice conversation already
    /// owns the session, the preview shares that profile without reconfiguring
    /// it; otherwise it uses the playback-only preview profile.
    static func acquirePreview() throws -> Lease {
        if leases.isEmpty || currentProfile == .preview {
            return try acquire(.preview)
        }
        let lease = Lease()
        leases.insert(lease.id)
        return lease
    }

    /// Reasserts the active session after an interruption without changing its
    /// category or route.
    static func ensureActive() throws {
        guard !leases.isEmpty else { return }
        #if os(iOS)
        try AVAudioSession.sharedInstance().setActive(true)
        #endif
    }

    static func release(_ lease: Lease) {
        guard leases.remove(lease.id) != nil else { return }
        guard leases.isEmpty else { return }
        currentProfile = nil
        #if os(iOS)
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

enum VoiceChimeStyle: String, CaseIterable, Identifiable, Sendable {
    case glass
    case warm
    case mallet
    case classic

    var id: String { rawValue }

    var label: String {
        switch self {
        case .glass: "Glass"
        case .warm: "Warm"
        case .mallet: "Mallet"
        case .classic: "Original (8-bit)"
        }
    }

    static var selected: VoiceChimeStyle {
        let raw = NuiPreferences.defaults.string(forKey: "nui.voiceChimeStyle")
        return raw.flatMap(VoiceChimeStyle.init(rawValue:)) ?? .glass
    }

    var attack: Double {
        switch self {
        case .glass: 0.004
        case .warm: 0.012
        case .mallet: 0.002
        case .classic: 0.008
        }
    }

    var release: Double {
        switch self {
        case .glass: 0.024
        case .warm: 0.032
        case .mallet: 0.018
        case .classic: 0.020
        }
    }

    var peak: Double {
        switch self {
        case .glass: 0.54
        case .warm: 0.50
        case .mallet: 0.56
        case .classic: 0.52
        }
    }

    var durations: (first: Double, second: Double) {
        switch self {
        case .glass: (0.105, 0.140)
        case .warm: (0.115, 0.150)
        case .mallet: (0.095, 0.125)
        case .classic: (0.090, 0.115)
        }
    }
}

/// Plays the short start/end conversation cues through the currently active
/// voice session without touching `AVAudioSession` configuration or activation.
@MainActor
enum VoiceCuePlayer {
    private struct WavKey: Hashable {
        let cue: VoiceConversationCue
        let style: VoiceChimeStyle
    }

    private struct Partial {
        let ratio: Double
        let amplitude: Double
        let decay: Double
    }

    private static let glassPartials: [Partial] = [
        Partial(ratio: 1.0, amplitude: 1.0, decay: 2.2),
        Partial(ratio: 2.01, amplitude: 0.30, decay: 4.0),
        Partial(ratio: 2.76, amplitude: 0.22, decay: 5.5),
        Partial(ratio: 4.07, amplitude: 0.12, decay: 8.0),
        Partial(ratio: 5.43, amplitude: 0.07, decay: 10.0),
    ]

    private static let malletPartials: [Partial] = [
        Partial(ratio: 1.0, amplitude: 1.0, decay: 2.6),
        Partial(ratio: 4.0, amplitude: 0.38, decay: 6.5),
        Partial(ratio: 9.2, amplitude: 0.09, decay: 12.0),
    ]

    private static var player: AVAudioPlayer?
    private static var wavCache: [WavKey: Data] = [:]
    private static var previewTask: Task<Void, Never>?
    private static var previewGeneration = 0
    private static var generation = 0

    /// Reserves a cue slot for a delayed end cue. Starting a newer cue or
    /// reserving another slot invalidates older reservations.
    static func reserve() -> Int {
        generation += 1
        return generation
    }

    static func play(
        _ cue: VoiceConversationCue,
        style: VoiceChimeStyle? = nil,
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
        let resolvedStyle = style ?? VoiceChimeStyle.selected
        player?.stop()
        player = nil
        guard let data = wavData(for: cue, style: resolvedStyle),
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
            "[NuiVoice] cue cue=\(cue) style=\(resolvedStyle.rawValue) " +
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
        let deadline = ContinuousClock.now + .milliseconds(800)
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

    /// Plays the start and end cues back to back for the Settings preview.
    /// A newer preview supersedes an older one; the previous preview finishes
    /// stopping and releases its lease before the next cue begins.
    static func preview(style: VoiceChimeStyle) async {
        previewGeneration += 1
        let generation = previewGeneration
        previewTask?.cancel()
        if let previous = previewTask {
            _ = await previous.value
        }
        guard generation == previewGeneration else { return }
        let task = Task { @MainActor in
            await runPreview(style: style)
        }
        previewTask = task
        await task.value
    }

    static func cancelPreview() {
        previewGeneration += 1
        previewTask?.cancel()
    }

    private static func runPreview(style: VoiceChimeStyle) async {
        let lease: VoiceAudioSession.Lease
        do {
            lease = try VoiceAudioSession.acquirePreview()
        } catch {
            return
        }
        defer { VoiceAudioSession.release(lease) }
        await play(.started, style: style, respectSetting: false)
        guard !Task.isCancelled else { return }
        do {
            try await Task.sleep(for: .milliseconds(400))
        } catch {
            return
        }
        guard !Task.isCancelled else { return }
        await play(.ended, style: style, respectSetting: false)
    }

    static func cancel() {
        generation += 1
        player?.stop()
        player = nil
    }

    private static func wavData(
        for cue: VoiceConversationCue,
        style: VoiceChimeStyle
    ) -> Data? {
        let key = WavKey(cue: cue, style: style)
        if let cached = wavCache[key] {
            return cached
        }
        let sampleRate = 44_100
        let durations = style.durations
        let frequencies: [Double]
        switch cue {
        case .started:
            frequencies = [659.25, 880.0]
        case .ended:
            frequencies = [880.0, 659.25]
        }
        let toneDurations = [durations.first, durations.second]
        let gapCount = style == .classic ? 176 : 264

        var raw: [Double] = []
        for index in 0..<2 {
            let frequency = frequencies[index]
            let duration = toneDurations[index]
            let frameCount = Int(duration * Double(sampleRate))
            for frame in 0..<frameCount {
                let t = Double(frame) / Double(sampleRate)
                let progress = Double(frame) / Double(max(frameCount - 1, 1))
                let attack = min(1, t / style.attack)
                let release = min(1, (duration - t) / style.release)
                let envelope = max(0, min(attack, release))
                raw.append(toneSample(
                    style: style,
                    frequency: frequency,
                    t: t,
                    progress: progress
                ) * envelope)
            }
            raw.append(contentsOf: Array(repeating: 0, count: gapCount))
        }

        let peak = raw.map { abs($0) }.max() ?? 0
        let scale = peak > 0 ? style.peak / peak : 0
        var samples: [Int16] = []
        samples.reserveCapacity(raw.count)
        for value in raw {
            let clamped = max(-1, min(1, value * scale))
            samples.append(Int16(clamped * Double(Int16.max)))
        }

        var data = Data()
        let dataSize = UInt32(samples.count * MemoryLayout<Int16>.size)
        data.append(contentsOf: Array("RIFF".utf8))
        appendLE(UInt32(36) + dataSize, to: &data)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        appendLE(UInt32(16), to: &data)
        appendLE(UInt16(1), to: &data)
        appendLE(UInt16(1), to: &data)
        appendLE(UInt32(sampleRate), to: &data)
        appendLE(UInt32(sampleRate * 2), to: &data)
        appendLE(UInt16(2), to: &data)
        appendLE(UInt16(16), to: &data)
        data.append(contentsOf: Array("data".utf8))
        appendLE(dataSize, to: &data)
        for sample in samples {
            let bits = UInt16(bitPattern: sample)
            data.append(UInt8(bits & 0x00FF))
            data.append(UInt8((bits >> 8) & 0x00FF))
        }
        wavCache[key] = data
        return data
    }

    private static func toneSample(
        style: VoiceChimeStyle,
        frequency: Double,
        t: Double,
        progress: Double
    ) -> Double {
        let phase = 2 * .pi * frequency * t
        switch style {
        case .classic:
            let decay = exp(-1.8 * progress)
            return (sin(phase) + 0.18 * sin(2 * phase)) * decay
        case .glass:
            // Inharmonic partials with different decay rates give a soft glass
            // bell rather than a pure synth tone.
            var value = 0.0
            for partial in glassPartials {
                let partialPhase = 2 * .pi * frequency * partial.ratio * t
                value += partial.amplitude
                    * exp(-partial.decay * progress)
                    * sin(partialPhase)
            }
            value += 0.12 * exp(-2.5 * progress) * sin(2 * .pi * frequency * 1.003 * t)
            return value
        case .warm:
            // Gently decaying phase modulation, like soft electric keys.
            let index = 0.85 * exp(-3.8 * progress)
            let body = sin(phase + index * sin(phase))
            let overtone = 0.18 * exp(-4.5 * progress) * sin(2 * phase)
            return (body * exp(-1.4 * progress)) + overtone
        case .mallet:
            // Fundamental plus strongly decaying upper partials, like a soft
            // marimba or wooden mallet.
            var value = 0.0
            for partial in malletPartials {
                let partialPhase = 2 * .pi * frequency * partial.ratio * t
                value += partial.amplitude
                    * exp(-partial.decay * progress)
                    * sin(partialPhase)
            }
            return value
        }
    }

    private static func appendLE(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0x00FF))
        data.append(UInt8((value >> 8) & 0x00FF))
    }

    private static func appendLE(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0x000000FF))
        data.append(UInt8((value >> 8) & 0x000000FF))
        data.append(UInt8((value >> 16) & 0x000000FF))
        data.append(UInt8((value >> 24) & 0x000000FF))
    }
}
