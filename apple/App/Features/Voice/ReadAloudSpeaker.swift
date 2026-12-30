import AVFoundation
import Foundation
import NuiCore

#if os(iOS)
import MediaPlayer
import UIKit
#endif

/// Plays replies aloud through one shared player: manual read-aloud and the
/// dictation auto-speak stream both use the same banner, state and controls.
/// Text is split into speakable chunks (first sentence/clause first) and
/// played progressively; Open WebUI server voice prefetches one chunk ahead
/// while the current one plays, and falls back to device voice on failure.
@MainActor
@Observable
final class ReadAloudSpeaker {
    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var playbackTask: Task<Void, Never>?
    private var streamContinuation: AsyncStream<String>.Continuation?
    private let enableRemoteCommands: Bool
    private var ownsPlaybackSession = false
    private var lastNowPlayingUpdate = Date.distantPast

    private(set) var isSpeaking = false
    private(set) var isPaused = false
    private(set) var isPreparing = false
    private(set) var isServerBacked = false
    private(set) var isStreaming = false
    private(set) var canSeek = false
    private(set) var activeID: String?
    private(set) var title: String?
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0

    /// Called whenever a playback session ends (natural completion or stop).
    var onFinished: ((String?) -> Void)?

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
        id: String? = nil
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
            id: id
        )
    }

    func speak(
        _ text: String,
        server: ServerAudioClient? = nil,
        voice: String? = nil,
        speed: Double = StandardVoicePreferences.defaultSpeed,
        title: String? = nil,
        id: String? = nil
    ) {
        var pipeline = StreamingSpeechPipeline()
        var chunks = pipeline.append(text)
        chunks.append(contentsOf: pipeline.finish())
        let speakable = chunks.filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !speakable.isEmpty else {
            if isActive { stop() }
            return
        }
        beginStream(
            id: id,
            title: title,
            server: server,
            voice: voice,
            speed: speed
        )
        for chunk in speakable {
            enqueue(chunk)
        }
        finishStream()
    }

    /// Starts a streaming session driven by `enqueue(_:)` / `finishStream()`.
    func beginStream(
        id: String? = nil,
        title: String? = nil,
        server: ServerAudioClient?,
        voice: String?,
        speed: Double
    ) {
        stop()
        activeID = id
        self.title = title
        isSpeaking = true
        isPaused = false
        isPreparing = server != nil
        isServerBacked = server != nil
        isStreaming = true
        canSeek = false
        currentTime = 0
        duration = 0
        configurePlaybackSession()
        updateNowPlayingInfo()
        VoiceDiagnostics.log(
            "ReadAloud beginStream id=\(id ?? "nil") server=\(server != nil) voice=\(voice ?? "nil") speed=\(speed)"
        )
        let (stream, continuation) = AsyncStream<String>.makeStream()
        streamContinuation = continuation
        if let server {
            playbackTask = Task { [weak self] in
                await self?.playServerStream(
                    stream,
                    server: server,
                    voice: voice,
                    speed: speed
                )
            }
        } else {
            playbackTask = Task { [weak self] in
                await self?.playDeviceStream(stream)
            }
        }
    }

    func enqueue(_ chunk: String) {
        let trimmed = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isSpeaking, isStreaming else { return }
        streamContinuation?.yield(trimmed)
    }

    func finishStream() {
        streamContinuation?.finish()
        streamContinuation = nil
    }

    func setTitleIfNeeded(_ newTitle: String) {
        guard title == nil || title?.isEmpty == true else { return }
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            title = String(trimmed.prefix(90))
            updateNowPlayingInfo()
        }
    }

    func pause() {
        guard isActive, !isPaused else { return }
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

    /// Seek within the currently generated audio. Chunked streaming doesn't
    /// expose total duration, so this is only enabled when `canSeek` is set.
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
        let wasActive = isActive
        let endedID = activeID
        playbackTask?.cancel()
        playbackTask = nil
        streamContinuation?.finish()
        streamContinuation = nil
        player?.stop()
        player = nil
        synthesizer.stopSpeaking(at: .immediate)
        resetPlaybackState()
        if wasActive {
            onFinished?(endedID)
        }
    }

    private func resetPlaybackState() {
        isSpeaking = false
        isPaused = false
        isPreparing = false
        isServerBacked = false
        isStreaming = false
        canSeek = false
        activeID = nil
        title = nil
        currentTime = 0
        duration = 0
        lastNowPlayingUpdate = .distantPast
        deactivatePlaybackSession()
        clearNowPlayingInfo()
    }

    private func finish() {
        let endedID = activeID
        resetPlaybackState()
        onFinished?(endedID)
    }

    // MARK: - Device voice

    private func playDeviceStream(_ stream: AsyncStream<String>) async {
        var spokeAny = false
        for await chunk in stream {
            if Task.isCancelled { return }
            let cleaned = VoiceTextSanitizer.sanitize(chunk)
            guard !cleaned.isEmpty else { continue }
            speakDeviceChunk(cleaned)
            spokeAny = true
        }
        guard !Task.isCancelled else { return }
        guard spokeAny else {
            if isSpeaking { finish() }
            return
        }
        isPreparing = false
        // Let the synthesizer transition into speaking before treating
        // isSpeaking == false as completion.
        try? await Task.sleep(for: .milliseconds(350))
        while !Task.isCancelled, isSpeaking, synthesizer.isSpeaking || isPaused {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard !Task.isCancelled, isSpeaking else { return }
        finish()
    }

    private func speakDeviceChunk(_ cleaned: String) {
        let utterance = AVSpeechUtterance(string: cleaned)
        let defaults = NuiPreferences.defaults
        let rate = defaults.object(forKey: "nui.deviceVoiceRate") as? Double
        let pitch = defaults.object(forKey: "nui.deviceVoicePitch") as? Double
        let volume = defaults.object(forKey: "nui.deviceVoiceVolume") as? Double
        utterance.rate = Float(rate ?? 0.5)
        utterance.pitchMultiplier = Float(pitch ?? 1.0)
        utterance.volume = Float(volume ?? 1.0)
        if let identifier = defaults.string(forKey: "nui.deviceVoiceIdentifier"),
           !identifier.isEmpty,
           let voice = AVSpeechSynthesisVoice(identifier: identifier) {
            utterance.voice = voice
        }
        synthesizer.speak(utterance)
    }

    // MARK: - Server voice (Open WebUI)

    private func playServerStream(
        _ stream: AsyncStream<String>,
        server: ServerAudioClient,
        voice: String?,
        speed: Double
    ) async {
        let buffer = ReadAloudChunkBuffer()
        let collector = Task { @MainActor in
            for await chunk in stream {
                buffer.append(chunk)
            }
            buffer.finish()
        }
        defer {
            collector.cancel()
            buffer.cancelWaiter()
        }

        var index = 0
        var prefetched: (index: Int, task: Task<ServerSpeechAudio, Error>)?
        defer { prefetched?.task.cancel() }
        var fallbackToDevice = false
        var notifiedFallback = false
        var elapsedBeforeChunk: TimeInterval = 0
        let sessionID = activeID

        func fallBack(for text: String, reason: String) {
            if !notifiedFallback {
                notifiedFallback = true
                VoiceDiagnostics.log(
                    "ReadAloud server fallback id=\(sessionID ?? "nil") reason=\(reason)"
                )
                isServerBacked = false
                isPreparing = false
                updateNowPlayingInfo()
                if enableRemoteCommands {
                    NuiToastCenter.shared.show("Server voice unavailable — using device voice")
                }
            }
            prefetched?.task.cancel()
            prefetched = nil
            fallbackToDevice = true
            let cleaned = VoiceTextSanitizer.sanitize(text)
            if !cleaned.isEmpty { speakDeviceChunk(cleaned) }
        }

        VoiceDiagnostics.log("ReadAloud playServerStream start id=\(sessionID ?? "nil")")
        while !Task.isCancelled, isSpeaking {
            if index >= buffer.chunks.count {
                if buffer.done { break }
                await buffer.waitForMore(needed: index)
                continue
            }
            if Task.isCancelled { break }
            let text = buffer.chunks[index]
            if fallbackToDevice {
                let cleaned = VoiceTextSanitizer.sanitize(text)
                if !cleaned.isEmpty { speakDeviceChunk(cleaned) }
                index += 1
                continue
            }

            let synthTask: Task<ServerSpeechAudio, Error>
            if let current = prefetched, current.index == index {
                synthTask = current.task
                prefetched = nil
            } else {
                prefetched?.task.cancel()
                prefetched = nil
                synthTask = Task {
                    try await server.synthesize(
                        input: text,
                        voice: voice,
                        speed: speed
                    )
                }
            }

            let audio: ServerSpeechAudio
            do {
                audio = try await withTaskCancellationHandler {
                    try await synthTask.value
                } onCancel: {
                    synthTask.cancel()
                }
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                fallBack(for: text, reason: "chunk=\(index) synth=\(error)")
                index += 1
                continue
            }
            guard !Task.isCancelled, isSpeaking else { return }
            VoiceDiagnostics.log(
                "ReadAloud server audio chunk=\(index) bytes=\(audio.data.count) mime=\(audio.mimeType)"
            )

            // Sequential prefetch: start the next request only once the
            // current one completed, then overlap synthesis with playback.
            if prefetched == nil, index + 1 < buffer.chunks.count {
                let nextText = buffer.chunks[index + 1]
                prefetched = (
                    index + 1,
                    Task {
                        try await server.synthesize(
                            input: nextText,
                            voice: voice,
                            speed: speed
                        )
                    }
                )
            }

            guard let player = try? AVAudioPlayer(data: audio.data) else {
                let head = audio.data.prefix(16)
                    .map { String(format: "%02x", $0) }
                    .joined()
                fallBack(
                    for: text,
                    reason: "avplayer-init bytes=\(audio.data.count) mime=\(audio.mimeType) head=\(head)"
                )
                index += 1
                continue
            }
            self.player = player
            player.prepareToPlay()
            duration = elapsedBeforeChunk + player.duration
            isPreparing = false
            canSeek = false
            updateNowPlayingInfo()
            if !isPaused {
                guard player.play() else {
                    self.player = nil
                    fallBack(
                        for: text,
                        reason: "avplayer-play bytes=\(audio.data.count) mime=\(audio.mimeType)"
                    )
                    index += 1
                    continue
                }
            }
            VoiceDiagnostics.log("ReadAloud server playing chunk=\(index)")
            while self.player === player, isSpeaking, player.isPlaying || isPaused {
                if Task.isCancelled {
                    player.stop()
                    if self.player === player { self.player = nil }
                    return
                }
                currentTime = elapsedBeforeChunk + player.currentTime
                if Date().timeIntervalSince(lastNowPlayingUpdate) >= 0.5 {
                    lastNowPlayingUpdate = Date()
                    updateNowPlayingInfo()
                }
                if prefetched == nil, index + 1 < buffer.chunks.count {
                    let nextText = buffer.chunks[index + 1]
                    prefetched = (
                        index + 1,
                        Task {
                            try await server.synthesize(
                                input: nextText,
                                voice: voice,
                                speed: speed
                            )
                        }
                    )
                }
                try? await Task.sleep(for: .milliseconds(80))
            }
            if self.player === player { self.player = nil }
            elapsedBeforeChunk += player.duration
            if !isSpeaking { return }
            index += 1
        }

        guard !Task.isCancelled, isSpeaking else { return }
        if fallbackToDevice {
            isPreparing = false
            try? await Task.sleep(for: .milliseconds(350))
            while !Task.isCancelled, isSpeaking, synthesizer.isSpeaking || isPaused {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        guard !Task.isCancelled, isSpeaking else { return }
        VoiceDiagnostics.log(
            "ReadAloud playServerStream finished id=\(sessionID ?? "nil") fallback=\(fallbackToDevice)"
        )
        finish()
    }

    // MARK: - Audio session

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
            options: .notifyOthersOnDeactivation
        )
        #endif
    }

    #if DEBUG
    /// Seeds the banner for screenshot verification without playing audio.
    func applySnapshotState(
        title: String = "A full reply read aloud",
        id: String = "read-aloud-demo"
    ) {
        self.title = title
        activeID = id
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
        // Chunked live speech doesn't expose a seekable timeline; keep the
        // lock-screen skip buttons out of the Now Playing controls.
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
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
        info[MPNowPlayingInfoPropertyIsLiveStream] = true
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

@MainActor
private final class ReadAloudChunkBuffer {
    var chunks: [String] = []
    var done = false
    private var waiter: CheckedContinuation<Void, Never>?

    func append(_ chunk: String) {
        chunks.append(chunk)
        resumeWaiter()
    }

    func finish() {
        done = true
        resumeWaiter()
    }

    func waitForMore(needed: Int) async {
        if chunks.count > needed || done { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            if chunks.count > needed || done {
                continuation.resume()
            } else {
                waiter = continuation
            }
        }
    }

    func cancelWaiter() {
        resumeWaiter()
    }

    private func resumeWaiter() {
        guard let waiter else { return }
        self.waiter = nil
        waiter.resume()
    }
}
