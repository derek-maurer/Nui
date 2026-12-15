import Foundation
import NuiCore
import Observation

@MainActor
@Observable
final class RealtimeCallController {
    private(set) var isStarting = false
    private(set) var isActive = false
    private(set) var status = "Ready to call"
    private(set) var transcript = ""
    private(set) var error: String?
    private(set) var lastItemID: String?
    private(set) var muted = false
    private(set) var inputLevel: Double = 0
    private(set) var outputLevel: Double = 0
    private(set) var warning: String?
    private(set) var approval = false
    private(set) var speaking = false
    private(set) var working = false
    private(set) var userTranscript = ""
    var onUserTranscript: ((String) -> Void)?
    var onAssistantTranscriptDelta: ((String, String) -> Void)?
    var onAssistantTranscriptDone: ((String, String) -> Void)?

    private var speakingResetTask: Task<Void, Never>?
    #if DEBUG
    private var renderedAudioCount = 0
    #endif

    private let baseURL: String
    private let token: String
    private let chatID: String?
    private let modelID: String?
    private let title: String
    private let context: [(role: String, content: String)]
    private let audio = RealtimeAudioEngine()
    private var client: RealtimeClient?
    private var eventTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var generation = 0
    private var stopping = false
    private var startCuePlayed = false
    private var lastPublishedPhase: NuiVoicePhase?
    private var lastPublishedMuted: Bool?
    private var transcriptByItem: [String: String] = [:]
    /// Runs a delegated Realtime chat turn through the normal chat pipeline.
    var onDelegatedTurn: ((String) async -> String?)?

    init(
        baseURL: String,
        token: String,
        chatID: String?,
        modelID: String?,
        title: String = "Nui voice",
        messages: [ChatMessage]
    ) {
        self.baseURL = baseURL
        self.token = token
        self.chatID = chatID
        self.modelID = modelID
        self.title = title
        context = messages
            .filter { $0.role == "user" || $0.role == "assistant" }
            .suffix(100)
            .map { ($0.role, String($0.content.prefix(32_000))) }
    }

    func start() async {
        guard !isStarting, !isActive else { return }
        isStarting = true
        stopping = false
        generation += 1
        let gen = generation
        error = nil
        warning = nil
        approval = false
        speaking = false
        working = false
        muted = false
        userTranscript = ""
        inputLevel = 0
        outputLevel = 0
        NuiVoiceLiveActivity.shared.update(
            phase: .connecting,
            muted: false,
            mode: "realtime",
            title: title
        )
        lastPublishedPhase = .connecting
        lastPublishedMuted = false
        defer { isStarting = false }
        configureAudioCallbacks()
        audio.setInputSuppressed(true)
        guard await audio.start() else {
            status = "Call could not start"
            NuiVoiceLiveActivity.shared.end()
            return
        }
        do {
            let client = try makeClient()
            self.client = client
            let ready = try await client.connect()
            #if DEBUG
            print(
                "[NuiVoice] realtime connected server=\(baseURL) " +
                "model=\(ready.model ?? "unknown") voice=\(ready.voice ?? "unknown")"
            )
            #endif
            client.sendContext(messages: context)
            guard generation == gen, !stopping else {
                client.close()
                audio.stop()
                return
            }
            await VoiceCuePlayer.play(.started)
            guard generation == gen, !stopping else {
                client.close()
                audio.stop()
                return
            }
            startCuePlayed = true
            audio.setInputSuppressed(false)
            isActive = true
            status = "Live\(ready.model.map { " · \($0)" } ?? "")"
            publishVoiceActivity(phase: .live)
            attachEvents(client: client, generation: gen)
        } catch {
            guard generation == gen, !stopping else { return }
            self.error = error.localizedDescription
            status = "Call failed"
            NuiVoiceLiveActivity.shared.end()
            client?.close()
            client = nil
            audio.stop()
        }
    }

    private func makeClient() throws -> RealtimeClient {
        try RealtimeClient(
            baseURL: baseURL,
            token: token,
            chatID: chatID,
            modelID: modelID
        )
    }

    private func configureAudioCallbacks() {
        audio.onPCM = { [weak self] pcm in
            guard let self, !self.muted, !self.speaking, !self.audio.isPlayingAudio else {
                return
            }
            self.client?.appendPcm(pcm)
        }
        audio.onInputLevel = { [weak self] level in
            guard let self else { return }
            self.inputLevel = self.muted ? 0 : level
        }
        audio.onOutputLevel = { [weak self] level in
            self?.outputLevel = level
        }
        audio.onPlaybackDrained = { [weak self] in
            guard let self else { return }
            self.speaking = false
            self.outputLevel = 0
        }
        audio.onError = { [weak self] message in
            Task { @MainActor in self?.error = message }
        }
    }

    private func attachEvents(client: RealtimeClient, generation gen: Int) {
        eventTask?.cancel()
        eventTask = Task { [weak self] in
            for await event in client.events {
                guard let self, self.generation == gen, !self.stopping else { return }
                switch event {
                case .ready:
                    #if DEBUG
                    print("[NuiVoice] realtime ready")
                    #endif
                case .userTranscriptDelta(_, let delta):
                    userTranscript += delta
                case .userTranscriptDone(let itemID, let text, let failed):
                    userTranscript = failed ? "" : text
                    if failed {
                        warning = "A voice segment could not be transcribed."
                        working = false
                    } else if !text.isEmpty {
                        #if DEBUG
                        print("[NuiVoice] user transcript: \(text)")
                        #endif
                        onUserTranscript?(text)
                        working = true
                        status = "Thinking…"
                        client.respond(itemID: itemID)
                    } else {
                        working = false
                    }
                case .transcriptDelta(let itemID, let delta):
                    lastItemID = itemID
                    transcriptByItem[itemID, default: ""] += delta
                    refreshTranscript()
                    onAssistantTranscriptDelta?(itemID, delta)
                case .transcriptDone(let itemID, let text):
                    #if DEBUG
                    print("[NuiVoice] transcript done: \(text)")
                    #endif
                    lastItemID = itemID
                    working = false
                    transcriptByItem[itemID] = text
                    refreshTranscript()
                    onAssistantTranscriptDone?(itemID, text)
                case .audio(let itemID, let pcm):
                    #if DEBUG
                    if renderedAudioCount == 0 {
                        print("[NuiVoice] first response audio bytes=\(pcm.count)")
                    }
                    renderedAudioCount += 1
                    #endif
                    working = false
                    if let itemID { lastItemID = itemID }
                    audio.play(pcm)
                    markSpeaking()
                case .approval:
                    approval = true
                    status = "Review the approval in chat"
                case .delegatedResult(_, let callStatus, let answer):
                    approval = false
                    working = false
                    status = callStatus == "completed"
                        ? "Answer ready in chat"
                        : "Answer failed"
                    if !answer.isEmpty {
                        transcriptByItem["result"] = answer
                        refreshTranscript()
                    }
                case .chatCompletion(let callID, let itemID, let request, _):
                    working = true
                    status = "Working on your request…"
                    Task { [weak self] in
                        guard let self, self.generation == gen else { return }
                        let answer = await onDelegatedTurn?(request)
                        guard let answer, !answer.isEmpty else {
                            status = "Voice turn failed"
                            working = false
                            return
                        }
                        guard self.generation == gen else { return }
                        transcriptByItem[callID] = answer
                        refreshTranscript()
                        client.respond(callID: callID, itemID: itemID)
                        working = false
                        status = "Answer ready"
                    }
                case .error(let message):
                    #if DEBUG
                    print("[NuiVoice] realtime error: \(message)")
                    #endif
                    self.error = message
                    working = false
                    scheduleReconnect(generation: gen)
                case .closed:
                    #if DEBUG
                    print("[NuiVoice] realtime closed")
                    #endif
                    if self.stopping { return }
                    scheduleReconnect(generation: gen)
                }
                publishVoiceActivity()
            }
        }
    }

    /// The socket dropped without the user ending the call. Keep the audio
    /// session alive, show Reconnecting in the Live Activity and dock, and try a
    /// few fresh Realtime connections before giving up.
    private func scheduleReconnect(generation gen: Int) {
        guard self.generation == gen, !stopping, isActive, reconnectTask == nil else { return }
        status = "Reconnecting…"
        working = false
        approval = false
        speaking = false
        client?.close()
        client = nil
        reconnectTask = Task { @MainActor [weak self] in
            guard let self else { return }
            self.publishVoiceActivity(phase: .reconnecting)
            let delays: [Duration] = [.seconds(1), .seconds(2), .seconds(4)]
            for delay in delays {
                if Task.isCancelled || self.stopping { break }
                try? await Task.sleep(for: delay)
                if Task.isCancelled || self.stopping { break }
                self.generation += 1
                let newGen = self.generation
                do {
                    let client = try self.makeClient()
                    let ready = try await client.connect()
                    guard self.generation == newGen, !self.stopping else {
                        client.close()
                        return
                    }
                    client.sendContext(messages: self.context)
                    self.client?.close()
                    self.client = client
                    self.error = nil
                    self.isActive = true
                    self.status = "Live\(ready.model.map { " · \($0)" } ?? "")"
                    self.reconnectTask = nil
                    self.publishVoiceActivity(phase: .live)
                    self.attachEvents(client: client, generation: newGen)
                    return
                } catch {
                    self.error = error.localizedDescription
                }
            }
            self.reconnectTask = nil
            guard !self.stopping else { return }
            self.error = "Call disconnected"
            self.status = "Call disconnected"
            self.isActive = false
            self.startCuePlayed = false
            self.audio.finish(playEndCue: true)
            NuiVoiceLiveActivity.shared.end()
        }
    }

    var isReconnecting: Bool { reconnectTask != nil }

    func respond() {
        guard let lastItemID else { return }
        client?.respond(itemID: lastItemID)
    }

    func interrupt() {
        guard let lastItemID else { return }
        let samples = audio.renderedSamples
        audio.interrupt()
        client?.truncate(itemID: lastItemID, renderedSamples: samples, latencyMillis: 120)
        speaking = false
        outputLevel = 0
        publishVoiceActivity()
    }

    func stopAssistantTurn() {
        interrupt()
        working = false
        status = "Live"
        publishVoiceActivity()
    }

    func toggleMute() {
        muted.toggle()
        if muted { inputLevel = 0 }
        publishVoiceActivity()
    }

    func retry() {
        stop(playEndCue: false)
        Task { await start() }
    }

    func stop() {
        stop(playEndCue: true)
    }

    private func stop(playEndCue: Bool) {
        let wasActive = isActive || startCuePlayed
        let wasStarting = isStarting
        if wasActive || wasStarting {
            VoiceCuePlayer.cancel()
        }
        stopping = true
        generation += 1
        reconnectTask?.cancel()
        reconnectTask = nil
        speakingResetTask?.cancel()
        speakingResetTask = nil
        eventTask?.cancel()
        eventTask = nil
        audio.finish(playEndCue: playEndCue && wasActive)
        client?.close()
        client = nil
        isActive = false
        startCuePlayed = false
        working = false
        speaking = false
        approval = false
        inputLevel = 0
        outputLevel = 0
        muted = false
        userTranscript = ""
        status = "Call ended"
        NuiVoiceLiveActivity.shared.end()
    }

    private func markSpeaking() {
        speaking = true
        publishVoiceActivity()
        speakingResetTask?.cancel()
        speakingResetTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            self?.speaking = false
            self?.outputLevel = 0
            self?.publishVoiceActivity()
        }
    }

    private var activityPhase: NuiVoicePhase {
        if reconnectTask != nil { return .reconnecting }
        if stopping || error != nil { return .ended }
        if isActive { return .live }
        if isStarting { return .connecting }
        return .ended
    }

    private func publishVoiceActivity(phase: NuiVoicePhase? = nil) {
        let phase = phase ?? activityPhase
        guard phase != lastPublishedPhase || muted != lastPublishedMuted else { return }
        lastPublishedPhase = phase
        lastPublishedMuted = muted
        NuiVoiceLiveActivity.shared.update(
            phase: phase,
            muted: muted,
            mode: "realtime",
            title: title
        )
    }

    private func refreshTranscript() {
        transcript = transcriptByItem
            .sorted { $0.key < $1.key }
            .map(\.value)
            .joined(separator: "\n")
    }
}
