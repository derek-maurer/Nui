import AVFoundation
import Foundation
import NuiCore
import Observation
import SwiftUI
import WatchKit

@MainActor
@Observable
final class WatchModel {
    enum Phase: Equatable {
        case waiting
        case loading
        case ready
        case unsupported(String)
        case failed(String)
    }

    enum PushToTalkState: Equatable {
        case idle
        case recording
        case transcribing
        case sending
    }

    // MARK: Connection and chat

    private(set) var phase: Phase = .waiting
    private(set) var connection: NuiWatchConnectionPayload?
    private(set) var models: [ChatModel] = []
    private(set) var selectedModelID: String?
    private(set) var messages: [ChatMessage] = []
    private(set) var conversationID: String?
    private(set) var chatTitle = "New Chat"
    private(set) var statusText: String?
    private(set) var errorMessage: String?

    // MARK: Push to talk

    private(set) var pushToTalkState: PushToTalkState = .idle
    private(set) var recordLevel: Double = 0

    // MARK: Realtime call

    private(set) var realtimeController: RealtimeCallController?
    private(set) var isStartingRealtimeCall = false

    // MARK: Read aloud

    let speaker = WatchSpeaker()

    // MARK: Internals

    @ObservationIgnored private var api: OpenWebUIClient?
    @ObservationIgnored private var audioClient: ServerAudioClient?
    @ObservationIgnored private var sync: WatchSync?
    @ObservationIgnored private var cachedPayload: NuiWatchConnectionPayload?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var pttTask: Task<Void, Never>?
    @ObservationIgnored private var activeSocket: OpenWebUISocketClient?
    @ObservationIgnored private var recorder: WatchPushToTalkRecorder?
    @ObservationIgnored private var pttLease: VoiceAudioSession.Lease?
    @ObservationIgnored private var pttPressActive = false
    @ObservationIgnored private var pttMaxTimer: Timer?
    @ObservationIgnored private var configGeneration = 0
    @ObservationIgnored private var lastPhoneSelectedModelID: String?
    @ObservationIgnored private var micPermissionGranted = false
    private(set) var isSending = false
    @ObservationIgnored private var pendingRealtimeUserMessageID: String?
    @ObservationIgnored private var realtimeCallDidDelegate = false

    private static let realtimeTranscriptMarker = "nuiRealtimeTranscript"
    private static let maxPushToTalkSeconds: TimeInterval = 30
    private static let minPushToTalkSeconds: TimeInterval = 0.3

    init() {
        cachedPayload = WatchConnectionStore.load()
    }

    // MARK: Computed state

    var selectedModel: ChatModel? {
        if let selectedModelID,
           let match = models.first(where: { $0.id == selectedModelID }) {
            return match
        }
        return models.first
    }

    var canPushToTalk: Bool {
        phase == .ready
            && api != nil
            && selectedModel != nil
            && pushToTalkState == .idle
            && !isSending
            && realtimeController == nil
    }

    var canStartRealtimeCall: Bool {
        phase == .ready
            && api != nil
            && selectedModel != nil
            && pushToTalkState == .idle
            && !isSending
            && !isStartingRealtimeCall
            && realtimeController == nil
    }

    var canChangeModel: Bool {
        phase == .ready
            && pushToTalkState == .idle
            && !isSending
            && !isStartingRealtimeCall
            && realtimeController == nil
    }

    // MARK: Lifecycle

    func start() {
        if sync == nil {
            let sync = WatchSync { [weak self] payload in
                self?.receive(payload)
            }
            self.sync = sync
            sync.activate()
        }
        if let cachedPayload {
            self.cachedPayload = nil
            receive(cachedPayload)
        }
        Task { await prepareMicrophonePermission() }
    }

    func handleScenePhase(_ scenePhase: ScenePhase) {
        if scenePhase == .active {
            Task { await prepareMicrophonePermission() }
            sync?.requestConnection()
        } else {
            interruptPushToTalk()
        }
    }

    func requestConnectionFromPhone() {
        sync?.requestConnection()
    }

    func retryConnection() {
        guard let connection else { return }
        guard connection.isSupported else {
            phase = .unsupported("Open WebUI connections only on Apple Watch.")
            return
        }
        configure(with: connection)
    }

    private func prepareMicrophonePermission() async {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            micPermissionGranted = true
        case .undetermined:
            let granted = await AVAudioApplication.requestRecordPermission()
            micPermissionGranted = granted
        case .denied:
            micPermissionGranted = false
        @unknown default:
            micPermissionGranted = false
        }
    }

    // MARK: Connection sync

    private func receive(_ payload: NuiWatchConnectionPayload?) {
        guard let payload else {
            resetSession()
            connection = nil
            WatchConnectionStore.clear()
            phase = .waiting
            return
        }
        guard payload.isSupported else {
            resetSession()
            connection = payload
            WatchConnectionStore.save(payload)
            phase = .unsupported("Open WebUI connections only on Apple Watch.")
            return
        }
        let sameSession = connection?.connection.id == payload.connection.id
            && connection?.connection.baseURL == payload.connection.baseURL
            && connection?.accountID == payload.accountID
            && connection?.token == payload.token
        connection = payload
        WatchConnectionStore.save(payload)
        if sameSession, phase == .ready || phase == .loading {
            if payload.selectedModelID != lastPhoneSelectedModelID {
                lastPhoneSelectedModelID = payload.selectedModelID
                if let id = payload.selectedModelID,
                   models.contains(where: { $0.id == id }) {
                    selectedModelID = id
                    persistSelectedModel()
                }
            }
            return
        }
        configure(with: payload)
    }

    private func resetSession() {
        endRealtimeCall()
        speaker.stop()
        if pushToTalkState == .recording {
            interruptPushToTalk()
        }
        loadTask?.cancel()
        loadTask = nil
        pttTask?.cancel()
        pttTask = nil
        activeSocket = nil
        pttPressActive = false
        pushToTalkState = .idle
        recordLevel = 0
        pttMaxTimer?.invalidate()
        pttMaxTimer = nil
        recorder?.cancel()
        recorder = nil
        releasePushToTalkLease()
        configGeneration += 1
        messages = []
        conversationID = nil
        chatTitle = "New Chat"
        models = []
        selectedModelID = nil
        errorMessage = nil
        statusText = nil
        pendingRealtimeUserMessageID = nil
        realtimeCallDidDelegate = false
    }

    private func configure(with payload: NuiWatchConnectionPayload) {
        resetSession()
        let generation = configGeneration
        connection = payload
        phase = .loading
        lastPhoneSelectedModelID = payload.selectedModelID
        api = try? OpenWebUIClient(
            baseURL: payload.connection.baseURL,
            token: payload.token,
            customHeaders: payload.connection.headers
        )
        audioClient = try? ServerAudioClient(
            baseURL: payload.connection.baseURL,
            token: payload.token,
            customHeaders: payload.connection.headers
        )
        guard api != nil, audioClient != nil else {
            phase = .failed("The saved connection is invalid.")
            return
        }
        loadTask = Task { @MainActor [weak self] in
            await self?.bootstrap(generation: generation, payload: payload)
        }
    }

    private func bootstrap(generation: Int, payload: NuiWatchConnectionPayload) async {
        guard let api else { return }
        do {
            let loaded = try await api.listModels()
            guard generation == configGeneration, !Task.isCancelled else { return }
            guard !loaded.isEmpty else {
                phase = .failed("No chat models are available.")
                return
            }
            models = loaded
            let scope = payload.scopeKey
            let stored = NuiPreferences.defaults.string(forKey: "watch.selectedModel.\(scope)")
            let preferred = [stored, payload.selectedModelID]
                .compactMap { $0 }
                .first { id in loaded.contains(where: { $0.id == id }) }
            selectedModelID = preferred ?? loaded.first?.id
            persistSelectedModel()
            if let storedConversation = NuiPreferences.defaults.string(
                forKey: "watch.conversation.\(scope)"
            ), !storedConversation.isEmpty {
                await loadStoredConversation(id: storedConversation, generation: generation)
            }
            guard generation == configGeneration, !Task.isCancelled else { return }
            phase = .ready
        } catch {
            guard generation == configGeneration, !Task.isCancelled else { return }
            phase = .failed(
                (error as? NuiError)?.userMessage ?? "The server could not be reached."
            )
        }
    }

    private func loadStoredConversation(id: String, generation: Int) async {
        guard let api else { return }
        do {
            let snapshot = try await api.loadChat(id: id)
            guard generation == configGeneration, !Task.isCancelled, messages.isEmpty else {
                return
            }
            messages = snapshot.messages.filter { $0.role == "user" || $0.role == "assistant" }
            conversationID = snapshot.conversationID.isEmpty ? id : snapshot.conversationID
            chatTitle = snapshot.title.isEmpty ? "New Chat" : snapshot.title
        } catch {
            guard generation == configGeneration, let scope = connection?.scopeKey else {
                return
            }
            NuiPreferences.defaults.removeObject(forKey: "watch.conversation.\(scope)")
        }
    }

    // MARK: Models

    func selectModel(_ id: String) {
        guard canChangeModel, models.contains(where: { $0.id == id }) else { return }
        selectedModelID = id
        persistSelectedModel()
    }

    private func persistSelectedModel() {
        guard let scope = connection?.scopeKey else { return }
        if let selectedModelID {
            NuiPreferences.defaults.set(selectedModelID, forKey: "watch.selectedModel.\(scope)")
        } else {
            NuiPreferences.defaults.removeObject(forKey: "watch.selectedModel.\(scope)")
        }
    }

    private func persistConversationID() {
        guard let scope = connection?.scopeKey else { return }
        if let conversationID, !conversationID.isEmpty {
            NuiPreferences.defaults.set(conversationID, forKey: "watch.conversation.\(scope)")
        } else {
            NuiPreferences.defaults.removeObject(forKey: "watch.conversation.\(scope)")
        }
    }

    // MARK: Chat

    func startNewChat() {
        guard canPushToTalk else { return }
        speaker.stop()
        messages = []
        conversationID = nil
        chatTitle = "New Chat"
        statusText = nil
        errorMessage = nil
        persistConversationID()
    }

    func cancelSending() {
        guard isSending else { return }
        pttTask?.cancel()
        pushToTalkState = .idle
        if let activeSocket {
            self.activeSocket = nil
            Task { await activeSocket.close() }
        }
    }

    func toggleReadAloud(_ message: ChatMessage) {
        guard message.role == "assistant",
              !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              pushToTalkState != .recording,
              realtimeController == nil
        else { return }
        speaker.toggle(id: message.id, text: message.content)
    }

    // MARK: Push to talk

    func pushToTalkPressed() {
        guard canPushToTalk, !pttPressActive else { return }
        pttPressActive = true
        errorMessage = nil
        speaker.stop()
        if micPermissionGranted {
            startRecording()
        } else {
            Task { @MainActor [weak self] in
                let granted = await AVAudioApplication.requestRecordPermission()
                guard let self else { return }
                self.micPermissionGranted = granted
                guard self.pttPressActive else { return }
                if granted {
                    self.startRecording()
                } else {
                    self.pttPressActive = false
                    self.errorMessage = WatchPushToTalkError.permissionDenied.localizedDescription
                    WKInterfaceDevice.current().play(.failure)
                }
            }
        }
    }

    func pushToTalkReleased() {
        guard pttPressActive else { return }
        pttPressActive = false
        guard pushToTalkState == .recording else { return }
        finishRecording()
    }

    func interruptPushToTalk() {
        guard pushToTalkState == .recording else {
            pttPressActive = false
            return
        }
        pttPressActive = false
        pttMaxTimer?.invalidate()
        pttMaxTimer = nil
        recorder?.cancel()
        recorder = nil
        recordLevel = 0
        releasePushToTalkLease()
        pushToTalkState = .idle
        WKInterfaceDevice.current().play(.stop)
    }

    private func startRecording() {
        guard pttPressActive, pushToTalkState == .idle, recorder == nil, realtimeController == nil else {
            return
        }
        do {
            let lease = try VoiceAudioSession.acquire(.standardVoice)
            pttLease = lease
            let recorder = WatchPushToTalkRecorder()
            try recorder.start { [weak self] level in
                self?.recordLevel = level
            }
            self.recorder = recorder
            recordLevel = 0
            pushToTalkState = .recording
            WKInterfaceDevice.current().play(.start)
            pttMaxTimer?.invalidate()
            let maxTimer = Timer(
                timeInterval: Self.maxPushToTalkSeconds,
                repeats: false
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.maxDurationReached()
                }
            }
            RunLoop.main.add(maxTimer, forMode: .common)
            pttMaxTimer = maxTimer
        } catch {
            releasePushToTalkLease()
            pttPressActive = false
            errorMessage = error.localizedDescription
            WKInterfaceDevice.current().play(.failure)
        }
    }

    private func maxDurationReached() {
        guard pushToTalkState == .recording else { return }
        pttPressActive = false
        finishRecording()
    }

    private func finishRecording() {
        pttMaxTimer?.invalidate()
        pttMaxTimer = nil
        guard let recorder else { return }
        let result = recorder.stop()
        self.recorder = nil
        recordLevel = 0
        releasePushToTalkLease()
        guard result.duration >= Self.minPushToTalkSeconds,
              let data = result.data,
              !data.isEmpty
        else {
            pushToTalkState = .idle
            errorMessage = result.duration < Self.minPushToTalkSeconds
                ? "Hold the button while you speak."
                : WatchPushToTalkError.empty.localizedDescription
            WKInterfaceDevice.current().play(.failure)
            return
        }
        pushToTalkState = .transcribing
        WKInterfaceDevice.current().play(.stop)
        pttTask?.cancel()
        pttTask = Task { @MainActor [weak self] in
            await self?.transcribeAndSend(data: data)
        }
    }

    private func transcribeAndSend(data: Data) async {
        guard let audioClient else {
            finishPushToTalk(error: "Not connected to a server.")
            return
        }
        do {
            let text = try await audioClient.transcribe(audio: data)
            guard !Task.isCancelled else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                finishPushToTalk(error: WatchPushToTalkError.empty.localizedDescription)
                return
            }
            pushToTalkState = .sending
            await sendUtterance(trimmed)
            guard !Task.isCancelled else { return }
            pushToTalkState = .idle
            pttTask = nil
        } catch {
            guard !Task.isCancelled else { return }
            finishPushToTalk(
                error: (error as? NuiError)?.userMessage ?? error.localizedDescription
            )
        }
    }

    private func finishPushToTalk(error: String) {
        pushToTalkState = .idle
        pttTask = nil
        errorMessage = error
        WKInterfaceDevice.current().play(.failure)
    }

    private func releasePushToTalkLease() {
        if let lease = pttLease {
            VoiceAudioSession.release(lease)
            pttLease = nil
        }
    }

    // MARK: Chat turns

    private func sendUtterance(_ text: String) async {
        guard let api, let model = selectedModel else {
            errorMessage = "Choose a model first."
            return
        }
        isSending = true
        errorMessage = nil
        statusText = nil
        let now = Int64(Date().timeIntervalSince1970)
        let user = ChatMessage(
            id: UUID().uuidString.lowercased(),
            role: "user",
            content: text,
            parentID: messages.last?.id,
            timestamp: now,
            model: model.id,
            done: true,
            raw: [:]
        )
        let assistantID = UUID().uuidString.lowercased()
        let assistant = ChatMessage(
            id: assistantID,
            role: "assistant",
            content: "",
            parentID: user.id,
            timestamp: now,
            model: model.id,
            done: false,
            raw: [:]
        )
        if conversationID == nil {
            chatTitle = Self.title(from: text)
        }
        messages.append(user)
        messages.append(assistant)
        _ = await runTurn(
            api: api,
            model: model,
            user: user,
            assistantID: assistantID,
            voice: false
        )
        isSending = false
        statusText = nil
    }

    private func runTurn(
        api: OpenWebUIClient,
        model: ChatModel,
        user: ChatMessage,
        assistantID: String,
        voice: Bool
    ) async -> RealtimeDelegatedReply? {
        let title = chatTitle.isEmpty ? Self.title(from: user.content) : chatTitle
        chatTitle = title
        if conversationID == nil {
            do {
                let created = try await api.saveChat(
                    conversationID: nil,
                    title: title,
                    model: model.id,
                    messages: Array(messages.dropLast())
                )
                conversationID = created
                persistConversationID()
            } catch {
                let message = (error as? NuiError)?.userMessage
                    ?? "The conversation could not be created."
                failAssistant(assistantID, message: message)
                return RealtimeDelegatedReply(answer: message, status: "failed")
            }
        }
        guard let chatID = conversationID else {
            let message = "The conversation was not created."
            failAssistant(assistantID, message: message)
            return RealtimeDelegatedReply(answer: message, status: "failed")
        }
        let requestMessages = Array(messages.dropLast())
        var accumulator = DelegatedTurnAccumulator()
        var terminalError: String?
        var cancelled = false
        var socketAccepted = false
        var acceptedSocket: OpenWebUISocketClient?

        do {
            let turn = try await api.startSocketTurn(
                chatID: chatID,
                assistantID: assistantID,
                parentID: user.parentID,
                userMessage: user,
                model: model.id,
                messages: requestMessages,
                webSearch: false,
                voice: voice,
                toolIDs: [],
                params: [:]
            )
            socketAccepted = true
            acceptedSocket = turn.socket
            activeSocket = turn.socket
            var stopTurn = false
            for try await event in turn.events {
                if Task.isCancelled {
                    cancelled = true
                    break
                }
                switch event {
                case .replace(let content):
                    accumulator.apply(event)
                    updateAssistant(assistantID) { $0.content = content }
                case .text(let delta):
                    accumulator.apply(event)
                    updateAssistant(assistantID) { $0.content += delta }
                case .reasoningReplace(let delta):
                    updateAssistant(assistantID) {
                        $0.reasoning = ($0.reasoning ?? "") + delta
                    }
                case .sources(let sources):
                    updateAssistant(assistantID) { $0.raw["sources"] = sources }
                case .status(let status):
                    accumulator.apply(event)
                    let text = status.hidden || status.done
                        ? nil
                        : NuiToolStatusText.friendly(status.description)
                    statusText = text
                    if voice {
                        realtimeController?.setDelegatedStatus(text)
                    }
                case .askUser:
                    accumulator.apply(event)
                    terminalError = "This reply needs your input on another device."
                    stopTurn = true
                case .approval:
                    accumulator.apply(event)
                    terminalError = "This reply needs approval on another device."
                    stopTurn = true
                case .completed:
                    accumulator.apply(event)
                    stopTurn = true
                case .cancelled:
                    accumulator.apply(event)
                    cancelled = true
                    stopTurn = true
                case .error(let message):
                    accumulator.apply(event)
                    terminalError = message
                    stopTurn = true
                }
                if stopTurn { break }
            }
        } catch is CancellationError {
            cancelled = true
        } catch {
            if socketAccepted {
                terminalError = (error as? NuiError)?.userMessage
                    ?? "The response was interrupted."
            }
        }
        if let acceptedSocket {
            activeSocket = nil
            await acceptedSocket.close()
        }
        if !socketAccepted, !cancelled, terminalError == nil {
            do {
                for try await event in api.streamChat(
                    model: model.id,
                    messages: requestMessages,
                    webSearch: false
                ) {
                    if Task.isCancelled {
                        cancelled = true
                        break
                    }
                    switch event {
                    case .text(let delta):
                        accumulator.apply(.text(delta))
                        updateAssistant(assistantID) { $0.content += delta }
                    case .reasoning(let delta):
                        updateAssistant(assistantID) {
                            $0.reasoning = ($0.reasoning ?? "") + delta
                        }
                    case .sources(let sources):
                        updateAssistant(assistantID) { $0.raw["sources"] = sources }
                    case .status(let description):
                        let friendly = NuiToolStatusText.friendly(description)
                        statusText = friendly.isEmpty ? nil : friendly
                    case .done:
                        break
                    case .interrupted(let message):
                        terminalError = message
                    }
                }
            } catch let error as NuiError where error == .cancelled {
                cancelled = true
            } catch is CancellationError {
                cancelled = true
            } catch {
                terminalError = (error as? NuiError)?.userMessage
                    ?? "The response was interrupted."
            }
        }
        if Task.isCancelled { cancelled = true }
        statusText = nil

        let replyStatus = cancelled
            ? "cancelled"
            : (terminalError != nil ? "failed" : (accumulator.terminal ?? "completed"))
        let currentContent = messages.first(where: { $0.id == assistantID })?.content ?? ""
        let fallbackAnswer = accumulator.answer()
        let answer: String
        if !accumulator.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            answer = accumulator.content
        } else if !currentContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            answer = currentContent
        } else {
            answer = fallbackAnswer
        }
        let messageError: String?
        if replyStatus == "completed" {
            messageError = nil
        } else if cancelled {
            messageError = "Response stopped."
        } else {
            messageError = terminalError
                ?? accumulator.errorMessage
                ?? "The chat turn failed."
        }
        updateAssistant(assistantID) { message in
            message.content = answer
            message.done = true
            message.errorMessage = messageError
        }
        if !socketAccepted, !Task.isCancelled {
            do {
                let savedID = try await api.saveChat(
                    conversationID: conversationID,
                    title: title,
                    model: model.id,
                    messages: messages
                )
                if conversationID != savedID {
                    conversationID = savedID
                    persistConversationID()
                }
            } catch {
                // The local transcript is still on screen.
            }
        }
        return RealtimeDelegatedReply(answer: answer, status: replyStatus)
    }

    private func failAssistant(_ id: String, message: String) {
        updateAssistant(id) { assistant in
            if assistant.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                assistant.content = message
            }
            assistant.done = true
            assistant.errorMessage = message
        }
        statusText = nil
        errorMessage = message
    }

    private func updateAssistant(_ id: String, _ mutate: (inout ChatMessage) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        mutate(&messages[index])
    }

    // MARK: Realtime call

    func startRealtimeCall() {
        guard canStartRealtimeCall,
              let payload = connection,
              let model = selectedModel
        else { return }
        speaker.stop()
        errorMessage = nil
        statusText = nil
        isStartingRealtimeCall = true
        realtimeCallDidDelegate = false
        pendingRealtimeUserMessageID = nil
        let controller = RealtimeCallController(
            baseURL: payload.connection.baseURL,
            token: payload.token,
            chatID: conversationID,
            modelID: model.id,
            title: chatTitle.isEmpty ? "Nui voice" : chatTitle,
            messages: messages
        )
        controller.onDelegatedTurn = { [weak self] request in
            guard let self else { return nil }
            return await self.runDelegatedTurn(request)
        }
        controller.onUserTranscript = { [weak self] text in
            self?.appendRealtimeUserTranscript(text)
        }
        controller.onAssistantTranscriptDone = { [weak self] itemID, text in
            self?.appendRealtimeAssistantTranscript(itemID: itemID, text: text)
        }
        controller.onDelegatedResult = { [weak self] callID, inputItemID, status, answer in
            await self?.persistDelegatedResult(
                callID: callID,
                inputItemID: inputItemID,
                status: status,
                answer: answer
            )
        }
        controller.onCancelDelegatedTurn = { [weak self] in
            self?.cancelPendingDelegatedTurn()
        }
        realtimeController = controller
        Task { @MainActor [weak self] in
            await controller.start()
            guard let self else { return }
            self.isStartingRealtimeCall = false
        }
    }

    func endRealtimeCall() {
        guard let controller = realtimeController else { return }
        speaker.stop()
        controller.stop()
        realtimeController = nil
        isStartingRealtimeCall = false
        realtimeCallDidDelegate = false
        pendingRealtimeUserMessageID = nil
    }

    func retryRealtimeCall() {
        guard let controller = realtimeController else {
            startRealtimeCall()
            return
        }
        isStartingRealtimeCall = true
        controller.retry()
        Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                return
            }
            while let self, self.realtimeController === controller,
                  controller.isStarting {
                do {
                    try await Task.sleep(for: .milliseconds(100))
                } catch {
                    return
                }
                if Task.isCancelled { return }
            }
            self?.isStartingRealtimeCall = false
        }
    }

    func runDelegatedTurn(_ request: RealtimeDelegatedRequest) async -> RealtimeDelegatedReply? {
        let prompt = request.request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, let api, let model = selectedModel else { return nil }
        realtimeCallDidDelegate = true
        let userMeta = VoiceMetadata.merge(
            nil,
            patch: VoiceMetadata.user(
                callID: request.callID,
                inputItemID: request.inputItemID,
                model: model.id
            )
        )
        let user: ChatMessage
        if let pendingID = pendingRealtimeUserMessageID,
           let index = messages.firstIndex(where: {
               $0.id == pendingID && $0.role == "user"
           }) {
            messages[index].content = prompt
            messages[index].raw.removeValue(forKey: Self.realtimeTranscriptMarker)
            messages[index].raw["meta"] = .object(
                VoiceMetadata.merge(
                    messages[index].raw["meta"]?.objectValue,
                    patch: userMeta
                )
            )
            user = messages[index]
            pendingRealtimeUserMessageID = nil
        } else {
            let now = Int64(Date().timeIntervalSince1970)
            let message = ChatMessage(
                id: UUID().uuidString.lowercased(),
                role: "user",
                content: prompt,
                parentID: messages.last?.id,
                timestamp: now,
                model: model.id,
                done: true,
                raw: ["meta": .object(userMeta)]
            )
            messages.append(message)
            user = message
        }
        if conversationID == nil {
            chatTitle = Self.title(from: prompt)
        }
        let now = Int64(Date().timeIntervalSince1970)
        let assistantID = UUID().uuidString.lowercased()
        let assistantMeta = VoiceMetadata.merge(
            nil,
            patch: VoiceMetadata.assistant(
                callID: request.callID,
                inputItemID: request.inputItemID,
                model: model.id,
                status: nil
            )
        )
        messages.append(
            ChatMessage(
                id: assistantID,
                role: "assistant",
                content: "",
                parentID: user.id,
                timestamp: now,
                model: model.id,
                done: false,
                raw: ["meta": .object(assistantMeta)]
            )
        )
        statusText = "Working on your request…"
        let reply = await runTurn(
            api: api,
            model: model,
            user: user,
            assistantID: assistantID,
            voice: true
        )
        if let reply {
            updateAssistant(assistantID) { message in
                let meta = VoiceMetadata.merge(
                    message.raw["meta"]?.objectValue,
                    patch: VoiceMetadata.assistant(
                        callID: request.callID,
                        inputItemID: request.inputItemID,
                        model: model.id,
                        status: reply.status
                    )
                )
                message.raw["meta"] = .object(meta)
            }
            if let id = conversationID {
                _ = try? await api.saveChat(
                    conversationID: id,
                    title: chatTitle,
                    model: model.id,
                    messages: messages
                )
                persistConversationID()
            }
        }
        return reply
    }

    private func appendRealtimeUserTranscript(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let model = selectedModel else { return }
        if conversationID == nil, chatTitle == "New Chat" {
            chatTitle = Self.title(from: trimmed)
        }
        let now = Int64(Date().timeIntervalSince1970)
        let message = ChatMessage(
            id: UUID().uuidString.lowercased(),
            role: "user",
            content: trimmed,
            parentID: messages.last?.id,
            timestamp: now,
            model: model.id,
            done: true,
            raw: [Self.realtimeTranscriptMarker: .bool(true)]
        )
        messages.append(message)
        pendingRealtimeUserMessageID = message.id
    }

    private func appendRealtimeAssistantTranscript(itemID: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !realtimeCallDidDelegate, let model = selectedModel else {
            return
        }
        if messages.last?.role == "assistant",
           messages.last?.content.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed {
            return
        }
        let now = Int64(Date().timeIntervalSince1970)
        let meta = VoiceMetadata.withSpeech(nil, itemID: itemID, text: trimmed)
        let message = ChatMessage(
            id: UUID().uuidString.lowercased(),
            role: "assistant",
            content: trimmed,
            parentID: messages.last?.id,
            timestamp: now,
            model: model.id,
            done: true,
            raw: ["meta": .object(meta)]
        )
        messages.append(message)
        persistChatIfNeeded()
    }

    private func persistDelegatedResult(
        callID: String,
        inputItemID: String?,
        status: String,
        answer: String
    ) async {
        guard !answer.isEmpty, let api, let model = selectedModel else { return }
        realtimeCallDidDelegate = true
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Int64(Date().timeIntervalSince1970)
        let assistantMeta = VoiceMetadata.merge(
            nil,
            patch: VoiceMetadata.assistant(
                callID: callID,
                inputItemID: inputItemID,
                model: model.id,
                status: status
            )
        )
        if let index = messages.lastIndex(where: {
            $0.role == "assistant"
                && VoiceMetadata.callID($0.raw["meta"]?.objectValue) == callID
        }) {
            messages[index].content = trimmed
            messages[index].done = true
            messages[index].errorMessage = status == "completed" ? nil : "The chat turn failed."
            messages[index].raw["meta"] = .object(
                VoiceMetadata.merge(messages[index].raw["meta"]?.objectValue, patch: assistantMeta)
            )
        } else {
            if let pendingID = pendingRealtimeUserMessageID,
               let userIndex = messages.firstIndex(where: {
                   $0.id == pendingID && $0.role == "user"
               }) {
                messages[userIndex].raw.removeValue(forKey: Self.realtimeTranscriptMarker)
                messages[userIndex].raw["meta"] = .object(
                    VoiceMetadata.merge(
                        messages[userIndex].raw["meta"]?.objectValue,
                        patch: VoiceMetadata.user(
                            callID: callID,
                            inputItemID: inputItemID,
                            model: model.id
                        )
                    )
                )
                pendingRealtimeUserMessageID = nil
            }
            if conversationID == nil, chatTitle == "New Chat" {
                chatTitle = Self.title(from: trimmed)
            }
            messages.append(
                ChatMessage(
                    id: UUID().uuidString.lowercased(),
                    role: "assistant",
                    content: trimmed,
                    parentID: messages.last?.id,
                    timestamp: now,
                    model: model.id,
                    done: true,
                    errorMessage: status == "completed" ? nil : "The chat turn failed.",
                    raw: ["meta": .object(assistantMeta)]
                )
            )
        }
        do {
            let savedID = try await api.saveChat(
                conversationID: conversationID,
                title: chatTitle,
                model: model.id,
                messages: messages
            )
            if conversationID == nil {
                conversationID = savedID
                persistConversationID()
            }
        } catch {
            // The call transcript is still visible on screen.
        }
    }

    private func persistChatIfNeeded() {
        guard let api, let model = selectedModel, !messages.isEmpty else { return }
        let existing = conversationID
        let snapshot = messages
        let title = chatTitle
        Task { @MainActor [weak self] in
            do {
                let savedID = try await api.saveChat(
                    conversationID: existing,
                    title: title,
                    model: model.id,
                    messages: snapshot
                )
                guard let self else { return }
                if existing == nil, self.conversationID == nil {
                    self.conversationID = savedID
                    self.persistConversationID()
                }
            } catch {
                // Transcript bubbles remain on screen; the next turn retries.
            }
        }
    }

    private func cancelPendingDelegatedTurn() {
        if let socket = activeSocket {
            activeSocket = nil
            Task { await socket.close() }
        }
    }

    // MARK: Helpers

    private static func title(from prompt: String) -> String {
        let collapsed = prompt
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return "New Chat" }
        return String(collapsed.prefix(48))
    }
}
