import AVFoundation
import Foundation
import NuiCore
import Observation
import Speech

#if os(iOS)
import MediaPlayer
import UIKit
#endif

private final class SpeechRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func set(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        self.request = request
        lock.unlock()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let request = self.request
        lock.unlock()
        request?.append(buffer)
    }
}

@MainActor
@Observable
final class SpeechTranscriber {
    private(set) var isRecording = false
    private(set) var status = "Tap the microphone to dictate"
    private let recognizer = SFSpeechRecognizer(locale: Locale.current)
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var tapInstalled = false
    private var sessionActive = false
    private var sessionLease: VoiceAudioSession.Lease?
    private var lifecycle = 0
    private var endSessionTask: Task<Void, Never>?
    private var requestBox: SpeechRequestBox?

    var onText: ((String) -> Void)?
    var onFinal: ((String) -> Void)?
    var onFailure: (() -> Void)?
    var onLevel: ((Double) -> Void)?
    private var lastTranscript = ""

    func toggle() async {
        if isRecording {
            stop()
        } else {
            await start()
        }
    }

    func start() async {
        guard await requestPermissions() else {
            #if DEBUG
            print("[NuiVoice] transcriber permissions denied")
            #endif
            status = "Microphone or speech recognition permission was denied."
            endSession()
            onFailure?()
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            #if DEBUG
            print("[NuiVoice] recognizer unavailable")
            #endif
            status = "Speech recognition is unavailable."
            endSession()
            onFailure?()
            return
        }

        stop()
        let startingSession = !sessionActive
        let token = lifecycle
        do {
            if startingSession {
                try activateSession()
                try startAudioEngine()
            }
            guard token == lifecycle, sessionActive else { return }
            if startingSession {
                // The route is active once the engine is running; the request
                // is attached after the cue so recognition never sees it.
                await VoiceCuePlayer.play(.started)
                guard token == lifecycle, sessionActive else { return }
            }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            // Match the dictation path: prefer on-device recognition, but do
            // not force it when the recognizer/model does not support it.
            request.requiresOnDeviceRecognition = false
            if recognizer.supportsOnDeviceRecognition {
                request.requiresOnDeviceRecognition = true
            }
            self.request = request
            requestBox?.set(request)
            isRecording = true
            status = "Listening…"
            #if DEBUG
            print("[NuiVoice] transcriber request started")
            #endif

            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    guard let self, self.request === request else { return }
                    if let result {
                        let text = result.bestTranscription.formattedString
                        self.lastTranscript = text
                        self.onText?(text)
                        if result.isFinal {
                            self.onFinal?(text)
                            self.stop()
                            self.status = "Transcription complete"
                        }
                    }
                    if error != nil {
                        #if DEBUG
                        print("[NuiVoice] transcriber task error: \(error!.localizedDescription)")
                        #endif
                        let pending = self.lastTranscript
                        self.stop()
                        self.status = "Dictation stopped"
                        if !pending.isEmpty {
                            self.onFinal?(pending)
                        } else {
                            self.onFailure?()
                        }
                    }
                }
            }
        } catch {
            #if DEBUG
            print("[NuiVoice] transcriber start failed: \(error.localizedDescription)")
            #endif
            abortSession()
            status = "Dictation could not start."
            onFailure?()
        }
    }

    /// Acquires the conversation's session before the microphone engine starts,
    /// so the start cue plays before the mic can pick it up or recognition can
    /// see it.
    private func activateSession() throws {
        endSessionTask?.cancel()
        endSessionTask = nil
        let lease = try VoiceAudioSession.acquire(.standardVoice)
        sessionLease = lease
        sessionActive = true
    }

    /// Keeps one play-and-record session and one input tap alive for the whole
    /// hands-free loop. While a request exists its buffers go to the recognizer;
    /// between requests the engine keeps running (and the app alive in the
    /// background) without delivering audio anywhere.
    private func startAudioEngine() throws {
        let box = SpeechRequestBox()
        requestBox = box
        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        #if DEBUG
        print(
            "[NuiVoice] transcriber session format=\(format.sampleRate)Hz ch=\(format.channelCount)"
        )
        #endif
        input.removeTap(onBus: 0)
        // The tap runs on the realtime audio thread, outside the main actor.
        nonisolated(unsafe) let levelHandler = onLevel
        input.installTap(onBus: 0, bufferSize: 1_024, format: format) { @Sendable buffer, _ in
            box.append(buffer)
            let level = Self.normalizedLevel(buffer)
            Task { @MainActor in levelHandler?(level) }
        }
        tapInstalled = true
        audioEngine.prepare()
        try audioEngine.start()
        #if DEBUG
        print("[NuiVoice] transcriber session started")
        #endif
    }

    /// Stops recognition but leaves the audio engine and session running, so a
    /// backgrounded hands-free turn can keep thinking, speak, and re-arm.
    func stop(finalize: Bool = false) {
        requestBox?.set(nil)
        request?.endAudio()
        isRecording = false
        lastTranscript = ""
        if finalize {
            // Leave the recognition task alive so it can deliver its final result.
            return
        }
        task?.cancel()
        request = nil
        task = nil
    }

    /// Releases the microphone session at the end of the whole voice session.
    /// The microphone engine stops immediately; the end cue then plays through
    /// the still-active session before the lease is released.
    func endSession() {
        let owned = sessionActive || tapInstalled || sessionLease != nil
        stop(finalize: false)
        guard owned else { return }
        lifecycle += 1
        stopMicrophone()
        sessionActive = false
        guard let lease = sessionLease else { return }
        sessionLease = nil
        endSessionTask?.cancel()
        let reservation = VoiceCuePlayer.reserve()
        endSessionTask = Task { @MainActor in
            if !Task.isCancelled {
                await VoiceCuePlayer.play(.ended, reservation: reservation)
            }
            VoiceAudioSession.release(lease)
        }
    }

    private func abortSession() {
        let owned = sessionActive || tapInstalled || sessionLease != nil
        stop(finalize: false)
        guard owned else { return }
        lifecycle += 1
        stopMicrophone()
        sessionActive = false
        if let lease = sessionLease {
            sessionLease = nil
            VoiceAudioSession.release(lease)
        }
        endSessionTask?.cancel()
        endSessionTask = nil
    }

    private func stopMicrophone() {
        if tapInstalled {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        requestBox = nil
    }

    private func requestPermissions() async -> Bool {
        guard await SpeechPermissions.requestSpeech() else { return false }
        return await SpeechPermissions.requestMicrophone()
    }

    /// Fast-attack normalized RMS for the hands-free dock meter.
    nonisolated private static func normalizedLevel(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else {
            return 0
        }
        let count = Int(buffer.frameLength)
        var sum: Double = 0
        for index in 0..<count {
            let sample = Double(channel[index])
            sum += sample * sample
        }
        let rms = (sum / Double(count)).squareRoot()
        return min(1, max(0, rms * 7))
    }
}


@MainActor
@Observable
final class ReadAloudSpeaker {
    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var playbackTask: Task<Void, Never>?
    private let enableRemoteCommands: Bool
    private var ownsPlaybackSession = false

    private(set) var isSpeaking = false
    private(set) var isPaused = false
    private(set) var isPreparing = false
    private(set) var isServerBacked = false
    private(set) var canSeek = false
    private(set) var activeID: String?
    private(set) var title: String?
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, currentTime / duration))
    }

    var isActive: Bool {
        isSpeaking || isPreparing || isPaused
    }

    init(enableRemoteCommands: Bool = false) {
        self.enableRemoteCommands = enableRemoteCommands
        if enableRemoteCommands {
            configureRemoteCommands()
        }
    }

    func toggle(
        _ text: String,
        server: ServerAudioClient? = nil,
        voice: String? = nil,
        speed: Double = StandardVoicePreferences.defaultSpeed,
        title: String? = nil,
        id: String? = nil,
        singleRequest: Bool = false
    ) {
        if isActive, activeID == id {
            stop()
            return
        }
        speak(
            text,
            server: server,
            voice: voice,
            speed: speed,
            title: title,
            id: id,
            singleRequest: singleRequest
        )
    }

    func speak(
        _ text: String,
        server: ServerAudioClient? = nil,
        voice: String? = nil,
        speed: Double = StandardVoicePreferences.defaultSpeed,
        title: String? = nil,
        id: String? = nil,
        singleRequest: Bool = false
    ) {
        let cleaned = VoiceTextSanitizer.sanitize(text)
        guard !cleaned.isEmpty else { return }
        stop()

        self.title = title
        self.activeID = id
        isSpeaking = true
        isPaused = false
        isPreparing = server != nil
        isServerBacked = server != nil
        canSeek = false
        currentTime = 0
        duration = 0
        configurePlaybackSession()

        if let server {
            playbackTask = Task { [weak self] in
                await self?.playServer(
                    server,
                    text: cleaned,
                    voice: voice,
                    speed: speed,
                    singleRequest: singleRequest
                )
            }
        } else {
            speakWithDevice(cleaned)
        }
    }

    func pause() {
        guard isActive else { return }
        isPaused = true
        player?.pause()
        if !isPreparing {
            synthesizer.pauseSpeaking(at: .immediate)
        }
        updateNowPlayingInfo()
    }

    func resume() {
        guard isActive, isPaused else { return }
        isPaused = false
        if let player {
            player.play()
        } else if !isPreparing {
            synthesizer.continueSpeaking()
        }
        updateNowPlayingInfo()
    }

    /// Seek by a relative interval within the generated audio. The server TTS
    /// endpoint does not expose ranges, so this seeks the already-generated
    /// file; for long replies that are chunked it seeks within the current
    /// chunk.
    func skip(by seconds: TimeInterval) {
        guard isServerBacked, canSeek, let player else { return }
        let target = min(
            max(0, player.currentTime + seconds),
            max(0, player.duration - 0.05)
        )
        player.currentTime = target
        currentTime = target
        updateNowPlayingInfo()
    }

    func stop() {
        playbackTask?.cancel()
        playbackTask = nil
        player?.stop()
        player = nil
        synthesizer.stopSpeaking(at: .immediate)

        isSpeaking = false
        isPaused = false
        isPreparing = false
        isServerBacked = false
        canSeek = false
        activeID = nil
        title = nil
        currentTime = 0
        duration = 0

        deactivatePlaybackSession()
        clearNowPlayingInfo()
    }

    private func playServer(
        _ server: ServerAudioClient,
        text: String,
        voice: String?,
        speed: Double,
        singleRequest: Bool
    ) async {
        do {
            if singleRequest, text.count <= 3_800 {
                let audio = try await server.synthesize(
                    input: text,
                    voice: voice,
                    speed: speed
                )
                try Task.checkCancellation()
                guard isSpeaking else { return }
                try await playServerAudio(audio.data)
            } else {
                for chunk in VoiceTextChunker.chunks(text) {
                    try Task.checkCancellation()
                    guard isSpeaking else { return }
                    let audio = try await server.synthesize(
                        input: chunk,
                        voice: voice,
                        speed: speed
                    )
                    try Task.checkCancellation()
                    guard isSpeaking else { return }
                    try await playServerAudio(audio.data)
                }
            }
            finish()
        } catch is CancellationError {
            // Stopped or superseded.
        } catch {
            guard isSpeaking else { return }
            if enableRemoteCommands {
                NuiToastCenter.shared.show("Server voice unavailable — using device voice")
            }
            // Network/engine failures fall back to the device voice rather than
            // leaving the user without read-aloud.
            speakWithDevice(text)
        }
    }

    private func playServerAudio(_ data: Data) async throws {
        let player = try AVAudioPlayer(data: data)
        player.prepareToPlay()
        self.player = player
        duration = player.duration
        currentTime = 0
        canSeek = true
        isPreparing = false
        if !isPaused {
            guard player.play() else {
                throw NuiError.network("The server audio could not be played.")
            }
        }

        while self.player === player, isSpeaking, (player.isPlaying || isPaused) {
            currentTime = player.currentTime
            updateNowPlayingInfo()
            try await Task.sleep(for: .milliseconds(100))
        }

        if self.player === player {
            self.player = nil
        }
        if player.isPlaying {
            player.stop()
        }
    }

    private func speakWithDevice(_ text: String) {
        let cleaned = VoiceTextSanitizer.sanitize(text)
        guard !cleaned.isEmpty else {
            finish()
            return
        }

        isPreparing = false
        isServerBacked = false
        canSeek = false
        isPaused = false
        isSpeaking = true

        let utterance = AVSpeechUtterance(string: cleaned)
        let rate = NuiPreferences.defaults.object(forKey: "nui.deviceVoiceRate") as? Double
        let pitch = NuiPreferences.defaults.object(forKey: "nui.deviceVoicePitch") as? Double
        let volume = NuiPreferences.defaults.object(forKey: "nui.deviceVoiceVolume") as? Double
        utterance.rate = Float(rate ?? 0.5)
        utterance.pitchMultiplier = Float(pitch ?? 1.0)
        utterance.volume = Float(volume ?? 1.0)
        let identifier = NuiPreferences.defaults.string(forKey: "nui.deviceVoiceIdentifier")
        if let identifier, !identifier.isEmpty,
           let voice = AVSpeechSynthesisVoice(identifier: identifier) {
            utterance.voice = voice
        }
        synthesizer.speak(utterance)

        playbackTask = Task { @MainActor [weak self] in
            // Give the synthesizer a moment to transition into speaking before
            // the loop starts treating `isSpeaking == false` as completion.
            try? await Task.sleep(for: .milliseconds(300))
            while let self,
                  self.isSpeaking,
                  self.synthesizer.isSpeaking || self.isPaused {
                try? await Task.sleep(for: .milliseconds(120))
            }
            guard let self, self.isSpeaking else { return }
            self.finish()
        }
    }

    private func finish() {
        isSpeaking = false
        isPaused = false
        isPreparing = false
        isServerBacked = false
        canSeek = false
        player = nil
        activeID = nil
        title = nil
        currentTime = 0
        duration = 0
        deactivatePlaybackSession()
        clearNowPlayingInfo()
    }

    private func configurePlaybackSession() {
        #if os(iOS)
        // The hands-free loop owns a play-and-record session for its whole
        // lifetime. Switching it to playback would stop the microphone engine
        // and let the app be suspended between turns.
        if VoiceAudioSession.isActive { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(
            .playback,
            mode: .spokenAudio,
            options: [.duckOthers]
        )
        if (try? session.setActive(true)) != nil {
            ownsPlaybackSession = true
        }
        #endif
    }

    private func deactivatePlaybackSession() {
        #if os(iOS)
        guard ownsPlaybackSession else { return }
        ownsPlaybackSession = false
        let session = AVAudioSession.sharedInstance()
        // Another voice mode may own the session now; don't deactivate a
        // recording configuration out from under it.
        guard session.category == .playback else { return }
        try? session.setActive(
            false,
            options: [.notifyOthersOnDeactivation]
        )
        #endif
    }

    #if DEBUG
    /// Seeds the banner for screenshot verification without playing audio.
    func applySnapshotState(title: String = "A full reply read aloud") {
        self.title = title
        activeID = "read-aloud-demo"
        isSpeaking = true
        isPreparing = false
        isPaused = false
        isServerBacked = true
        canSeek = true
        currentTime = 38
        duration = 145
    }
    #endif

    #if os(iOS)
    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.isPaused {
                    self.resume()
                } else {
                    self.pause()
                }
            }
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(by: 15) }
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(by: -15) }
            return .success
        }
        center.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.stop() }
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        guard enableRemoteCommands, isActive else { return }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyTitle] = title ?? "Reading aloud"
        info[MPMediaItemPropertyArtist] = "Nui"
        info[MPMediaItemPropertyPlaybackDuration] = duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPaused ? 0 : 1
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPaused ? .paused : .playing
    }

    private func clearNowPlayingInfo() {
        guard enableRemoteCommands else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }
    #else
    private func configureRemoteCommands() {}
    private func updateNowPlayingInfo() {}
    private func clearNowPlayingInfo() {}
    #endif
}
