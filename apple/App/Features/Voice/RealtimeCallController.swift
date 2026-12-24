import Foundation
import NuiCore
import Observation

struct RealtimeDelegatedRequest: Sendable, Equatable {
    let callID: String
    let itemID: String
    let request: String
    let inputItemID: String?
}

struct RealtimeDelegatedReply: Sendable, Equatable {
    let answer: String
    let status: String
}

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
    private(set) var delegatedStatus: String?
    private(set) var userTranscript = ""
    var onUserTranscript: ((String) -> Void)?
    var onAssistantTranscriptDelta: ((String, String) -> Void)?
    var onAssistantTranscriptDone: ((String, String) -> Void)?
    /// Runs a delegated Realtime chat turn through the normal chat pipeline.
    var onDelegatedTurn: ((RealtimeDelegatedRequest) async -> RealtimeDelegatedReply?)?
    /// Persists spoken transcript fragments with voice metadata.
    var onSpeechPersisted: ((String, String) async -> Bool)?
    /// Persists a server-delivered delegated result (idempotent upsert).
    var onDelegatedResult: ((String, String?, String, String) async -> Void)?
    /// Clears any live delegated-turn UI / pending decisions on cancel.
    var onCancelDelegatedTurn: (() -> Void)?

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
    private var delegatedTask: Task<Void, Never>?
    private var delegatedTurnActive = false
    private var pendingSpeech: [String: String] = [:]
    private var activeResponseID: String?
    private var interruptedResponseIDs: Set<String> = []
    private var interruptedItemIDs: Set<String> = []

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
        let visible = messages.filter { $0.role == "user" || $0.role == "assistant" }
        var selected: [(role: String, content: String)] = []
        var total = 0
        for message in visible.reversed() {
            if selected.count >= 100 { break }
            let content = String(message.content.prefix(32_000))
            if content.isEmpty { continue }
            if total + content.count > 64_000 { break }
            total += content.count
            selected.append((message.role, content))
        }
        context = selected.reversed()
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
        delegatedStatus = nil
        delegatedTurnActive = false
        delegatedTask?.cancel()
        delegatedTask = nil
        pendingSpeech.removeAll()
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
            self.error = Self.message(for: error)
            status = "Call failed"
            NuiVoiceLiveActivity.shared.end()
            client?.close()
            client = nil
            audio.stop()
        }
    }

    private static func message(for error: Error) -> String {
        if let nui = error as? NuiError { return nui.userMessage }
        if let urlError = error as? URLError, urlError.code == .cancelled {
            return "The call was cancelled."
        }
        return error.localizedDescription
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
                        if !delegatedTurnActive { working = false }
                    } else if !text.isEmpty {
                        #if DEBUG
                        print("[NuiVoice] user transcript: \(text)")
                        #endif
                        onUserTranscript?(text)
                        working = true
                        if !delegatedTurnActive { status = "Thinking…" }
                        client.respond(itemID: itemID)
                    } else if !delegatedTurnActive {
                        working = false
                    }
                case .responseStarted(let id):
                    activeResponseID = id
                case .responseDone(let id):
                    if activeResponseID == id { activeResponseID = nil }
                    interruptedResponseIDs.remove(id)
                case .transcriptDelta(let itemID, let delta):
                    guard !interruptedItemIDs.contains(itemID) else { continue }
                    lastItemID = itemID
                    transcriptByItem[itemID, default: ""] += delta
                    refreshTranscript()
                    onAssistantTranscriptDelta?(itemID, delta)
                case .transcriptDone(let itemID, let text):
                    guard !interruptedItemIDs.contains(itemID) else { continue }
                    #if DEBUG
                    print("[NuiVoice] transcript done: \(text)")
                    #endif
                    lastItemID = itemID
                    if !delegatedTurnActive { working = false }
                    transcriptByItem[itemID] = text
                    refreshTranscript()
                    onAssistantTranscriptDone?(itemID, text)
                    persistSpeech(itemID: itemID, text: text)
                case .audio(let itemID, let responseID, let pcm):
                    if let responseID, interruptedResponseIDs.contains(responseID) {
                        continue
                    }
                    if let itemID, interruptedItemIDs.contains(itemID) {
                        continue
                    }
                    #if DEBUG
                    if renderedAudioCount == 0 {
                        print("[NuiVoice] first response audio bytes=\(pcm.count)")
                    }
                    renderedAudioCount += 1
                    #endif
                    if !delegatedTurnActive { working = false }
                    if let itemID { lastItemID = itemID }
                    audio.play(pcm)
                    markSpeaking()
                case .approval:
                    approval = true
                    status = "Review the approval in chat"
                case .delegatedResult(
                    let callID,
                    let inputItemID,
                    let callStatus,
                    let answer
                ):
                    approval = false
                    if delegatedTask == nil {
                        delegatedTurnActive = false
                        working = false
                    }
                    status = callStatus == "completed"
                        ? "Answer ready in chat"
                        : "Answer failed"
                    if !answer.isEmpty {
                        transcriptByItem[callID] = answer
                        refreshTranscript()
                        if let onDelegatedResult {
                            Task { await onDelegatedResult(callID, inputItemID, callStatus, answer) }
                        }
                    }
                case .chatCompletion(let callID, let itemID, let request, let inputItemID):
                    delegatedTurnActive = true
                    working = true
                    delegatedStatus = nil
                    status = "Working on your request…"
                    delegatedTask?.cancel()
                    let delegated = RealtimeDelegatedRequest(
                        callID: callID,
                        itemID: itemID,
                        request: request,
                        inputItemID: inputItemID
                    )
                    delegatedTask = Task { [weak self] in
                        guard let self else { return }
                        let reply = await self.onDelegatedTurn?(delegated)
                        guard !Task.isCancelled,
                              self.generation == gen,
                              !self.stopping
                        else { return }
                        self.delegatedTurnActive = false
                        self.delegatedStatus = nil
                        self.delegatedTask = nil
                        let status = reply?.status ?? "failed"
                        let answer = reply?.answer.isEmpty == false
                            ? reply!.answer
                            : "The chat turn failed."
                        self.transcriptByItem[delegated.callID] = answer
                        self.refreshTranscript()
                        self.client?.sendResult(
                            callID: delegated.callID,
                            status: status,
                            answer: answer
                        )
                        self.client?.respond(callID: delegated.callID)
                        self.working = false
                        self.status = status == "completed"
                            ? "Answer ready in chat"
                            : "Answer failed"
                        self.publishVoiceActivity()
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
        delegatedStatus = nil
        cancelDelegatedTurn(notify: true)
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
                    self.error = Self.message(for: error)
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
        let samples = audio.renderedSamples
        // Always stop local playback first — even if the provider events have
        // no item/response IDs to cancel, the Stop button must silence the
        // assistant immediately.
        audio.interrupt()
        if let responseID = activeResponseID {
            interruptedResponseIDs.insert(responseID)
            client?.cancel(responseID: responseID)
            activeResponseID = nil
        }
        if let lastItemID {
            interruptedItemIDs.insert(lastItemID)
            client?.truncate(
                itemID: lastItemID,
                renderedSamples: samples,
                latencyMillis: 120
            )
        }
        speaking = false
        outputLevel = 0
        publishVoiceActivity()
    }

    func stopAssistantTurn() {
        interrupt()
        cancelDelegatedTurn(notify: true)
        working = false
        delegatedStatus = nil
        approval = false
        status = "Live"
        publishVoiceActivity()
    }

    func toggleMute() {
        muted.toggle()
        if muted { inputLevel = 0 }
        publishVoiceActivity()
    }

    /// Shows live tool/search progress from the delegated chat turn in the dock.
    func setDelegatedStatus(_ text: String?) {
        guard delegatedTurnActive else { return }
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = (trimmed?.isEmpty ?? true) ? nil : trimmed
        if delegatedStatus != next {
            delegatedStatus = next
        }
    }

    func setApproval(_ value: Bool) {
        guard approval != value else { return }
        approval = value
        if value {
            status = "Review the approval in chat"
        } else if delegatedTurnActive {
            status = "Working on your request…"
        }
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
        cancelDelegatedTurn(notify: true)
        flushPendingSpeech()
        audio.finish(playEndCue: playEndCue && wasActive)
        client?.close()
        client = nil
        isActive = false
        startCuePlayed = false
        working = false
        delegatedStatus = nil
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

    private func cancelDelegatedTurn(notify: Bool) {
        delegatedTask?.cancel()
        delegatedTask = nil
        let wasActive = delegatedTurnActive
        delegatedTurnActive = false
        delegatedStatus = nil
        if wasActive, notify {
            onCancelDelegatedTurn?()
        }
    }

    private func persistSpeech(itemID: String, text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        pendingSpeech[itemID] = text
        guard let onSpeechPersisted else { return }
        Task { [weak self] in
            let persisted = await onSpeechPersisted(itemID, text)
            guard persisted, let self, self.pendingSpeech[itemID] == text else { return }
            self.pendingSpeech.removeValue(forKey: itemID)
        }
    }

    private func flushPendingSpeech() {
        guard let onSpeechPersisted, !pendingSpeech.isEmpty else {
            pendingSpeech.removeAll()
            return
        }
        let snapshot = pendingSpeech
        pendingSpeech.removeAll()
        for (itemID, text) in snapshot {
            Task { _ = await onSpeechPersisted(itemID, text) }
        }
    }
}
