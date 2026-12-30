import Foundation
import NuiCore
import OSLog
import SwiftData
import Observation

#if os(macOS)
import AppKit
#else
import AudioToolbox
import UIKit
#endif

enum NuiMessageStatusKey {
    static let history = "nuiStatusHistory"
}

enum NuiRealtimeTranscriptKey {
    static let marker = "nuiRealtimeTranscript"
}

struct QueuedChatMessage: Equatable {
    var id: String
    var content: String
    var attachments: [ChatAttachment]
    var conversationID: String?
}

/// A pending send transition for the user bubble. `sourceFrame` is the
/// composer text field's frame in global coordinates; the transcript measures
/// the sent bubble and animates between the two.
struct ChatSendFlight: Equatable {
    let sequence: Int
    let messageID: String
    let sourceFrame: CGRect
    let hasSource: Bool
    let sentAt: Date
}

/// A request to top-park the transcript on a user message added outside the
/// composer send path (Realtime voice transcripts).
struct ChatScrollRequest: Equatable {
    let sequence: Int
    let messageID: String
    let sentAt: Date
}

private let launchLog = Logger(
    subsystem: "com.morphdev.nui",
    category: "launch"
)

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    enum Phase: Equatable {
        case launching
        case onboarding
        case connectionReady
        case signIn
        case workspace
    }

    private(set) var phase: Phase = .launching
    private(set) var profile: ConnectionProfile?
    private(set) var account: ConnectionAccount?
    private(set) var savedConnections: [ConnectionProfile] = []
    private(set) var savedAccounts: [ConnectionAccount] = []
    private(set) var conversations: [ConversationSummary] = []
    private(set) var archivedConversations: [ConversationSummary] = []
    private(set) var isLoadingArchived = false
    /// Conversation metadata sheet target, shared by every sidebar/drawer.
    var conversationInfoTarget: ConversationSummary?
    /// Archive screen presentation, shared by every sidebar/drawer.
    var archivedPresented = false
    private(set) var models: [ChatModel] = []
    /// Model new chats start with (per account). Empty means the server default.
    private(set) var defaultModelID: String?
    /// Favorited model ids, in pin order (per account).
    private(set) var pinnedModelIDs: [String] = []
    /// Web search toggle for the next turns (Open WebUI only).
    var webSearchEnabled = false
    /// Whether new conversations start with web search enabled.
    private(set) var webSearchByDefault = NuiPreferences.defaults.bool(
        forKey: "nui.webSearchByDefault"
    )
    /// Tool/MCP ids sent as `tool_ids` with the next Open WebUI turn.
    var selectedToolIDs: Set<String> = []
    /// Account-scoped tools enabled on every new chat.
    private(set) var defaultToolIDs: Set<String> = []
    /// Folder selected in the composer for the active chat or the next new chat.
    var composerFolderID: String?
    /// Server tools loaded for the composer picker.
    private(set) var composerTools: [OpenWebUITool] = []
    private(set) var isLoadingComposerTools = false
    var composerToolsError: String?
    /// Transient server status ("Searching the web…") for the active turn.
    private(set) var chatStatus: String?
    private(set) var notes: [Note] = []
    #if DEBUG
    private var demoAutomationRuns: [String: [AutomationRun]] = [:]
    #endif
    private(set) var folders: [Folder] = []
    private(set) var automations: [Automation] = []
    private(set) var automationsTotal = 0
    private(set) var canLoadMoreAutomations = false
    private(set) var isLoadingMoreAutomations = false
    private var automationsPage = 1
    private var automationsQuery = ""
    private var automationsStatus: String?
    private(set) var channels: [Channel] = []
    private(set) var pendingAttachments: [ChatAttachment] = []
    private(set) var pendingAskUser: SocketAskUser?
    private(set) var pendingApproval: SocketToolApproval?
    private(set) var askQuestionIndex = 0
    private(set) var askAnswers: [String: SocketAskUserOption] = [:]
    private(set) var askOtherAnswers: [String: String] = [:]
    private(set) var queuedMessage: QueuedChatMessage?
    private(set) var pendingMCPConsent: DirectMCPConsentRequest?
    private(set) var chat: ChatSnapshot?
    private(set) var isLoadingConversations = false
    private(set) var isLoadingMoreConversations = false
    private(set) var canLoadMoreConversations = false
    @ObservationIgnored private var conversationPage = 0
    @ObservationIgnored private let conversationPageSize = 60
    /// The first page's ids on the last load: a quiet refresh can tell a
    /// deleted or archived chat from an older page it simply didn't fetch.
    @ObservationIgnored private var firstPageConversationIDs: Set<String> = []
    /// Foreground activation and an open list both ask for a quiet refresh;
    /// one request per interval keeps those triggers from stacking.
    @ObservationIgnored private var lastConversationRefresh = Date.distantPast
    private static let automaticConversationRefreshInterval: TimeInterval = 15
    /// Opening the model picker asks for a quiet refresh; the throttle keeps
    /// rapid reopenings from stacking requests.
    @ObservationIgnored private var lastModelRefresh = Date.distantPast
    private static let automaticModelRefreshInterval: TimeInterval = 15
    private(set) var isLoadingChat = false
    private(set) var isSigningIn = false
    private(set) var isStreaming = false
    /// One-shot handoff for the sent user bubble: the composer's text frame is
    /// the flight origin, and the transcript reports the destination once the
    /// new row is on screen. Cleared when the flight lands.
    private(set) var sendFlight: ChatSendFlight?
    @ObservationIgnored private var sendFlightSequence = 0
    /// One-shot top-park request for a user bubble added by voice mode.
    private(set) var chatScrollRequest: ChatScrollRequest?
    @ObservationIgnored private var chatScrollSequence = 0
    private(set) var errorMessage: String?
    private(set) var activeConversationID: String?
    /// Bumped by `startNewChat()` so the composer can re-request focus even
    /// when the workspace was already blank (`activeConversationID` stays nil).
    private(set) var newChatFocusRequest = 0
    private(set) var configuration: ServerConfiguration?

    var selectedModelID: String? {
        didSet {
            guard oldValue != selectedModelID else { return }
            persistSelectedModel()
            syncWatchConnection()
        }
    }

    /// The active connection sent to the paired Apple Watch companion.
    var watchSyncPayload: NuiWatchConnectionPayload? {
        guard let profile, let token, !token.isEmpty else { return nil }
        return NuiWatchConnectionPayload(
            connection: profile,
            token: token,
            accountID: account?.id.rawValue,
            accountLabel: account?.label,
            selectedModelID: selectedModelID,
            syncedAt: Date()
        )
    }

    private func syncWatchConnection() {
        #if os(iOS)
        PhoneWatchSync.shared.sync(payload: watchSyncPayload)
        #endif
    }

    func syncWatchInForeground() {
        syncWatchConnection()
    }

    private func clearWatchConnection() {
        #if os(iOS)
        PhoneWatchSync.shared.clear()
        #endif
    }

    var composerText = ""
    var searchText = ""
    var settingsPresented = false

    var webSearchAvailable: Bool {
        profile?.kind == .openWebUI && configuration?.webSearchAvailable == true
    }

    func setWebSearchByDefault(_ enabled: Bool) {
        webSearchByDefault = enabled
        NuiPreferences.defaults.set(enabled, forKey: "nui.webSearchByDefault")
        if chat?.messages.isEmpty != false && !isStreaming {
            webSearchEnabled = enabled && webSearchAvailable
        }
    }

    /// A blank workspace is a new conversation: seed its web-search toggle from
    /// the saved preference. Never override an in-flight or populated chat.
    private func applyWebSearchDefaultForBlankConversation() {
        guard chat?.messages.isEmpty != false, !isStreaming else { return }
        webSearchEnabled = webSearchByDefault && webSearchAvailable
    }

    var isOpenWebUI: Bool {
        profile?.kind == .openWebUI
    }

    /// Open WebUI turn params shared by socket/SSE sends. `tool_approval_mode`
    /// mirrors the RN/Electron composer option; thinking is only sent when the
    /// user explicitly enables it so ordinary models keep their defaults.
    private var currentTurnParams: JSONObject {
        var params: JSONObject = [:]
        let approval = NuiPreferences.defaults.string(forKey: "nui.toolApprovalMode") ?? "full"
        if approval == "ask" {
            params["tool_approval_mode"] = .string("ask")
        }
        if NuiPreferences.defaults.bool(forKey: "nui.thinkingEnabled") {
            params["reasoning_effort"] = .string(thinkingEffort)
        }
        return params
    }

    var thinkingEffort: String {
        NuiPreferences.defaults.string(forKey: "nui.thinkingEffort") ?? "medium"
    }

    var thinkingEnabled: Bool {
        NuiPreferences.defaults.bool(forKey: "nui.thinkingEnabled")
    }

    var activeConversationSummary: ConversationSummary? {
        guard let activeConversationID else { return nil }
        return conversations.first { $0.id == activeConversationID }
    }

    var composerFolderName: String? {
        guard let composerFolderID else { return nil }
        return folders.first { $0.id == composerFolderID }?.name
    }

    var defaultModel: ChatModel? {
        guard let defaultModelID else { return nil }
        return models.first { $0.id == defaultModelID }
    }

    func isPinnedModel(_ id: String) -> Bool {
        pinnedModelIDs.contains(id)
    }

    func togglePinnedModel(_ id: String) {
        if let index = pinnedModelIDs.firstIndex(of: id) {
            pinnedModelIDs.remove(at: index)
        } else {
            pinnedModelIDs.append(id)
        }
        guard let scope else { return }
        if pinnedModelIDs.isEmpty {
            NuiPreferences.defaults.removeObject(forKey: modelPreferenceKey("favorites", scope))
        } else {
            NuiPreferences.defaults.set(
                pinnedModelIDs,
                forKey: modelPreferenceKey("favorites", scope)
            )
        }
    }

    func setDefaultModel(_ id: String?) {
        defaultModelID = id
        guard let scope else { return }
        let key = modelPreferenceKey("default", scope)
        if let id {
            NuiPreferences.defaults.set(id, forKey: key)
        } else {
            NuiPreferences.defaults.removeObject(forKey: key)
        }
    }

    @ObservationIgnored private let vault: CredentialVault
    @ObservationIgnored private var token: String?
    @ObservationIgnored private var client: OpenWebUIClient?
    @ObservationIgnored private var directClient: DirectChatClient?
    @ObservationIgnored private var ollamaClient: OllamaClient?
    @ObservationIgnored private var hermesClient: HermesResponsesClient?
    @ObservationIgnored private var gatewayClient: HermesGatewayClient?
    @ObservationIgnored private var directChats: [String: ChatSnapshot] = [:]
    @ObservationIgnored private var sendTask: Task<Void, Never>?
    @ObservationIgnored private var attachmentDataCache: [String: Data] = [:]
    @ObservationIgnored private var attachmentDataCacheSize = 0
    /// Local bytes for the message currently being sent, so attachment bubbles
    /// can lay out immediately instead of waiting for the upload/persist pass.
    @ObservationIgnored private var inflightAttachments: [String: [ChatAttachment]] = [:]
    #if DEBUG
    @ObservationIgnored private var debugAttachmentData: [String: Data] = [:]
    #endif
    @ObservationIgnored private var activeSocket: OpenWebUISocketClient?
    /// Long-lived Socket.IO connection for account-level conversation list
    /// events (read state, active generation). Separate from turn sockets.
    @ObservationIgnored private var conversationListSocket: OpenWebUISocketClient?
    @ObservationIgnored private var conversationListSocketTask: Task<Void, Never>?
    @ObservationIgnored private var conversationListSocketGeneration = UUID()
    @ObservationIgnored private var conversationListSocketConnected = false
    @ObservationIgnored private var pendingConversationReadIDs: Set<String> = []
    @ObservationIgnored private var conversationListRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var conversationEpoch = 0
    @ObservationIgnored private var storeContainer: ModelContainer?
    @ObservationIgnored private var store: NuiStore?
    @ObservationIgnored private var mcpConsentContinuation: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private let handsFreeTranscriber = SpeechTranscriber()
    @ObservationIgnored private let handsFreeSpeaker = ReadAloudSpeaker()
    @ObservationIgnored let readAloud = ReadAloudSpeaker(enableRemoteCommands: true)
    @ObservationIgnored private var dictationSpeechTurn: DictationSpeechTurn?
    @ObservationIgnored private var voiceLoop: StandardVoiceLoop?
    @ObservationIgnored private var voiceLoopAdapter: StandardVoiceAdapter?
    @ObservationIgnored private var voiceDispatchInProgress = false

    private struct DictationSpeechTurn {
        let messageID: String
        var pipeline = StreamingSpeechPipeline()
        var hasStartedSpeaking = false
        var pipelineFinished = false
    }

    init(vault: CredentialVault? = nil) {
        self.vault = vault ?? CredentialVault(store: NuiPreferences.makeKeychainStore())
        readAloud.onFinished = { [weak self] messageID in
            self?.handleReadAloudFinished(messageID)
        }
        VoiceDiagnostics.log("AppModel init dictation-speech diagnostics active")
    }

    private func currentScope() -> AccountScope? {
        account?.scope
    }

    private func ensureStore() -> NuiStore? {
        if let store { return store }
        do {
            let directory = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            ).appendingPathComponent(NuiPreferences.supportFolderName, isDirectory: true)
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let configuration = ModelConfiguration(
                url: directory.appendingPathComponent("Nui-v1.store")
            )
            let container = try ModelContainer(
                for: Schema(NuiStoreSchema.allModels),
                configurations: configuration
            )
            storeContainer = container
            let created = NuiStore(context: ModelContext(container))
            store = created
            return created
        } catch {
            return nil
        }
    }

    private var scope: AccountScope? {
        account?.scope
    }

    private func modelPreferenceKey(_ name: String, _ scope: AccountScope) -> String {
        "nui.models.\(name).\(scope.connectionID.rawValue).\(scope.accountID.rawValue)"
    }

    private func refreshSavedConnections() {
        guard let registry = try? vault.loadRegistry() else {
            savedConnections = []
            savedAccounts = []
            return
        }
        savedConnections = registry.connections
        savedAccounts = registry.accounts
    }

    private func refreshModelPreferences() {
        guard let scope else {
            defaultModelID = nil
            pinnedModelIDs = []
            defaultToolIDs = []
            return
        }
        defaultModelID = NuiPreferences.defaults.string(
            forKey: modelPreferenceKey("default", scope)
        )
        pinnedModelIDs = NuiPreferences.defaults.stringArray(
            forKey: modelPreferenceKey("favorites", scope)
        ) ?? []
        defaultToolIDs = Set(
            NuiPreferences.defaults.stringArray(
                forKey: modelPreferenceKey("defaultTools", scope)
            ) ?? []
        )
    }

    func isDefaultTool(_ id: String) -> Bool {
        defaultToolIDs.contains(id)
    }

    func toggleDefaultTool(_ id: String) {
        if defaultToolIDs.contains(id) {
            defaultToolIDs.remove(id)
        } else {
            defaultToolIDs.insert(id)
        }
        guard let scope else { return }
        NuiPreferences.defaults.set(
            Array(defaultToolIDs).sorted(),
            forKey: modelPreferenceKey("defaultTools", scope)
        )
    }

    /// Applies a freshly fetched model list, preferring the account's default
    /// model for the initial selection.
    private func applyLoadedModels(_ loaded: [ChatModel]) {
        models = loaded
        cacheModels(loaded)
        if let defaultModelID, loaded.contains(where: { $0.id == defaultModelID }) {
            selectedModelID = defaultModelID
        } else if let stored = storedSelectedModel(),
                  loaded.contains(where: { $0.id == stored }) {
            selectedModelID = stored
        } else if selectedModelID == nil
            || !loaded.contains(where: { $0.id == selectedModelID }) {
            selectedModelID = loaded.first?.id
        }
        syncWatchConnection()
    }

    private func persistSelectedModel() {
        guard let scope = currentScope(), let store = ensureStore() else { return }
        try? store.saveAccountPreference(
            AccountPreferenceRecord(
                connectionID: scope.connectionID.rawValue,
                accountID: scope.accountID.rawValue,
                selectedModelID: selectedModelID,
                updatedAtMs: Int64(Date().timeIntervalSince1970 * 1_000)
            )
        )
    }

    private func storedSelectedModel() -> String? {
        guard let scope = currentScope(), let store = ensureStore() else { return nil }
        return (try? store.accountPreference(
            connectionID: scope.connectionID.rawValue,
            accountID: scope.accountID.rawValue
        ))?.selectedModelID
    }

    private func attachmentDirectory() -> URL? {
        try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent(
            "\(NuiPreferences.supportFolderName)/attachments",
            isDirectory: true
        )
    }

    private func persistAttachment(
        _ attachment: ChatAttachment,
        scope: AccountScope,
        conversationID: String,
        messageID: String,
        ordinal: Int
    ) {
        guard let store = ensureStore() else { return }
        let directory = attachmentDirectory()
        try? directory.map {
            try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true)
        }
        let safeName = attachment.name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let fileURL = directory?.appendingPathComponent(
            "\(attachment.id)-\(safeName.isEmpty ? "attachment" : safeName)"
        )
        if let fileURL {
            try? attachment.data.write(to: fileURL, options: .atomic)
        }
        _ = try? store.saveAttachment(
            AttachmentRecord(
                connectionID: scope.connectionID.rawValue,
                accountID: scope.accountID.rawValue,
                conversationID: conversationID,
                messageID: messageID,
                attachmentKey: attachment.id,
                ordinal: ordinal,
                serverID: attachment.serverID,
                name: attachment.name,
                sizeBytes: Int64(attachment.size),
                status: "ready",
                uri: fileURL?.path,
                mimeType: attachment.mimeType,
                payloadJSON: "{}"
            )
        )
    }

    private func storedAttachments(
        conversationID: String,
        messageID: String
    ) -> [ChatAttachment] {
        guard let scope = currentScope(), let store = ensureStore() else { return [] }
        let records = (try? store.attachments(
            connectionID: scope.connectionID.rawValue,
            accountID: scope.accountID.rawValue,
            conversationID: conversationID,
            messageID: messageID
        )) ?? []
        return records.compactMap { record in
            guard let path = record.uri,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: path))
            else { return nil }
            return ChatAttachment(
                id: record.attachmentKey,
                name: record.name,
                mimeType: record.mimeType ?? "application/octet-stream",
                data: data,
                serverID: record.serverID
            )
        }
    }

    private func persistDirectChat(
        _ snapshot: ChatSnapshot,
        attachments: [ChatAttachment] = []
    ) {
        guard let scope = currentScope(), let store = ensureStore() else { return }
        let connectionID = scope.connectionID.rawValue
        let accountID = scope.accountID.rawValue
        let now = Int64(Date().timeIntervalSince1970 * 1_000)
        let raw = (try? JSONEncoder.nui.encode(JSONValue.object(snapshot.rawChat ?? [:])))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        _ = try? store.upsertConversation(
            ConversationRecord(
                connectionID: connectionID,
                accountID: accountID,
                conversationID: snapshot.conversationID,
                ownership: "local",
                title: snapshot.title,
                model: snapshot.models.first ?? "",
                createdAtMs: snapshot.messages.first?.timestamp ?? now,
                updatedAtMs: snapshot.messages.last?.timestamp ?? now,
                rawEnvelopeJSON: raw,
                origin: "native"
            )
        )
        for message in snapshot.messages {
            let payload = (try? JSONEncoder.nui.encode(JSONValue.object(message.raw)))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            _ = try? store.upsertMessage(
                MessageRecord(
                    connectionID: connectionID,
                    accountID: accountID,
                    conversationID: snapshot.conversationID,
                    messageID: message.id,
                    parentMessageID: message.parentID,
                    role: message.role,
                    content: message.content,
                    createdAtMs: message.timestamp,
                    model: message.model,
                    doneState: message.done ? 1 : 0,
                    payloadJSON: payload,
                    origin: "native"
                )
            )
        }
        if !attachments.isEmpty,
           let userMessage = snapshot.messages.last(where: { $0.role == "user" }) {
            for (index, attachment) in attachments.enumerated() {
                persistAttachment(
                    attachment,
                    scope: scope,
                    conversationID: snapshot.conversationID,
                    messageID: userMessage.id,
                    ordinal: index
                )
            }
        }
    }

    private func persistQueuedMessage(_ queued: QueuedChatMessage) {
        guard let scope = currentScope(), let store = ensureStore() else { return }
        let conversationID = queued.conversationID ?? activeConversationID ?? "queued"
        for (index, attachment) in queued.attachments.enumerated() {
            persistAttachment(
                attachment,
                scope: scope,
                conversationID: conversationID,
                messageID: "queue-\(queued.id)",
                ordinal: index
            )
        }
        _ = try? store.saveQueuedMessage(
            QueuedMessageRecord(
                connectionID: scope.connectionID.rawValue,
                accountID: scope.accountID.rawValue,
                conversationID: conversationID,
                queueMessageID: queued.id,
                content: queued.content,
                attachmentsJSON: "[]",
                createdAtMs: Int64(Date().timeIntervalSince1970 * 1_000)
            )
        )
    }

    private func clearStoredQueue(conversationID: String?) {
        guard let scope = currentScope(), let store = ensureStore() else { return }
        let id = conversationID ?? activeConversationID ?? "queued"
        try? store.clearQueue(
            connectionID: scope.connectionID.rawValue,
            accountID: scope.accountID.rawValue,
            conversationID: id
        )
    }

    private func loadStoredQueue() {
        guard let scope = currentScope(), let store = ensureStore() else { return }
        let conversationID = activeConversationID ?? "queued"
        guard let record = try? store.queuedMessage(
            connectionID: scope.connectionID.rawValue,
            accountID: scope.accountID.rawValue,
            conversationID: conversationID
        ) else {
            queuedMessage = nil
            return
        }
        queuedMessage = QueuedChatMessage(
            id: record.queueMessageID,
            content: record.content,
            attachments: storedAttachments(
                conversationID: conversationID,
                messageID: "queue-\(record.queueMessageID)"
            ),
            conversationID: record.conversationID
        )
    }

    private func cacheModels(_ models: [ChatModel]) {
        guard let scope = currentScope(), let store = ensureStore() else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1_000)
        for model in models {
            guard let data = try? JSONEncoder.nui.encode(model),
                  let text = String(data: data, encoding: .utf8)
            else { continue }
            _ = try? store.upsertRemoteResource(
                RemoteResourceRecord(
                    connectionID: scope.connectionID.rawValue,
                    accountID: scope.accountID.rawValue,
                    kind: "model",
                    resourceID: model.id,
                    representation: "detail",
                    payloadJSON: text,
                    fetchedAtMs: now,
                    lastUsedAtMs: now
                )
            )
        }
    }

    /// Loads the cached models and conversation list so the workspace has
    /// content before the network answers.
    private func hydrateCachedData() {
        guard currentScope() != nil else { return }
        let cached = cachedModels()
        if !cached.isEmpty, models.isEmpty {
            applyLoadedModels(cached)
        }
        guard let scope = currentScope(), let store = ensureStore() else { return }
        let records = (try? store.conversations(
            connectionID: scope.connectionID.rawValue,
            accountID: scope.accountID.rawValue
        )) ?? []
        let cachedConversations = records
            .filter { $0.origin == "server" }
            .map { record in
                ConversationSummary(
                    id: record.conversationID,
                    title: record.title,
                    createdAt: record.createdAtMs / 1_000,
                    updatedAt: record.updatedAtMs / 1_000,
                    model: record.model.isEmpty ? nil : record.model,
                    pinned: record.pinned,
                    archived: record.archived,
                    lastReadAt: record.updatedAtMs / 1_000,
                    active: false
                )
            }
        if !cachedConversations.isEmpty, conversations.isEmpty {
            conversations = Array(cachedConversations.prefix(conversationPageSize))
            conversationPage = 0
            canLoadMoreConversations = false
        }
        launchLog.info("launch: cache \(cached.count, privacy: .public) models, \(cachedConversations.count, privacy: .public) conversations")
    }

    private func persistConversationSummaries(_ summaries: [ConversationSummary]) {
        guard let scope = currentScope(), let store = ensureStore(), !summaries.isEmpty else {
            return
        }
        let records = summaries.map { summary in
            ConversationRecord(
                connectionID: scope.connectionID.rawValue,
                accountID: scope.accountID.rawValue,
                conversationID: summary.id,
                ownership: "server",
                title: summary.title,
                model: summary.model ?? "",
                createdAtMs: summary.createdAt * 1_000,
                updatedAtMs: summary.updatedAt * 1_000,
                pinned: summary.pinned,
                archived: summary.archived,
                rawEnvelopeJSON: "{}",
                origin: "server"
            )
        }
        try? store.upsertConversations(records)
    }

    private func ms(since start: Date) -> Int {
        Int(Date().timeIntervalSince(start) * 1_000)
    }

    private func cachedModels() -> [ChatModel] {
        guard let scope = currentScope(), let store = ensureStore() else { return [] }
        let records = (try? store.resources(
            connectionID: scope.connectionID.rawValue,
            accountID: scope.accountID.rawValue,
            kind: "model"
        )) ?? []
        return records.compactMap { record in
            guard let data = record.payloadJSON.data(using: .utf8) else { return nil }
            return try? JSONDecoder.nui.decode(ChatModel.self, from: data)
        }
    }

    private func beginOpenWebUITurn(
        conversationID: String,
        userMessageID: String,
        assistantID: String
    ) {
        guard let scope = currentScope(), let store = ensureStore() else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1_000)
        _ = try? store.saveTurn(
            TurnRecord(
                connectionID: scope.connectionID.rawValue,
                accountID: scope.accountID.rawValue,
                turnID: assistantID,
                conversationID: conversationID,
                userMessageID: userMessageID,
                assistantMessageID: assistantID,
                state: "streaming",
                updatedAtMs: now
            )
        )
    }

    private func finishOpenWebUITurn(
        conversationID: String?,
        assistantID: String,
        state: String,
        error: String?
    ) {
        guard let scope = currentScope(), let store = ensureStore() else { return }
        _ = conversationID
        try? store.closeTurn(
            turnID: assistantID,
            connectionID: scope.connectionID.rawValue,
            accountID: scope.accountID.rawValue,
            state: state,
            error: error,
            atMs: Int64(Date().timeIntervalSince1970 * 1_000)
        )
        if state == "completed" {
            notifyTurnCompleted()
        }
    }

    private func notifyTurnCompleted() {
        let chimeEnabled = NuiPreferences.defaults
            .object(forKey: "nui.chimeOnComplete") as? Bool ?? true
        if chimeEnabled {
            ChimePlayer.playResponseComplete()
        }
        if NuiPreferences.defaults.bool(forKey: "nui.hapticOnComplete") {
            #if os(iOS)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            #endif
        }
    }

    @ObservationIgnored private var resumedTurnIDs: Set<String> = []

    func resumeActiveTurnIfNeeded() async {
        guard let scope = currentScope(), let store = ensureStore() else { return }
        guard let turn = (try? store.activeTurns(
            connectionID: scope.connectionID.rawValue,
            accountID: scope.accountID.rawValue
        ))?.first, !resumedTurnIDs.contains(turn.recordKey) else { return }
        resumedTurnIDs.insert(turn.recordKey)

        var loaded: ChatSnapshot?
        if let api = client {
            loaded = try? await api.loadChat(id: turn.conversationID)
        } else {
            loaded = storedDirectChat(id: turn.conversationID)
            if let loaded {
                persistDirectChat(loaded)
            }
        }
        guard let loaded else {
            try? store.closeTurn(
                turnID: turn.turnID,
                connectionID: scope.connectionID.rawValue,
                accountID: scope.accountID.rawValue,
                state: "interrupted",
                error: "The turn could not be reloaded.",
                atMs: Int64(Date().timeIntervalSince1970 * 1_000)
            )
            return
        }

        activeConversationID = loaded.conversationID
        markConversationRead(loaded.conversationID)
        chat = loaded
        let assistant = loaded.messages.first { $0.id == turn.assistantMessageID }
        let action = TurnResumePolicy.decide(
            active: true,
            assistantMessageID: turn.assistantMessageID,
            assistantDone: assistant?.done
        )
        if let state = TurnResumePolicy.terminalState(for: action) {
            try? store.closeTurn(
                turnID: turn.turnID,
                connectionID: scope.connectionID.rawValue,
                accountID: scope.accountID.rawValue,
                state: state,
                error: state == "interrupted" ? "The turn was interrupted." : nil,
                atMs: Int64(Date().timeIntervalSince1970 * 1_000)
            )
        }
        await loadConversations()
    }

    private func persistTurn(
        snapshot: ChatSnapshot,
        assistantID: String,
        userMessageID: String,
        state: String,
        error: String?
    ) {
        guard let scope = currentScope(), let store = ensureStore() else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1_000)
        let record = TurnRecord(
            connectionID: scope.connectionID.rawValue,
            accountID: scope.accountID.rawValue,
            turnID: assistantID,
            conversationID: snapshot.conversationID,
            userMessageID: userMessageID,
            assistantMessageID: assistantID,
            state: state,
            updatedAtMs: now,
            terminalAtMs: now,
            error: error
        )
        _ = try? store.saveTurn(record)
    }

    private func storedDirectChat(id: String) -> ChatSnapshot? {
        guard let scope = currentScope(), let store = ensureStore() else { return nil }
        let connectionID = scope.connectionID.rawValue
        let accountID = scope.accountID.rawValue
        guard let conversation = (try? store.conversations(
            connectionID: connectionID,
            accountID: accountID
        ))?.first(where: { $0.conversationID == id }) else { return nil }
        let messages = ((try? store.messages(
            connectionID: connectionID,
            accountID: accountID,
            conversationID: id
        )) ?? []).map { record in
            var raw: JSONObject = [:]
            let attachments = storedAttachments(
                conversationID: id,
                messageID: record.messageID
            )
            if !attachments.isEmpty {
                raw["files"] = .array(attachments.map { attachment in
                    .object([
                        "id": .string(attachment.id),
                        "name": .string(attachment.name),
                        "mime_type": .string(attachment.mimeType),
                        "size": .number(Decimal(attachment.size)),
                    ])
                })
            }
            return ChatMessage(
                id: record.messageID,
                role: record.role,
                content: record.content,
                parentID: record.parentMessageID,
                timestamp: record.createdAtMs,
                model: record.model,
                done: record.doneState != 0,
                raw: raw
            )
        }
        return ChatSnapshot(
            conversationID: id,
            title: conversation.title,
            models: conversation.model.isEmpty ? [] : [conversation.model],
            messages: messages
        )
    }

    var isAuthenticated: Bool {
        phase == .workspace && (token != nil || directClient != nil)
    }

    var capabilities: BackendCapabilities {
        profile?.kind.capabilities ?? .none
    }

    var administration: AdministrationCapabilities {
        AdministrationCapabilities.resolve(
            kind: profile?.kind ?? .openWebUI,
            user: account?.user,
            configuration: configuration
        )
    }

    var mcpServers: [MCPServerConfiguration] {
        profile?.options.mcpServerConfigs ?? []
    }

    private(set) var mcpOAuthURL: URL?

    @ObservationIgnored private var mcpOAuthSession: MCPOAuthSession?
    @ObservationIgnored private var mcpOAuthServerID: String?
    @ObservationIgnored private var mcpOAuthLoopback: MCPOAuthLoopbackServer?
    @ObservationIgnored private let shareInbox = ShareInbox()

    var supportsMCPTools: Bool {
        switch profile?.kind {
        case .openAI, .openRouter, .ollama: true
        default: false
        }
    }

    private func gatewayMetadataKey() -> String? {
        guard let scope = currentScope() else { return nil }
        return "nui.gateway.metadata.\(scope.connectionID.rawValue).\(scope.accountID.rawValue)"
    }

    private func persistGatewayMetadata() {
        guard let gatewayClient, let key = gatewayMetadataKey() else { return }
        Task {
            if let data = try? await gatewayClient.metadataData() {
                NuiPreferences.defaults.set(data, forKey: key)
            }
        }
    }

    private func restoreGatewayMetadata() {
        guard let gatewayClient, let key = gatewayMetadataKey(),
              let data = NuiPreferences.defaults.data(forKey: key)
        else { return }
        Task { await gatewayClient.restoreMetadata(data) }
    }

    private func receiveGatewayDecision(_ decision: HermesGatewayPendingDecision) {
        if !gatewayDecisions.contains(where: { $0.id == decision.id }) {
            gatewayDecisions.append(decision)
        }
        guard let scope = currentScope(), let store = ensureStore() else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1_000)
        _ = try? store.saveGatewayDecision(
            GatewayDecisionRecord(
                connectionID: scope.connectionID.rawValue,
                accountID: scope.accountID.rawValue,
                sessionID: decision.sessionID,
                decisionID: decision.requestID,
                kind: decision.kind.rawValue,
                payloadJSON: decision.payloadJSON(),
                createdAtMs: now
            )
        )
        try? store.pruneGatewayDecisions(
            connectionID: scope.connectionID.rawValue,
            accountID: scope.accountID.rawValue,
            nowMs: now
        )
        persistGatewayMetadata()
    }

    private func loadStoredGatewayDecisions() {
        guard let scope = currentScope(), let store = ensureStore() else { return }
        let records = (try? store.gatewayDecisions(
            connectionID: scope.connectionID.rawValue,
            accountID: scope.accountID.rawValue
        )) ?? []
        let decisions = records.compactMap {
            HermesGatewayPendingDecision.fromStoredPayload($0.payloadJSON)
        }
        gatewayDecisions = decisions
    }

    func resolveGatewayDecision(
        _ decision: HermesGatewayPendingDecision,
        approve: Bool = false,
        answer: String = ""
    ) {
        guard let gatewayClient else {
            errorMessage = "The Hermes Gateway is not connected."
            return
        }
        Task {
            do {
                switch decision.kind {
                case .approval:
                    try await gatewayClient.respondApproval(
                        runtimeID: decision.sessionID,
                        requestID: decision.requestID,
                        approve: approve
                    )
                case .clarify:
                    try await gatewayClient.respondClarify(
                        runtimeID: decision.sessionID,
                        requestID: decision.requestID,
                        answer: answer
                    )
                case .sudo:
                    try await gatewayClient.respondSudo(
                        runtimeID: decision.sessionID,
                        requestID: decision.requestID,
                        password: answer
                    )
                case .secret:
                    try await gatewayClient.respondSecret(
                        runtimeID: decision.sessionID,
                        requestID: decision.requestID,
                        value: answer
                    )
                case .mcpSetup:
                    try await gatewayClient.respondMCPSetup(
                        runtimeID: decision.sessionID,
                        requestID: decision.requestID,
                        approved: approve
                    )
                }
                await MainActor.run {
                    self.gatewayDecisions.removeAll { $0.id == decision.id }
                    self.persistGatewayMetadata()
                    if let scope = self.currentScope(), let store = self.ensureStore() {
                        try? store.resolveGatewayDecision(
                            connectionID: scope.connectionID.rawValue,
                            accountID: scope.accountID.rawValue,
                            sessionID: decision.sessionID,
                            decisionID: decision.requestID
                        )
                    }
                }
            } catch {
                await MainActor.run {
                    self.report(error, fallback: "The gateway decision could not be sent.")
                }
            }
        }
    }

    func importLegacyMigration(_ data: Data) throws -> LegacyImportPlan {
        let importer = LegacyMigrationImporter()
        let envelope = try importer.parse(data)
        var journal = LegacyMigrationJournal.decode(
            NuiPreferences.defaults.data(forKey: migrationJournalKey) ?? Data()
        )
        let plan = importer.plan(envelope, journal: journal)
        if !plan.accounts.isEmpty || !plan.conversations.isEmpty {
            try stageMigration(plan)
        }
        importer.commit(plan, journal: &journal)
        NuiPreferences.defaults.set(try journal.jsonData(), forKey: migrationJournalKey)
        migrationSummary = """
        Imported \(plan.conversations.count) conversations and \(plan.accounts.count) accounts         (\(plan.skippedConversations) skipped, \(plan.skippedJournalEntries) already imported,         \(plan.droppedCredentials) credentials removed).
        """
        return plan
    }

    private func stageMigration(_ plan: LegacyImportPlan) throws {
        let directory = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent(
            "\(NuiPreferences.supportFolderName)/migration",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let staged = JSONValue.object([
            "accounts": .array(plan.accounts.map(\.raw)),
            "conversations": .array(plan.conversations.map(\.raw)),
        ])
        let data = try JSONEncoder.nui.encode(staged)
        try data.write(
            to: directory.appendingPathComponent("imported.json"),
            options: .atomic
        )
    }

    var voicePreferences: StandardVoicePreferences {
        StandardVoicePreferences.load(defaults: NuiPreferences.defaults)
    }

    /// Stops dictation auto-speak, if it owns the active read-aloud session.
    func stopDictationSpeech() {
        guard let turn = dictationSpeechTurn else { return }
        dictationSpeechTurn = nil
        if readAloud.activeID == turn.messageID {
            readAloud.stop()
        }
    }

    /// Barge-in from the composer mic: stop dictation speech (and any still
    /// streaming assistant turn) before the mic starts capturing.
    func interruptDictationSpeechForInput() {
        guard dictationSpeechTurn != nil else { return }
        stopDictationSpeech()
        if isStreaming {
            stopStreaming()
        }
    }

    private func beginDictationSpeech(for messageID: String) {
        stopDictationSpeech()
        dictationSpeechTurn = DictationSpeechTurn(messageID: messageID)
        let preferences = voicePreferences
        let server = makeServerAudioClient()
        VoiceDiagnostics.log(
            "AppModel begin serverTTS=\(preferences.serverTTSEnabled) serverClient=\(server != nil) openWebUIClient=\(client != nil) voice=\(preferences.serverVoiceID ?? "nil") speed=\(preferences.speed)"
        )
        readAloud.beginStream(
            id: messageID,
            title: nil,
            server: server,
            voice: preferences.serverVoiceID,
            speed: preferences.speed
        )
    }

    private func feedDictationSpeech(_ delta: String, messageID: String) {
        guard var turn = dictationSpeechTurn,
              turn.messageID == messageID,
              !turn.pipelineFinished
        else { return }
        let chunks = turn.pipeline.append(delta)
        dictationSpeechTurn = turn
        enqueueDictationSpeech(chunks, messageID: messageID)
    }

    private func replaceDictationSpeech(_ fullText: String, messageID: String) {
        guard var turn = dictationSpeechTurn,
              turn.messageID == messageID,
              !turn.pipelineFinished
        else { return }
        let chunks = turn.pipeline.replace(fullText)
        dictationSpeechTurn = turn
        enqueueDictationSpeech(chunks, messageID: messageID)
    }

    private func enqueueDictationSpeech(_ chunks: [String], messageID: String) {
        guard !chunks.isEmpty,
              var turn = dictationSpeechTurn,
              turn.messageID == messageID
        else { return }
        if !turn.hasStartedSpeaking {
            turn.hasStartedSpeaking = true
            dictationSpeechTurn = turn
            if let first = chunks.first {
                readAloud.setTitleIfNeeded(first)
            }
        }
        for chunk in chunks {
            readAloud.enqueue(chunk)
        }
    }

    private func finishDictationSpeech(for messageID: String) {
        guard var turn = dictationSpeechTurn,
              turn.messageID == messageID,
              !turn.pipelineFinished
        else { return }
        let chunks = turn.pipeline.finish()
        turn.pipelineFinished = true
        let started = turn.hasStartedSpeaking || !chunks.isEmpty
        turn.hasStartedSpeaking = started
        dictationSpeechTurn = turn
        enqueueDictationSpeech(chunks, messageID: messageID)
        if started {
            readAloud.finishStream()
        } else {
            dictationSpeechTurn = nil
            if readAloud.activeID == messageID {
                readAloud.stop()
            }
        }
    }

    private func handleReadAloudFinished(_ messageID: String?) {
        guard let messageID,
              let turn = dictationSpeechTurn,
              turn.messageID == messageID
        else { return }
        dictationSpeechTurn = nil
    }

    private func applyAssistantDelta(
        _ delta: String,
        to assistantID: String,
        in messages: inout [ChatMessage]
    ) {
        if let index = messages.firstIndex(where: { $0.id == assistantID }) {
            messages[index].content += delta
        }
        feedDictationSpeech(delta, messageID: assistantID)
    }

    private func replaceAssistantContent(
        _ content: String,
        to assistantID: String,
        in messages: inout [ChatMessage]
    ) {
        if let index = messages.firstIndex(where: { $0.id == assistantID }) {
            messages[index].content = content
        }
        replaceDictationSpeech(content, messageID: assistantID)
    }

    private(set) var voiceLoopStatus: StandardVoiceLoop.Status = .off
    private(set) var migrationSummary: String?
    private(set) var gatewayDecisions: [HermesGatewayPendingDecision] = []
    private(set) var gatewayOAuthURL: URL?
    private(set) var gatewayOAuthConnected = false
    @ObservationIgnored private var gatewayOAuthSession: HermesGatewayOAuthSession?
    @ObservationIgnored private var gatewayOAuthLoopback: MCPOAuthLoopbackServer?
    @ObservationIgnored private let migrationJournalKey = "nui.migration.journal.v1"
    private(set) var voiceLoopMuted = false
    private(set) var voiceLoopLevel: Double = -160

    private(set) var realtimeController: RealtimeCallController?
    var realtimeMinimized = false
    private var realtimeAssistantMessageIDs: [String: String] = [:]
    private var realtimeUserTranscriptMessageID: String?
    private var realtimePendingSpeech: [String: String] = [:]
    @ObservationIgnored private var realtimeConversationID: String?
    @ObservationIgnored private var realtimeDelegatedSocket: OpenWebUISocketClient?
    @ObservationIgnored private var realtimeDelegatedChatID: String?
    @ObservationIgnored private var realtimeDelegatedAssistantID: String?

    #if DEBUG
    /// Deterministic voice states used by debug builds for screenshots and UI
    /// verification. Mirrors Android's `voice_demo` intent extra; never active
    /// unless `--voice-demo <mode>` is passed at launch.
    private(set) var voiceDemoMode: String?
    private(set) var voiceDemoStatus: StandardVoiceLoop.Status = .listening
    private(set) var voiceDemoMuted = false
    private(set) var voiceDemoLevel: Double = 0.55
    private(set) var voiceDemoSpeaking = false
    private(set) var voiceDemoWorking = false
    private(set) var voiceDemoApproval = false
    private(set) var voiceDemoMinimized = false

    var voiceDemoIsStandard: Bool {
        voiceDemoMode?.hasPrefix("standard") == true
    }

    var voiceDemoIsRealtime: Bool {
        voiceDemoMode?.hasPrefix("realtime") == true
    }
    #endif

    var isHandsFreeVoiceActive: Bool {
        if voiceLoopStatus != .off { return true }
        #if DEBUG
        return voiceDemoIsStandard
        #else
        return false
        #endif
    }

    var isRealtimeCallActive: Bool {
        #if DEBUG
        if voiceDemoIsRealtime { return true }
        #endif
        guard let controller = realtimeController else { return false }
        return controller.isActive
            || controller.isStarting
            || controller.error != nil
    }

    var isRealtimeDockVisible: Bool {
        #if DEBUG
        if voiceDemoIsRealtime { return !voiceDemoMinimized }
        #endif
        return isRealtimeCallActive && !realtimeMinimized
    }

    var isVoiceDockVisible: Bool {
        isHandsFreeVoiceActive || isRealtimeDockVisible
    }

    var isComposerHidden: Bool {
        isHandsFreeVoiceActive || isRealtimeDockVisible
    }

    var canStartRealtimeCall: Bool {
        capabilities.realtimeVoice
            && profile?.kind == .openWebUI
            && configuration?.audio.realtimeEnabled == true
            && token?.isEmpty == false
            && selectedModel?.isDirect != true
            && canUseRealtimeCalls
    }

    private var canUseRealtimeCalls: Bool {
        guard let user = account?.user else { return true }
        if user.role == "admin" { return true }
        return user.permissions?["chat"]?["call"]?.boolValue != false
    }

    /// One entry point for the composer: Realtime when the server supports it,
    /// Standard hands-free voice otherwise. Mirrors RN's `startSession()`.
    func startVoiceSession() {
        #if DEBUG
        print("[NuiVoice] startVoiceSession realtimeAvailable=\(canStartRealtimeCall)")
        #endif
        stopDictationSpeech()
        readAloud.stop()
        if canStartRealtimeCall {
            startRealtimeCall()
        } else {
            startHandsFreeVoice()
        }
    }

    /// Menu and keyboard entry point. Starts the same server-aware voice mode
    /// as the composer, and closes whichever voice mode is currently active.
    func toggleVoiceSession() {
        #if DEBUG
        if voiceDemoMode != nil {
            stopVoiceDemo()
            return
        }
        #endif
        if isRealtimeCallActive {
            closeRealtimeCall()
            return
        }
        if isHandsFreeVoiceActive || voiceLoop?.isActive == true {
            stopHandsFreeVoice()
            return
        }
        startVoiceSession()
    }

    func startRealtimeCall() {
        #if DEBUG
        print("[NuiVoice] startRealtimeCall")
        #endif
        guard canStartRealtimeCall,
              let profile,
              let token
        else {
            startHandsFreeVoice()
            return
        }
        if realtimeController?.isActive == true || realtimeController?.isStarting == true {
            realtimeMinimized = false
            return
        }
        let controller = RealtimeCallController(
            baseURL: profile.baseURL,
            token: token,
            chatID: activeConversationID,
            modelID: selectedModel?.id,
            title: chat?.title ?? "Nui voice",
            messages: chat?.messages ?? []
        )
        controller.onDelegatedTurn = { [weak self] request in
            await self?.runRealtimeDelegatedTurn(request)
        }
        controller.onUserTranscript = { [weak self] text in
            self?.appendRealtimeUserTranscript(text)
        }
        controller.onAssistantTranscriptDelta = { [weak self] itemID, delta in
            self?.appendRealtimeAssistantTranscript(itemID: itemID, delta: delta)
        }
        controller.onAssistantTranscriptDone = { [weak self] itemID, text in
            self?.finishRealtimeAssistantTranscript(itemID: itemID, text: text)
        }
        controller.onSpeechPersisted = { [weak self] itemID, text in
            guard let self else { return false }
            return await self.persistRealtimeSpeech(itemID: itemID, text: text)
        }
        controller.onDelegatedResult = { [weak self] callID, inputItemID, status, answer in
            await self?.persistRealtimeDelegatedResult(
                callID: callID,
                inputItemID: inputItemID,
                status: status,
                answer: answer
            )
        }
        controller.onCancelDelegatedTurn = { [weak self] in
            self?.cancelRealtimeDelegatedTurn()
        }
        realtimeAssistantMessageIDs.removeAll()
        realtimeUserTranscriptMessageID = nil
        realtimePendingSpeech.removeAll()
        realtimeConversationID = activeConversationID
        realtimeDelegatedSocket = nil
        realtimeDelegatedChatID = nil
        realtimeDelegatedAssistantID = nil
        chatStatus = nil
        realtimeController = controller
        realtimeMinimized = false
        Task { await controller.start() }
    }

    func openRealtimeCall() {
        startRealtimeCall()
    }

    func closeRealtimeCall() {
        cancelRealtimeDelegatedTurn()
        realtimeController?.stop()
        realtimeController = nil
        realtimeMinimized = false
        realtimeConversationID = nil
        realtimeAssistantMessageIDs.removeAll()
        realtimeUserTranscriptMessageID = nil
        realtimePendingSpeech.removeAll()
        chatStatus = nil
    }

    func toggleRealtimeMinimize(_ minimized: Bool? = nil) {
        realtimeMinimized = minimized ?? !realtimeMinimized
    }

    func toggleRealtimeMute() {
        realtimeController?.toggleMute()
    }

    func interruptRealtime() {
        realtimeController?.interrupt()
    }

    func stopRealtimeTurn() {
        realtimeController?.stopAssistantTurn()
    }

    func retryRealtime() {
        guard let controller = realtimeController else {
            startRealtimeCall()
            return
        }
        controller.retry()
    }

    /// Adds the server's input transcript to the local thread so a spoken turn
    /// is visible immediately, matching the RN client. The realtime provider
    /// owns the assistant response audio.
    func appendRealtimeUserTranscript(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // The delegated turn may already have created the persisted user
        // message from the bridge's request; don't append it a second time.
        if realtimeDelegatedAssistantID != nil,
           let lastUser = chat?.messages.last(where: { $0.role == "user" }),
           lastUser.content == trimmed,
           VoiceMetadata.callID(lastUser.raw["meta"]?.objectValue) != nil {
            return
        }
        let now = Int64(Date().timeIntervalSince1970)
        var messages = chat?.messages ?? []
        messages.append(
            ChatMessage(
                id: UUID().uuidString.lowercased(),
                role: "user",
                content: trimmed,
                parentID: messages.last?.id,
                timestamp: now,
                model: selectedModel?.id,
                done: true,
                raw: [NuiRealtimeTranscriptKey.marker: .bool(true)]
            )
        )
        realtimeUserTranscriptMessageID = messages.last?.id
        let existing = chat
        chat = ChatSnapshot(
            conversationID: existing?.conversationID
                ?? "local-\(UUID().uuidString.lowercased())",
            title: existing?.title ?? Self.title(from: trimmed),
            models: selectedModel.map { [$0.id] } ?? existing?.models ?? [],
            messages: messages,
            rawChat: existing?.rawChat
        )
        if let id = realtimeUserTranscriptMessageID {
            requestChatScroll(to: id)
        }
    }

    /// Streams the assistant's spoken reply into a chat bubble as the server
    /// sends transcript deltas, then finalizes it on `transcript.done`.
    func appendRealtimeAssistantTranscript(itemID: String, delta: String) {
        guard !delta.isEmpty else { return }
        // A delegated turn owns the assistant row; don't interleave the
        // Realtime model's spoken transcript as a competing message.
        guard realtimeDelegatedAssistantID == nil else { return }
        if let messageID = realtimeAssistantMessageIDs[itemID],
           let index = chat?.messages.firstIndex(where: { $0.id == messageID }) {
            var snapshot = chat
            snapshot?.messages[index].content += delta
            chat = snapshot
            return
        }
        let now = Int64(Date().timeIntervalSince1970)
        var messages = chat?.messages ?? []
        let message = ChatMessage(
            id: UUID().uuidString.lowercased(),
            role: "assistant",
            content: delta,
            parentID: messages.last?.id,
            timestamp: now,
            model: selectedModel?.id,
            done: false,
            raw: [NuiRealtimeTranscriptKey.marker: .bool(true)]
        )
        messages.append(message)
        realtimeAssistantMessageIDs[itemID] = message.id
        let existing = chat
        chat = ChatSnapshot(
            conversationID: existing?.conversationID
                ?? "local-\(UUID().uuidString.lowercased())",
            title: existing?.title ?? "Voice chat",
            models: selectedModel.map { [$0.id] } ?? existing?.models ?? [],
            messages: messages,
            rawChat: existing?.rawChat
        )
    }

    func finishRealtimeAssistantTranscript(itemID: String, text: String) {
        guard realtimeDelegatedAssistantID == nil else { return }
        if realtimeAssistantMessageIDs[itemID] == nil {
            appendRealtimeAssistantTranscript(itemID: itemID, delta: text)
        }
        guard let messageID = realtimeAssistantMessageIDs[itemID],
              let index = chat?.messages.firstIndex(where: { $0.id == messageID })
        else { return }
        var snapshot = chat
        snapshot?.messages[index].content = text
        snapshot?.messages[index].done = true
        chat = snapshot
    }

    /// Delegated Realtime turns run through the normal Open WebUI Socket.IO
    /// pipeline with `features.voice=true`, persisting the user transcript and
    /// assistant answer with voice metadata. The answer is only acknowledged to
    /// the Realtime bridge after it has been rendered and saved.
    func runRealtimeDelegatedTurn(
        _ request: RealtimeDelegatedRequest
    ) async -> RealtimeDelegatedReply? {
        let prompt = request.request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return nil }
        guard let api = client, let model = selectedModel else { return nil }

        // Realtime spoken transcript bubbles must never become history for the
        // delegated chat model or be persisted as its answer.
        pruneRealtimeTranscriptBubbles()
        let assistantID = UUID().uuidString.lowercased()
        realtimeDelegatedAssistantID = assistantID
        guard let userMessage = ensureRealtimeDelegatedUser(
            text: prompt,
            callID: request.callID,
            inputItemID: request.inputItemID,
            model: model.id
        ) else {
            realtimeDelegatedAssistantID = nil
            return nil
        }
        await saveRealtimeChatReturningID(api: api, model: model.id)
        guard let chatID = resolvedRealtimeConversationID() else {
            realtimeDelegatedAssistantID = nil
            return nil
        }

        appendRealtimeDelegatedAssistant(
            id: assistantID,
            parentID: userMessage.id,
            model: model.id,
            callID: request.callID,
            inputItemID: request.inputItemID
        )
        var requestMessages = chat?.messages ?? []
        if requestMessages.last?.id == assistantID {
            requestMessages.removeLast()
        }

        #if DEBUG
        print(
            "[NuiVoice] delegated turn start chat=\(chatID) assistant=\(assistantID) " +
            "webSearch=\(webSearchEnabled) tools=\(selectedToolIDs.count) " +
            "messages=\(requestMessages.count)"
        )
        #endif
        var accumulator = DelegatedTurnAccumulator()
        var streamedEvents = 0
        do {
            let turn = try await api.startSocketTurn(
                chatID: chatID,
                assistantID: assistantID,
                parentID: userMessage.parentID,
                userMessage: userMessage,
                model: model.id,
                messages: requestMessages,
                webSearch: webSearchEnabled,
                voice: true,
                toolIDs: Array(selectedToolIDs),
                params: currentTurnParams
            )
            realtimeDelegatedSocket = turn.socket
            realtimeDelegatedChatID = chatID
            defer {
                Task { await turn.socket.close() }
            }
            var sawTerminal = false
            for try await event in turn.events {
                try Task.checkCancellation()
                streamedEvents += 1
                #if DEBUG
                switch event {
                case .status(let status):
                    print(
                        "[NuiVoice] delegated status action=\(status.action ?? "-") " +
                        "done=\(status.done) desc=\(status.description)"
                    )
                case .completed, .cancelled, .error, .askUser, .approval:
                    print("[NuiVoice] delegated event \(event)")
                default:
                    break
                }
                #endif
                switch event {
                case .replace(let content):
                    accumulator.apply(.replace(content))
                    updateRealtimeAssistant(assistantID) { $0.content = accumulator.content }
                case .text(let delta):
                    accumulator.apply(.text(delta))
                    updateRealtimeAssistant(assistantID) { $0.content += delta }
                case .reasoningReplace(let delta):
                    updateRealtimeAssistant(assistantID) { message in
                        message.reasoning = (message.reasoning ?? "") + delta
                    }
                case .sources(let sources):
                    updateRealtimeAssistant(assistantID) { $0.raw["sources"] = sources }
                case .status(let status):
                    accumulator.apply(.status(status))
                    recordRealtimeDelegatedStatus(status, assistantID: assistantID)
                case .askUser(let prompt):
                    accumulator.apply(.askUser(prompt))
                    pendingAskUser = prompt
                    askQuestionIndex = 0
                    askAnswers = [:]
                    askOtherAnswers = [:]
                    realtimeController?.setApproval(true)
                case .approval(let approval):
                    accumulator.apply(.approval(approval))
                    pendingApproval = approval
                    realtimeController?.setApproval(true)
                case .completed:
                    accumulator.apply(.completed)
                    sawTerminal = true
                case .cancelled:
                    accumulator.apply(.cancelled)
                    sawTerminal = true
                case .error(let message):
                    accumulator.apply(.error(message))
                    sawTerminal = true
                }
                if sawTerminal { break }
            }
        } catch is CancellationError {
            cancelRealtimeDelegatedTurn()
            return nil
        } catch {
            if let nui = error as? NuiError, nui == .cancelled {
                cancelRealtimeDelegatedTurn()
                return nil
            }
            let message = (error as? NuiError)?.userMessage ?? "The chat turn failed."
            #if DEBUG
            print("[NuiVoice] delegated turn error: \(error)")
            #endif
            accumulator.apply(.error(message))
        }
        if Task.isCancelled {
            cancelRealtimeDelegatedTurn()
            return nil
        }
        if realtimeDelegatedAssistantID == assistantID {
            realtimeDelegatedSocket = nil
            realtimeDelegatedChatID = nil
            realtimeDelegatedAssistantID = nil
        }
        pendingAskUser = nil
        pendingApproval = nil
        realtimeController?.setApproval(false)
        chatStatus = nil

        let status = accumulator.status()
        let answer = accumulator.answer()
        let failureMessage = accumulator.errorMessage
            ?? (status == "cancelled" ? "Response stopped." : "The chat turn failed.")
        var meta = VoiceMetadata.merge(
            chat?.messages.first(where: { $0.id == assistantID })?
                .raw["meta"]?.objectValue,
            patch: VoiceMetadata.assistant(
                callID: request.callID,
                inputItemID: request.inputItemID,
                model: model.id,
                status: status
            )
        )
        for (itemID, text) in realtimePendingSpeech {
            meta = VoiceMetadata.withSpeech(meta, itemID: itemID, text: text)
        }
        realtimePendingSpeech.removeAll()
        #if DEBUG
        print(
            "[NuiVoice] delegated turn end status=\(status) events=\(streamedEvents) " +
            "answer=\(answer.count) chars"
        )
        #endif
        updateRealtimeAssistant(assistantID) { message in
            message.content = answer
            message.done = true
            message.errorMessage = status == "completed" ? nil : failureMessage
            message.raw["meta"] = .object(meta)
        }
        if var snapshot = chat {
            finishActiveStatus(
                for: assistantID,
                in: &snapshot.messages,
                error: status != "completed"
            )
            chat = snapshot
        }
        await saveRealtimeChatBounded(api: api, model: model.id)
        return RealtimeDelegatedReply(answer: answer, status: status)
    }

    private func resolvedRealtimeConversationID() -> String? {
        if let id = realtimeConversationID, !id.isEmpty, !id.hasPrefix("local-") {
            return id
        }
        if let id = activeConversationID, !id.isEmpty, !id.hasPrefix("local-") {
            return id
        }
        if let id = chat?.conversationID, !id.isEmpty, !id.hasPrefix("local-") {
            return id
        }
        return nil
    }

    private func ensureRealtimeDelegatedUser(
        text: String,
        callID: String,
        inputItemID: String?,
        model: String
    ) -> ChatMessage? {
        let meta = VoiceMetadata.merge(
            nil,
            patch: VoiceMetadata.user(
                callID: callID,
                inputItemID: inputItemID,
                model: model
            )
        )
        guard var snapshot = chat else {
            let now = Int64(Date().timeIntervalSince1970)
            let message = ChatMessage(
                id: UUID().uuidString.lowercased(),
                role: "user",
                content: text,
                parentID: nil,
                timestamp: now,
                model: model,
                done: true,
                raw: ["meta": .object(meta)]
            )
            chat = ChatSnapshot(
                conversationID: "local-\(UUID().uuidString.lowercased())",
                title: Self.title(from: text),
                models: [model],
                messages: [message]
            )
            realtimeUserTranscriptMessageID = nil
            requestChatScroll(to: message.id)
            return message
        }
        if let marker = realtimeUserTranscriptMessageID,
           let index = snapshot.messages.firstIndex(where: {
               $0.id == marker && $0.role == "user"
           }) {
            snapshot.messages[index].content = text
            snapshot.messages[index].raw.removeValue(forKey: NuiRealtimeTranscriptKey.marker)
            snapshot.messages[index].raw["meta"] = .object(
                VoiceMetadata.merge(
                    snapshot.messages[index].raw["meta"]?.objectValue,
                    patch: meta
                )
            )
            chat = snapshot
            realtimeUserTranscriptMessageID = nil
            return snapshot.messages[index]
        }
        let now = Int64(Date().timeIntervalSince1970)
        let message = ChatMessage(
            id: UUID().uuidString.lowercased(),
            role: "user",
            content: text,
            parentID: snapshot.messages.last?.id,
            timestamp: now,
            model: model,
            done: true,
            raw: ["meta": .object(meta)]
        )
        snapshot.messages.append(message)
        chat = snapshot
        requestChatScroll(to: message.id)
        return message
    }

    private func appendRealtimeDelegatedAssistant(
        id: String,
        parentID: String?,
        model: String,
        callID: String,
        inputItemID: String?
    ) {
        guard var snapshot = chat else { return }
        let now = Int64(Date().timeIntervalSince1970)
        let meta = VoiceMetadata.merge(
            nil,
            patch: VoiceMetadata.assistant(
                callID: callID,
                inputItemID: inputItemID,
                model: model,
                status: nil
            )
        )
        snapshot.messages.append(
            ChatMessage(
                id: id,
                role: "assistant",
                content: "",
                parentID: parentID,
                timestamp: now,
                model: model,
                done: false,
                raw: ["meta": .object(meta)]
            )
        )
        chat = snapshot
    }

    private func updateRealtimeAssistant(
        _ id: String,
        _ mutate: (inout ChatMessage) -> Void
    ) {
        guard var snapshot = chat,
              let index = snapshot.messages.firstIndex(where: { $0.id == id })
        else { return }
        mutate(&snapshot.messages[index])
        chat = snapshot
    }

    private func recordRealtimeDelegatedStatus(
        _ status: SocketStatus,
        assistantID: String
    ) {
        guard var snapshot = chat else { return }
        recordStatus(status, for: assistantID, in: &snapshot.messages)
        chat = snapshot
        realtimeController?.setApproval(false)
        if status.hidden {
            chatStatus = nil
            realtimeController?.setDelegatedStatus(nil)
        } else {
            let text = statusText(for: status)
            chatStatus = text.isEmpty ? nil : text
            realtimeController?.setDelegatedStatus(text.isEmpty ? nil : text)
        }
    }

    private func persistRealtimeSpeech(itemID: String, text: String) async -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let api = client,
              let model = selectedModel,
              var snapshot = chat
        else { return false }
        if realtimeDelegatedAssistantID != nil {
            realtimePendingSpeech[itemID] = text
            return true
        }
        guard let index = snapshot.messages.firstIndex(where: {
            $0.id == realtimeAssistantMessageIDs[itemID] && $0.role == "assistant"
        }) else { return true }
        let baseMeta = snapshot.messages[index].raw["meta"]?.objectValue
        let meta = VoiceMetadata.merge(
            baseMeta,
            patch: VoiceMetadata.assistant(
                callID: VoiceMetadata.callID(baseMeta),
                inputItemID: nil,
                model: model.id,
                status: "speech"
            )
        )
        snapshot.messages[index].raw["meta"] = .object(
            VoiceMetadata.withSpeech(meta, itemID: itemID, text: text)
        )
        chat = snapshot
        return await saveRealtimeChatBounded(api: api, model: model.id)
    }

    private func pruneRealtimeTranscriptBubbles() {
        guard var snapshot = chat else { return }
        let realtimeIDs = Set(realtimeAssistantMessageIDs.values)
        let before = snapshot.messages.count
        snapshot.messages.removeAll { message in
            message.role == "assistant" && (
                realtimeIDs.contains(message.id)
                    || message.raw[NuiRealtimeTranscriptKey.marker]?.boolValue == true
            )
        }
        guard snapshot.messages.count != before else {
            realtimeAssistantMessageIDs.removeAll()
            return
        }
        let kept = Set(snapshot.messages.map(\.id))
        for index in snapshot.messages.indices {
            if let parent = snapshot.messages[index].parentID, !kept.contains(parent) {
                snapshot.messages[index].parentID = nil
            }
        }
        chat = snapshot
        realtimeAssistantMessageIDs.removeAll()
    }

    private func persistRealtimeDelegatedResult(
        callID: String,
        inputItemID: String?,
        status: String,
        answer: String
    ) async {
        guard !answer.isEmpty,
              let api = client,
              let model = selectedModel,
              var snapshot = chat
        else { return }
        let meta = VoiceMetadata.merge(
            nil,
            patch: VoiceMetadata.assistant(
                callID: callID,
                inputItemID: inputItemID,
                model: model.id,
                status: status
            )
        )
        if let index = snapshot.messages.lastIndex(where: {
            $0.role == "assistant"
                && VoiceMetadata.callID($0.raw["meta"]?.objectValue) == callID
        }) {
            snapshot.messages[index].content = answer
            snapshot.messages[index].done = true
            snapshot.messages[index].errorMessage = status == "completed"
                ? nil
                : "The chat turn failed."
            let merged = VoiceMetadata.merge(
                snapshot.messages[index].raw["meta"]?.objectValue,
                patch: meta
            )
            snapshot.messages[index].raw["meta"] = .object(merged)
        } else {
            let now = Int64(Date().timeIntervalSince1970)
            snapshot.messages.append(
                ChatMessage(
                    id: UUID().uuidString.lowercased(),
                    role: "assistant",
                    content: answer,
                    parentID: snapshot.messages.last?.id,
                    timestamp: now,
                    model: model.id,
                    done: true,
                    errorMessage: status == "completed" ? nil : "The chat turn failed.",
                    raw: ["meta": .object(meta)]
                )
            )
        }
        chat = snapshot
        await saveRealtimeChatBounded(api: api, model: model.id)
    }

    @discardableResult
    private func saveRealtimeChatBounded(
        api: OpenWebUIClient,
        model: String
    ) async -> Bool {
        await saveRealtimeChatReturningID(api: api, model: model, timeout: .seconds(8)) != nil
    }

    @discardableResult
    private func saveRealtimeChatReturningID(
        api: OpenWebUIClient,
        model: String,
        timeout: Duration = .seconds(8)
    ) async -> String? {
        guard let snapshot = chat else { return nil }
        let title = snapshot.title.isEmpty ? "Voice call" : snapshot.title
        let conversationID = resolvedRealtimeConversationID()
        let messages = snapshot.messages
        let rawChat = snapshot.rawChat
        let saved: String? = await withTaskGroup(of: String?.self) { group in
            group.addTask {
                try? await api.saveChat(
                    conversationID: conversationID,
                    title: title,
                    model: model,
                    messages: messages,
                    rawChat: rawChat
                )
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let saved, !saved.isEmpty else { return nil }
        realtimeConversationID = saved
        if var current = chat,
           current.conversationID == snapshot.conversationID {
            if activeConversationID == nil
                || activeConversationID == snapshot.conversationID
                || activeConversationID?.hasPrefix("local-") == true {
                activeConversationID = saved
            }
            if current.conversationID.isEmpty
                || current.conversationID.hasPrefix("local-") {
                current.conversationID = saved
                chat = current
            }
            refreshActiveConversationSummary()
            if activeConversationID == saved {
                markConversationRead(saved)
            }
        }
        return saved
    }

    private func cancelRealtimeDelegatedTurn() {
        let assistantID = realtimeDelegatedAssistantID
        if let socket = realtimeDelegatedSocket {
            Task { await socket.close() }
        }
        realtimeDelegatedSocket = nil
        realtimeDelegatedChatID = nil
        realtimeDelegatedAssistantID = nil
        if pendingAskUser != nil {
            pendingAskUser = nil
            askQuestionIndex = 0
            askAnswers = [:]
            askOtherAnswers = [:]
        }
        if pendingApproval != nil {
            pendingApproval = nil
        }
        realtimeController?.setApproval(false)
        chatStatus = nil
        guard let assistantID, var snapshot = chat,
              let index = snapshot.messages.firstIndex(where: { $0.id == assistantID })
        else { return }
        if !snapshot.messages[index].done {
            if snapshot.messages[index].content.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty {
                snapshot.messages[index].content = "Response stopped."
            }
            snapshot.messages[index].errorMessage = "Response stopped."
            snapshot.messages[index].done = true
            finishActiveStatus(for: assistantID, in: &snapshot.messages, error: true)
            chat = snapshot
        }
    }

    func playVoiceTurnChime() {
        ChimePlayer.playResponseComplete()
    }

    func startHandsFreeVoice() {
        #if DEBUG
        print("[NuiVoice] startHandsFreeVoice")
        #endif
        guard pendingAskUser == nil, pendingApproval == nil else {
            voiceLoopStatus = .waitingForDecision
            return
        }
        guard selectedModel != nil, client != nil || directClient != nil else {
            voiceLoopStatus = .failed("Connect a chat model before using hands-free voice.")
            return
        }
        let loop = ensureVoiceLoop()
        NuiVoiceLiveActivity.shared.update(
            phase: .connecting,
            muted: false,
            mode: "standard",
            title: chat?.title ?? "Nui voice"
        )
        loop.start()
    }

    func stopHandsFreeVoice() {
        voiceLoop?.stop()
        voiceLoopLevel = 0
        if !isRealtimeCallActive {
            NuiVoiceLiveActivity.shared.end()
        }
    }

    func toggleHandsFreeMute() {
        voiceLoop?.toggleMute()
    }

    func resumeHandsFreeVoice() {
        voiceLoop?.resume()
    }

    func interruptHandsFreeVoice() {
        voiceLoop?.interrupt()
    }

    func retryHandsFreeVoice() {
        stopHandsFreeVoice()
        startHandsFreeVoice()
    }

    #if DEBUG
    func startVoiceDemo(_ mode: String) {
        stopHandsFreeVoice()
        closeRealtimeCall()
        voiceDemoMode = mode
        voiceDemoMinimized = mode == "realtime_minimized"
        voiceDemoApproval = mode == "realtime_approval"
        voiceDemoMuted = mode == "standard_muted" || mode == "realtime_muted"
        voiceDemoSpeaking = mode == "standard_speaking" || mode == "realtime_speaking"
        voiceDemoWorking = mode == "realtime_working"
        voiceDemoLevel = voiceDemoSpeaking ? 0.8 : (voiceDemoMuted ? 0 : 0.55)
        switch mode {
        case "standard_speaking":
            voiceDemoStatus = .speaking
        case "standard_muted":
            voiceDemoStatus = .listening
        case "standard_failed":
            voiceDemoStatus = .failed("Speech recognition failed.")
        case "standard_paused":
            voiceDemoStatus = .paused
        default:
            voiceDemoStatus = .listening
        }
    }

    func stopVoiceDemo() {
        voiceDemoMode = nil
        voiceDemoStatus = .off
        voiceDemoMuted = false
        voiceDemoSpeaking = false
        voiceDemoWorking = false
        voiceDemoApproval = false
        voiceDemoMinimized = false
        voiceDemoLevel = 0
    }

    func toggleVoiceDemoMute() {
        guard voiceDemoMode != nil else { return }
        voiceDemoMuted.toggle()
        voiceDemoLevel = voiceDemoMuted ? 0 : 0.55
    }

    func interruptVoiceDemo() {
        guard voiceDemoMode != nil else { return }
        voiceDemoSpeaking = false
        voiceDemoWorking = false
        voiceDemoLevel = voiceDemoMuted ? 0 : 0.55
        if voiceDemoIsStandard {
            voiceDemoStatus = .listening
        }
    }

    func retryVoiceDemo() {
        guard voiceDemoMode != nil else { return }
        voiceDemoStatus = .listening
        voiceDemoMuted = false
        voiceDemoLevel = 0.55
    }

    func resumeVoiceDemo() {
        guard voiceDemoMode != nil else { return }
        voiceDemoStatus = .listening
        voiceDemoMuted = false
        voiceDemoLevel = 0.55
    }

    func toggleVoiceDemoMinimize(_ minimized: Bool? = nil) {
        guard voiceDemoMode != nil else { return }
        voiceDemoMinimized = minimized ?? !voiceDemoMinimized
    }
    #endif

    func sendVoiceTurn(_ text: String) async -> StandardVoiceReply {
        guard client != nil || directClient != nil, selectedModel != nil, !isStreaming else {
            return StandardVoiceReply(content: "", hadError: true)
        }
        voiceDispatchInProgress = true
        defer { voiceDispatchInProgress = false }
        composerText = text
        sendMessage()
        await sendTask?.value
        if pendingAskUser != nil || pendingApproval != nil {
            return StandardVoiceReply(content: "", hasPendingDecision: true)
        }
        let content = chat?.messages.last(where: { $0.role == "assistant" })?.content ?? ""
        return StandardVoiceReply(content: content, hadError: errorMessage != nil)
    }

    private func ensureVoiceLoop() -> StandardVoiceLoop {
        let preferences = voicePreferences
        let resolved = preferences.resolvedAdapter(
            deviceAvailable: true,
            serverAvailable: makeAudioClient() != nil
        ) ?? .device
        #if DEBUG
        print("[NuiVoice] voice adapter=\(resolved) serverAvailable=\(makeAudioClient() != nil)")
        #endif
        if let voiceLoop, voiceLoopAdapter == resolved {
            return voiceLoop
        }
        voiceLoop?.stop()
        voiceLoop = nil

        let input: any StandardVoiceInputPort
        if resolved == .server, let audio = makeAudioClient() {
            let serverInput = ServerSTTVoiceInput(
                capture: RecorderServerAudioCapture(),
                client: audio,
                preferences: preferences
            )
            serverInput.onFinal = { [weak self] text in
                self?.voiceLoop?.handleInputFinal(text)
            }
            serverInput.onFailure = { [weak self] in
                self?.voiceLoop?.handleInputFailure()
            }
            input = serverInput
        } else {
            handsFreeTranscriber.onFinal = { [weak self] text in
                self?.voiceLoop?.handleInputFinal(text)
            }
            handsFreeTranscriber.onFailure = { [weak self] in
                self?.voiceLoop?.handleInputFailure()
            }
            input = TranscriberVoiceInput(handsFreeTranscriber)
        }
        voiceLoopAdapter = resolved

        let loop = StandardVoiceLoop(
            input: input,
            chat: AppModelVoiceChat(model: self),
            speech: ReadAloudVoiceSpeech(
                speaker: handsFreeSpeaker,
                server: { [weak self] in self?.makeServerAudioClient() },
                voice: { [weak self] in self?.voicePreferences.serverVoiceID },
                speed: { [weak self] in self?.voicePreferences.speed ?? 1.0 }
            ),
            preferences: preferences
        )
        loop.onChange = { [weak self] in
            guard let self else { return }
            self.voiceLoopStatus = loop.status
            self.voiceLoopMuted = loop.machine.muted
            let phase: NuiVoicePhase
            switch loop.status {
            case .starting:
                phase = .connecting
            case .off, .failed:
                phase = .ended
            case .listening, .thinking, .speaking, .paused, .waitingForDecision:
                phase = .live
            }
            NuiVoiceLiveActivity.shared.update(
                phase: phase,
                muted: loop.machine.muted,
                mode: "standard",
                title: self.chat?.title ?? "Nui voice"
            )
            if loop.status == .waitingForDecision {
                self.handsFreeSpeaker.stop()
            }
        }
        loop.onLevel = { [weak self] level in
            self?.voiceLoopLevel = max(0, min(1, level))
        }
        voiceLoop = loop
        return loop
    }

    func makeAudioClient() -> ServerAudioClient? {
        try? client?.makeServerAudioClient()
    }

    func makeServerAudioClient() -> ServerAudioClient? {
        guard voicePreferences.serverTTSEnabled else { return nil }
        return makeAudioClient()
    }

    /// Plays a chat reply aloud. Other voice modes share the audio session, so
    /// they are closed first.
    func toggleReadAloud(_ text: String, title: String?, id: String) {
        // Auto-speak shares the player: tapping the message's read button
        // while its reply is streaming aloud should stop it, not restart it.
        let wasActiveForMessage = readAloud.isActive && readAloud.activeID == id
        stopDictationSpeech()
        if wasActiveForMessage {
            if readAloud.isActive, readAloud.activeID == id {
                readAloud.stop()
            }
            return
        }
        if realtimeController != nil {
            closeRealtimeCall()
        }
        if voiceLoopStatus != .off {
            stopHandsFreeVoice()
        }
        readAloud.toggle(
            text,
            server: makeServerAudioClient(),
            voice: voicePreferences.serverVoiceID,
            speed: voicePreferences.speed,
            title: title,
            id: id
        )
    }

    var selectedModel: ChatModel? {
        guard let selectedModelID else { return models.first }
        return models.first { $0.id == selectedModelID } ?? models.first
    }

    var canSend: Bool {
        !isStreaming
            && (
                !composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !pendingAttachments.isEmpty
            )
            && selectedModel != nil
            && (token != nil || directClient != nil)
    }

    var filteredConversations: [ConversationSummary] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return conversations }
        return conversations.filter {
            $0.title.localizedCaseInsensitiveContains(query)
        }
    }

    var pinnedConversations: [ConversationSummary] {
        filteredConversations.filter(\.pinned)
    }

    var recentConversations: [ConversationSummary] {
        filteredConversations.filter { !$0.pinned }
    }

    func launch() async {
        guard phase == .launching else { return }
        NuiVoiceLiveActivity.shared.onCommand = { [weak self] command in
            guard let self else { return }
            switch command {
            case .end:
                self.closeRealtimeCall()
                self.stopHandsFreeVoice()
            case .toggleMute:
                if self.isRealtimeCallActive {
                    self.toggleRealtimeMute()
                } else if self.isHandsFreeVoiceActive {
                    self.toggleHandsFreeMute()
                }
            }
        }
        NuiVoiceLiveActivity.shared.endAll()
        #if os(iOS)
        NuiVoiceLaunchInbox.shared.listen { [weak self] in
            guard let self else { return false }
            if self.isRealtimeCallActive || self.isHandsFreeVoiceActive {
                return true
            }
            guard self.phase == .workspace, self.selectedModel != nil else {
                return false
            }
            self.startVoiceSession()
            return true
        }
        #endif
        let launchStarted = Date()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-testing-reset") {
            if let existing = try? vault.loadRegistry() {
                for existingAccount in existing.accounts {
                    try? vault.deleteCredentials(scope: existingAccount.scope)
                }
            }
            try? vault.removeRegistry()
            for key in [
                "nui.webSearchByDefault",
                "nui.thinkingEnabled",
                "nui.thinkingEffort",
                "nui.toolApprovalMode",
                "nui.chatTextScale",
                "nui.chimeOnComplete",
                "nui.hapticOnComplete",
                "nui.deviceTtsRate",
                "nui.deviceTtsPitch",
                "nui.deviceTtsVolume",
                "nui.deviceTtsVoice",
                StandardVoicePreferences.StorageKey.autoSpeakDictation,
            ] {
                NuiPreferences.defaults.removeObject(forKey: key)
            }
            webSearchByDefault = false
            webSearchEnabled = false
        }
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--workspace-demo") {
            applySnapshotDemo()
            if let index = arguments.firstIndex(of: "--voice-demo"),
               arguments.indices.contains(index + 1) {
                startVoiceDemo(arguments[index + 1])
            }
            return
        }
        if arguments.contains("--empty-demo") {
            applySnapshotDemo()
            startNewChat()
            return
        }
        if arguments.contains("--link-demo") {
            applyLinkSnapshotDemo()
            return
        }
        if arguments.contains("--read-aloud-demo") {
            applySnapshotDemo()
            readAloud.applySnapshotState()
            return
        }
        if let index = arguments.firstIndex(of: "--voice-demo"),
           arguments.indices.contains(index + 1) {
            startVoiceDemo(arguments[index + 1])
        }
        if let index = arguments.firstIndex(of: "--status-demo") {
            let state = arguments.indices.contains(index + 1)
                ? arguments[index + 1]
                : "active"
            applyStatusSnapshotDemo(state: state)
            return
        }
        #endif
        do {
            let registry = try vault.loadRegistry()
            profile = registry.activeProfile
            account = registry.activeAccount
            refreshModelPreferences()
            refreshSavedConnections()
            launchLog.info("launch: registry at \(self.ms(since: launchStarted), privacy: .public)ms")

            guard let profile, let account else {
                phase = profile == nil ? .onboarding : .connectionReady
                return
            }

            guard var credentials = try vault.loadCredentials(scope: account.scope) else {
                phase = .signIn
                return
            }

            if profile.kind.isDirectProvider {
                token = credentials.token
                directClient = try DirectClientFactory.make(
                    profile: profile,
                    token: credentials.token
                )
                try configureConcreteDirectClients(
                    profile: profile,
                    token: credentials.token
                )
                phase = .workspace
                syncWatchConnection()
                await loadModels()
                return
            }

            guard let storedToken = credentials.token, !storedToken.isEmpty else {
                phase = .signIn
                return
            }

            token = storedToken
            syncWatchConnection()

            // Show the workspace with cached data immediately, then upgrade
            // credentials if needed and validate/refresh everything in parallel.
            hydrateCachedData()
            phase = .workspace
            launchLog.info("launch: workspace shown at \(self.ms(since: launchStarted), privacy: .public)ms")

            if profile.kind == .openWebUI {
                do {
                    credentials = try await upgradeLegacyOpenWebUICredentials(
                        profile: profile,
                        credentials: credentials,
                        scope: account.scope
                    )
                } catch {
                    return
                }
                token = credentials.token
                syncWatchConnection()
            }

            let api = try makeOpenWebUIClient(
                profile: profile,
                credentials: credentials,
                scope: account.scope
            )
            client = api

            startConversationListSocket()
            async let validation = api.validateSession()
            async let refreshedConfiguration = api.configuration()
            async let refreshedModels: Void = loadModels()
            async let refreshedConversations: Void = loadConversations()

            do {
                let user = try await validation
                if let userID = account.user?.id, userID != user.id {
                    throw NuiError.unauthenticated("The server returned a different account.")
                }
                self.account?.user = user
                try persistRegistry()
            } catch let error as NuiError where error.isAuthenticationRejection {
                try? await signOut()
                return
            } catch {
                // Cached identity remains available; the workspace exposes the
                // connectivity error and a retry action rather than forcing reauth.
                report(error, fallback: "The server could not be reached.")
            }

            configuration = try? await refreshedConfiguration
            applyWebSearchDefaultForBlankConversation()
            _ = await refreshedModels
            _ = await refreshedConversations
            launchLog.info("launch: data loaded at \(self.ms(since: launchStarted), privacy: .public)ms")
        } catch {
            report(error, fallback: "Saved data could not be loaded.")
            phase = .onboarding
        }
    }

    func saveConnection(
        name: String,
        baseURL: String,
        kind: BackendKind = .openWebUI,
        apiKey: String? = nil,
        authMode: String? = nil,
        apiVersion: String? = nil
    ) throws {
        guard kind.isImplemented else {
            throw NuiError.invalidConfiguration("This provider is not available in this build yet.")
        }
        let normalized = try ConnectionValidator.normalizedBaseURL(baseURL)
        var options = ConnectionOptions()
        options.apiKeyAuthMode = authMode
        options.apiVersion = apiVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty
        let newProfile = ConnectionProfile(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: kind,
            baseURL: normalized,
            options: options
        )
        try ConnectionValidator.validate(profile: newProfile)

        var registry = try vault.loadRegistry()
        registry.connections = registry.connections.filter { $0.id != newProfile.id } + [newProfile]
        registry.activeConnectionID = newProfile.id
        registry.activeAccountID = nil

        if kind.isDirectProvider {
            let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if (kind == .openAI || kind == .openRouter), trimmedKey.isEmpty {
                throw NuiError.invalidConfiguration("Enter an API key for this provider.")
            }
            let newAccount = ConnectionAccount(
                connectionID: newProfile.id,
                label: newProfile.name
            )
            registry.accounts = registry.accounts.filter { $0.id != newAccount.id } + [newAccount]
            registry.activeAccountID = newAccount.id
            registry = try vault.saveRegistry(registry)
            refreshSavedConnections()
            try vault.saveCredentials(
                ConnectionCredentials(token: trimmedKey.nilIfEmpty),
                scope: newAccount.scope
            )

            stopConversationListSocket()
            profile = newProfile
            account = newAccount
            refreshModelPreferences()
            token = trimmedKey.nilIfEmpty
            syncWatchConnection()
            client = nil
            directClient = try DirectClientFactory.make(
                profile: newProfile,
                token: trimmedKey.nilIfEmpty
            )
            try configureConcreteDirectClients(
                profile: newProfile,
                token: trimmedKey.nilIfEmpty
            )
            configuration = nil
            conversations = []
            models = []
            notes = []
            folders = []
            automations = []
            automationsTotal = 0
            canLoadMoreAutomations = false
            automationsPage = 1
            automationsQuery = ""
            automationsStatus = nil

            selectedModelID = nil
            chat = nil
            activeConversationID = nil
            phase = .workspace
            errorMessage = nil
            return
        }

        registry = try vault.saveRegistry(registry)
        refreshSavedConnections()
        stopConversationListSocket()

        profile = newProfile
        account = nil
        token = nil
        client = nil
        directClient = nil
        ollamaClient = nil
        hermesClient = nil
        gatewayClient = nil
        configuration = nil
        phase = .connectionReady
        errorMessage = nil
    }

    func activateAccount(_ target: ConnectionAccount) async {
        guard target.id != account?.id
            || target.connectionID != profile?.id
        else { return }
        guard let targetProfile = savedConnections.first(where: {
            $0.id == target.connectionID
        }) else {
            errorMessage = "The saved connection is missing."
            return
        }
        guard var credentials = try? vault.loadCredentials(scope: target.scope) else {
            errorMessage = "Sign in to this account again."
            return
        }
        sendTask?.cancel()
        sendTask = nil
        activeSocket = nil
        stopConversationListSocket()
        isStreaming = false
        conversationEpoch += 1
        conversations = []
        archivedConversations = []
        models = []
        notes = []
        folders = []
        automations = []
        automationsTotal = 0
        canLoadMoreAutomations = false
        automationsPage = 1
        automationsQuery = ""
        automationsStatus = nil

        channels = []
        selectedModelID = nil
        selectedToolIDs = []
        pendingAttachments = []
        chat = nil
        activeConversationID = nil
        configuration = nil
        composerFolderID = nil
        queuedMessage = nil

        profile = targetProfile
        account = target
        refreshModelPreferences()
        token = credentials.token
        syncWatchConnection()
        client = nil
        directClient = nil
        ollamaClient = nil
        hermesClient = nil
        gatewayClient = nil
        phase = .workspace

        var registry = (try? vault.loadRegistry()) ?? ConnectionRegistry()
        registry.activeConnectionID = targetProfile.id
        registry.activeAccountID = target.id
        if let saved = try? vault.saveRegistry(registry) {
            registry = saved
            refreshSavedConnections()
        }

        if targetProfile.kind.isDirectProvider {
            directClient = try? DirectClientFactory.make(
                profile: targetProfile,
                token: credentials.token
            )
            if let token = credentials.token {
                try? configureConcreteDirectClients(
                    profile: targetProfile,
                    token: token
                )
            }
            await loadModels()
            return
        }

        guard let token = credentials.token, !token.isEmpty else {
            phase = .signIn
            return
        }
        do {
            hydrateCachedData()
            if targetProfile.kind == .openWebUI {
                do {
                    credentials = try await upgradeLegacyOpenWebUICredentials(
                        profile: targetProfile,
                        credentials: credentials,
                        scope: target.scope
                    )
                } catch {
                    return
                }
                self.token = credentials.token
                syncWatchConnection()
            }
            let api = try makeOpenWebUIClient(
                profile: targetProfile,
                credentials: credentials,
                scope: target.scope
            )
            client = api
            startConversationListSocket()
            configuration = try? await api.configuration()
            await loadModels()
            await loadConversations()
            applyWebSearchDefaultForBlankConversation()
        } catch {
            stopConversationListSocket()
            report(error, fallback: "The account could not be activated.")
            phase = .signIn
        }
    }

    func signIn(email: String, password: String) async {
        guard let profile else { return }
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEmail.isEmpty, !password.isEmpty else {
            errorMessage = "Enter your email and password."
            return
        }

        isSigningIn = true
        errorMessage = nil
        defer { isSigningIn = false }

        do {
            let result = try await OpenWebUIClient.signIn(
                baseURL: profile.baseURL,
                email: trimmedEmail,
                password: password,
                customHeaders: profile.headers
            )
            let bootstrapClient = try OpenWebUIClient(
                baseURL: profile.baseURL,
                token: result.token,
                customHeaders: profile.headers
            )
            let nativeSession: OpenWebUISessionCredentials?
            do {
                nativeSession = try await bootstrapClient.createNativeSession(name: "Nui on iOS")
            } catch let error as NuiError {
                // Older Open WebUI servers don't expose native sessions; their
                // sign-in token is long-lived. On current servers a failed
                // exchange must not silently save a token that dies in minutes.
                if case .remote(_, let code) = error, code == 404 || code == 405 {
                    nativeSession = nil
                } else {
                    throw error
                }
            }
            let credentials = ConnectionCredentials(
                token: nativeSession?.token ?? result.token,
                sessionKey: nativeSession?.sessionID,
                refreshToken: nativeSession?.refreshToken,
                expiresAt: nativeSession?.expiresAt
            )

            var registry = try vault.loadRegistry()
            let existingAccount = registry.accounts.first {
                $0.connectionID == profile.id
                    && ($0.user?.id == result.user.id || $0.user?.email == result.user.email)
            }
            let newAccount = ConnectionAccount(
                id: existingAccount?.id ?? AccountID(UUID().uuidString.lowercased()),
                connectionID: profile.id,
                label: result.user.name.isEmpty ? trimmedEmail : result.user.name,
                user: result.user
            )

            registry.accounts = registry.accounts.filter { $0.id != newAccount.id } + [newAccount]
            registry.activeAccountID = newAccount.id
            registry.activeConnectionID = profile.id
            registry = try vault.saveRegistry(registry)
            refreshSavedConnections()
            try vault.saveCredentials(credentials, scope: newAccount.scope)

            account = newAccount
            refreshModelPreferences()
            token = credentials.token
            syncWatchConnection()
            client = try makeOpenWebUIClient(
                profile: profile,
                credentials: credentials,
                scope: newAccount.scope
            )
            startConversationListSocket()
            configuration = try? await client?.configuration()
            applyWebSearchDefaultForBlankConversation()
            phase = .workspace
            await loadModels()
            await loadConversations()
        } catch {
            stopConversationListSocket()
            report(error, fallback: "Sign-in failed.")
        }
    }

    func reconnectDirect(apiKey: String) async {
        guard let profile, let account else { return }
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard profile.kind == .ollama
                || profile.kind == .hermes
                || profile.kind == .hermesDesktop
                || !trimmed.isEmpty else {
            errorMessage = "Enter an API key for this provider."
            return
        }

        isSigningIn = true
        errorMessage = nil
        defer { isSigningIn = false }

        do {
            let direct = try DirectClientFactory.make(
                profile: profile,
                token: trimmed.nilIfEmpty
            )
            try vault.saveCredentials(
                ConnectionCredentials(token: trimmed.nilIfEmpty),
                scope: account.scope
            )
            token = trimmed.nilIfEmpty
            syncWatchConnection()
            client = nil
            directClient = direct
            try configureConcreteDirectClients(
                profile: profile,
                token: trimmed.nilIfEmpty
            )
            configuration = nil
            phase = .workspace
            await loadModels()
        } catch {
            report(error, fallback: "The provider could not be connected.")
        }
    }

    func loadModels(quietly: Bool = false) async {
        lastModelRefresh = Date()
        if profile?.kind == .hermesDesktop {
            await applyStoredGatewayOAuthIfAvailable()
        }
        if let directClient {
            do {
                let loaded = try await directClient.listModels()
                applyLoadedModels(loaded)
            } catch {
                if models.isEmpty {
                    models = cachedModels()
                }
                if !quietly {
                    report(error, fallback: "Models could not be loaded.")
                }
            }
            loadStoredQueue()
            loadStoredGatewayDecisions()
            await resumeActiveTurnIfNeeded()
            return
        }
        guard let api = client else { return }
        do {
            let loaded = try await api.listModels()
            applyLoadedModels(loaded)
        } catch {
            if models.isEmpty {
                models = cachedModels()
            }
            if !quietly {
                report(error, fallback: "Models could not be loaded.")
            }
        }
        loadStoredQueue()
        loadStoredGatewayDecisions()
        await resumeActiveTurnIfNeeded()
    }

    /// The model picker calls this when it opens so models added to the
    /// server after launch appear without restarting the app.
    func refreshModelsIfNeeded() async {
        guard isAuthenticated, client != nil || directClient != nil else { return }
        guard Date().timeIntervalSince(lastModelRefresh)
            >= Self.automaticModelRefreshInterval
        else { return }
        await loadModels(quietly: true)
    }

    func openConversation(id: String) async {
        composerFolderID = nil
        selectedToolIDs = []
        await openConversation(
            ConversationSummary(id: id, title: "Automation result")
        )
    }

    /// - Parameter quietly: Automatic refreshes keep the list current without
    ///   clearing an unrelated error or reporting a transient fetch failure.
    ///   They merge into loaded pages instead of collapsing the list to page 1.
    func loadConversations(quietly: Bool = false) async {
        if directClient != nil {
            if let scope = currentScope(), let store = ensureStore() {
                let stored = (try? store.conversations(
                    connectionID: scope.connectionID.rawValue,
                    accountID: scope.accountID.rawValue
                )) ?? []
                for conversation in stored where directChats[conversation.conversationID] == nil {
                    if let snapshot = storedDirectChat(id: conversation.conversationID) {
                        directChats[conversation.conversationID] = snapshot
                    }
                }
            }
            conversations = directChats.values
                .map { snapshot in
                    let updated = snapshot.messages.last?.timestamp ?? 0
                    return ConversationSummary(
                        id: snapshot.conversationID,
                        title: snapshot.title,
                        createdAt: snapshot.messages.first?.timestamp ?? 0,
                        updatedAt: updated,
                        model: snapshot.models.first,
                        lastReadAt: updated
                    )
                }
                .sorted { $0.updatedAt > $1.updatedAt }
            conversationPage = 0
            canLoadMoreConversations = false
            isLoadingMoreConversations = false
            return
        }
        guard let api = client else { return }
        guard !isLoadingConversations else { return }
        isLoadingConversations = true
        lastConversationRefresh = Date()
        if !quietly {
            errorMessage = nil
        }
        defer { isLoadingConversations = false }

        do {
            let loaded = try await api.listConversations(page: 1)
            let loadedIDs = Set(loaded.map(\.id))
            if quietly {
                let removed = firstPageConversationIDs.subtracting(loadedIDs)
                let remaining = conversations.filter { !removed.contains($0.id) }
                let known = Set(remaining.map(\.id))
                conversations = (loaded + remaining.filter { !known.contains($0.id) })
                    .sorted { $0.updatedAt > $1.updatedAt }
                firstPageConversationIDs = loadedIDs
                if let activeConversationID, removed.contains(activeConversationID) {
                    self.activeConversationID = nil
                    chat = nil
                }
            } else {
                conversations = loaded
                conversationPage = 1
                canLoadMoreConversations = loaded.count >= conversationPageSize
                isLoadingMoreConversations = false
                firstPageConversationIDs = loadedIDs
                if let activeConversationID,
                   !conversations.contains(where: { $0.id == activeConversationID }) {
                    self.activeConversationID = nil
                    chat = nil
                }
            }
            persistConversationSummaries(loaded)
        } catch let error as NuiError where error.isAuthenticationRejection {
            try? await signOut()
            if !quietly {
                errorMessage = error.userMessage
            }
        } catch {
            if !quietly {
                report(error, fallback: "Conversations could not be loaded.")
            }
        }
    }

    /// Foregrounding the app or showing the conversation list asks for this;
    /// the throttle makes both share one request.
    func refreshConversationsIfNeeded() async {
        guard directClient == nil,
              client != nil,
              isAuthenticated,
              Date().timeIntervalSince(lastConversationRefresh)
                >= Self.automaticConversationRefreshInterval
        else { return }
        await loadConversations(quietly: true)
    }

    /// Append the next 60-chat page when the drawer/sidebar scrolls to the end.
    func loadMoreConversations() async {
        guard directClient == nil,
              let api = client,
              !isLoadingConversations,
              !isLoadingMoreConversations,
              canLoadMoreConversations
        else { return }
        isLoadingMoreConversations = true
        defer { isLoadingMoreConversations = false }

        let page = conversationPage + 1
        do {
            let loaded = try await api.listConversations(page: page)
            let known = Set(conversations.map(\.id))
            let newConversations = loaded.filter { !known.contains($0.id) }
            conversations.append(contentsOf: newConversations)
            conversationPage = page
            canLoadMoreConversations = loaded.count >= conversationPageSize
            persistConversationSummaries(loaded)
        } catch let error as NuiError where error.isAuthenticationRejection {
            try? await signOut()
            errorMessage = error.userMessage
        } catch {
            report(error, fallback: "More conversations could not be loaded.")
        }
    }

    func loadArchivedConversations() async {
        guard let api = client, !isLoadingArchived else { return }
        isLoadingArchived = true
        defer { isLoadingArchived = false }
        do {
            archivedConversations = try await api.listArchivedConversations()
        } catch {
            report(error, fallback: "Archived conversations could not be loaded.")
        }
    }

    func unarchiveConversation(_ conversation: ConversationSummary) async {
        guard let api = client else { return }
        do {
            try await api.toggleArchived(id: conversation.id)
            archivedConversations.removeAll { $0.id == conversation.id }
            await loadConversations()
            NuiToastCenter.shared.show("Moved back to chats")
        } catch {
            report(error, fallback: "The conversation could not be unarchived.")
        }
    }

    func presentConversationInfo(_ conversation: ConversationSummary) {
        conversationInfoTarget = conversation
    }

    /// Attachments for a message: locally persisted bytes when the native app
    /// staged the file, otherwise the server file references stored in the
    /// message JSON.
    func attachments(for message: ChatMessage) -> [ChatAttachment] {
        if let inflight = inflightAttachments[message.id], !inflight.isEmpty {
            return inflight
        }
        var results: [ChatAttachment] = []
        if let scope = currentScope(), let store = ensureStore(),
           let conversationID = chat?.conversationID {
            let records = (try? store.attachments(
                connectionID: scope.connectionID.rawValue,
                accountID: scope.accountID.rawValue,
                conversationID: conversationID,
                messageID: message.id
            )) ?? []
            for record in records {
                guard let path = record.uri,
                      let data = try? Data(contentsOf: URL(fileURLWithPath: path))
                else { continue }
                results.append(
                    ChatAttachment(
                        id: record.attachmentKey,
                        name: record.name,
                        mimeType: record.mimeType ?? "application/octet-stream",
                        data: data,
                        serverID: record.serverID
                    )
                )
            }
        }
        let files = message.raw["files"]?.arrayValue ?? []
        for file in files {
            guard let object = file.objectValue,
                  let id = object["id"]?.stringValue,
                  !results.contains(where: { $0.id == id || $0.serverID == id })
            else { continue }
            let name = object["name"]?.stringValue
                ?? object["filename"]?.stringValue
                ?? "Attachment"
            var mime = object["content_type"]?.stringValue
                ?? object["mimeType"]?.stringValue
                ?? "application/octet-stream"
            if object["type"]?.stringValue == "image",
               !mime.lowercased().hasPrefix("image/") {
                mime = Self.imageMimeType(for: name)
            }
            var data = Data()
            #if DEBUG
            data = debugAttachmentData[id] ?? data
            #endif
            results.append(
                ChatAttachment(
                    id: id,
                    name: name,
                    mimeType: mime,
                    data: data,
                    serverID: object["url"]?.stringValue ?? id
                )
            )
        }
        if results.isEmpty, let labels = message.raw["files"]?.arrayValue {
            results = labels.compactMap { value in
                guard let object = value.objectValue,
                      let name = object["name"]?.stringValue
                else { return nil }
                return ChatAttachment(
                    id: object["id"]?.stringValue ?? UUID().uuidString,
                    name: name,
                    mimeType: object["content_type"]?.stringValue ?? "application/octet-stream",
                    data: Data()
                )
            }
        }
        return results
    }

    func attachmentURL(for attachment: ChatAttachment) -> URL? {
        if let serverID = attachment.serverID,
           let url = URL(string: serverID),
           url.scheme != nil {
            return url
        }
        guard let profile,
              let serverID = attachment.serverID,
              var components = URLComponents(string: profile.baseURL)
        else { return nil }
        let basePath = components.path.hasSuffix("/")
            ? String(components.path.dropLast())
            : components.path
        components.path = basePath + "/api/v1/files/" + serverID
        return components.url
    }

    /// Loads the bytes for an image attachment, preferring local data and
    /// falling back to an authenticated download for server-side files.
    func attachmentImageData(for attachment: ChatAttachment) async -> Data? {
        if !attachment.data.isEmpty { return attachment.data }
        if let data = AttachmentImageSupport.decodeDataURL(attachment.dataURL) {
            return data
        }
        if let cached = attachmentDataCache[attachment.id] {
            return cached
        }
        #if DEBUG
        if let data = debugAttachmentData[attachment.id] {
            return data
        }
        #endif
        guard let api = client else { return nil }
        let fileID = Self.fileID(from: attachment.serverID ?? attachment.id)
        guard !fileID.isEmpty else { return nil }
        guard let data = try? await api.downloadFile(id: fileID), !data.isEmpty else {
            return nil
        }
        if attachmentDataCacheSize + data.count > 32 * 1_024 * 1_024 {
            attachmentDataCache.removeAll(keepingCapacity: true)
            attachmentDataCacheSize = 0
        }
        attachmentDataCache[attachment.id] = data
        attachmentDataCacheSize += data.count
        return data
    }

    private static func fileID(from value: String) -> String {
        guard !value.hasPrefix("data:") else { return "" }
        guard let url = URL(string: value), url.scheme != nil else { return value }
        let parts = url.pathComponents.filter { $0 != "/" }
        if let index = parts.firstIndex(of: "files"), index + 1 < parts.count {
            return parts[index + 1]
        }
        return url.lastPathComponent
    }

    private static func imageMimeType(for name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "heic": return "image/heic"
        case "heif": return "image/heif"
        default: return "image/jpeg"
        }
    }

    /// After a turn, update only the active row instead of resetting the
    /// paginated sidebar to page one.
    private func refreshActiveConversationSummary() {
        guard let chat else { return }
        let id = chat.conversationID
        let existing = conversations.first { $0.id == id }
        let created = chat.messages.first?.timestamp ?? existing?.createdAt ?? 0
        let updated = chat.messages.last?.timestamp
            ?? Int64(Date().timeIntervalSince1970)
        let isServerConversation = directClient == nil
        var summary = ConversationSummary(
            id: id,
            title: chat.title.isEmpty ? (existing?.title ?? "New Chat") : chat.title,
            createdAt: created,
            updatedAt: updated,
            model: chat.models.first ?? existing?.model,
            folderID: existing?.folderID ?? composerFolderID,
            pinned: existing?.pinned ?? false,
            archived: existing?.archived ?? false,
            lastReadAt: isServerConversation ? existing?.lastReadAt : updated,
            active: isServerConversation ? (existing?.active ?? false) : false
        )
        if isServerConversation, activeConversationID == id {
            summary.markRead(at: max(updated, Int64(Date().timeIntervalSince1970)))
        }
        conversations.removeAll { $0.id == id }
        conversations.insert(summary, at: 0)
        persistConversationSummaries([summary])
    }

    func openConversation(_ conversation: ConversationSummary) async {
        self.chatScrollRequest = nil
        stopDictationSpeech()
        if directClient != nil {
            sendTask?.cancel()
            sendTask = nil
            isStreaming = false
            conversationEpoch += 1
            sendFlight = nil
            activeConversationID = conversation.id
            if directChats[conversation.id] == nil {
                directChats[conversation.id] = storedDirectChat(id: conversation.id)
            }
            chat = directChats[conversation.id]
            if let model = chat?.models.first,
               models.contains(where: { $0.id == model }) {
                selectedModelID = model
            }
            composerFolderID = conversation.folderID
            selectedToolIDs = []
            composerText = ""
            pendingAttachments = []
            queuedMessage = nil
            errorMessage = nil
            loadStoredQueue()
            loadStoredGatewayDecisions()
            await resumeActiveTurnIfNeeded()
            return
        }
        guard let api = client else { return }
        if let previous = activeConversationID, previous != conversation.id {
            markConversationRead(previous)
        }
        sendTask?.cancel()
        sendTask = nil
        isStreaming = false
        conversationEpoch += 1
        sendFlight = nil
        let epoch = conversationEpoch
        activeConversationID = conversation.id
        markConversationRead(conversation.id)
        chat = nil
        composerFolderID = conversation.folderID
        selectedToolIDs = []
        composerText = ""
        pendingAttachments = []
        queuedMessage = nil
        isLoadingChat = true
        errorMessage = nil
        defer { isLoadingChat = false }

        do {
            let loaded = try await api.loadChat(id: conversation.id)
            guard epoch == conversationEpoch else { return }
            chat = loaded
            if let model = loaded.models.first,
               models.contains(where: { $0.id == model }) {
                selectedModelID = model
            }
        } catch {
            guard epoch == conversationEpoch else { return }
            chat = nil
            report(error, fallback: "The conversation could not be loaded.")
        }
    }

    func togglePinned(_ conversation: ConversationSummary) async {
        guard let api = client else { return }
        do {
            try await api.setPinned(id: conversation.id, pinned: !conversation.pinned)
            await loadConversations()
        } catch {
            report(error, fallback: "The conversation could not be updated.")
        }
    }

    func toggleArchived(_ conversation: ConversationSummary) async {
        guard let api = client else { return }
        do {
            try await api.toggleArchived(id: conversation.id)
            if activeConversationID == conversation.id {
                startNewChat()
            }
            await loadConversations()
        } catch {
            report(error, fallback: "The conversation could not be archived.")
        }
    }

    func clearAllConversationHistory() async {
        guard let api = client else { return }
        do {
            while true {
                let loaded = try await api.listConversations(page: 1)
                if loaded.isEmpty { break }
                for conversation in loaded {
                    try? await api.deleteConversation(id: conversation.id)
                }
                if loaded.count < conversationPageSize { break }
            }
            conversations = []
            archivedConversations = []
            startNewChat()
            NuiToastCenter.shared.show("Conversation history cleared")
        } catch {
            report(error, fallback: "Conversation history could not be cleared.")
        }
    }

    func deleteConversation(_ conversation: ConversationSummary) async {
        guard let api = client else { return }
        do {
            try await api.deleteConversation(id: conversation.id)
            if activeConversationID == conversation.id {
                startNewChat()
            }
            await loadConversations()
        } catch {
            report(error, fallback: "The conversation could not be deleted.")
        }
    }

    func renameConversation(_ conversation: ConversationSummary, to title: String) async {
        guard let api = client else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try await api.renameConversation(id: conversation.id, title: trimmed)
            if chat?.conversationID == conversation.id {
                chat?.title = trimmed
            }
            await loadConversations()
        } catch {
            report(error, fallback: "The conversation could not be renamed.")
        }
    }

    func cloneConversation(_ conversation: ConversationSummary) async {
        guard let api = client else { return }
        do {
            _ = try await api.cloneConversation(id: conversation.id)
            await loadConversations()
        } catch {
            report(error, fallback: "The conversation could not be cloned.")
        }
    }

    func shareConversation(_ conversation: ConversationSummary) async -> String? {
        guard let api = client else { return nil }
        do {
            return try await api.shareConversation(id: conversation.id)
        } catch {
            report(error, fallback: "The conversation could not be shared.")
            return nil
        }
    }

    /// Fetch the full server conversation document and write it to a temporary
    /// `.json` file for a save panel/share sheet.
    func exportConversationJSON(_ conversation: ConversationSummary) async -> URL? {
        guard let api = client else { return nil }
        do {
            let data = try await api.exportConversation(id: conversation.id)
            let name = Self.exportFileName(conversation.title)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(name).json")
            try? FileManager.default.removeItem(at: url)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            report(error, fallback: "The conversation could not be exported.")
            return nil
        }
    }

    private static func exportFileName(_ title: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\?%*:|\"<>")
        let cleaned = title
            .components(separatedBy: invalid)
            .joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = cleaned.isEmpty ? "chat" : cleaned
        return String(fallback.prefix(80))
    }

    func loadNotes() async {
        guard let api = client else { return }
        do {
            notes = try await api.listNotes()
            if let pinned = try? await api.listPinnedNotes() {
                let pinnedIDs = Set(pinned.map(\.id))
                notes = notes.map { note in
                    var updated = note
                    updated.isPinned = pinnedIDs.contains(note.id)
                    return updated
                }
            }
            notes.sort { $0.updatedAt > $1.updatedAt }
        } catch {
            report(error, fallback: "Notes could not be loaded.")
        }
    }

    func loadNote(id: String) async -> Note? {
        guard let api = client else { return nil }
        do {
            return try await api.note(id: id)
        } catch {
            report(error, fallback: "The note could not be loaded.")
            return nil
        }
    }

    func createNote() async -> Note? {
        guard let api = client else { return nil }
        do {
            let note = try await api.createNote()
            notes.insert(note, at: 0)
            return note
        } catch {
            report(error, fallback: "The note could not be created.")
            return nil
        }
    }

    func saveNote(id: String, title: String, markdown: String) async throws -> Note {
        guard let api = client else { throw NuiError.unauthenticated("Not signed in.") }
        let saved = try await api.updateNote(
            id: id,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Untitled"
                : title,
            markdown: markdown
        )
        if let index = notes.firstIndex(where: { $0.id == id }) {
            notes[index] = saved
        } else {
            notes.insert(saved, at: 0)
        }
        notes.sort { $0.updatedAt > $1.updatedAt }
        return saved
    }

    func deleteNote(id: String) async {
        guard let api = client else { return }
        do {
            try await api.deleteNote(id: id)
            notes.removeAll { $0.id == id }
        } catch {
            report(error, fallback: "The note could not be deleted.")
        }
    }

    func toggleNotePin(id: String) async {
        guard let api = client else { return }
        do {
            let updated = try await api.toggleNotePin(id: id)
            if let index = notes.firstIndex(where: { $0.id == id }) {
                notes[index] = updated
            }
        } catch {
            report(error, fallback: "The note could not be updated.")
        }
    }

    func loadFolders() async {
        guard let api = client else { return }
        do {
            folders = try await api.listFolders()
            folders.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        } catch {
            report(error, fallback: "Folders could not be loaded.")
        }
    }

    private func refreshFoldersFromSocket() async {
        guard let api = client, !folders.isEmpty else { return }
        guard let loaded = try? await api.listFolders() else { return }
        folders = loaded.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    // MARK: - Conversation list live sync

    private func startConversationListSocket() {
        stopConversationListSocket()
        guard let api = client else { return }
        let generation = UUID()
        conversationListSocketGeneration = generation
        conversationListSocketTask = Task { [weak self] in
            var hasConnected = false
            while !Task.isCancelled {
                guard let self,
                      self.conversationListSocketGeneration == generation,
                      self.client === api
                else { return }
                let socket: OpenWebUISocketClient
                do {
                    socket = try await api.makeSocketClient()
                } catch {
                    return
                }
                self.conversationListSocket = socket
                do {
                    try await socket.connect()
                    guard self.conversationListSocketGeneration == generation,
                          self.client === api
                    else {
                        await socket.close()
                        return
                    }
                    self.conversationListSocketConnected = true
                    await self.flushPendingConversationReads(on: socket)
                    if hasConnected {
                        self.scheduleConversationRefreshFromSocket()
                    } else {
                        hasConnected = true
                    }
                    let stream = await socket.eventStream()
                    for try await event in stream {
                        guard !Task.isCancelled,
                              self.conversationListSocketGeneration == generation
                        else { break }
                        if case .event(let name, let payload, _) = event,
                           name == "events" || name == "chat-events" {
                            self.handleConversationListSocketEvent(payload)
                        }
                    }
                } catch is CancellationError {
                    await socket.close()
                    return
                } catch let error as NuiError where error.isAuthenticationRejection {
                    if self.conversationListSocketGeneration == generation {
                        self.conversationListSocketConnected = false
                        if self.conversationListSocket === socket {
                            self.conversationListSocket = nil
                        }
                    }
                    await socket.close()
                    return
                } catch {
                    // Socket dropped; reconnect below while this account is active.
                }
                if self.conversationListSocketGeneration == generation {
                    self.conversationListSocketConnected = false
                    if self.conversationListSocket === socket {
                        self.conversationListSocket = nil
                    }
                }
                await socket.close()
                if Task.isCancelled || self.client !== api
                    || self.conversationListSocketGeneration != generation {
                    return
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func stopConversationListSocket() {
        conversationListSocketGeneration = UUID()
        conversationListSocketTask?.cancel()
        conversationListSocketTask = nil
        conversationListRefreshTask?.cancel()
        conversationListRefreshTask = nil
        if let socket = conversationListSocket {
            Task { await socket.close() }
        }
        conversationListSocket = nil
        conversationListSocketConnected = false
        pendingConversationReadIDs.removeAll()
    }

    private func flushPendingConversationReads(on socket: OpenWebUISocketClient) async {
        let ids = Array(pendingConversationReadIDs)
        for id in ids {
            do {
                try await socket.sendConversationRead(chatID: id)
                if conversationListSocket === socket {
                    pendingConversationReadIDs.remove(id)
                }
            } catch {
                return
            }
        }
    }

    /// Marks a conversation read locally and on the server. Open WebUI only
    /// accepts single-chat read updates over Socket.IO; queued ids flush when
    /// the list socket (re)connects.
    func markConversationRead(_ id: String) {
        guard client != nil, !id.isEmpty else { return }
        let target = max(
            Int64(Date().timeIntervalSince1970),
            conversations.first { $0.id == id }?.updatedAt ?? 0
        )
        if let index = conversations.firstIndex(where: { $0.id == id }),
           (conversations[index].lastReadAt ?? 0) < target {
            conversations[index].markRead(at: target)
        }
        pendingConversationReadIDs.insert(id)
        guard conversationListSocketConnected,
              let socket = conversationListSocket
        else { return }
        Task { [weak self] in
            do {
                try await socket.sendConversationRead(chatID: id)
                guard let self, self.conversationListSocket === socket else { return }
                self.pendingConversationReadIDs.remove(id)
            } catch {
                // Stays queued until the next reconnect.
            }
        }
    }

    private func handleConversationListSocketEvent(_ payload: JSONValue) {
        guard let event = ConversationListSocketEvent(payload: payload) else { return }
        switch event {
        case .chatActive(let chatID, let active, _):
            if let chatID, let index = conversations.firstIndex(where: { $0.id == chatID }) {
                if conversations[index].active != active {
                    conversations[index].active = active
                }
            } else if active {
                scheduleConversationRefreshFromSocket()
            }
            if let chatID, !active, activeConversationID == chatID {
                markConversationRead(chatID)
            }
        case .chatList(let chatID, let lastReadAt, _, let folderUnreadCounts):
            applyFolderUnreadCounts(folderUnreadCounts)
            if let chatID, let lastReadAt {
                applyConversationReadAt(lastReadAt, chatID: chatID)
                return
            }
            scheduleConversationRefreshFromSocket()
        }
    }

    private func applyConversationReadAt(_ lastReadAt: Int64, chatID: String) {
        guard let index = conversations.firstIndex(where: { $0.id == chatID }) else { return }
        conversations[index].lastReadAt = lastReadAt
    }

    private func applyFolderUnreadCounts(_ counts: [String: Int]) {
        guard !counts.isEmpty else { return }
        for index in folders.indices {
            if let count = counts[folders[index].id] {
                folders[index].setUnreadCount(count)
            }
        }
    }

    private func scheduleConversationRefreshFromSocket() {
        guard client != nil else { return }
        conversationListRefreshTask?.cancel()
        conversationListRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self, self.client != nil else { return }
            if self.isLoadingConversations {
                try? await Task.sleep(for: .milliseconds(400))
            }
            guard !Task.isCancelled else { return }
            await self.loadConversations(quietly: true)
            await self.refreshFoldersFromSocket()
        }
    }

    func folder(id: String) async -> Folder? {
        guard let api = client else { return nil }
        do {
            return try await api.folder(id: id)
        } catch {
            report(error, fallback: "The folder could not be loaded.")
            return nil
        }
    }

    func conversationsInFolder(id: String) async -> [ConversationSummary] {
        guard let api = client else { return [] }
        do {
            return try await api.conversationsInFolder(id: id)
        } catch {
            report(error, fallback: "Folder conversations could not be loaded.")
            return []
        }
    }

    func createFolder(name: String) async -> Folder? {
        guard let api = client else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        do {
            let folder = try await api.createFolder(name: trimmed)
            folders.append(folder)
            folders.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return folder
        } catch {
            report(error, fallback: "The folder could not be created.")
            return nil
        }
    }

    func updateFolder(
        _ folder: Folder,
        name: String,
        systemPrompt: String?,
        files: [JSONValue]?
    ) async -> Folder? {
        guard let api = client else { return nil }
        do {
            if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               name != folder.name {
                _ = try await api.renameFolder(id: folder.id, name: name)
            }
            var data = folder.data ?? FolderData()
            data.systemPrompt = systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            data.files = files
            var updated = try await api.updateFolderData(id: folder.id, data: data)
            if let index = folders.firstIndex(where: { $0.id == folder.id }) {
                updated.setUnreadCount(folders[index].unreadCount)
                folders[index] = updated
            }
            NuiToastCenter.shared.show("Folder updated")
            return updated
        } catch {
            report(error, fallback: "The folder could not be updated.")
            return nil
        }
    }

    func uploadFolderFile(name: String, mimeType: String, data: Data) async throws -> JSONValue {
        guard let api = client else {
            throw NuiError.invalidConfiguration("No server connection is available.")
        }
        let attachment = ChatAttachment(name: name, mimeType: mimeType, data: data)
        let serverID = try await api.uploadFile(attachment)
        if !mimeType.lowercased().hasPrefix("image/") {
            try await api.waitForFileProcessing(id: serverID)
        }
        return .object([
            "id": .string(serverID),
            "name": .string(name),
            "size": .number(Decimal(data.count)),
            "type": .string(mimeType.lowercased().hasPrefix("image/") ? "image" : "file"),
            "content_type": .string(mimeType),
        ])
    }

    func renameFolder(_ folder: Folder, name: String) async {
        guard let api = client else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            var updated = try await api.renameFolder(id: folder.id, name: trimmed)
            if let index = folders.firstIndex(where: { $0.id == folder.id }) {
                updated.setUnreadCount(folders[index].unreadCount)
                folders[index] = updated
            }
        } catch {
            report(error, fallback: "The folder could not be renamed.")
        }
    }

    func deleteFolder(_ folder: Folder) async {
        guard let api = client else { return }
        do {
            try await api.deleteFolder(id: folder.id)
            folders.removeAll { $0.id == folder.id }
        } catch {
            report(error, fallback: "The folder could not be deleted.")
        }
    }

    func moveConversation(_ conversation: ConversationSummary, to folderID: String?) async {
        guard let api = client else { return }
        do {
            try await api.assignChat(id: conversation.id, folderID: folderID)
            if conversation.id == activeConversationID {
                composerFolderID = folderID
            }
            await loadConversations()
        } catch {
            report(error, fallback: "The conversation could not be moved.")
        }
    }

    /// Loads the server's tools/MCP servers for the composer picker. Selections
    /// that no longer resolve to an authenticated tool are retired.
    func loadComposerTools() async {
        guard let api = client else { return }
        isLoadingComposerTools = true
        composerToolsError = nil
        defer { isLoadingComposerTools = false }
        do {
            let loaded = try await api.listTools()
            composerTools = loaded
            let usable = Set(loaded.filter(\.authenticated).map(\.id))
            selectedToolIDs.formIntersection(usable)
        } catch {
            composerToolsError = (error as? NuiError)?.userMessage
                ?? "The tools could not be loaded."
        }
    }

    func toggleComposerTool(_ id: String) {
        guard let tool = composerTools.first(where: { $0.id == id }),
              tool.authenticated
        else { return }
        if selectedToolIDs.contains(id) {
            selectedToolIDs.remove(id)
        } else {
            selectedToolIDs.insert(id)
        }
    }

    /// Applies a folder to the active chat immediately, or stores it for the
    /// chat that the next send creates.
    func setComposerFolder(_ folderID: String?) {
        composerFolderID = folderID
        guard let conversation = activeConversationSummary else { return }
        Task { await moveConversation(conversation, to: folderID) }
    }

    /// OAuth handshake URL for a hosted MCP tool (`server:mcp:<id>`).
    func hostedMCPOAuthURL(for toolID: String) -> URL? {
        let parts = toolID.split(separator: ":").map(String.init)
        guard parts.count >= 3, parts[0] == "server", let profile else { return nil }
        let authType = parts[1]
        let serverID = parts[parts.count - 1]
        guard var components = URLComponents(string: profile.baseURL) else { return nil }
        let clientID = "\(authType):\(serverID)".addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed
        ) ?? "\(authType):\(serverID)"
        var path = components.path
        if path.hasSuffix("/") { path.removeLast() }
        components.path = path + "/oauth/clients/\(clientID)/authorize"
        return components.url
    }

    func loadAutomations(
        query: String = "",
        status: String? = nil,
        page: Int = 1,
        append: Bool = false
    ) async {
        guard let api = client else { return }
        if append {
            isLoadingMoreAutomations = true
        }
        defer { isLoadingMoreAutomations = false }
        do {
            let response = try await api.listAutomations(
                query: query.isEmpty ? nil : query,
                status: status,
                page: page
            )
            let items = response.items.sorted { $0.updatedAt > $1.updatedAt }
            if append {
                let existing = Set(automations.map(\.id))
                automations.append(contentsOf: items.filter { !existing.contains($0.id) })
            } else {
                automations = items
            }
            automationsTotal = response.total
            automationsPage = page
            automationsQuery = query
            automationsStatus = status
            if response.total > 0 {
                canLoadMoreAutomations = automations.count < response.total
            } else {
                canLoadMoreAutomations = items.count >= 30 && !items.isEmpty
            }
        } catch {
            report(error, fallback: "Automations could not be loaded.")
        }
    }

    func loadMoreAutomations() async {
        guard canLoadMoreAutomations, !isLoadingMoreAutomations else { return }
        await loadAutomations(
            query: automationsQuery,
            status: automationsStatus,
            page: automationsPage + 1,
            append: true
        )
    }

    /// Merge a folder's automations into the shared list without replacing the
    /// main list. Used by the folder detail section so pagination on the main
    /// list cannot hide folder-scoped automations.
    func loadAutomationsForFolder(id: String) async {
        guard let api = client else { return }
        do {
            let response = try await api.listAutomations(folderID: id, page: 1)
            var byID = Dictionary(
                automations.map { ($0.id, $0) },
                uniquingKeysWith: { _, latest in latest }
            )
            for item in response.items {
                byID[item.id] = item
            }
            automations = byID.values.sorted { $0.updatedAt > $1.updatedAt }
        } catch {
            report(error, fallback: "Folder automations could not be loaded.")
        }
    }

    func loadChannels() async {
        guard let api = client else { return }
        do {
            channels = try await api.listChannels()
                .filter { $0.type?.lowercased() != "dm" }
        } catch {
            // Channels are optional server capability; keep the picker hidden.
            channels = []
        }
    }

    func automation(id: String) async -> Automation? {
        guard let api = client else { return nil }
        do {
            return try await api.automation(id: id)
        } catch {
            report(error, fallback: "The automation could not be loaded.")
            return nil
        }
    }

    func automationRuns(id: String) async -> [AutomationRun] {
        guard let api = client else {
            #if DEBUG
            return demoAutomationRuns[id] ?? []
            #else
            return []
            #endif
        }
        do {
            return try await api.automationRuns(id: id)
        } catch {
            report(error, fallback: "Automation runs could not be loaded.")
            return []
        }
    }

    func createAutomation(
        name: String,
        prompt: String,
        modelID: String,
        rrule: String,
        folderID: String? = nil,
        target: AutomationTarget? = nil
    ) async -> Automation? {
        guard let api = client else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Enter a name and prompt."
            return nil
        }
        do {
            let automation = try await api.createAutomation(
                name: trimmed,
                prompt: prompt,
                modelID: modelID,
                rrule: rrule,
                folderID: folderID,
                target: target
            )
            automations.insert(automation, at: 0)
            automationsTotal += 1
            canLoadMoreAutomations = automations.count < automationsTotal
            return automation
        } catch {
            report(error, fallback: "The automation could not be created.")
            return nil
        }
    }

    func updateAutomation(
        _ automation: Automation,
        name: String,
        prompt: String,
        modelID: String,
        rrule: String,
        folderID: String?,
        target: AutomationTarget? = nil
    ) async -> Automation? {
        guard let api = client else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Enter a name and prompt."
            return nil
        }
        do {
            let updated = try await api.updateAutomation(
                id: automation.id,
                name: trimmed,
                prompt: prompt,
                modelID: modelID,
                rrule: rrule,
                folderID: folderID,
                target: target
            )
            replaceAutomation(updated)
            NuiToastCenter.shared.show("Automation updated")
            return updated
        } catch {
            report(error, fallback: "The automation could not be updated.")
            return nil
        }
    }

    @discardableResult
    func duplicateAutomation(_ automation: Automation) async -> Automation? {
        guard let api = client else { return nil }
        do {
            let copy = try await api.createAutomation(
                name: "\(automation.name) Copy",
                prompt: automation.data.prompt,
                modelID: automation.data.modelID,
                rrule: automation.data.rrule,
                folderID: automation.folderID,
                target: automation.data.target
            )
            var paused = copy
            if copy.isActive {
                paused = try await api.toggleAutomation(id: copy.id)
            }
            automations.insert(paused, at: 0)
            automationsTotal += 1
            canLoadMoreAutomations = automations.count < automationsTotal
            NuiToastCenter.shared.show("Automation duplicated")
            return paused
        } catch {
            report(error, fallback: "The automation could not be duplicated.")
            return nil
        }
    }

    func toggleAutomation(_ automation: Automation) async {
        guard let api = client else { return }
        do {
            let updated = try await api.toggleAutomation(id: automation.id)
            replaceAutomation(updated)
        } catch {
            report(error, fallback: "The automation could not be updated.")
        }
    }

    func runAutomation(_ automation: Automation) async {
        guard let api = client else { return }
        do {
            let updated = try await api.runAutomation(id: automation.id)
            replaceAutomation(updated)
        } catch {
            report(error, fallback: "The automation could not be run.")
        }
    }

    func deleteAutomation(_ automation: Automation) async {
        guard let api = client else { return }
        do {
            try await api.deleteAutomation(id: automation.id)
            automations.removeAll { $0.id == automation.id }
            automationsTotal = max(0, automationsTotal - 1)
            canLoadMoreAutomations = automations.count < automationsTotal
        } catch {
            report(error, fallback: "The automation could not be deleted.")
        }
    }

    private func replaceAutomation(_ automation: Automation) {
        if let index = automations.firstIndex(where: { $0.id == automation.id }) {
            automations[index] = automation
        } else {
            automations.insert(automation, at: 0)
        }
    }

    func startNewChat() {
        if let activeConversationID {
            markConversationRead(activeConversationID)
        }
        stopHandsFreeVoice()
        stopDictationSpeech()
        closeRealtimeCall()
        sendTask?.cancel()
        sendTask = nil
        isStreaming = false
        conversationEpoch += 1
        sendFlight = nil
        chatScrollRequest = nil
        activeConversationID = nil
        chat = nil
        composerText = ""
        pendingAttachments = []
        selectedToolIDs = defaultToolIDs
        composerFolderID = nil
        queuedMessage = nil
        errorMessage = nil
        newChatFocusRequest += 1
        applyWebSearchDefaultForBlankConversation()
        if let defaultModelID,
           models.contains(where: { $0.id == defaultModelID }) {
            selectedModelID = defaultModelID
        } else if selectedModel == nil {
            selectedModelID = models.first?.id
        }
    }

    func addAttachment(_ attachment: ChatAttachment) {
        pendingAttachments.removeAll { $0.id == attachment.id }
        pendingAttachments.append(attachment)
    }

    func removeAttachment(id: String) {
        pendingAttachments.removeAll { $0.id == id }
    }

    /// Sends a message from a quick-chat surface (the macOS Quick Chat HUD or
    /// global push-to-talk): carries over the Quick Chat turn options
    /// (model, web search, tools, folder, staged attachments), starts a fresh
    /// chat, and sends immediately. Returns the assistant message id when a
    /// turn started, or nil when the model cannot send right now.
    @discardableResult
    func sendQuickChatMessage(
        _ text: String,
        autoSpeakReply: Bool = false
    ) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isAuthenticated,
              selectedModel != nil,
              !trimmed.isEmpty || !pendingAttachments.isEmpty
        else {
            return nil
        }
        let attachments = pendingAttachments
        let webSearch = webSearchEnabled
        let tools = selectedToolIDs
        let modelID = selectedModelID
        let folderID = composerFolderID

        startNewChat()

        if let modelID, models.contains(where: { $0.id == modelID }) {
            selectedModelID = modelID
        }
        webSearchEnabled = webSearch
        selectedToolIDs = tools
        composerFolderID = folderID
        for attachment in attachments {
            addAttachment(attachment)
        }
        composerText = trimmed
        sendMessage(autoSpeakDictationReply: autoSpeakReply)
        return chat?.messages.last(where: { $0.role == "assistant" })?.id
    }

    func sendMessage(
        sourceFrame: CGRect? = nil,
        autoSpeakDictationReply: Bool = false
    ) {
        if !voiceDispatchInProgress {
            stopHandsFreeVoice()
        }
        guard canSend || (!pendingAttachments.isEmpty && !isStreaming),
              client != nil || directClient != nil,
              let model = selectedModel,
              !isStreaming
        else { return }

        let prompt = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty || !pendingAttachments.isEmpty else { return }
        let attachments = pendingAttachments
        let epoch = conversationEpoch
        let userID = UUID().uuidString.lowercased()
        let assistantID = UUID().uuidString.lowercased()
        inflightAttachments = attachments.isEmpty ? [:] : [userID: attachments]
        let now = Int64(Date().timeIntervalSince1970)
        let existingRawChat = chat?.rawChat
        let existingConversationID = activeConversationID
        let title = chat?.title ?? Self.title(from: prompt)
        let priorMessages = chat?.messages ?? []
        let turnToolIDs = Array(selectedToolIDs)
        let turnFolderID = composerFolderID
        let turnParams = currentTurnParams

        var messages = priorMessages
        let user = ChatMessage(
            id: userID,
            role: "user",
            content: prompt,
            parentID: messages.last?.id,
            timestamp: now,
            model: model.id,
            done: true,
            raw: [:]
        )
        let assistant = ChatMessage(
            id: assistantID,
            role: "assistant",
            content: "",
            parentID: userID,
            timestamp: now,
            model: model.id,
            done: false,
            raw: [:]
        )
        messages.append(user)
        messages.append(assistant)

        chat = ChatSnapshot(
            conversationID: existingConversationID ?? "local-\(UUID().uuidString.lowercased())",
            title: title,
            models: [model.id],
            messages: messages,
            rawChat: existingRawChat
        )
        composerText = ""
        pendingAttachments = []
        errorMessage = nil
        chatStatus = nil
        let flightSource = sourceFrame.flatMap { frame in
            frame.width > 0 && frame.height > 0 ? frame : nil
        }
        sendFlightSequence += 1
        sendFlight = ChatSendFlight(
            sequence: sendFlightSequence,
            messageID: userID,
            sourceFrame: flightSource ?? .zero,
            hasSource: flightSource != nil,
            sentAt: Date()
        )
        isStreaming = true
        stopDictationSpeech()
        if autoSpeakDictationReply {
            readAloud.stop()
            beginDictationSpeech(for: assistantID)
        }
        let accountID = account?.id
        if let directClient {
            let conversationID = chat?.conversationID
            sendTask = Task {
                await self.performDirectSend(
                    client: directClient,
                    model: model,
                    prompt: prompt,
                    conversationID: conversationID,
                    initialMessages: messages,
                    attachments: attachments,
                    assistantID: assistantID,
                    epoch: epoch,
                    reasoningEffort: thinkingEnabled ? thinkingEffort : nil
                )
            }
            return
        }
        guard let api = client else {
            isStreaming = false
            return
        }
        sendTask = Task {
            await self.performSend(
                api: api,
                model: model,
                title: title,
                prompt: prompt,
                attachments: attachments,
                userID: userID,
                conversationID: existingConversationID,
                rawChat: existingRawChat,
                initialMessages: messages,
                assistantID: assistantID,
                epoch: epoch,
                accountID: accountID,
                toolIDs: turnToolIDs,
                folderID: turnFolderID,
                params: turnParams
            )
        }
    }

    /// Clears a send flight once its bubble lands (or is abandoned).
    func finishSendFlight(_ sequence: Int) {
        guard sendFlight?.sequence == sequence else { return }
        sendFlight = nil
    }

    private func requestChatScroll(to messageID: String) {
        chatScrollSequence += 1
        chatScrollRequest = ChatScrollRequest(
            sequence: chatScrollSequence,
            messageID: messageID,
            sentAt: Date()
        )
    }

    func stopStreaming() {
        stopDictationSpeech()
        resolveMCPConsent(approve: false)
        let api = client
        let chatID = activeConversationID
        if let api, let chatID {
            Task {
                try? await api.stopChatTask(chatID: chatID)
            }
        }
        if let socket = activeSocket {
            Task { await socket.close() }
        }
        activeSocket = nil
        sendTask?.cancel()
    }

    func queueCurrentMessage() {
        guard isStreaming,
              !composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !pendingAttachments.isEmpty
        else { return }
        let queued = QueuedChatMessage(
            id: UUID().uuidString.lowercased(),
            content: composerText,
            attachments: pendingAttachments,
            conversationID: activeConversationID
        )
        queuedMessage = queued
        persistQueuedMessage(queued)
        composerText = ""
        pendingAttachments = []
    }

    func sendQueuedMessageNow() {
        guard let queued = queuedMessage,
              QueueSendNowPolicy.action(hasQueued: true, isStreaming: isStreaming)
                == .settleActiveTurnAndSend
        else { return }
        queuedMessage = nil
        clearStoredQueue(conversationID: queued.conversationID)
        let task = sendTask
        stopStreaming()
        Task { @MainActor in
            _ = await task?.value
            composerText = queued.content
            pendingAttachments = queued.attachments
            sendMessage()
        }
    }

    func discardQueuedMessage() {
        clearStoredQueue(conversationID: queuedMessage?.conversationID)
        queuedMessage = nil
    }

    func editQueuedMessage() {
        guard let queued = queuedMessage else { return }
        composerText = queued.content
        pendingAttachments = queued.attachments
        clearStoredQueue(conversationID: queued.conversationID)
        queuedMessage = nil
    }

    private func drainQueuedMessageIfNeeded(terminalError: String?, cancelled: Bool) {
        guard let queued = queuedMessage,
              ChatTurnPolicy.shouldDrainQueue(
                  terminalError: terminalError,
                  cancelled: cancelled,
                  hasPendingAskUser: pendingAskUser != nil,
                  hasPendingApproval: pendingApproval != nil,
                  queuedConversationID: queued.conversationID,
                  activeConversationID: activeConversationID
              )
        else { return }
        clearStoredQueue(conversationID: queued.conversationID)
        queuedMessage = nil
        composerText = queued.content
        pendingAttachments = queued.attachments
        sendMessage()
    }

    func retryLastTurn() {
        retryLastTurn(using: nil)
    }

    /// Retry the last assistant turn, optionally switching the model first.
    /// The composer keeps the original prompt and attachments are not replayed.
    func retryLastTurn(using modelID: String?) {
        guard !isStreaming,
              pendingAskUser == nil,
              pendingApproval == nil,
              var messages = chat?.messages,
              let assistantID = messages.last(where: { $0.role == "assistant" })?.id,
              let retryRange = ChatTurnPolicy.retryRange(
                  messages: messages,
                  assistantID: assistantID
              )
        else { return }
        if let modelID, models.contains(where: { $0.id == modelID }) {
            selectedModelID = modelID
        }
        let user = messages[retryRange.lowerBound]
        messages.removeSubrange(retryRange)
        chat?.messages = messages
        composerText = user.content
        pendingAttachments = []
        sendMessage()
    }

    var currentAskQuestion: SocketAskUserQuestion? {
        guard let prompt = pendingAskUser,
              prompt.questions.indices.contains(askQuestionIndex)
        else { return nil }
        return prompt.questions[askQuestionIndex]
    }

    func selectAskOption(_ option: SocketAskUserOption) {
        guard let question = currentAskQuestion else { return }
        askAnswers[question.id] = option
        askOtherAnswers[question.id] = nil
    }

    func setAskOther(_ text: String) {
        guard let question = currentAskQuestion else { return }
        askOtherAnswers[question.id] = text
        askAnswers[question.id] = nil
    }

    func nextAskQuestion() {
        guard let prompt = pendingAskUser,
              askQuestionIndex + 1 < prompt.questions.count
        else { return }
        askQuestionIndex += 1
    }

    func previousAskQuestion() {
        askQuestionIndex = max(0, askQuestionIndex - 1)
    }

    func submitAskUser(cancelled: Bool = false) {
        guard let prompt = pendingAskUser else { return }
        var answerObject: JSONObject = [:]
        for question in prompt.questions {
            if let option = askAnswers[question.id] {
                answerObject[question.id] = .object([
                    "type": .string("option"),
                    "option_index": .number(Decimal(
                        question.options.firstIndex(of: option) ?? 0
                    )),
                    "label": .string(option.label),
                    "description": .string(option.description),
                ])
            } else if let other = askOtherAnswers[question.id], !other.isEmpty {
                answerObject[question.id] = .object([
                    "type": .string("other"),
                    "text": .string(other),
                ])
            }
        }
        let answers = JSONValue.object(answerObject)
        pendingAskUser = nil
        askQuestionIndex = 0
        askAnswers = [:]
        askOtherAnswers = [:]
        realtimeController?.setApproval(false)

        let answerSocket = activeSocket ?? realtimeDelegatedSocket
        let answerChatID = activeConversationID ?? realtimeDelegatedChatID

        guard !cancelled else {
            if let ackID = prompt.acknowledgementID,
               let socket = answerSocket,
               let api = client {
                Task {
                    try? await api.answerSocketAskUser(
                        socket: socket,
                        acknowledgementID: ackID,
                        answers: answers
                    )
                }
            } else if let api = client,
                      let chatID = answerChatID,
                      let messageID = prompt.messageID,
                      let callID = prompt.callID {
                Task {
                    try? await api.resolveAskUser(
                        chatID: chatID,
                        messageID: messageID,
                        callID: callID,
                        answers: answers,
                        cancelled: true
                    )
                }
            }
            return
        }

        if let ackID = prompt.acknowledgementID,
           let socket = answerSocket,
           let api = client {
            Task {
                try? await api.answerSocketAskUser(
                    socket: socket,
                    acknowledgementID: ackID,
                    answers: answers
                )
            }
        } else if let api = client,
                  let chatID = answerChatID,
                  let messageID = prompt.messageID,
                  let callID = prompt.callID {
            Task {
                try? await api.resolveAskUser(
                    chatID: chatID,
                    messageID: messageID,
                    callID: callID,
                    answers: answers,
                    cancelled: false
                )
            }
        }
    }

    func resolveToolApproval(approve: Bool) {
        guard let approval = pendingApproval,
              let api = client,
              let chatID = realtimeDelegatedChatID ?? activeConversationID,
              let assistantID = realtimeDelegatedAssistantID
                ?? chat?.messages.last(where: { $0.role == "assistant" })?.id
        else { return }
        pendingApproval = nil
        realtimeController?.setApproval(false)
        Task {
            try? await api.resolveToolCall(
                chatID: chatID,
                messageID: assistantID,
                callID: approval.callID,
                approve: approve
            )
        }
    }

    private func performDirectSend(
        client: DirectChatClient,
        model: ChatModel,
        prompt: String,
        conversationID: String?,
        initialMessages: [ChatMessage],
        attachments: [ChatAttachment],
        assistantID: String,
        epoch: Int,
        reasoningEffort: String?
    ) async {
        defer { finishDictationSpeech(for: assistantID) }
        var workingMessages = initialMessages
        var terminalError: String?
        var cancelled = false
        var completed = false
        let history = Array(initialMessages.dropLast())
        let toolProvider = client as? any DirectToolRoundProvider
        let enabledServers = mcpServers.filter(\.enabled)

        if let toolProvider, !enabledServers.isEmpty, let account {
            var definitions: [MCPServerDefinition] = []
            for config in enabledServers {
                let secrets = try? vault.loadMCPServerSecrets(
                    scope: account.scope,
                    serverID: config.id
                )
                let oauthToken = await mcpAccessToken(for: config)
                definitions.append(
                    MCPServerDefinition(
                        id: config.id,
                        name: config.name,
                        url: config.url,
                        headers: secrets?.headers ?? [:],
                        bearerToken: oauthToken ?? secrets?.bearerToken,
                        enabled: config.enabled,
                        resourceURL: config.resourceURL
                    )
                )
            }
            let loop = DirectMCPToolLoop(servers: definitions)
            do {
                let stream = await loop.run(
                    provider: toolProvider,
                    model: model.id,
                    messages: history.map(DirectToolMessage.init),
                    consent: { [weak self] request in
                        await withCheckedContinuation { continuation in
                            Task { @MainActor [weak self] in
                                guard let self else {
                                    continuation.resume(returning: false)
                                    return
                                }
                                self.pendingMCPConsent = request
                                self.mcpConsentContinuation = continuation
                            }
                        }
                    }
                )
                for try await event in stream {
                    try Task.checkCancellation()
                    switch event {
                    case .text(let delta):
                        applyAssistantDelta(delta, to: assistantID, in: &workingMessages)
                    case .reasoning(let delta):
                        if let index = workingMessages.firstIndex(where: { $0.id == assistantID }) {
                            workingMessages[index].reasoning =
                                (workingMessages[index].reasoning ?? "") + delta
                        }
                    case .awaitingApproval:
                        stopDictationSpeech()
                        recordStatus(
                            "Waiting for tool approval",
                            action: "tool",
                            done: false,
                            for: assistantID,
                            in: &workingMessages
                        )
                        if epoch == conversationEpoch {
                            chatStatus = "Waiting for tool approval"
                        }
                    case .toolStarted(let name):
                        let text = NuiToolStatusText.friendly("Running \(name)")
                        recordStatus(
                            text,
                            action: name.localizedCaseInsensitiveContains("search")
                                ? "web_search" : "tool",
                            done: false,
                            for: assistantID,
                            in: &workingMessages
                        )
                        if epoch == conversationEpoch {
                            chatStatus = text
                        }
                    case .toolCompleted(let name, _):
                        let text = NuiToolStatusText.friendly("Ran \(name)")
                        recordStatus(
                            text,
                            action: name.localizedCaseInsensitiveContains("search")
                                ? "web_search" : "tool",
                            done: true,
                            for: assistantID,
                            in: &workingMessages
                        )
                        if epoch == conversationEpoch {
                            chatStatus = text
                        }
                    case .toolFailed(let name, _):
                        let text = NuiToolStatusText.friendly("\(name) failed")
                        recordStatus(
                            text,
                            action: name.localizedCaseInsensitiveContains("search")
                                ? "web_search" : "tool",
                            done: true,
                            error: true,
                            for: assistantID,
                            in: &workingMessages
                        )
                        if epoch == conversationEpoch {
                            chatStatus = text
                        }
                    case .completed:
                        completed = true
                    case .interrupted(let message):
                        terminalError = message
                    }
                    if epoch == conversationEpoch {
                        chat?.messages = workingMessages
                    }
                }
            } catch is CancellationError {
                cancelled = true
            } catch let error as NuiError where error == .cancelled {
                cancelled = true
            } catch {
                terminalError = (error as? NuiError)?.userMessage
                    ?? "The response was interrupted."
            }
            pendingMCPConsent = nil
            mcpConsentContinuation = nil
        } else {
            do {
                for try await event in client.streamChat(
                    model: model.id,
                    messages: history,
                    reasoningEffort: reasoningEffort
                ) {
                    try Task.checkCancellation()
                    switch event {
                    case .text(let delta):
                        applyAssistantDelta(delta, to: assistantID, in: &workingMessages)
                    case .reasoning(let delta):
                        if let index = workingMessages.firstIndex(where: { $0.id == assistantID }) {
                            workingMessages[index].reasoning =
                                (workingMessages[index].reasoning ?? "") + delta
                        }
                    case .sources(let sources):
                        if let index = workingMessages.firstIndex(where: { $0.id == assistantID }) {
                            workingMessages[index].raw["sources"] = sources
                        }
                    case .status(let description):
                        recordGenericStatus(
                            description,
                            for: assistantID,
                            in: &workingMessages
                        )
                        if epoch == conversationEpoch {
                            let friendly = NuiToolStatusText.friendly(description)
                            chatStatus = friendly.isEmpty ? nil : friendly
                        }
                    case .done:
                        completed = true
                    case .interrupted(let message):
                        terminalError = message
                    }
                    if epoch == conversationEpoch {
                        chat?.messages = workingMessages
                    }
                }
            } catch is CancellationError {
                cancelled = true
            } catch let error as NuiError where error == .cancelled {
                cancelled = true
            } catch {
                terminalError = (error as? NuiError)?.userMessage
                    ?? "The response was interrupted."
            }
        }

        if !completed && !cancelled && terminalError == nil {
            terminalError = "The provider stream ended before completion."
        }

        finishActiveStatus(
            for: assistantID,
            in: &workingMessages,
            error: terminalError != nil
        )

        if let index = workingMessages.firstIndex(where: { $0.id == assistantID }) {
            workingMessages[index].done = true
            if cancelled {
                terminalError = "Response stopped."
            }
            workingMessages[index].errorMessage = terminalError
        }

        let id = conversationID
            ?? chat?.conversationID
            ?? "local-\(UUID().uuidString.lowercased())"
        let finalChat = ChatSnapshot(
            conversationID: id,
            title: chat?.title ?? Self.title(from: prompt),
            models: [model.id],
            messages: workingMessages
        )
        persistDirectChat(finalChat, attachments: attachments)
        persistTurn(
            snapshot: finalChat,
            assistantID: assistantID,
            userMessageID: initialMessages.last(where: { $0.role == "user" })?.id ?? assistantID,
            state: cancelled ? "cancelled" : (terminalError == nil ? "completed" : "failed"),
            error: terminalError
        )
        if epoch == conversationEpoch {
            directChats[id] = finalChat
            activeConversationID = id
            chat = finalChat
            isStreaming = false
            await loadConversations()
            drainQueuedMessageIfNeeded(
                terminalError: terminalError,
                cancelled: cancelled
            )
        }
    }

    private func performSend(
        api: OpenWebUIClient,
        model: ChatModel,
        title: String,
        prompt: String,
        attachments: [ChatAttachment],
        userID: String,
        conversationID: String?,
        rawChat: JSONObject?,
        initialMessages: [ChatMessage],
        assistantID: String,
        epoch: Int,
        accountID: AccountID?,
        toolIDs: [String],
        folderID: String?,
        params: JSONObject
    ) async {
        defer { finishDictationSpeech(for: assistantID) }
        var workingMessages = initialMessages
        var preparedAttachments = attachments
        var terminalError: String?
        var cancelled = false
        var effectiveConversationID = conversationID
        var socketAccepted = false
        var acceptedSocket: OpenWebUISocketClient?
        let requestMessages = Array(initialMessages.dropLast())

        if !preparedAttachments.isEmpty {
            do {
                for index in preparedAttachments.indices {
                    if preparedAttachments[index].serverID == nil {
                        let serverID = try await api.uploadFile(preparedAttachments[index])
                        preparedAttachments[index].serverID = serverID
                        if !preparedAttachments[index].isImage {
                            try await api.waitForFileProcessing(id: serverID)
                        }
                    }
                }
                let refs = preparedAttachments.map {
                    JSONValue.object($0.persistedFileReference)
                }
                if let userIndex = workingMessages.firstIndex(where: { $0.id == userID }) {
                    workingMessages[userIndex].raw["files"] = .array(refs)
                }
                if epoch == conversationEpoch {
                    chat?.messages = workingMessages
                }
            } catch {
                if epoch == conversationEpoch {
                    pendingAttachments = attachments
                    composerText = prompt
                    isStreaming = false
                    report(error, fallback: "The attachment could not be uploaded.")
                }
                return
            }
        }

        if let effectiveConversationID {
            beginOpenWebUITurn(
                conversationID: effectiveConversationID,
                userMessageID: userID,
                assistantID: assistantID
            )
        }

        if effectiveConversationID == nil {
            do {
                let createdID = try await api.saveChat(
                    conversationID: nil,
                    title: title,
                    model: model.id,
                    messages: Array(workingMessages.dropLast()),
                    rawChat: nil
                )
                effectiveConversationID = createdID
                beginOpenWebUITurn(
                    conversationID: createdID,
                    userMessageID: userID,
                    assistantID: assistantID
                )
                if epoch == conversationEpoch {
                    activeConversationID = createdID
                    chat?.conversationID = createdID
                }
                if let folderID {
                    try? await api.assignChat(id: createdID, folderID: folderID)
                }
            } catch {
                if epoch == conversationEpoch {
                    isStreaming = false
                    report(error, fallback: "The conversation could not be created.")
                }
                return
            }
        }

        do {
            guard let effectiveConversationID,
                  let userMessage = workingMessages.first(where: { $0.id == userID })
            else {
                throw NuiError.invalidConfiguration("The outgoing message is missing.")
            }
            let turn = try await api.startSocketTurn(
                chatID: effectiveConversationID,
                assistantID: assistantID,
                parentID: userMessage.parentID,
                userMessage: userMessage,
                model: model.id,
                messages: requestMessages,
                attachments: preparedAttachments,
                webSearch: webSearchEnabled,
                toolIDs: toolIDs,
                params: params
            )
            socketAccepted = true
            acceptedSocket = turn.socket
            activeSocket = turn.socket
            pendingAskUser = nil
            pendingApproval = nil

            for try await event in turn.events {
                switch event {
                case .replace(let content):
                    replaceAssistantContent(content, to: assistantID, in: &workingMessages)
                case .text(let delta):
                    applyAssistantDelta(delta, to: assistantID, in: &workingMessages)
                case .reasoningReplace(let delta):
                    if let index = workingMessages.firstIndex(where: { $0.id == assistantID }) {
                        workingMessages[index].reasoning =
                            (workingMessages[index].reasoning ?? "") + delta
                    }
                case .sources(let sources):
                    if let index = workingMessages.firstIndex(where: { $0.id == assistantID }) {
                        workingMessages[index].raw["sources"] = sources
                    }
                case .status(let status):
                    recordStatus(
                        status,
                        for: assistantID,
                        in: &workingMessages
                    )
                    if epoch == conversationEpoch {
                        chatStatus = status.hidden
                            ? nil
                            : statusText(for: status)
                    }
                case .askUser(let prompt):
                    stopDictationSpeech()
                    if epoch == conversationEpoch {
                        pendingAskUser = prompt
                        askQuestionIndex = 0
                        askAnswers = [:]
                        askOtherAnswers = [:]
                    }
                case .approval(let approval):
                    stopDictationSpeech()
                    if epoch == conversationEpoch {
                        pendingApproval = approval
                    }
                case .completed:
                    break
                case .cancelled:
                    cancelled = true
                case .error(let message):
                    terminalError = message
                }
                if epoch == conversationEpoch {
                    chat?.messages = workingMessages
                }
            }
        } catch {
            if socketAccepted {
                #if DEBUG
                print("[NuiSocket] turn ended with error: \(error)")
                #endif
                terminalError = (error as? NuiError)?.userMessage
                    ?? "The Socket.IO turn was interrupted."
            }
            // If the socket never accepted the turn, fall through to SSE.
        }
        if let acceptedSocket {
            activeSocket = nil
            await acceptedSocket.close()
        }

        if !socketAccepted {
            do {
                for try await event in api.streamChat(
                    model: model.id,
                    messages: requestMessages,
                    attachments: preparedAttachments,
                    webSearch: webSearchEnabled,
                    toolIDs: toolIDs,
                    params: params
                ) {
                switch event {
                case .text(let delta):
                    applyAssistantDelta(delta, to: assistantID, in: &workingMessages)
                case .reasoning(let delta):
                    if let index = workingMessages.firstIndex(where: { $0.id == assistantID }) {
                        workingMessages[index].reasoning =
                            (workingMessages[index].reasoning ?? "") + delta
                    }
                case .sources(let sources):
                    if let index = workingMessages.firstIndex(where: { $0.id == assistantID }) {
                        workingMessages[index].raw["sources"] = sources
                    }
                case .status(let description):
                    recordGenericStatus(
                        description,
                        for: assistantID,
                        in: &workingMessages
                    )
                    if epoch == conversationEpoch {
                        let friendly = NuiToolStatusText.friendly(description)
                        chatStatus = friendly.isEmpty ? nil : friendly
                    }
                case .done:
                    break
                case .interrupted(let message):
                    terminalError = message
                }
                if epoch == conversationEpoch {
                    chat?.messages = workingMessages
                }
            }
            } catch let error as NuiError where error == .cancelled {
                cancelled = true
            } catch {
                terminalError = (error as? NuiError)?.userMessage ?? "The response was interrupted."
            }
        }

        finishActiveStatus(
            for: assistantID,
            in: &workingMessages,
            error: terminalError != nil
        )

        if let index = workingMessages.firstIndex(where: { $0.id == assistantID }) {
            workingMessages[index].done = true
            if cancelled {
                terminalError = "Response stopped."
            }
            workingMessages[index].errorMessage = terminalError
        }
        var finalChat = ChatSnapshot(
            conversationID: effectiveConversationID
                ?? chat?.conversationID
                ?? UUID().uuidString.lowercased(),
            title: title,
            models: [model.id],
            messages: workingMessages,
            rawChat: rawChat
        )

        if socketAccepted {
            if epoch == conversationEpoch {
                activeConversationID = effectiveConversationID
                chat = finalChat
                if account?.id == accountID,
                   let effectiveConversationID,
                   let refreshed = try? await api.loadChat(id: effectiveConversationID),
                   epoch == conversationEpoch {
                    chat = mergeLiveReasoning(workingMessages, into: refreshed)
                }
            }
            if account?.id == accountID, !Task.isCancelled {
                refreshActiveConversationSummary()
                if epoch == conversationEpoch, let effectiveConversationID {
                    markConversationRead(effectiveConversationID)
                }
            }
        } else {
            do {
                let savedID = try await api.saveChat(
                    conversationID: effectiveConversationID,
                    title: title,
                    model: model.id,
                    messages: workingMessages,
                    rawChat: rawChat
                )
                finalChat.conversationID = savedID
                if epoch == conversationEpoch {
                    activeConversationID = savedID
                    chat = finalChat
                    if account?.id == accountID,
                       let refreshed = try? await api.loadChat(id: savedID),
                       epoch == conversationEpoch {
                        chat = mergeLiveReasoning(workingMessages, into: refreshed)
                    }
                }
                if account?.id == accountID {
                    refreshActiveConversationSummary()
                    if epoch == conversationEpoch {
                        markConversationRead(savedID)
                    }
                }
            } catch {
                if epoch == conversationEpoch {
                    chat = finalChat
                    report(error, fallback: "The conversation could not be saved.")
                }
            }
        }

        finishOpenWebUITurn(
            conversationID: effectiveConversationID,
            assistantID: assistantID,
            state: cancelled ? "cancelled" : (terminalError == nil ? "completed" : "failed"),
            error: terminalError
        )
        if epoch == conversationEpoch {
            isStreaming = false
            chatStatus = nil
            drainQueuedMessageIfNeeded(
                terminalError: terminalError,
                cancelled: cancelled
            )
        }
    }

    /// The authoritative reload can omit reasoning that was streamed live
    /// (older servers, or a save that raced completion). Keep the row present
    /// so the finished message has the same layout as the streaming one.
    private func mergeLiveReasoning(
        _ live: [ChatMessage],
        into refreshed: ChatSnapshot
    ) -> ChatSnapshot {
        var merged = refreshed
        for index in merged.messages.indices {
            let liveMessage = live.first {
                $0.id == merged.messages[index].id
            }
            if merged.messages[index].reasoning == nil,
               let reasoning = liveMessage?.reasoning,
               !reasoning.isEmpty {
                merged.messages[index].reasoning = reasoning
            }
            // Web-search/tool status history is app-local; the server reload
            // does not carry it, so keep the live turn's rows after completion.
            if merged.messages[index].raw[NuiMessageStatusKey.history] == nil,
               let history = liveMessage?.raw[NuiMessageStatusKey.history] {
                merged.messages[index].raw[NuiMessageStatusKey.history] = history
            }
        }
        return merged
    }

    private static func title(from prompt: String) -> String {
        let line = prompt.split(whereSeparator: \.isNewline).first.map(String.init) ?? prompt
        let collapsed = line
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return String(collapsed.prefix(100))
    }

    func signOut() async throws {
        sendTask?.cancel()
        sendTask = nil
        stopConversationListSocket()
        conversationEpoch += 1
        isStreaming = false
        if let account {
            try vault.deleteCredentials(scope: account.scope)
        }
        token = nil
        clearWatchConnection()
        client = nil
        directClient = nil
        ollamaClient = nil
        hermesClient = nil
        gatewayClient = nil
        configuration = nil
        directChats = [:]
        conversations = []
        models = []
        notes = []
        folders = []
        automations = []
        automationsTotal = 0
        canLoadMoreAutomations = false
        automationsPage = 1
        automationsQuery = ""
        automationsStatus = nil

        chat = nil
        activeConversationID = nil
        searchText = ""
        composerText = ""
        pendingAttachments = []
        selectedToolIDs = []
        composerFolderID = nil
        composerTools = []
        phase = .signIn
    }

    func removeConnection() throws {
        sendTask?.cancel()
        sendTask = nil
        stopConversationListSocket()
        conversationEpoch += 1
        isStreaming = false
        if let account {
            try? vault.deleteCredentials(scope: account.scope)
        }
        var registry = try vault.loadRegistry()
        if let profile {
            registry.connections.removeAll { $0.id == profile.id }
            registry.accounts.removeAll { $0.connectionID == profile.id }
        }
        registry.activeConnectionID = nil
        registry.activeAccountID = nil
        _ = try vault.saveRegistry(registry)
        refreshSavedConnections()

        profile = nil
        account = nil
        token = nil
        clearWatchConnection()
        client = nil
        directClient = nil
        ollamaClient = nil
        hermesClient = nil
        gatewayClient = nil
        configuration = nil
        directChats = [:]
        conversations = []
        models = []
        notes = []
        folders = []
        automations = []
        automationsTotal = 0
        canLoadMoreAutomations = false
        automationsPage = 1
        automationsQuery = ""
        automationsStatus = nil

        selectedModelID = nil
        chat = nil
        activeConversationID = nil
        composerText = ""
        pendingAttachments = []
        selectedToolIDs = []
        composerFolderID = nil
        composerTools = []
        phase = .onboarding
        errorMessage = nil
    }

    func mcpServerSecrets(for id: String) -> MCPServerSecrets? {
        guard let account else { return nil }
        return try? vault.loadMCPServerSecrets(scope: account.scope, serverID: id)
    }

    func saveMCPServer(
        id: String? = nil,
        name: String,
        url: String,
        enabled: Bool,
        bearerToken: String? = nil,
        headers: [String: String]? = nil
    ) throws {
        guard var updated = profile else { return }
        let normalized = try ConnectionValidator.normalizedBaseURL(url)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw NuiError.invalidConfiguration("Give this MCP server a name.")
        }
        let serverID = id ?? UUID().uuidString.lowercased()
        let existingConfig = updated.options.mcpServerConfigs?
            .first { $0.id == serverID }
        let configuration = MCPServerConfiguration(
            id: serverID,
            name: trimmedName,
            url: normalized,
            enabled: enabled,
            useOAuth: existingConfig?.useOAuth
        )
        var configs = updated.options.mcpServerConfigs ?? []
        if let index = configs.firstIndex(where: { $0.id == serverID }) {
            configs[index] = configuration
        } else {
            configs.append(configuration)
        }
        updated.options.mcpServerConfigs = configs
        profile = updated
        try persistRegistry()

        guard let account else { return }
        let existing = try vault.loadMCPServerSecrets(
            scope: account.scope,
            serverID: serverID
        )
        let resolvedToken: String?
        if let bearerToken {
            let trimmed = bearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
            resolvedToken = trimmed.isEmpty ? nil : trimmed
        } else {
            resolvedToken = existing?.bearerToken
        }
        let secrets = MCPServerSecrets(
            headers: headers ?? existing?.headers ?? [:],
            bearerToken: resolvedToken
        )
        try vault.saveMCPServerSecrets(
            secrets,
            scope: account.scope,
            serverID: serverID
        )
    }

    func deleteMCPServer(id: String) throws {
        guard var updated = profile else { return }
        updated.options.mcpServerConfigs = (updated.options.mcpServerConfigs ?? [])
            .filter { $0.id != id }
        profile = updated
        try persistRegistry()
        if let account {
            try? vault.deleteMCPServerSecrets(scope: account.scope, serverID: id)
        }
    }

    func startGatewayOAuth() async {
        guard let profile, profile.kind == .hermesDesktop else { return }
        do {
            let redirect: URL
            #if os(macOS)
            let loopback = MCPOAuthLoopbackServer { [weak self] url in
                Task { @MainActor [weak self] in
                    await self?.completeGatewayOAuth(callback: url)
                }
            }
            redirect = try await loopback.start()
            gatewayOAuthLoopback = loopback
            #else
            guard let custom = URL(string: "nui://hermes-auth") else { return }
            redirect = custom
            #endif
            let session = HermesGatewayOAuthSession(
                baseURL: profile.baseURL,
                redirectURI: redirect.absoluteString,
                clientID: "nui-native",
                connectionID: profile.id.rawValue,
                store: HermesGatewayOAuthStore(store: NuiPreferences.makeKeychainStore())
            )
            gatewayOAuthURL = try await session.start()
            gatewayOAuthSession = session
            errorMessage = nil
        } catch {
            gatewayOAuthLoopback?.stop()
            gatewayOAuthLoopback = nil
            gatewayOAuthSession = nil
            report(error, fallback: "Gateway OAuth could not start.")
        }
    }

    func completeGatewayOAuth(callback: URL) async {
        guard let session = gatewayOAuthSession else { return }
        do {
            let grant = try await session.complete(callback: callback)
            gatewayOAuthConnected = true
            gatewayOAuthURL = nil
            gatewayOAuthSession = nil
            gatewayOAuthLoopback?.stop()
            gatewayOAuthLoopback = nil
            await applyGatewayOAuthGrant(grant)
        } catch {
            report(error, fallback: "Gateway OAuth could not complete.")
        }
    }

    private func applyGatewayOAuthGrant(_ grant: HermesGatewayOAuthGrant) async {
        guard let profile else { return }
        token = grant.tokens.accessToken
        do {
            directClient = try DirectClientFactory.make(
                profile: profile,
                token: grant.tokens.accessToken,
                session: nil,
                onGatewayDecision: { [weak self] decision in
                    Task { @MainActor in self?.receiveGatewayDecision(decision) }
                }
            )
            gatewayClient = try HermesGatewayClient(
                baseURL: profile.baseURL,
                token: grant.tokens.accessToken,
                customHeaders: profile.headers
            )
            restoreGatewayMetadata()
            await loadModels()
            phase = .workspace
        } catch {
            report(error, fallback: "The gateway could not use the OAuth grant.")
        }
    }

    private func applyStoredGatewayOAuthIfAvailable() async {
        guard let profile, profile.kind == .hermesDesktop else { return }
        let session = HermesGatewayOAuthSession(
            baseURL: profile.baseURL,
            redirectURI: "nui://hermes-auth",
            clientID: "nui-native",
            connectionID: profile.id.rawValue,
            store: HermesGatewayOAuthStore(store: NuiPreferences.makeKeychainStore())
        )
        guard let access = try? await session.validAccessToken() else { return }
        gatewayOAuthConnected = true
        token = access
    }

    func startMCPOAuth(serverID: String) async {
        guard let account,
              let config = mcpServers.first(where: { $0.id == serverID })
        else { return }
        do {
            let redirect: URL
            #if os(macOS)
            let loopback = MCPOAuthLoopbackServer { [weak self] url in
                Task { @MainActor [weak self] in
                    await self?.completeMCPOAuth(callback: url)
                }
            }
            redirect = try await loopback.start()
            mcpOAuthLoopback = loopback
            #else
            guard let custom = URL(string: "nui://mcp-auth") else { return }
            redirect = custom
            #endif
            let session = MCPOAuthSession(
                endpointURL: config.url,
                redirectURI: redirect.absoluteString,
                vault: vault,
                scope: account.scope,
                serverID: serverID
            )
            let authorization = try await session.start()
            mcpOAuthSession = session
            mcpOAuthServerID = serverID
            mcpOAuthURL = authorization.url
            errorMessage = nil
        } catch {
            mcpOAuthLoopback?.stop()
            mcpOAuthLoopback = nil
            mcpOAuthSession = nil
            mcpOAuthServerID = nil
            report(error, fallback: "MCP OAuth could not start.")
        }
    }

    func completeMCPOAuth(callback: URL) async {
        guard let session = mcpOAuthSession,
              let serverID = mcpOAuthServerID
        else { return }
        do {
            _ = try await session.complete(callback: callback)
            markMCPOAuth(serverID: serverID)
            errorMessage = nil
        } catch {
            report(error, fallback: "MCP OAuth could not complete.")
        }
        mcpOAuthLoopback?.stop()
        mcpOAuthLoopback = nil
        mcpOAuthSession = nil
        mcpOAuthServerID = nil
        mcpOAuthURL = nil
    }

    func handleMCPOAuthCallback(_ url: URL) {
        Task { @MainActor in
            await completeMCPOAuth(callback: url)
        }
    }

    func handleURL(_ url: URL) {
        guard let route = NuiDeepLink.parse(url) else { return }
        switch route {
        case .mcpAuth:
            handleMCPOAuthCallback(url)
        case .hermesAuth:
            Task { @MainActor in
                await completeGatewayOAuth(callback: url)
            }
        case .chat(let id):
            Task { @MainActor in
                await openConversation(id: id)
            }
        case .newChat(let prompt):
            startNewChat()
            if let prompt, !prompt.isEmpty {
                composerText = prompt
            }
        case .voice:
            stopHandsFreeVoice()
            closeRealtimeCall()
            startNewChat()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                startVoiceSession()
            }
        case .open:
            // The Live Activity's tap only needs the app in front; it must not
            // restart or replace the current voice session.
            break
        case .share(let session):
            Task { @MainActor in
                await importSharedPayloads(session: session)
            }
        }
    }

    /// Consumes App Group flags written by the home widget, Lock Screen widget,
    /// and Control Center controls.
    func consumePendingVoiceLaunch() {
        let key = "nui.pendingVoiceLaunch"
        let newChatKey = "nui.pendingNewChatLaunch"
        guard let defaults = UserDefaults(suiteName: "group.com.morphdev.OpenNativeUI")
        else { return }
        let voice = defaults.bool(forKey: key)
        let newChat = defaults.bool(forKey: newChatKey)
        guard voice || newChat else { return }
        guard phase == .workspace else { return }
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: newChatKey)
        stopHandsFreeVoice()
        closeRealtimeCall()
        startNewChat()
        guard voice else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            startVoiceSession()
        }
    }

    private func importSharedPayloads(session: String?) async {
        do {
            let payloads = try await shareInbox.drain(session: session)
            guard !payloads.isEmpty else { return }
            startNewChat()
            let text = payloads.compactMap(\.text)
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
            let urls = payloads.flatMap(\.urls)
            composerText = ([text] + urls).filter { !$0.isEmpty }.joined(separator: "\n")
            pendingAttachments = payloads.flatMap(\.attachments).map { attachment in
                ChatAttachment(
                    name: attachment.name,
                    mimeType: attachment.mimeType,
                    data: attachment.data,
                    width: attachment.width,
                    height: attachment.height
                )
            }
            errorMessage = nil
            // Put the shared items in front of the user: leave the conversation
            // drawer and focus the composer the way ChatGPT and Claude do.
            NotificationCenter.default.post(name: .nuiShareImported, object: nil)
        } catch {
            report(error, fallback: "Shared content could not be loaded.")
        }
    }

    func mcpOAuthGrant(serverID: String) -> MCPOAuthGrant? {
        guard let account else { return nil }
        return try? vault.loadMCPOAuthGrant(scope: account.scope, serverID: serverID)
    }

    private func markMCPOAuth(serverID: String) {
        guard var updated = profile else { return }
        var configs = updated.options.mcpServerConfigs ?? []
        guard let index = configs.firstIndex(where: { $0.id == serverID }) else { return }
        configs[index].useOAuth = true
        updated.options.mcpServerConfigs = configs
        profile = updated
        try? persistRegistry()
    }

    private func mcpAccessToken(for config: MCPServerConfiguration) async -> String? {
        guard config.useOAuth == true,
              let account,
              let grant = mcpOAuthGrant(serverID: config.id)
        else { return nil }
        let session = MCPOAuthSession(
            endpointURL: config.url,
            redirectURI: grant.redirectURI,
            vault: vault,
            scope: account.scope,
            serverID: config.id
        )
        return try? await session.validAccessToken()
    }

    func resolveMCPConsent(approve: Bool) {
        pendingMCPConsent = nil
        mcpConsentContinuation?.resume(returning: approve)
        mcpConsentContinuation = nil
    }

    func clearError() {
        errorMessage = nil
    }

    func makeBackendAdminModel() -> BackendAdminModel? {
        guard administration.hasAny else { return nil }
        return BackendAdminModel(
            openWebUI: client,
            ollama: ollamaClient,
            hermes: hermesClient,
            gateway: gatewayClient,
            capabilities: administration
        )
    }

    private func configureConcreteDirectClients(
        profile: ConnectionProfile,
        token: String?
    ) throws {
        ollamaClient = nil
        hermesClient = nil
        gatewayClient = nil
        switch profile.kind {
        case .ollama:
            ollamaClient = try OllamaClient(
                baseURL: profile.baseURL,
                token: token,
                customHeaders: profile.headers
            )
        case .hermes:
            hermesClient = try HermesResponsesClient(
                baseURL: profile.baseURL,
                token: token,
                customHeaders: profile.headers
            )
        case .hermesDesktop:
            gatewayClient = try HermesGatewayClient(
                baseURL: profile.baseURL,
                token: token,
                customHeaders: profile.headers
            )
            restoreGatewayMetadata()
        default:
            break
        }
    }

    #if DEBUG
    /// Fills the model with deterministic sample data so screenshots can show
    /// the full workspace without a live server.
    func applySnapshotDemo() {
        let sampleProfile = ConnectionProfile(
            name: "Open WebUI",
            kind: .openWebUI,
            baseURL: "https://openwebui.example.com"
        )
        let sampleUser = UserInfo(
            id: "demo-user",
            email: "alex@example.com",
            name: "Alex Morgan",
            role: "user"
        )
        profile = sampleProfile
        account = ConnectionAccount(
            connectionID: sampleProfile.id,
            label: sampleUser.email,
            user: sampleUser
        )
        models = [
            ChatModel(id: "gpt-4o", name: "GPT-4o", ownedBy: "openai"),
            ChatModel(id: "claude-sonnet", name: "Claude Sonnet", ownedBy: "anthropic"),
            ChatModel(id: "llama-3.3-70b", name: "Llama 3.3 70B", ownedBy: "meta")
        ]
        selectedModelID = "gpt-4o"
        let now = Int64(Date().timeIntervalSince1970)
        let folder = Folder(
            id: "demo-folder",
            name: "Project Nui",
            createdAt: now - 86_400 * 30,
            updatedAt: now - 3_600
        )
        folders = [folder]
        conversations = [
            ConversationSummary(
                id: "demo-1",
                title: "Designing the native workspace",
                createdAt: now - 7_200,
                updatedAt: now - 3_600,
                model: "gpt-4o",
                pinned: true,
                lastReadAt: now - 3_600
            ),
            ConversationSummary(
                id: "demo-2",
                title: "Quarterly release checklist",
                createdAt: now - 90_000,
                updatedAt: now - 86_400,
                model: "claude-sonnet",
                lastReadAt: now - 86_400
            ),
            ConversationSummary(
                id: "demo-3",
                title: "SwiftData migration notes",
                createdAt: now - 260_000,
                updatedAt: now - 259_200,
                model: "gpt-4o",
                folderID: folder.id,
                lastReadAt: now - 259_200
            )
        ]
        activeConversationID = "demo-1"
        notes = [
            Note(
                id: "note-1",
                title: "Native workspace notes",
                data: NoteData(
                    content: NoteContent(
                        json: nil,
                        html: "",
                        md: """
                        The macOS workspace should feel native, not like a phone sheet.

                        - List and editor live side by side.
                        - Autosave keeps the draft safe.
                        - Pinned notes stay at the top.

                        > Selection and search should be instant.
                        """
                    )
                ),
                isPinned: true,
                createdAt: now - 86_400,
                updatedAt: now - 600
            ),
            Note(
                id: "note-2",
                title: "Release checklist",
                data: NoteData(
                    content: NoteContent(
                        json: nil,
                        html: "",
                        md: "Ship the native clients, update the parity matrix, and record the demo."
                    )
                ),
                createdAt: now - 172_800,
                updatedAt: now - 7_200
            ),
            Note(
                id: "note-3",
                title: "Ideas",
                data: NoteData(
                    content: NoteContent(
                        json: nil,
                        html: "",
                        md: "Add keyboard shortcuts for every workspace destination."
                    )
                ),
                createdAt: now - 259_200,
                updatedAt: now - 86_400
            )
        ]
        automations = [
            Automation(
                id: "auto-1",
                folderID: folder.id,
                name: "Daily workspace digest",
                data: AutomationData(
                    prompt: "Summarize yesterday's native workspace progress in five bullets.",
                    modelID: "gpt-4o",
                    rrule: AutomationSchedule.daily(hour: 9, minute: 0)
                ),
                isActive: true,
                lastRunAt: now - 86_400,
                nextRunAt: now + 3_600,
                createdAt: now - 604_800,
                updatedAt: now - 3_600,
                lastRun: AutomationRun(
                    id: "run-1",
                    automationID: "auto-1",
                    chatID: "demo-2",
                    status: "success",
                    createdAt: now - 86_400
                )
            ),
            Automation(
                id: "auto-2",
                name: "Weekly release review",
                data: AutomationData(
                    prompt: "Review the release checklist and list anything still open.",
                    modelID: "claude-sonnet",
                    rrule: AutomationSchedule.weekly(days: ["MO", "TH"], hour: 16, minute: 30)
                ),
                isActive: false,
                lastRunAt: now - 604_800,
                createdAt: now - 1_209_600,
                updatedAt: now - 90_000,
                lastRun: AutomationRun(
                    id: "run-2",
                    automationID: "auto-2",
                    status: "failed",
                    error: "The model was unavailable.",
                    createdAt: now - 604_800
                )
            )
        ]
        channels = [
            Channel(id: "channel-1", name: "releases", type: "public")
        ]
        #if DEBUG
        demoAutomationRuns = [
            "auto-1": [
                AutomationRun(
                    id: "run-1",
                    automationID: "auto-1",
                    chatID: "demo-2",
                    status: "success",
                    createdAt: now - 86_400
                ),
                AutomationRun(
                    id: "run-3",
                    automationID: "auto-1",
                    chatID: "demo-3",
                    status: "success",
                    createdAt: now - 172_800
                )
            ],
            "auto-2": [
                AutomationRun(
                    id: "run-2",
                    automationID: "auto-2",
                    status: "failed",
                    error: "The model was unavailable.",
                    createdAt: now - 604_800
                )
            ]
        ]
        #endif
        chat = ChatSnapshot(
            conversationID: "demo-1",
            title: "Designing the native workspace",
            models: ["gpt-4o"],
            messages: [
                ChatMessage(
                    id: "m1",
                    role: "user",
                    content: "What should the native macOS workspace feel like?",
                    parentID: nil,
                    timestamp: now - 3_700,
                    model: nil,
                    done: true,
                    raw: [:]
                ),
                ChatMessage(
                    id: "m2",
                    role: "assistant",
                    content: """
                    It should feel like a first-class Mac app, not a web view in a window.

                    **Three things matter most:**

                    1. A persistent sidebar for conversations, notes, and folders.
                    2. Keyboard-first interaction — every action reachable with `⌘`.
                    3. Native rendering: real text selection, real menus, real menus for files.

                    > Native means the app respects the platform, not that it looks plain.
                    """,
                    parentID: "m1",
                    timestamp: now - 3_600,
                    model: "gpt-4o",
                    done: true,
                    raw: [
                        "sources": .array([
                            .object([
                                "document": .array([
                                    .string("Swift.org — Blog"),
                                    .string("SwiftUI | Apple Developer")
                                ]),
                                "metadata": .array([
                                    .object([
                                        "source": .string("https://www.swift.org/blog/"),
                                        "title": .string("Swift.org — Blog")
                                    ]),
                                    .object([
                                        "source": .string(
                                            "https://developer.apple.com/documentation/swiftui"
                                        ),
                                        "title": .string("SwiftUI | Apple Developer")
                                    ])
                                ])
                            ])
                        ])
                    ]
                )
            ]
        )
        phase = .workspace
    }

    /// An answer with bare URLs, used by the snapshot and UI-test harnesses to
    /// verify automatic link rendering.
    func applyLinkSnapshotDemo() {
        applySnapshotDemo()
        guard var current = chat,
              let index = current.messages.firstIndex(where: {
                  $0.role == "assistant"
              })
        else { return }

        current.messages[index].reasoning = "The user wants the download link."
        current.messages[index].content = """
        **Gemini for macOS:** https://gemini.google/mac

        (Also reachable via the general desktop page: https://gemini.google/desktop/)

        A couple of notes:

        - It downloads as a `.dmg` installer — open it and drag Gemini into Applications.
        - Google's help page on it: https://support.google.com/gemini/answer/17011627
        """
        current.messages[index].done = true
        chat = current
    }

    /// A live-looking turn whose reasoning is still streaming, used by the
    /// snapshot harness to verify the "Thinking" shimmer.
    func applyThinkingSnapshotDemo() {
        applySnapshotDemo()
        guard var current = chat else { return }
        let now = Int64(Date().timeIntervalSince1970)
        current.messages = [
            ChatMessage(
                id: "thinking-user",
                role: "user",
                content: "What should the native macOS workspace feel like?",
                parentID: nil,
                timestamp: now - 10,
                model: nil,
                done: true,
                raw: [:]
            ),
            ChatMessage(
                id: "thinking-assistant",
                role: "assistant",
                content: "",
                parentID: "thinking-user",
                timestamp: now,
                model: "gpt-4o",
                done: false,
                reasoning: "The user is asking about the native workspace. I should answer with the three things that matter most.",
                raw: [:]
            ),
        ]
        chat = current
    }
    /// A live search/tool turn used by the snapshot harness to verify the
    /// inline status row.
    func applyStatusSnapshotDemo(state: String = "active") {
        applySnapshotDemo()
        guard var current = chat,
              let index = current.messages.firstIndex(where: { $0.role == "assistant" })
        else { return }
        current.messages[index].reasoning =
            "The user wants the latest Apple stock price, so I should search the web."
        current.messages[index].content = state == "done"
            ? "Apple is trading at $281.14, up 1.2% today."
            : ""
        current.messages[index].done = state != "active"
        let history: [JSONValue]
        switch state {
        case "done":
            history = [
                .object([
                    "text": .string("Searched 5 sites"),
                    "done": .bool(true),
                    "error": .bool(false),
                    "hidden": .bool(false),
                    "action": .string("web_search"),
                ]),
                .object([
                    "text": .string("Explored search_web, get_current_timestamp"),
                    "done": .bool(true),
                    "error": .bool(false),
                    "hidden": .bool(false),
                    "action": .string("tool"),
                ]),
            ]
        case "error":
            history = [
                .object([
                    "text": .string("Search failed — no results returned"),
                    "done": .bool(true),
                    "error": .bool(true),
                    "hidden": .bool(false),
                    "action": .string("web_search"),
                ]),
            ]
        default:
            history = [
                .object([
                    "text": .string("Searched 5 sites"),
                    "done": .bool(true),
                    "error": .bool(false),
                    "hidden": .bool(false),
                    "action": .string("web_search"),
                ]),
                .object([
                    "text": .string("Exploring search_web, get_current_timestamp"),
                    "done": .bool(false),
                    "error": .bool(false),
                    "hidden": .bool(false),
                    "action": .string("tool"),
                ]),
            ]
        }
        current.messages[index].raw[NuiMessageStatusKey.history] = .array(history)
        chat = current
    }
    #endif

    #if DEBUG
    /// Seeds a finished push-to-talk turn so the macOS overlay snapshots can
    /// be captured without a server or microphone.
    func applyPushToTalkSnapshotDemo(speaking: Bool) -> String {
        applySnapshotDemo()
        startNewChat()
        let now = Int64(Date().timeIntervalSince1970)
        let userID = "ptt-user-demo"
        let assistantID = "ptt-assistant-demo"
        let reply = """
        Streaming speech starts early. As soon as the first sentence is complete, it goes to voice while the rest of the reply is still arriving. Hold the hotkey again to interrupt, or press Esc to stop talking.
        """
        chat = ChatSnapshot(
            conversationID: "ptt-demo",
            title: "Push to talk",
            models: [selectedModelID ?? "gpt-4o"],
            messages: [
                ChatMessage(
                    id: userID,
                    role: "user",
                    content: "How does streaming speech know when to start",
                    parentID: nil,
                    timestamp: now,
                    model: selectedModelID,
                    done: true,
                    raw: [:]
                ),
                ChatMessage(
                    id: assistantID,
                    role: "assistant",
                    content: reply,
                    parentID: userID,
                    timestamp: now,
                    model: selectedModelID,
                    done: true,
                    raw: [:]
                )
            ]
        )
        if speaking {
            readAloud.applySnapshotState(
                title: "Streaming speech",
                id: assistantID
            )
        }
        return assistantID
    }

    func applyErrorSnapshotDemo() {
        guard var current = chat else { return }
        let now = Int64(Date().timeIntervalSince1970)
        let longError = """
        you (demo-user) have reached your monthly usage limit, add usage credits: \
        https://ollama.com/settings (ref: 65db3372-c3f5-4eb3-8a93-aaaebab32cc1)
        """
        current.messages = [
            ChatMessage(
                id: "error-user",
                role: "user",
                content: "What's in this photo",
                parentID: nil,
                timestamp: now - 20,
                model: nil,
                done: true,
                raw: [:]
            ),
            ChatMessage(
                id: "error-assistant",
                role: "assistant",
                content: "",
                parentID: "error-user",
                timestamp: now,
                model: "ollama.deepseek-v4.1-flash",
                done: true,
                errorMessage: longError,
                raw: [:]
            )
        ]
        chat = current
    }

    func applyAttachmentSnapshotDemo() {
        guard var current = chat else { return }
        debugAttachmentData["demo-image"] = Self.demoAttachmentImageData()
        let now = Int64(Date().timeIntervalSince1970)
        var messages = current.messages
        messages.append(
            ChatMessage(
                id: "m-attach-user",
                role: "user",
                content: "Here's the screenshot and the log file. Can you take a look?",
                parentID: messages.last?.id,
                timestamp: now - 60,
                model: nil,
                done: true,
                raw: [
                    "files": .array([
                        .object([
                            "type": .string("image"),
                            "id": .string("demo-image"),
                            "name": .string("Screenshot 2026-12-06.png"),
                            "content_type": .string("image/png"),
                            "size": .number(128_000),
                            "url": .string("demo-image")
                        ]),
                        .object([
                            "type": .string("file"),
                            "id": .string("demo-log"),
                            "name": .string("conversation-debug.log"),
                            "content_type": .string("text/plain"),
                            "size": .number(4_096),
                            "url": .string("demo-log")
                        ])
                    ])
                ]
            )
        )
        messages.append(
            ChatMessage(
                id: "m-attach-assistant",
                role: "assistant",
                content: "Got both — the screenshot shows the layout, and the log confirms the connection. What should we tweak?",
                parentID: "m-attach-user",
                timestamp: now - 30,
                model: "gpt-4o",
                done: true,
                raw: [:]
            )
        )
        current.messages = messages
        chat = current
    }

    /// A stand-in screenshot for the DEBUG snapshot harness, so the macOS
    /// visual check does not need a live server or bundled asset.
    private static func demoAttachmentImageData() -> Data? {
        let width = 720
        let height = 460
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let teal = CGColor(red: 0.10, green: 0.55, blue: 0.54, alpha: 1)
        let indigo = CGColor(red: 0.19, green: 0.29, blue: 0.76, alpha: 1)
        if let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [teal, indigo] as CFArray,
            locations: [0, 1]
        ) {
            context.drawLinearGradient(
                gradient,
                start: .zero,
                end: CGPoint(x: width, y: height),
                options: []
            )
        }

        let card = CGRect(x: 44, y: 44, width: width - 88, height: height - 88)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.94))
        context.addPath(
            CGPath(
                roundedRect: card,
                cornerWidth: 20,
                cornerHeight: 20,
                transform: nil
            )
        )
        context.fillPath()

        context.setFillColor(CGColor(red: 0.10, green: 0.16, blue: 0.22, alpha: 0.16))
        for index in 0..<5 {
            let lineWidth = card.width - 88 - CGFloat(index % 2) * 64
            context.fill(
                CGRect(
                    x: card.minX + 44,
                    y: card.maxY - 84 - CGFloat(index) * 44,
                    width: lineWidth,
                    height: 14
                )
            )
        }
        context.setFillColor(teal)
        context.fill(
            CGRect(
                x: card.minX + 44,
                y: card.minY + 42,
                width: 148,
                height: 22
            )
        )

        guard let image = context.makeImage() else { return nil }
        #if canImport(UIKit)
        return UIImage(cgImage: image).pngData()
        #elseif canImport(AppKit)
        let representation = NSBitmapImageRep(cgImage: image)
        return representation.representation(using: .png, properties: [:])
        #else
        return nil
        #endif
    }
    #endif

    /// Clears the chat-level error banner.
    func dismissError() {
        errorMessage = nil
    }

    /// Surfaces an error to the banner, ignoring cancellations. A cancelled
    /// request (for example a refresh that was in flight when the user started
    /// a new chat) is not a failure the user should see.
    private func report(_ error: Error, fallback: String) {
        if error is CancellationError { return }
        if let nui = error as? NuiError {
            if nui == .cancelled { return }
            errorMessage = nui.userMessage
            return
        }
        errorMessage = fallback
    }

    private func persistRegistry() throws {
        guard let profile, let account else { return }
        var registry = try vault.loadRegistry()
        registry.connections = registry.connections.filter { $0.id != profile.id } + [profile]
        registry.accounts = registry.accounts.filter { $0.id != account.id } + [account]
        registry.activeConnectionID = profile.id
        registry.activeAccountID = account.id
        _ = try vault.saveRegistry(registry)
    }

    private func upgradeLegacyOpenWebUICredentials(
        profile: ConnectionProfile,
        credentials: ConnectionCredentials,
        scope: AccountScope
    ) async throws -> ConnectionCredentials {
        let token = credentials.token ?? ""
        guard profile.kind == .openWebUI,
              !token.isEmpty,
              OpenWebUISessionToken.canUpgradeToNativeSession(token),
              (credentials.refreshToken ?? "").isEmpty || credentials.expiresAt == nil
        else {
            return credentials
        }
        do {
            let bootstrap = try OpenWebUIClient(
                baseURL: profile.baseURL,
                token: token,
                customHeaders: profile.headers
            )
            let session = try await bootstrap.createNativeSession(name: "Nui")
            guard let refreshToken = session.refreshToken, !refreshToken.isEmpty else {
                return credentials
            }
            var upgraded = credentials
            upgraded.token = session.token
            upgraded.refreshToken = refreshToken
            upgraded.expiresAt = session.expiresAt
            if let sessionID = session.sessionID {
                upgraded.sessionKey = sessionID
            }
            try vault.saveCredentials(upgraded, scope: scope)
            return upgraded
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as NuiError where error == .cancelled {
            throw error
        } catch {
            // An already-expired token will fail validation and route to
            // sign-in. For a transient failure keep the cached workspace and
            // retry the exchange on the next launch.
            return credentials
        }
    }

    private func makeOpenWebUIClient(
        profile: ConnectionProfile,
        credentials: ConnectionCredentials,
        scope: AccountScope
    ) throws -> OpenWebUIClient {
        try OpenWebUIClient(
            baseURL: profile.baseURL,
            token: credentials.token,
            refreshToken: credentials.refreshToken,
            expiresAt: credentials.expiresAt,
            sessionID: credentials.sessionKey,
            customHeaders: profile.headers,
            onSessionRefreshed: { [weak self] refreshed in
                await MainActor.run {
                    guard let self, self.account?.scope == scope else { return }
                    var current = (try? self.vault.loadCredentials(scope: scope))
                        ?? ConnectionCredentials()
                    current.token = refreshed.token
                    if let refreshToken = refreshed.refreshToken {
                        current.refreshToken = refreshToken
                    }
                    if let expiresAt = refreshed.expiresAt {
                        current.expiresAt = expiresAt
                    }
                    if let sessionID = refreshed.sessionID {
                        current.sessionKey = sessionID
                    }
                    try? self.vault.saveCredentials(current, scope: scope)
                    self.token = refreshed.token
                    self.syncWatchConnection()
                }
            }
        )
    }
}

private extension AppModel {
    func recordStatus(
        _ text: String,
        action: String? = nil,
        done: Bool,
        error: Bool = false,
        hidden: Bool = false,
        for messageID: String,
        in messages: inout [ChatMessage]
    ) {
        guard let index = messages.firstIndex(where: { $0.id == messageID })
        else { return }
        let friendlyText = NuiToolStatusText.friendly(text)
        var history = messages[index].raw[NuiMessageStatusKey.history]?.arrayValue ?? []
        var entry: JSONObject = [
            "text": .string(friendlyText),
            "done": .bool(done),
            "error": .bool(error),
            "hidden": .bool(hidden),
        ]
        if let action {
            entry["action"] = .string(action)
        }

        if hidden {
            guard let last = history.last?.objectValue,
                  last["done"]?.boolValue != true,
                  action == nil
                    || last["action"]?.stringValue == action
            else { return }
            entry["text"] = last["text"] ?? .string(friendlyText)
            history[history.count - 1] = .object(entry)
        } else if let last = history.last?.objectValue,
                  last["done"]?.boolValue != true {
            // Progress updates replace the active row so "Searching the web"
            // becomes "Searched 5 sites" in place.
            history[history.count - 1] = .object(entry)
        } else {
            history.append(.object(entry))
        }
        messages[index].raw[NuiMessageStatusKey.history] = .array(history)
    }

    func recordStatus(
        _ status: SocketStatus,
        for messageID: String,
        in messages: inout [ChatMessage]
    ) {
        recordStatus(
            statusText(for: status),
            action: status.action,
            done: status.done,
            error: status.error,
            hidden: status.hidden,
            for: messageID,
            in: &messages
        )
    }

    func recordGenericStatus(
        _ text: String,
        for messageID: String,
        in messages: inout [ChatMessage]
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        recordStatus(
            trimmed,
            done: false,
            for: messageID,
            in: &messages
        )
    }

    func finishActiveStatus(
        for messageID: String,
        in messages: inout [ChatMessage],
        error: Bool
    ) {
        guard let index = messages.firstIndex(where: { $0.id == messageID }),
              var history = messages[index].raw[NuiMessageStatusKey.history]?
                .arrayValue,
              let last = history.last?.objectValue,
              last["done"]?.boolValue != true
        else { return }
        var entry = last
        entry["done"] = .bool(true)
        if error {
            entry["error"] = .bool(true)
        }
        history[history.count - 1] = .object(entry)
        messages[index].raw[NuiMessageStatusKey.history] = .array(history)
    }

    func statusText(for status: SocketStatus) -> String {
        var text = status.description
        if text.isEmpty {
            if !status.queries.isEmpty {
                text = "Searching: " + status.queries.joined(separator: ", ")
            } else if let query = status.query, !query.isEmpty {
                text = "Searching: \(query)"
            } else {
                text = status.done ? "Finished" : "Working…"
            }
        }
        let count = status.count
            ?? (status.urls.isEmpty ? status.itemCount : status.urls.count)
            ?? 0
        return NuiToolStatusText.friendly(
            text.replacingOccurrences(
                of: "{{count}}",
                with: "\(count)"
            )
        )
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
