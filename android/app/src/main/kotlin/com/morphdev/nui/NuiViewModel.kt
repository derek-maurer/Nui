package com.morphdev.nui

import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.morphdev.nui.core.NuiError
import com.morphdev.nui.core.backends.ChatBackend
import com.morphdev.nui.core.backends.DirectToolMessage
import com.morphdev.nui.core.backends.ToolRoundProvider
import com.morphdev.nui.core.backends.direct.OllamaClient
import com.morphdev.nui.core.backends.hermesgateway.HermesGatewayChatBackend
import com.morphdev.nui.core.backends.hermesgateway.HermesGatewayBot
import com.morphdev.nui.core.backends.hermesgateway.HermesGatewayOAuthSession
import com.morphdev.nui.core.backends.hermesgateway.HermesGatewayPendingDecision
import com.morphdev.nui.core.backends.direct.OllamaToolRoundProvider
import com.morphdev.nui.core.backends.direct.OpenAICompatibleClient
import com.morphdev.nui.core.backends.direct.OpenAIToolRoundProvider
import com.morphdev.nui.core.backends.imageDataUrl
import com.morphdev.nui.core.backends.mcp.DirectMCPToolLoop
import com.morphdev.nui.core.backends.mcp.MCPConsentRequest
import com.morphdev.nui.core.backends.mcp.MCPLoopEvent
import com.morphdev.nui.core.backends.mcp.MCPOAuthClient
import com.morphdev.nui.core.backends.mcp.MCPOAuthGrant
import com.morphdev.nui.core.backends.mcp.MCPServerDefinition
import com.morphdev.nui.core.backends.openwebui.Automation
import com.morphdev.nui.core.backends.openwebui.AutomationRun
import com.morphdev.nui.core.backends.openwebui.AutomationTarget
import com.morphdev.nui.core.backends.openwebui.Channel
import com.morphdev.nui.core.backends.openwebui.ChatAttachment
import com.morphdev.nui.core.backends.openwebui.ChatMessage
import com.morphdev.nui.core.backends.openwebui.ChatModel
import com.morphdev.nui.core.backends.openwebui.ConversationListSocketEvent
import com.morphdev.nui.core.backends.openwebui.ConversationSummary
import com.morphdev.nui.core.backends.openwebui.OpenWebUISessionCredentials
import com.morphdev.nui.core.backends.openwebui.Folder
import com.morphdev.nui.core.backends.openwebui.isUpgradeableOpenWebUISessionToken
import com.morphdev.nui.core.backends.openwebui.SocketIOEvent
import com.morphdev.nui.core.backends.openwebui.createEventSocket
import com.morphdev.nui.core.backends.openwebui.parseConversationListSocketEvent
import com.morphdev.nui.core.backends.openwebui.sendConversationRead
import com.morphdev.nui.core.backends.openwebui.friendlyToolStatusText
import com.morphdev.nui.core.backends.openwebui.Note
import com.morphdev.nui.core.backends.openwebui.NoteAutosave
import com.morphdev.nui.core.backends.openwebui.NoteDraft
import com.morphdev.nui.core.backends.openwebui.ChatStreamEvent
import com.morphdev.nui.core.backends.openwebui.MessageAttachment
import com.morphdev.nui.core.backends.openwebui.OpenWebUIClient
import com.morphdev.nui.core.backends.openwebui.SocketAskUser
import com.morphdev.nui.core.backends.openwebui.SocketAskUserOption
import com.morphdev.nui.core.backends.openwebui.SocketIOClient
import com.morphdev.nui.core.backends.openwebui.SocketStatus
import com.morphdev.nui.core.backends.openwebui.SocketToolApproval
import com.morphdev.nui.core.backends.openwebui.SocketTurnEvent
import com.morphdev.nui.core.backends.openwebui.answerSocketAskUser
import com.morphdev.nui.core.backends.openwebui.resolveAskUser
import com.morphdev.nui.core.backends.openwebui.buildAskUserAnswers
import com.morphdev.nui.core.backends.openwebui.assignChat
import com.morphdev.nui.core.backends.openwebui.automation
import com.morphdev.nui.core.backends.openwebui.automationRuns
import com.morphdev.nui.core.backends.openwebui.createAutomation
import com.morphdev.nui.core.backends.openwebui.deleteAutomation
import com.morphdev.nui.core.backends.openwebui.listAutomations
import com.morphdev.nui.core.backends.openwebui.runAutomation
import com.morphdev.nui.core.backends.openwebui.conversationsInFolder
import com.morphdev.nui.core.backends.openwebui.createFolder
import com.morphdev.nui.core.backends.openwebui.deleteFolder
import com.morphdev.nui.core.backends.openwebui.createNote
import com.morphdev.nui.core.backends.openwebui.deleteNote
import com.morphdev.nui.core.backends.openwebui.listFolders
import com.morphdev.nui.core.backends.openwebui.listNotes
import com.morphdev.nui.core.backends.openwebui.note
import com.morphdev.nui.core.backends.openwebui.deleteConversation
import com.morphdev.nui.core.backends.openwebui.cloneConversation
import com.morphdev.nui.core.backends.direct.OllamaModelInfo
import com.morphdev.nui.core.backends.direct.OllamaPullProgress
import com.morphdev.nui.core.backends.direct.deleteModel
import com.morphdev.nui.core.backends.direct.listRunningModels
import com.morphdev.nui.core.backends.direct.pullModel
import com.morphdev.nui.core.backends.hermes.HermesClient
import com.morphdev.nui.core.backends.hermes.HermesJob
import com.morphdev.nui.core.backends.hermes.HermesNamedResource
import com.morphdev.nui.core.backends.openwebui.OpenWebUITool
import com.morphdev.nui.core.backends.openwebui.ServerVoice
import com.morphdev.nui.core.backends.openwebui.listTools
import com.morphdev.nui.core.backends.openwebui.removeHostedMCPOAuth
import com.morphdev.nui.core.backends.openwebui.listConversations
import com.morphdev.nui.core.backends.openwebui.listArchivedConversations
import com.morphdev.nui.core.backends.openwebui.listChannels
import com.morphdev.nui.core.backends.openwebui.updateFolderData
import com.morphdev.nui.core.backends.openwebui.updateAutomation
import com.morphdev.nui.core.backends.openwebui.listServerVoices
import com.morphdev.nui.core.backends.openwebui.setPinned
import com.morphdev.nui.core.backends.openwebui.shareConversation
import com.morphdev.nui.core.backends.openwebui.exportConversation
import com.morphdev.nui.core.backends.openwebui.toggleArchived
import com.morphdev.nui.core.backends.openwebui.renameConversation
import com.morphdev.nui.core.backends.openwebui.renameFolder
import com.morphdev.nui.core.backends.openwebui.resolveToolCall
import com.morphdev.nui.core.backends.openwebui.loadChat
import com.morphdev.nui.core.backends.openwebui.saveChat
import com.morphdev.nui.core.backends.openwebui.startSocketTurn
import com.morphdev.nui.core.backends.openwebui.stopChatTask
import com.morphdev.nui.core.backends.openwebui.transcribeSpeech
import com.morphdev.nui.core.backends.openwebui.toggleAutomation
import com.morphdev.nui.core.backends.openwebui.toggleNotePin
import com.morphdev.nui.core.backends.openwebui.updateNote
import com.morphdev.nui.core.backends.openwebui.uploadFile
import com.morphdev.nui.core.backends.openwebui.waitForFileProcessing
import com.morphdev.nui.core.connections.BackendKind
import com.morphdev.nui.core.connections.ConnectionAccount
import com.morphdev.nui.core.connections.ConnectionCredentials
import com.morphdev.nui.core.connections.ConnectionProfile
import com.morphdev.nui.core.connections.MCPServerConfig
import com.morphdev.nui.core.connections.MCPServerSecrets
import com.morphdev.nui.core.os.NuiDeepLink
import com.morphdev.nui.core.realtime.RealtimeBridge
import com.morphdev.nui.core.realtime.RealtimeChannel
import com.morphdev.nui.core.voice.StandardVoiceAdapter
import com.morphdev.nui.core.voice.StandardVoiceChatPort
import com.morphdev.nui.core.voice.StandardVoiceInputPort
import com.morphdev.nui.core.voice.StandardVoiceReply
import com.morphdev.nui.core.voice.StandardVoiceStatus
import com.morphdev.nui.voice.RealtimeAssistantTurn
import com.morphdev.nui.voice.AndroidSpeechDictation
import com.morphdev.nui.voice.AndroidSpeechPlayback
import com.morphdev.nui.voice.DictationVoiceInput
import com.morphdev.nui.voice.HandsFreeSpeech
import com.morphdev.nui.voice.HandsFreeVoiceController
import com.morphdev.nui.voice.MediaRecorderServerCapture
import com.morphdev.nui.voice.ServerSpeechPlayback
import com.morphdev.nui.voice.ServerSttVoiceInput
import com.morphdev.nui.store.AccountPreferenceEntity
import com.morphdev.nui.store.AccountScopeEntity
import com.morphdev.nui.store.AttachmentEntity
import com.morphdev.nui.store.GatewayDecisionEntity
import com.morphdev.nui.store.GatewayMetadataStore
import com.morphdev.nui.store.ConversationEntity
import com.morphdev.nui.store.MessageEntity
import com.morphdev.nui.store.ModelCache
import com.morphdev.nui.store.ModelPreferenceEntity
import com.morphdev.nui.store.QueuedMessageEntity
import com.morphdev.nui.store.RemoteResourceEntity
import com.morphdev.nui.store.TurnEntity
import com.morphdev.nui.chat.QueueSendNowCoordinator
import com.morphdev.nui.chat.TurnResumeCoordinator
import com.morphdev.nui.core.chat.ChatTurnPolicy
import com.morphdev.nui.core.chat.QueueSendNowAction
import com.morphdev.nui.core.chat.QueueSendNowPolicy
import com.morphdev.nui.voice.VoicePreferencesStore
import com.morphdev.nui.voice.SpeechPlayback
import com.morphdev.nui.core.voice.StreamingSpeechPipeline
import com.morphdev.nui.voice.ReadAloudPlayback
import com.morphdev.nui.voice.VoiceController
import com.morphdev.nui.voice.RealtimeChatRecorder
import com.morphdev.nui.voice.RealtimeChatSaver
import com.morphdev.nui.voice.RealtimeChatSink
import com.morphdev.nui.voice.RealtimeConversation
import com.morphdev.nui.voice.RealtimeDecisionHost
import com.morphdev.nui.voice.SocketRealtimeAssistantTurn
import com.morphdev.nui.voice.SocketRealtimeTurnTransport
import com.morphdev.nui.core.os.NuiRoute
import com.morphdev.nui.core.connections.ConnectionRegistry
import com.morphdev.nui.core.connections.ConnectionValidator
import java.io.File
import java.net.URLEncoder
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.takeWhile
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.isActive
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

data class QueuedUiMessage(
    val id: String,
    val content: String,
    val attachments: List<ChatAttachment>,
    val conversationId: String?,
)

data class ChatScrollRequest(
    val sequence: Int,
    val messageId: String,
)

class NuiViewModel(private val container: AppContainer) : ViewModel() {
    sealed interface Phase {
        data object Loading : Phase
        data object Setup : Phase
        data object SignIn : Phase
        data object Chat : Phase
    }

    var phase by mutableStateOf<Phase>(Phase.Loading)
        private set
    var profile by mutableStateOf<ConnectionProfile?>(null)
        private set
    var account by mutableStateOf<ConnectionAccount?>(null)
        private set
    var savedConnections by mutableStateOf<List<ConnectionProfile>>(emptyList())
        private set
    var savedAccounts by mutableStateOf<List<ConnectionAccount>>(emptyList())
        private set
    var showAccounts by mutableStateOf(false)
        private set
    var models by mutableStateOf<List<ChatModel>>(emptyList())
        private set
    private var selectedModelState by mutableStateOf<ChatModel?>(null)
    var selectedModel: ChatModel?
        get() = selectedModelState
        set(value) {
            selectedModelState = value
            val model = value ?: return
            val scope = account?.scope ?: return
            viewModelScope.launch {
                runCatching {
                    val existing = container.store.accountPreference(
                        scope.connectionId,
                        scope.accountId,
                    )
                    container.store.saveAccountPreference(
                        (existing ?: AccountPreferenceEntity(
                            recordKey = "${scope.connectionId}|${scope.accountId}",
                            connectionId = scope.connectionId,
                            accountId = scope.accountId,
                        )).copy(
                            selectedModelId = model.id,
                            updatedAtMs = System.currentTimeMillis(),
                        ),
                    )
                }
            }
        }
    var messages by mutableStateOf<List<ChatMessage>>(emptyList())
        private set
    var chatScrollRequest by mutableStateOf<ChatScrollRequest?>(null)
        private set
    var isWorking by mutableStateOf(false)
        private set
    var isStreaming by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    var activeConversationId by mutableStateOf<String?>(null)
        private set
    var handsFree by mutableStateOf<HandsFreeVoiceController?>(null)
        private set
    private val voiceStore = VoicePreferencesStore(container.appContext)
    var voicePreferences by mutableStateOf(voiceStore.load())
        private set
    private class DictationSpeechTurn(val messageId: String) {
        val pipeline = StreamingSpeechPipeline()
        var hasStartedSpeaking = false
        var pipelineFinished = false
    }

    private var dictationSpeechTurn: DictationSpeechTurn? = null
    private var voiceControllerInstance: VoiceController? = null

    /** Shared dictation + read-aloud controller hosted by the view model so
     *  streamed dictation auto-speak and manual read-aloud use one player. */
    val voiceController: VoiceController
        get() = voiceControllerInstance ?: VoiceController(
            AndroidSpeechDictation(container.appContext),
            makeSpeechPlayback(),
        ).also { voiceControllerInstance = it }
    private val preferences = container.appContext.getSharedPreferences("nui", 0)
    var appearance by mutableStateOf(
        preferences.getString("nui.appearance", "system") ?: "system",
    )
        private set
    var chatTextScale by mutableStateOf(preferences.getFloat("nui.chatTextScale", 1.15f))
        private set
    var chimeOnComplete by mutableStateOf(preferences.getBoolean("nui.chimeOnComplete", true))
        private set
    var voiceModeChime by mutableStateOf(preferences.getBoolean("nui.voiceModeChime", true))
        private set
    var hapticOnComplete by mutableStateOf(preferences.getBoolean("nui.hapticOnComplete", false))
        private set
    var toolApprovalMode by mutableStateOf(preferences.getString("nui.toolApprovalMode", "full") ?: "full")
        private set
    var thinkingEnabled by mutableStateOf(preferences.getBoolean("nui.thinkingEnabled", false))
        private set
    var thinkingEffort by mutableStateOf(preferences.getString("nui.thinkingEffort", "medium") ?: "medium")
        private set
    var deviceTtsRate by mutableStateOf(preferences.getFloat("nui.deviceTtsRate", 1f))
        private set
    var deviceTtsPitch by mutableStateOf(preferences.getFloat("nui.deviceTtsPitch", 1f))
        private set
    var deviceTtsVolume by mutableStateOf(preferences.getFloat("nui.deviceTtsVolume", 1f))
        private set
    var deviceVoices by mutableStateOf<List<String>>(emptyList())
        private set
    var deviceTtsVoice by mutableStateOf(preferences.getString("nui.deviceTtsVoice", null))
        private set
    var pinnedModelIds by mutableStateOf<List<String>>(emptyList())
        private set
    var defaultModelId by mutableStateOf<String?>(null)
        private set
    val defaultModel: ChatModel?
        get() = defaultModelId?.let { id -> models.firstOrNull { it.id == id } }
    var showSettings by mutableStateOf(false)
        private set
    var showBackendAdmin by mutableStateOf(false)
        private set
    var backendTools by mutableStateOf<List<OpenWebUITool>>(emptyList())
        private set
    var backendOllamaModels by mutableStateOf<List<OllamaModelInfo>>(emptyList())
        private set
    var backendHermesJobs by mutableStateOf<List<HermesJob>>(emptyList())
        private set
    var backendHermesSkills by mutableStateOf<List<HermesNamedResource>>(emptyList())
        private set
    var backendHermesToolsets by mutableStateOf<List<HermesNamedResource>>(emptyList())
        private set
    var backendLoading by mutableStateOf(false)
        private set
    var backendError by mutableStateOf<String?>(null)
        private set
    var ollamaPull by mutableStateOf<OllamaPullProgress?>(null)
        private set
    var isPullingModel by mutableStateOf(false)
        private set
    val supportsBackendAdmin: Boolean
        get() = profile?.kind == BackendKind.OPEN_WEB_UI ||
            profile?.kind == BackendKind.OLLAMA ||
            profile?.kind == BackendKind.HERMES
    var pendingVoiceLaunch by mutableStateOf(false)
        private set
    var legacyMigrationSummary by mutableStateOf<String?>(null)
        private set
    var queuedMessage by mutableStateOf<QueuedUiMessage?>(null)
        private set
    var gatewayDecisions by mutableStateOf<List<HermesGatewayPendingDecision>>(emptyList())
        private set
    var gatewayBots by mutableStateOf<List<HermesGatewayBot>>(emptyList())
        private set
    var showGatewayBots by mutableStateOf(false)
        private set
    var showRealtimeCall by mutableStateOf(false)
        private set
    var realtimeMinimized by mutableStateOf(false)
        private set
    var realtimeGeneration by mutableStateOf(0)
        private set
    var voiceDemoMode by mutableStateOf<String?>(null)
        private set
    var voiceDemoStatus by mutableStateOf<StandardVoiceStatus>(StandardVoiceStatus.Listening)
        private set
    var voiceDemoMuted by mutableStateOf(false)
        private set
    var voiceDemoLevel by mutableStateOf(0.55f)
        private set
    var voiceDemoSpeaking by mutableStateOf(false)
        private set
    var voiceDemoWorking by mutableStateOf(false)
        private set
    var voiceDemoApproval by mutableStateOf(false)
        private set
    var voiceDemoMinimized by mutableStateOf(false)
        private set

    val isHandsFreeActive: Boolean
        get() = handsFree?.isActive == true || voiceDemoMode?.startsWith("standard") == true
    val isHandsFreeVisible: Boolean
        get() = handsFree?.isVisible == true || voiceDemoMode?.startsWith("standard") == true
    val isRealtimeCallActive: Boolean
        get() = showRealtimeCall || voiceDemoMode?.startsWith("realtime") == true
    val isRealtimeDockVisible: Boolean
        get() = (showRealtimeCall && !realtimeMinimized) ||
            (voiceDemoMode?.startsWith("realtime") == true && !voiceDemoMinimized)
    val isVoiceDockVisible: Boolean get() = isHandsFreeVisible || isRealtimeDockVisible
    val isComposerHidden: Boolean get() = isVoiceDockVisible
    var gatewayOAuthUrl by mutableStateOf<String?>(null)
        private set
    var gatewayOAuthConnected by mutableStateOf(false)
        private set
    private var gatewayOAuthSession: HermesGatewayOAuthSession? = null
    private val migration = MigrationCoordinator(container.appContext)
    private val modelCache = ModelCache(container.store)
    private val attachmentBytesCache = object :
        android.util.LruCache<String, ByteArray>(32 * 1024 * 1024) {
        override fun sizeOf(key: String, value: ByteArray): Int = value.size
    }
    private val chimePlayer = ChimePlayer(container.appContext)
    val voiceCuePlayer: VoiceCuePlayer get() = chimePlayer
    private var handsFreeCueActive = false
    private var handsFreeStartJob: Job? = null
    private var suppressHandsFreeEndCue = false
    private val gatewayMetadataStore = GatewayMetadataStore(container.appContext)
    private val resumedTurnIds = mutableSetOf<String>()
    var conversations by mutableStateOf<List<ConversationSummary>>(emptyList())
        private set
    var archivedConversations by mutableStateOf<List<ConversationSummary>>(emptyList())
        private set
    var isLoadingArchived by mutableStateOf(false)
        private set
    var showArchived by mutableStateOf(false)
        private set
    var conversationInfo by mutableStateOf<ConversationSummary?>(null)
        private set
    var conversationInfoMessageCount by mutableStateOf<Int?>(null)
        private set
    private var conversationPage = 0
    private var hasMoreConversations = false
    val hasMoreConversationsForUi: Boolean get() = hasMoreConversations
    /** The first page's ids on the last load: a quiet refresh can tell a
     *  deleted/archived chat from an older page it simply didn't fetch. */
    private var firstPageConversationIds: Set<String> = emptySet()
    /** Foreground activation and an open conversation pane both ask for a
     *  quiet refresh; one request per interval keeps them from stacking. */
    private var lastConversationRefreshAt = 0L
    private var isRefreshingConversationsQuietly = false
    private val automaticConversationRefreshMs = 15_000L
    /** Opening the model picker asks for a quiet refresh; one request per
     *  interval keeps rapid reopenings from stacking. */
    private var lastModelRefreshAt = 0L
    private var isRefreshingModelsQuietly = false
    private val automaticModelRefreshMs = 15_000L
    var isLoadingMoreConversations by mutableStateOf(false)
        private set
    var showConversationList by mutableStateOf(false)
        private set
    var isLoadingConversation by mutableStateOf(false)
        private set
    var isLoadingConversations by mutableStateOf(false)
        private set
    var webSearchEnabled by mutableStateOf(false)
        private set
    var webSearchAvailable by mutableStateOf(false)
        private set
    var serverRealtimeEnabled by mutableStateOf(false)
        private set
    var webSearchByDefault by mutableStateOf(
        preferences.getBoolean("nui.webSearchByDefault", false),
    )
        private set
    var composerTools by mutableStateOf<List<OpenWebUITool>>(emptyList())
        private set
    var isLoadingComposerTools by mutableStateOf(false)
        private set
    var composerToolsError by mutableStateOf<String?>(null)
        private set
    var selectedToolIds by mutableStateOf<Set<String>>(emptySet())
        private set
    var composerFolderId by mutableStateOf<String?>(null)
        private set
    var serverVoices by mutableStateOf<List<ServerVoice>>(emptyList())
        private set
    var isLoadingServerVoices by mutableStateOf(false)
        private set
    var pendingAttachments by mutableStateOf<List<ChatAttachment>>(emptyList())
        private set
    var composerText by mutableStateOf("")
    /**
     * True while a blank chat still needs the composer focused. Starts true so
     * a fresh launch opens the keyboard; [startNewChat] re-arms it. The composer
     * clears it after requesting focus, so returning from another screen does
     * not re-open the keyboard.
     */
    var composerFocusPending by mutableStateOf(true)
        private set
    var notes by mutableStateOf<List<Note>>(emptyList())
        private set
    var automations by mutableStateOf<List<Automation>>(emptyList())
        private set
    var automationsTotal by mutableStateOf(0)
        private set
    var canLoadMoreAutomations by mutableStateOf(false)
        private set
    var isLoadingMoreAutomations by mutableStateOf(false)
        private set
    var channels by mutableStateOf<List<Channel>>(emptyList())
        private set
    var defaultToolIds by mutableStateOf<Set<String>>(emptySet())
        private set
    var pendingMCPConsent by mutableStateOf<MCPConsentRequest?>(null)
        private set
    var showMCPServers by mutableStateOf(false)
        private set
    var mcpOAuthUrl by mutableStateOf<String?>(null)
        private set
    private var mcpOAuthServerId: String? = null
    var showAutomations by mutableStateOf(false)
        private set
    var editingAutomation by mutableStateOf<Automation?>(null)
        private set
    var showAutomationEditor by mutableStateOf(false)
        private set
    var automationEditorTarget by mutableStateOf<Automation?>(null)
        private set
    var automationRuns by mutableStateOf<List<AutomationRun>>(emptyList())
        private set
    var isLoadingAutomations by mutableStateOf(false)
        private set
    var folders by mutableStateOf<List<Folder>>(emptyList())
        private set
    var showFolders by mutableStateOf(false)
        private set
    var activeFolder by mutableStateOf<Folder?>(null)
        private set
    var folderConversations by mutableStateOf<List<ConversationSummary>>(emptyList())
        private set
    var isLoadingFolders by mutableStateOf(false)
        private set
    var showNotes by mutableStateOf(false)
        private set
    var isLoadingNotes by mutableStateOf(false)
        private set
    var editingNote by mutableStateOf<Note?>(null)
        private set
    var noteTitle by mutableStateOf("")
        private set
    var noteMarkdown by mutableStateOf("")
        private set
    var noteStatus by mutableStateOf("")
        private set
    var isNoteSaving by mutableStateOf(false)
        private set
    val supportsWorkspace: Boolean
        get() = profile?.kind == BackendKind.OPEN_WEB_UI

    val supportsMCP: Boolean
        get() = profile?.kind == BackendKind.OPEN_AI ||
            profile?.kind == BackendKind.OPEN_ROUTER ||
            profile?.kind == BackendKind.OLLAMA

    val canStartRealtimeCall: Boolean
        get() = profile?.kind == BackendKind.OPEN_WEB_UI &&
            serverRealtimeEnabled &&
            token != null &&
            selectedModel != null &&
            backend is OpenWebUIClient

    val mcpServers: List<MCPServerConfig>
        get() = profile?.mcpServers ?: emptyList()
    var pendingAskUser by mutableStateOf<SocketAskUser?>(null)
        private set
    var pendingApproval by mutableStateOf<SocketToolApproval?>(null)
        private set
    var askSelections by mutableStateOf<Map<String, SocketAskUserOption>>(emptyMap())
        private set
    var askOtherAnswers by mutableStateOf<Map<String, String>>(emptyMap())
        private set

    private var client: OpenWebUIClient? = null
    private var backend: ChatBackend? = null
    private var currentAssistantId: String? = null
    private var mcpConsentDeferred: CompletableDeferred<Boolean>? = null
    private val noteAutosave = NoteAutosave(viewModelScope, delayMillis = 600) { draft ->
        persistNoteDraft(draft)
    }
    private var noteSyncJob: Job? = null
    private var noteDirty = false
    private val deletedNoteIds = mutableSetOf<String>()
    private var automationQuery = ""
    private var automationStatus: String? = null
    private var automationsPage = 1
    private var automationRequestId = 0
    private var automationSearchJob: Job? = null
    private var token: String? = null
    private var sendJob: Job? = null
    private var sendCompletion: CompletableDeferred<Unit>? = null
    private var chatScrollSequence = 0
    private var voiceDispatch = false
    private var socket: SocketIOClient? = null
    /** Long-lived account events socket for conversation read/active state. */
    private var conversationListSocket: SocketIOClient? = null
    private var conversationListSocketJob: Job? = null
    private var conversationListSocketConnected = false
    private val pendingConversationReadIds = mutableSetOf<String>()
    private var conversationListRefreshJob: Job? = null

    fun bootstrap() {
        if (phase != Phase.Loading) return
        val launchStarted = System.currentTimeMillis()
        viewModelScope.launch {
            try {
                val registry = container.vault.loadRegistry()
                profile = registry.activeProfile
                account = registry.activeAccount
                savedConnections = registry.connections
                savedAccounts = registry.accounts
                launchLog("registry", launchStarted)
                val currentProfile = profile
                if (currentProfile == null) {
                    phase = Phase.Setup
                    return@launch
                }
                val currentAccount = account
                if (currentAccount == null) {
                    phase = Phase.SignIn
                    return@launch
                }
                val stored = container.vault.loadCredentials(currentAccount.scope)
                val storedToken = stored?.token
                if (currentProfile.kind != BackendKind.OLLAMA
                    && currentProfile.kind != BackendKind.HERMES
                    && currentProfile.kind != BackendKind.HERMES_DESKTOP
                    && storedToken.isNullOrEmpty()
                ) {
                    phase = Phase.SignIn
                    return@launch
                }
                var credentials = stored ?: ConnectionCredentials()
                token = credentials.token ?: storedToken
                restoreGatewayOAuthIfAvailable()
                ensureAccountScope(currentProfile, currentAccount)

                // Cache-first: the workspace opens with whatever is on disk and
                // any credential upgrade or network refresh happens behind it.
                hydrateCachedLaunchData(launchStarted)
                loadStoredQueue()
                loadStoredGatewayDecisions()
                phase = Phase.Chat
                launchLog("workspace", launchStarted)

                if (currentProfile.kind == BackendKind.OPEN_WEB_UI) {
                    credentials = upgradeLegacyOpenWebUICredentials(
                        currentProfile,
                        credentials,
                        currentAccount.scope,
                    )
                    token = credentials.token ?: storedToken
                }
                val resolved = container.backend(
                    profile = currentProfile,
                    token = token ?: storedToken,
                    refreshToken = credentials.refreshToken,
                    expiresAt = credentials.expiresAt,
                    sessionId = credentials.sessionKey,
                    onSessionRefreshed = sessionRefreshCallback(currentAccount.scope),
                )
                backend = resolved
                attachGatewayDecisionSink(resolved)
                val webUI = resolved as? OpenWebUIClient
                client = webUI
                if (webUI != null) startConversationListSocket()

                if (webUI != null) {
                    refreshOpenWebUI(webUI, currentAccount)
                } else {
                    refreshDirectBackend(resolved)
                }
                resumeActiveTurnIfNeeded()
                launchLog("data", launchStarted)
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                stopConversationListSocket()
                error = userMessage(failure)
                phase = Phase.SignIn
            }
        }
    }

    private fun launchLog(stage: String, started: Long) {
        Log.i("NuiLaunch", "$stage ${System.currentTimeMillis() - started}ms")
    }

    private fun sessionRefreshCallback(
        scope: com.morphdev.nui.core.connections.AccountScope,
    ): suspend (OpenWebUISessionCredentials) -> Unit = { refreshed ->
        val current = runCatching { container.vault.loadCredentials(scope) }.getOrNull()
            ?: ConnectionCredentials()
        runCatching {
            container.vault.saveCredentials(
                scope,
                current.copy(
                    token = refreshed.token,
                    refreshToken = refreshed.refreshToken ?: current.refreshToken,
                    expiresAt = refreshed.expiresAt ?: current.expiresAt,
                    sessionKey = refreshed.sessionId ?: current.sessionKey,
                ),
            )
        }
        if (account?.scope == scope) {
            viewModelScope.launch { token = refreshed.token }
        }
    }

    private suspend fun upgradeLegacyOpenWebUICredentials(
        profile: ConnectionProfile,
        credentials: ConnectionCredentials,
        scope: com.morphdev.nui.core.connections.AccountScope,
    ): ConnectionCredentials {
        val legacyToken = credentials.token?.takeIf { it.isNotEmpty() } ?: return credentials
        if (profile.kind != BackendKind.OPEN_WEB_UI) return credentials
        if (!credentials.refreshToken.isNullOrEmpty() && credentials.expiresAt != null) {
            return credentials
        }
        if (!isUpgradeableOpenWebUISessionToken(legacyToken)) return credentials
        return try {
            val bootstrap = OpenWebUIClient(
                baseUrl = profile.baseUrl,
                token = legacyToken,
                headers = profile.headers,
            )
            val session = bootstrap.createNativeSession("Nui")
            val refreshed = session.refreshToken?.takeIf { it.isNotEmpty() } ?: return credentials
            val upgraded = credentials.copy(
                token = session.token,
                refreshToken = refreshed,
                expiresAt = session.expiresAt,
                sessionKey = session.sessionId ?: credentials.sessionKey,
            )
            container.vault.saveCredentials(scope, upgraded)
            upgraded
        } catch (failure: CancellationException) {
            throw failure
        } catch (_: Exception) {
            // An already-expired token will fail validation and route to
            // sign-in. For a transient failure keep the cached workspace and
            // retry the exchange on the next launch.
            credentials
        }
    }

    private suspend fun <T> capture(block: suspend () -> T): Result<T> = try {
        Result.success(block())
    } catch (failure: CancellationException) {
        throw failure
    } catch (failure: Exception) {
        Result.failure(failure)
    }

    /** Loads the cached models and conversation summaries before any request. */
    private suspend fun hydrateCachedLaunchData(started: Long) {
        val cached = cachedModels()
        if (cached.isNotEmpty()) {
            models = cached
        }
        conversations = loadStoredConversations()
        loadModelPreferences()
        applyStoredModel()
        Log.i(
            "NuiLaunch",
            "cache ${cached.size} models, ${conversations.size} chats " +
                "${System.currentTimeMillis() - started}ms",
        )
    }

    private suspend fun refreshOpenWebUI(
        webUI: OpenWebUIClient,
        currentAccount: ConnectionAccount,
    ) {
        coroutineScope {
            val sessionJob = async { capture { webUI.validateSession() } }
            val modelsJob = async { capture { webUI.listModels() } }
            val chatsJob = async { capture { webUI.listConversations() } }
            val configJob = async { capture { webUI.serverConfiguration() } }

            val session = sessionJob.await()
            val sessionError = session.exceptionOrNull()
            if (sessionError is NuiError && sessionError.code == 401) {
                modelsJob.cancel()
                chatsJob.cancel()
                stopConversationListSocket()
                phase = Phase.SignIn
                error = null
                return@coroutineScope
            }
            session.getOrNull()?.let { user ->
                account = currentAccount.copy(user = user)
            }
            if (sessionError != null) {
                error = userMessage(sessionError)
            }

            val modelsResult = modelsJob.await()
            modelsResult.getOrNull()?.let { applyModels(it) }
            val modelsError = modelsResult.exceptionOrNull()
            if (modelsError != null && models.isEmpty()) {
                error = userMessage(modelsError)
            }

            chatsJob.await().getOrNull()?.let { loaded ->
                conversations = loaded
                firstPageConversationIds = loaded.map { it.id }.toSet()
                lastConversationRefreshAt = System.currentTimeMillis()
                persistConversationSummaries(loaded)
            }

            configJob.await().getOrNull()?.let { applyServerConfiguration(it) }
        }
    }

    private fun applyServerConfiguration(root: JsonObject) {
        val features = root["features"] as? JsonObject
        val enabled = features?.get("enable_web_search")
            ?.jsonPrimitive?.booleanOrNull == true
        val permission = ((root["permissions"] as? JsonObject)
            ?.get("features") as? JsonObject)
            ?.get("web_search")?.jsonPrimitive?.booleanOrNull
        webSearchAvailable = enabled && permission != false
        if (!webSearchAvailable) {
            webSearchEnabled = false
        } else if (activeConversationId == null && messages.isEmpty()) {
            webSearchEnabled = webSearchByDefault
        }
        serverRealtimeEnabled = ((root["audio"] as? JsonObject)
            ?.get("realtime") as? JsonObject)
            ?.get("enabled")?.jsonPrimitive?.booleanOrNull == true
    }

    fun toggleWebSearch() {
        if (webSearchAvailable) {
            webSearchEnabled = !webSearchEnabled
        }
    }

    fun updateWebSearchDefault(enabled: Boolean) {
        webSearchByDefault = enabled
        preferences.edit().putBoolean("nui.webSearchByDefault", enabled).apply()
        if (activeConversationId == null && messages.isEmpty()) {
            webSearchEnabled = enabled && webSearchAvailable
        }
    }

    fun loadComposerTools() {
        val resolved = client ?: return
        viewModelScope.launch {
            isLoadingComposerTools = true
            composerToolsError = null
            try {
                val loaded = resolved.listTools()
                composerTools = loaded
                val usable = loaded.filter { it.authenticated }.map { it.id }.toSet()
                selectedToolIds = selectedToolIds.intersect(usable)
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                composerToolsError = userMessage(failure)
            } finally {
                isLoadingComposerTools = false
            }
        }
    }

    fun toggleComposerTool(id: String) {
        val tool = composerTools.firstOrNull { it.id == id } ?: return
        if (!tool.authenticated) return
        selectedToolIds = if (id in selectedToolIds) {
            selectedToolIds - id
        } else {
            selectedToolIds + id
        }
    }

    fun setComposerFolder(folderId: String?) {
        composerFolderId = folderId
        val conversationId = activeConversationId ?: return
        assignConversation(conversationId, folderId)
    }

    fun hostedMCPOAuthUrl(toolId: String): String? {
        val parts = toolId.split(":")
        if (parts.size < 3 || parts.first() != "server") return null
        val authType = parts[1]
        val serverId = parts.last()
        val base = profile?.baseUrl?.trimEnd('/') ?: return null
        val clientId = URLEncoder.encode("$authType:$serverId", "UTF-8")
        return "$base/oauth/clients/$clientId/authorize"
    }

    private suspend fun refreshDirectBackend(resolved: ChatBackend) {
        val loaded = capture { resolved.listModels() }
        loaded.getOrNull()?.let { applyModels(it) }
        val failure = loaded.exceptionOrNull()
        if (failure != null && models.isEmpty()) {
            error = userMessage(failure)
        }
        if (client == null) {
            conversations = loadStoredConversations()
        }
    }

    private suspend fun applyModels(loaded: List<ChatModel>) {
        models = loaded
        lastModelRefreshAt = System.currentTimeMillis()
        scopeOrNull()?.let { modelCache.save(it, loaded) }
        val current = selectedModel?.id?.let { id -> loaded.firstOrNull { it.id == id } }
        val preferred = defaultModelId?.let { id -> loaded.firstOrNull { it.id == id } }
        selectedModel = when {
            // A cold launch can only see the cached model list, which may not
            // contain the saved default. Once the server list arrives, honour
            // the default on a blank conversation instead of keeping the
            // first-model fallback chosen during hydration.
            messages.isEmpty() && preferred != null -> preferred
            current != null -> current
            preferred != null -> preferred
            else -> loaded.firstOrNull()
        }
    }

    fun saveConnection(
        name: String,
        url: String,
        kind: BackendKind = BackendKind.OPEN_WEB_UI,
        apiKey: String = "",
    ) {
        isWorking = true
        error = null
        viewModelScope.launch {
            try {
                val profile = ConnectionProfile(
                    name = name.trim(),
                    baseUrl = url.trim(),
                    kind = kind,
                )
                ConnectionValidator.validate(profile)
                val key = apiKey.trim().takeIf { it.isNotEmpty() }
                if (kind == BackendKind.OPEN_AI || kind == BackendKind.OPEN_ROUTER) {
                    if (key == null) {
                        throw NuiError.InvalidConfiguration("Enter an API key for this provider.")
                    }
                }
                if (kind == BackendKind.OPEN_WEB_UI) {
                    val existing = container.vault.loadRegistry()
                    val registry = existing.copy(
                        connections = existing.connections.filter { it.id != profile.id } + profile,
                        activeConnectionId = profile.id,
                        activeAccountId = null,
                    )
                    container.vault.saveRegistry(registry)
                    savedConnections = registry.connections
                    savedAccounts = registry.accounts
                    stopConversationListSocket()
                    this@NuiViewModel.profile = profile
                    this@NuiViewModel.account = null
                    this@NuiViewModel.token = null
                    client = null
                    backend = null
                    phase = Phase.SignIn
                    return@launch
                }

                val newAccount = ConnectionAccount(
                    connectionId = profile.id,
                    label = profile.name,
                )
                val existing = container.vault.loadRegistry()
                val registry = existing.copy(
                    connections = existing.connections.filter { it.id != profile.id } + profile,
                    accounts = existing.accounts.filter { it.id != newAccount.id } + newAccount,
                    activeConnectionId = profile.id,
                    activeAccountId = newAccount.id,
                )
                container.vault.saveRegistry(registry)
                savedConnections = registry.connections
                savedAccounts = registry.accounts
                container.vault.saveCredentials(
                    newAccount.scope,
                    ConnectionCredentials(token = key),
                )
                stopConversationListSocket()
                this@NuiViewModel.profile = profile
                this@NuiViewModel.account = newAccount
                this@NuiViewModel.token = key
                ensureAccountScope(profile, newAccount)
                client = null
                restoreGatewayOAuthIfAvailable()
                val resolved = container.backend(profile, token ?: key)
                backend = resolved
                attachGatewayDecisionSink(resolved)
                models = loadModelsWithCache { resolved.listModels() }
                applyStoredModel()
                if (client == null) {
                    conversations = loadStoredConversations()
                }
                cacheModels(models)
                loadStoredQueue()
                loadStoredGatewayDecisions()
                resumeActiveTurnIfNeeded()
                phase = Phase.Chat
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            } finally {
                isWorking = false
            }
        }
    }

    fun signIn(email: String, password: String) {
        val currentProfile = profile ?: return
        if (email.isBlank() || password.isEmpty()) {
            error = "Enter your email and password."
            return
        }
        isWorking = true
        error = null
        viewModelScope.launch {
            try {
                val result = OpenWebUIClient.signIn(
                    baseUrl = currentProfile.baseUrl,
                    email = email.trim(),
                    password = password,
                    headers = currentProfile.headers,
                )
                val newAccount = ConnectionAccount(
                    connectionId = currentProfile.id,
                    label = result.user.name.ifEmpty { result.user.email },
                    user = result.user,
                )
                val bootstrap = OpenWebUIClient(
                    baseUrl = currentProfile.baseUrl,
                    token = result.token,
                    headers = currentProfile.headers,
                )
                val nativeSession = try {
                    bootstrap.createNativeSession("Nui on Android")
                } catch (failure: NuiError.Remote) {
                    // Older Open WebUI servers don't expose native sessions;
                    // their sign-in token is long-lived. On current servers a
                    // failed exchange must not silently save a token that dies
                    // in minutes.
                    if (failure.code == 404 || failure.code == 405) null else throw failure
                }
                val credentials = ConnectionCredentials(
                    token = nativeSession?.token ?: result.token,
                    sessionKey = nativeSession?.sessionId,
                    refreshToken = nativeSession?.refreshToken,
                    expiresAt = nativeSession?.expiresAt,
                )
                var registry = container.vault.loadRegistry()
                val existingAccount = registry.accounts.firstOrNull {
                    it.connectionId == currentProfile.id &&
                        (it.user?.id == result.user.id || it.user?.email == result.user.email)
                }
                val accountId = existingAccount?.id ?: newAccount.id
                val signedInAccount = newAccount.copy(id = accountId)
                registry = registry.copy(
                    accounts = registry.accounts.filterNot { it.id == accountId } + signedInAccount,
                    activeConnectionId = currentProfile.id,
                    activeAccountId = accountId,
                )
                container.vault.saveRegistry(registry)
                savedConnections = registry.connections
                savedAccounts = registry.accounts
                container.vault.saveCredentials(signedInAccount.scope, credentials)
                token = credentials.token
                account = signedInAccount
                ensureAccountScope(currentProfile, signedInAccount)
                val resolved = container.client(
                    profile = currentProfile,
                    token = credentials.token,
                    refreshToken = credentials.refreshToken,
                    expiresAt = credentials.expiresAt,
                    sessionId = credentials.sessionKey,
                    onSessionRefreshed = sessionRefreshCallback(signedInAccount.scope),
                )
                stopConversationListSocket()
                client = resolved
                backend = resolved
                attachGatewayDecisionSink(resolved)
                startConversationListSocket()
                models = loadModelsWithCache { resolved.listModels() }
                loadModelPreferences()
                applyStoredModel()
                cacheModels(models)
                runCatching { resolved.serverConfiguration() }
                    .getOrNull()?.let { applyServerConfiguration(it) }
                loadStoredGatewayDecisions()
                resumeActiveTurnIfNeeded()
                conversations = runCatching { resolved.listConversations() }
                    .getOrDefault(emptyList())
                persistConversationSummaries(conversations)
                val latest = conversations.maxByOrNull { it.updatedAt }
                if (latest != null) {
                    val loaded = runCatching { resolved.loadChat(latest.id) }.getOrNull()
                    if (loaded != null) {
                        activeConversationId = loaded.conversationId
                        messages = loaded.messages
                    }
                }
                phase = Phase.Chat
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                stopConversationListSocket()
                error = userMessage(failure)
            } finally {
                isWorking = false
            }
        }
    }

    fun send(text: String, autoSpeakDictationReply: Boolean = false) {
        if (!voiceDispatch) {
            handsFree?.stop()
        }
        val prompt = text.trim()
        if ((prompt.isEmpty() && pendingAttachments.isEmpty()) || isStreaming) return
        if (client == null) {
            sendDirect(prompt, autoSpeakDictationReply)
            return
        }
        val resolved = client ?: return
        val model = selectedModel ?: return

        val attachments = pendingAttachments
        pendingAttachments = emptyList()
        val previous = messages.lastOrNull()?.id
        val user = ChatMessage(
            role = "user",
            content = prompt,
            parentId = previous,
            timestamp = System.currentTimeMillis() / 1_000,
        )
        val assistant = ChatMessage(
            role = "assistant",
            content = "",
            parentId = user.id,
            timestamp = user.timestamp,
            model = model.id,
            done = false,
        )
        messages = messages + user + assistant
        currentAssistantId = assistant.id
        isStreaming = true
        error = null
        stopDictationSpeech()
        if (autoSpeakDictationReply) {
            beginDictationSpeech(assistant.id)
        }
        if (voiceDispatch) {
            requestChatScrollTo(user.id)
        }
        val turnToolIds = selectedToolIds.toList()
        val turnFolderId = composerFolderId
        val turnParams = buildJsonObject {
            if (toolApprovalMode == "ask") put("tool_approval_mode", "ask")
            if (thinkingEnabled) put("reasoning_effort", thinkingEffort)
        }

        sendJob = viewModelScope.launch {
            var socketTurn: com.morphdev.nui.core.backends.openwebui.SocketTurn? = null
            try {
                val uploaded = attachments.map { attachment ->
                    val serverId = resolved.uploadFile(attachment)
                    if (!attachment.isImage) {
                        resolved.waitForFileProcessing(serverId, pollDelayMillis = 1_000)
                    }
                    serverId
                }
                if (uploaded.isNotEmpty() || attachments.any { it.isImage }) {
                    val imageUrls = attachments.filter { it.isImage }.map { it.imageDataUrl() }
                    messages = messages.map {
                        if (it.id == user.id) {
                            it.copy(
                                files = uploaded,
                                imageDataUrls = imageUrls,
                                attachmentNames = attachments.map { attachment -> attachment.name },
                                attachments = attachments.mapIndexed { index, attachment ->
                                    MessageAttachment(
                                        id = uploaded.getOrNull(index) ?: attachment.id,
                                        name = attachment.name,
                                        mimeType = attachment.mimeType,
                                        type = if (attachment.isImage) "image" else "file",
                                    )
                                },
                            )
                        } else {
                            it
                        }
                    }
                }
                val effectiveUser = messages.first { it.id == user.id }
                val history = messages.filter { it.id != assistant.id }
                val title = title(prompt)
                val createdConversation = activeConversationId == null
                val chatId = activeConversationId
                    ?: resolved.saveChat(null, title, model.id, history).also {
                        activeConversationId = it
                    }
                if (createdConversation && turnFolderId != null) {
                    try {
                        resolved.assignChat(chatId, turnFolderId)
                        conversations = resolved.listConversations()
                        persistConversationSummaries(conversations)
                    } catch (failure: CancellationException) {
                        throw failure
                    } catch (failure: Exception) {
                        Log.w("NuiChat", "Folder assignment failed", failure)
                    }
                }
                beginTurn(chatId, user.id, assistant.id)
                try {
                    val turn = resolved.startSocketTurn(
                        chatId = chatId,
                        assistantId = assistant.id,
                        parentId = effectiveUser.parentId,
                        userMessage = effectiveUser,
                        model = model.id,
                        messages = history,
                        features = if (webSearchEnabled) {
                            mapOf("web_search" to true)
                        } else {
                            emptyMap()
                        },
                        toolIds = turnToolIds,
                        params = turnParams,
                    )
                    socketTurn = turn
                    socket = turn.socket
                    turn.events
                        .takeWhile { event ->
                            when (event) {
                                is SocketTurnEvent.Text -> {
                                    appendAssistant(assistant.id, event.delta)
                                    true
                                }
                                is SocketTurnEvent.Reasoning -> {
                                    appendReasoning(assistant.id, event.delta)
                                    true
                                }
                                is SocketTurnEvent.Sources -> {
                                    applySources(assistant.id, event.payload)
                                    true
                                }
                                is SocketTurnEvent.Status -> {
                                    recordStatus(assistant.id, event.status)
                                    true
                                }
                                is SocketTurnEvent.Replace -> {
                                    replaceAssistant(assistant.id, event.content)
                                    true
                                }
                                is SocketTurnEvent.AskUser -> {
                                    stopDictationSpeech()
                                    pendingAskUser = event.prompt
                                    askSelections = emptyMap()
                                    askOtherAnswers = emptyMap()
                                    true
                                }
                                is SocketTurnEvent.Approval -> {
                                    stopDictationSpeech()
                                    pendingApproval = event.approval
                                    true
                                }
                                is SocketTurnEvent.Error -> {
                                    error = event.message
                                    false
                                }
                                SocketTurnEvent.Completed,
                                SocketTurnEvent.Cancelled -> false
                            }
                        }
                        .collect { }
                } catch (socketFailure: Exception) {
                    if (socketTurn != null) throw socketFailure
                    // Socket setup failed before acceptance: fall back to SSE.
                    resolved.streamChat(
                        model.id,
                        history,
                        webSearch = webSearchEnabled,
                        toolIds = turnToolIds,
                        params = turnParams,
                    ).collect { event ->
                        when (event) {
                            is ChatStreamEvent.Text -> appendAssistant(assistant.id, event.text)
                            is ChatStreamEvent.Reasoning ->
                                appendReasoning(assistant.id, event.text)
                            is ChatStreamEvent.Sources -> applySources(assistant.id, event.payload)
                            is ChatStreamEvent.Status -> recordStatus(assistant.id, event.status)
                            ChatStreamEvent.Done -> Unit
                            is ChatStreamEvent.Interrupted -> error = event.message
                        }
                    }
                }

                messages = messages.map { message ->
                    if (message.id == assistant.id) message.copy(done = true) else message
                }
                finishActiveStatus(assistant.id, error != null)
                resolved.saveChat(
                    conversationId = activeConversationId,
                    title = title,
                    model = model.id,
                    messages = messages,
                )
                conversations = runCatching { resolved.listConversations() }
                    .getOrDefault(conversations)
                persistConversationSummaries(conversations)
                activeConversationId?.let { currentId ->
                    if (currentId == chatId) markConversationRead(currentId)
                }
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
                if (attachments.isNotEmpty()) {
                    pendingAttachments = attachments
                }
            } finally {
                finishDictationSpeech(assistant.id)
                socketTurn?.socket?.close()
                socket = null
                isStreaming = false
                sendJob = null
                currentAssistantId = null
                pendingAskUser = null
                pendingApproval = null
                finishActiveStatus(assistant.id, error != null)
                finishTurn(assistant.id, if (error == null) "completed" else "failed")
                if (error == null) notifyTurnCompleted()
                sendCompletion?.complete(Unit)
                val queued = queuedMessage
                if (queued != null && error == null &&
                    pendingAskUser == null && pendingApproval == null
                ) {
                    queuedMessage = null
                    runCatching {
                        account?.scope?.let {
                            container.store.clearQueue(
                                it.connectionId,
                                it.accountId,
                                queued.conversationId ?: "queued",
                            )
                        }
                    }
                    composerText = queued.content
                    pendingAttachments = queued.attachments
                    send(queued.content)
                }
            }
        }
    }

    private fun sendDirect(prompt: String, autoSpeakDictationReply: Boolean = false) {
        val backend = backend ?: return
        val model = selectedModel ?: return
        val attachments = pendingAttachments
        pendingAttachments = emptyList()
        if (attachments.any { !it.isImage }) {
            pendingAttachments = attachments
            error = "Direct providers support image attachments only."
            return
        }
        val imageDataUrls = attachments.filter { it.isImage }.map { it.imageDataUrl() }
        val previous = messages.lastOrNull()?.id
        val user = ChatMessage(
            role = "user",
            content = prompt,
            parentId = previous,
            timestamp = System.currentTimeMillis() / 1_000,
            imageDataUrls = imageDataUrls,
        )
        val assistant = ChatMessage(
            role = "assistant",
            content = "",
            parentId = user.id,
            timestamp = user.timestamp,
            model = model.id,
            done = false,
        )
        messages = messages + user + assistant
        isStreaming = true
        error = null
        stopDictationSpeech()
        if (autoSpeakDictationReply) {
            beginDictationSpeech(assistant.id)
        }
        sendJob = viewModelScope.launch {
            try {
                val history = messages.dropLast(1)
                val provider = backend.toToolProvider()
                val servers = mcpServers.filter { it.enabled }.map { config ->
                    mcpServerDefinition(config)
                }
                if (provider != null && servers.isNotEmpty()) {
                    val loop = DirectMCPToolLoop(servers)
                    loop.run(
                        provider = provider,
                        model = model.id,
                        messages = history.map {
                            DirectToolMessage(
                                role = it.role,
                                content = it.content,
                                imageDataUrls = it.imageDataUrls,
                            )
                        },
                    ) { request ->
                        val deferred = CompletableDeferred<Boolean>()
                        pendingMCPConsent = request
                        mcpConsentDeferred = deferred
                        deferred.await()
                    }.collect { event ->
                        when (event) {
                            is MCPLoopEvent.Text -> appendAssistant(assistant.id, event.delta)
                            is MCPLoopEvent.Reasoning ->
                            appendReasoning(assistant.id, event.delta)
                            is MCPLoopEvent.AwaitingApproval -> {
                                stopDictationSpeech()
                                recordStatus(
                                    assistant.id,
                                    "Waiting for tool approval",
                                    action = "tool",
                                    done = false,
                                )
                            }
                            is MCPLoopEvent.ToolStarted -> recordStatus(
                                assistant.id,
                                "Running ${event.name}",
                                action = toolStatusAction(event.name),
                                done = false,
                            )
                            is MCPLoopEvent.ToolCompleted -> recordStatus(
                                assistant.id,
                                "Ran ${event.name}",
                                action = toolStatusAction(event.name),
                                done = true,
                            )
                            is MCPLoopEvent.ToolFailed -> recordStatus(
                                assistant.id,
                                "${event.name} failed",
                                action = toolStatusAction(event.name),
                                done = true,
                                error = true,
                            )
                            is MCPLoopEvent.Interrupted -> error = event.message
                            else -> Unit
                        }
                    }
                } else {
                    backend.streamChat(model.id, history).collect { event ->
                        when (event) {
                            is ChatStreamEvent.Text -> appendAssistant(assistant.id, event.text)
                            is ChatStreamEvent.Reasoning ->
                                appendReasoning(assistant.id, event.text)
                            is ChatStreamEvent.Sources -> applySources(assistant.id, event.payload)
                            is ChatStreamEvent.Status -> recordStatus(assistant.id, event.status)
                            ChatStreamEvent.Done -> Unit
                            is ChatStreamEvent.Interrupted -> error = event.message
                        }
                    }
                }
                messages = messages.map {
                    if (it.id == assistant.id) it.copy(done = true) else it
                }
                val scope = account?.scope
                if (scope != null) {
                    val conversationId = activeConversationId
                        ?: "local-${java.util.UUID.randomUUID()}".also {
                            activeConversationId = it
                        }
                    persistDirectConversation(
                        scope = scope,
                        conversationId = conversationId,
                        title = title(prompt),
                        modelId = model.id,
                        messages = messages,
                    )
                    attachments.forEachIndexed { index, attachment ->
                        persistAttachment(
                            scope = scope,
                            conversationId = conversationId,
                            messageId = user.id,
                            attachment = attachment,
                            ordinal = index,
                        )
                    }
                    persistDirectTurn(
                        scope = scope,
                        conversationId = conversationId,
                        assistantId = assistant.id,
                        userMessageId = user.id,
                        state = if (error == null) "completed" else "failed",
                        error = error,
                    )
                    conversations = loadStoredConversations()
                }
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            } finally {
                finishDictationSpeech(assistant.id)
                pendingMCPConsent = null
                mcpConsentDeferred = null
                finishActiveStatus(assistant.id, error != null)
                isStreaming = false
                sendJob = null
            }
        }
    }

    private fun ChatBackend?.toToolProvider(): ToolRoundProvider? = when (this) {
        is OpenAICompatibleClient -> OpenAIToolRoundProvider(this)
        is OllamaClient -> OllamaToolRoundProvider(this)
        else -> null
    }

    fun addAttachment(name: String, mimeType: String, bytes: ByteArray) {
        if (bytes.size > 25 * 1_024 * 1_024) {
            error = "Attachments must be 25 MB or smaller."
            return
        }
        pendingAttachments = pendingAttachments + ChatAttachment(
            name = name,
            mimeType = mimeType,
            bytes = bytes,
        )
    }

    fun removeAttachment(id: String) {
        pendingAttachments = pendingAttachments.filterNot { it.id == id }
    }

    fun selectAskOption(questionId: String, option: SocketAskUserOption) {
        askSelections = askSelections + (questionId to option)
        askOtherAnswers = askOtherAnswers - questionId
    }

    fun setAskOther(questionId: String, text: String) {
        askOtherAnswers = askOtherAnswers + (questionId to text)
        askSelections = askSelections - questionId
    }

    fun submitAskUser(cancelled: Boolean = false) {
        val prompt = pendingAskUser ?: return
        val socket = socket
        val client = client ?: return
        val acknowledgement = prompt.acknowledgementId
        val canAcknowledge = acknowledgement != null && socket != null
        val canResolve = prompt.messageId != null
            && prompt.callId != null
            && activeConversationId != null
        if (!canAcknowledge && !canResolve) return
        val answers = buildAskUserAnswers(
            prompt = prompt,
            selections = askSelections,
            others = askOtherAnswers,
            cancelled = cancelled,
        )
        pendingAskUser = null
        askSelections = emptyMap()
        askOtherAnswers = emptyMap()
        viewModelScope.launch {
            runCatching {
                if (canAcknowledge) {
                    client.answerSocketAskUser(socket!!, acknowledgement!!, answers)
                } else {
                    client.resolveAskUser(
                        chatId = activeConversationId!!,
                        messageId = prompt.messageId!!,
                        callId = prompt.callId!!,
                        answers = answers,
                        cancelled = cancelled,
                    )
                }
            }
        }
    }

    fun resolveApproval(approve: Boolean) {
        val approval = pendingApproval ?: return
        val client = client ?: return
        val chatId = activeConversationId ?: return
        val messageId = currentAssistantId ?: return
        pendingApproval = null
        viewModelScope.launch {
            runCatching {
                client.resolveToolCall(
                    chatId = chatId,
                    messageId = messageId,
                    callId = approval.callId,
                    approve = approve,
                )
            }
        }
    }

    fun stop() {
        stopDictationSpeech()
        resolveMCPConsent(false)
        val client = client
        val chatId = activeConversationId
        if (client != null && chatId != null) {
            viewModelScope.launch {
                runCatching { client.stopChatTask(chatId) }
            }
        }
        socket?.close()
        socket = null
        sendJob?.cancel()
        sendJob = null
        isStreaming = false
    }

    fun startNewChat() {
        activeConversationId?.let { markConversationRead(it) }
        stopDictationSpeech()
        stopVoiceSession()
        stop()
        chatScrollRequest = null
        activeConversationId = null
        messages = emptyList()
        composerText = ""
        pendingAttachments = emptyList()
        pendingAskUser = null
        pendingApproval = null
        showConversationList = false
        error = null
        selectedToolIds = defaultToolIds
        composerFolderId = null
        webSearchEnabled = webSearchByDefault && webSearchAvailable
        defaultModel?.let { selectedModel = it }
        composerFocusPending = true
    }

    /** Marks the pending blank-chat composer focus as handled. */
    fun consumeComposerFocus() {
        composerFocusPending = false
    }

    fun openConversationList() {
        showConversationList = true
        val resolved = client
        viewModelScope.launch {
            if (resolved == null) {
                conversations = loadStoredConversations()
                conversationPage = 0
                hasMoreConversations = false
                return@launch
            }
            isLoadingConversations = true
            try {
                val loaded = resolved.listConversations(page = 1)
                conversations = loaded
                conversationPage = 1
                hasMoreConversations = loaded.size >= 60
                isLoadingMoreConversations = false
                firstPageConversationIds = loaded.map { it.id }.toSet()
                lastConversationRefreshAt = System.currentTimeMillis()
                persistConversationSummaries(loaded)
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            } finally {
                isLoadingConversations = false
            }
        }
    }

    /**
     * Picks up chats created, renamed or archived on another device without
     * clearing the list's error or collapsing loaded pages. Called when the
     * app resumes and while the conversation pane is on screen; the throttle
     * makes those triggers share one request.
     */
    fun refreshConversationsQuietly() {
        val resolved = client ?: return
        if (isLoadingConversations ||
            isLoadingMoreConversations ||
            isRefreshingConversationsQuietly
        ) {
            return
        }
        val now = System.currentTimeMillis()
        if (now - lastConversationRefreshAt < automaticConversationRefreshMs) return
        lastConversationRefreshAt = now
        isRefreshingConversationsQuietly = true
        viewModelScope.launch {
            try {
                val loaded = resolved.listConversations(page = 1)
                val loadedIds = loaded.map { it.id }.toSet()
                val removed = firstPageConversationIds - loadedIds
                val remaining = conversations.filterNot { it.id in removed }
                val known = remaining.map { it.id }.toSet()
                conversations = (loaded + remaining.filterNot { it.id in known })
                    .sortedByDescending { it.updatedAt }
                firstPageConversationIds = loadedIds
                persistConversationSummaries(conversations)
                val active = activeConversationId
                if (active != null && active in removed) {
                    activeConversationId = null
                    messages = emptyList()
                    composerFocusPending = true
                }
            } catch (failure: CancellationException) {
                throw failure
            } catch (_: Exception) {
                // Quiet: a later poll or an explicit refresh retries.
            } finally {
                isRefreshingConversationsQuietly = false
            }
        }
    }

    /**
     * Opening the model picker asks for this so models added to the server
     * after launch appear without restarting the app. Quiet: failures keep
     * the current list and a later open retries.
     */
    fun refreshModelsQuietly() {
        val resolved = backend ?: return
        if (isRefreshingModelsQuietly) return
        val now = System.currentTimeMillis()
        if (now - lastModelRefreshAt < automaticModelRefreshMs) return
        lastModelRefreshAt = now
        isRefreshingModelsQuietly = true
        viewModelScope.launch {
            try {
                val loaded = resolved.listModels()
                applyModels(loaded)
            } catch (failure: CancellationException) {
                throw failure
            } catch (_: Exception) {
                // Quiet: keep the current list and retry on a later open.
            } finally {
                isRefreshingModelsQuietly = false
            }
        }
    }

    fun loadMoreConversations() {
        val resolved = client ?: return
        if (isLoadingConversations || isLoadingMoreConversations || !hasMoreConversations) return
        isLoadingMoreConversations = true
        viewModelScope.launch {
            try {
                val next = conversationPage + 1
                val loaded = resolved.listConversations(page = next)
                val known = conversations.map { it.id }.toSet()
                conversations = conversations + loaded.filterNot { it.id in known }
                conversationPage = next
                hasMoreConversations = loaded.size >= 60
                persistConversationSummaries(conversations)
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            } finally {
                isLoadingMoreConversations = false
            }
        }
    }

    fun openArchived() {
        showArchived = true
        loadArchived()
    }

    fun closeArchived() {
        showArchived = false
    }

    fun loadArchived() {
        val resolved = client ?: return
        isLoadingArchived = true
        viewModelScope.launch {
            try {
                archivedConversations = resolved.listArchivedConversations()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            } finally {
                isLoadingArchived = false
            }
        }
    }

    fun unarchiveConversation(conversation: ConversationSummary) {
        val resolved = client ?: return
        viewModelScope.launch {
            try {
                resolved.toggleArchived(conversation.id)
                archivedConversations = archivedConversations.filterNot { it.id == conversation.id }
                openConversationList()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun showConversationInfo(conversation: ConversationSummary) {
        conversationInfo = conversation
        conversationInfoMessageCount =
            if (conversation.id == activeConversationId) messages.size else null
        val resolved = client ?: return
        viewModelScope.launch {
            val count = try {
                resolved.loadChat(conversation.id).messages.size
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                Log.w("NuiChat", "loadConversationInfo failed", failure)
                null
            }
            if (conversationInfo?.id == conversation.id) {
                conversationInfoMessageCount = count
            }
        }
    }

    fun dismissConversationInfo() {
        conversationInfo = null
        conversationInfoMessageCount = null
    }

    fun closeConversationList() {
        showConversationList = false
    }

    fun openConversation(id: String) {
        chatScrollRequest = null
        stopDictationSpeech()
        activeConversationId?.let { previous ->
            if (previous != id) markConversationRead(previous)
        }
        composerFolderId = conversations.firstOrNull { it.id == id }?.folderId
        selectedToolIds = emptySet()
        val resolved = client
        if (resolved == null) {
            stop()
            viewModelScope.launch {
                val stored = loadStoredDirectMessages(id)
                if (stored.isNotEmpty()) {
                    activeConversationId = id
                    messages = stored
                    showConversationList = false
                    showFolders = false
                    activeFolder = null
                    loadStoredQueue()
                }
            }
            return
        }
        stop()
        isLoadingConversation = true
        error = null
        viewModelScope.launch {
            try {
                val snapshot = resolved.loadChat(id)
                activeConversationId = snapshot.conversationId
                markConversationRead(snapshot.conversationId)
                messages = snapshot.messages
                showConversationList = false
                showFolders = false
                activeFolder = null
                loadStoredQueue()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                Log.w("NuiChat", "openConversation failed", failure)
                error = userMessage(failure)
            } finally {
                isLoadingConversation = false
            }
        }
    }

    fun renameConversation(id: String, title: String) {
        val resolved = client ?: return
        viewModelScope.launch {
            try {
                resolved.renameConversation(id, title)
                refreshConversationList()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun clearAllConversationHistory() {
        val resolved = client ?: return
        viewModelScope.launch {
            try {
                while (true) {
                    val loaded = resolved.listConversations(1)
                    if (loaded.isEmpty()) break
                    loaded.forEach { conversation ->
                        runCatching { resolved.deleteConversation(conversation.id) }
                    }
                    if (loaded.size < 60) break
                }
                conversations = emptyList()
                archivedConversations = emptyList()
                firstPageConversationIds = emptySet()
                lastConversationRefreshAt = 0L
                conversationPage = 0
                hasMoreConversations = false
                startNewChat()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun deleteConversation(id: String) {        val resolved = client ?: return
        viewModelScope.launch {
            try {
                resolved.deleteConversation(id)
                if (activeConversationId == id) {
                    activeConversationId = null
                    messages = emptyList()
                    composerFocusPending = true
                }
                conversations = resolved.listConversations()
                firstPageConversationIds = conversations.map { it.id }.toSet()
                lastConversationRefreshAt = System.currentTimeMillis()
                persistConversationSummaries(conversations)
                account?.scope?.let { scope ->
                    container.store.deleteConversation(
                        scope.connectionId,
                        scope.accountId,
                        id,
                    )
                }
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    private suspend fun refreshConversationList() {
        val resolved = client ?: return
        val loaded = resolved.listConversations()
        conversations = loaded
        firstPageConversationIds = loaded.map { it.id }.toSet()
        lastConversationRefreshAt = System.currentTimeMillis()
        persistConversationSummaries(loaded)
    }

    // MARK: conversation list live sync

    private fun startConversationListSocket() {
        stopConversationListSocket()
        val webUI = client ?: return
        conversationListSocketJob = viewModelScope.launch {
            var hasConnected = false
            while (isActive && client === webUI) {
                val socket = runCatching { webUI.createEventSocket() }.getOrNull() ?: return@launch
                conversationListSocket = socket
                try {
                    socket.connect()
                    if (!isActive || client !== webUI) {
                        socket.close()
                        return@launch
                    }
                    conversationListSocketConnected = true
                    flushPendingConversationReads(socket)
                    if (hasConnected) scheduleConversationRefreshFromSocket() else hasConnected = true
                    socket.events
                        .takeWhile { it !is SocketIOEvent.Disconnected }
                        .collect { event ->
                            if (event is SocketIOEvent.Event &&
                                (event.name == "events" || event.name == "chat-events")
                            ) {
                                handleConversationListSocketEvent(event.payload)
                            }
                        }
                } catch (failure: CancellationException) {
                    socket.close()
                    throw failure
                } catch (failure: NuiError.Unauthenticated) {
                    if (conversationListSocket === socket) {
                        conversationListSocket = null
                        conversationListSocketConnected = false
                    }
                    socket.close()
                    return@launch
                } catch (failure: NuiError.PermissionDenied) {
                    if (conversationListSocket === socket) {
                        conversationListSocket = null
                        conversationListSocketConnected = false
                    }
                    socket.close()
                    return@launch
                } catch (failure: Exception) {
                    Log.w("NuiChat", "conversation list socket failed", failure)
                }
                if (conversationListSocket === socket) {
                    conversationListSocket = null
                    conversationListSocketConnected = false
                }
                socket.close()
                if (!isActive || client !== webUI) break
                delay(3_000)
            }
        }
    }

    private fun stopConversationListSocket() {
        conversationListSocketJob?.cancel()
        conversationListSocketJob = null
        conversationListRefreshJob?.cancel()
        conversationListRefreshJob = null
        conversationListSocket?.close()
        conversationListSocket = null
        conversationListSocketConnected = false
        pendingConversationReadIds.clear()
    }

    private suspend fun flushPendingConversationReads(socket: SocketIOClient) {
        val ids = pendingConversationReadIds.toList()
        for (id in ids) {
            val sent = runCatching { socket.sendConversationRead(id) }.isSuccess
            if (!sent) return
            if (conversationListSocket === socket) pendingConversationReadIds.remove(id)
        }
    }

    /**
     * Marks a conversation read locally and emits the Socket.IO read event the
     * website uses. Queued ids flush when the account events socket reconnects.
     */
    fun markConversationRead(id: String) {
        if (client == null || id.isEmpty()) return
        val now = System.currentTimeMillis() / 1_000
        val target = maxOf(now, conversations.firstOrNull { it.id == id }?.updatedAt ?: 0L)
        if (conversations.any { it.id == id && (it.lastReadAt ?: 0L) < target }) {
            conversations = conversations.map { conversation ->
                if (conversation.id == id && (conversation.lastReadAt ?: 0L) < target) {
                    conversation.copy(lastReadAt = target)
                } else {
                    conversation
                }
            }
        }
        if (folderConversations.any { it.id == id && (it.lastReadAt ?: 0L) < target }) {
            folderConversations = folderConversations.map { conversation ->
                if (conversation.id == id && (conversation.lastReadAt ?: 0L) < target) {
                    conversation.copy(lastReadAt = target)
                } else {
                    conversation
                }
            }
        }
        pendingConversationReadIds.add(id)
        val socket = conversationListSocket
        if (socket != null && conversationListSocketConnected) {
            viewModelScope.launch {
                val sent = runCatching { socket.sendConversationRead(id) }.isSuccess
                if (sent && conversationListSocket === socket) {
                    pendingConversationReadIds.remove(id)
                }
            }
        }
    }

    private fun handleConversationListSocketEvent(payload: JsonElement) {
        when (val event = parseConversationListSocketEvent(payload)) {
            is ConversationListSocketEvent.ChatActive -> {
                val chatId = event.chatId
                if (chatId != null) {
                    applyConversationActive(chatId, event.active)
                }
                if (event.active && chatId != null &&
                    conversations.none { it.id == chatId }
                ) {
                    scheduleConversationRefreshFromSocket()
                }
                if (!event.active && chatId != null && chatId == activeConversationId) {
                    markConversationRead(chatId)
                }
            }
            is ConversationListSocketEvent.ChatList -> {
                if (event.folderUnreadCounts.isNotEmpty()) {
                    applyFolderUnreadCounts(event.folderUnreadCounts)
                }
                val chatId = event.chatId
                val lastReadAt = event.lastReadAt
                if (chatId != null && lastReadAt != null) {
                    applyConversationReadAt(chatId, lastReadAt)
                } else {
                    scheduleConversationRefreshFromSocket()
                }
            }
            null -> Unit
        }
    }

    private fun applyConversationActive(chatId: String, active: Boolean) {
        if (conversations.any { it.id == chatId && it.active != active }) {
            conversations = conversations.map {
                if (it.id == chatId) it.copy(active = active) else it
            }
        }
        if (folderConversations.any { it.id == chatId && it.active != active }) {
            folderConversations = folderConversations.map {
                if (it.id == chatId) it.copy(active = active) else it
            }
        }
    }

    private fun applyConversationReadAt(chatId: String, lastReadAt: Long) {
        if (conversations.any { it.id == chatId && it.lastReadAt != lastReadAt }) {
            conversations = conversations.map {
                if (it.id == chatId) it.copy(lastReadAt = lastReadAt) else it
            }
        }
        if (folderConversations.any { it.id == chatId && it.lastReadAt != lastReadAt }) {
            folderConversations = folderConversations.map {
                if (it.id == chatId) it.copy(lastReadAt = lastReadAt) else it
            }
        }
    }

    private fun applyFolderUnreadCounts(counts: Map<String, Int>) {
        if (folders.isEmpty() || counts.isEmpty()) return
        if (folders.any { folder ->
                counts[folder.id]?.let { it != folder.unreadCount } == true
            }
        ) {
            folders = folders.map { folder ->
                counts[folder.id]?.let { folder.copy(unreadCount = it) } ?: folder
            }
            activeFolder = activeFolder?.let { current ->
                counts[current.id]?.let { current.copy(unreadCount = it) } ?: current
            }
        }
    }

    private fun scheduleConversationRefreshFromSocket() {
        if (client == null) return
        conversationListRefreshJob?.cancel()
        conversationListRefreshJob = viewModelScope.launch {
            delay(250)
            refreshConversationsFromSocketNow()
        }
    }

    private suspend fun refreshConversationsFromSocketNow() {
        val resolved = client ?: return
        if (isLoadingConversations || isLoadingMoreConversations) {
            delay(300)
        }
        if (isLoadingConversations || isLoadingMoreConversations) return
        try {
            val loaded = resolved.listConversations(page = 1)
            val loadedIds = loaded.map { it.id }.toSet()
            val removed = firstPageConversationIds - loadedIds
            val remaining = conversations.filterNot { it.id in removed }
            val known = remaining.map { it.id }.toSet()
            conversations = (loaded + remaining.filterNot { it.id in known })
                .sortedByDescending { it.updatedAt }
            firstPageConversationIds = loadedIds
            lastConversationRefreshAt = System.currentTimeMillis()
            persistConversationSummaries(conversations)
            val active = activeConversationId
            if (active != null && active in removed) {
                activeConversationId = null
                messages = emptyList()
                composerFocusPending = true
            }
        } catch (failure: CancellationException) {
            throw failure
        } catch (_: Exception) {
            // Quiet: a later refresh retries.
        }
        if (folders.isNotEmpty()) {
            runCatching { resolved.listFolders() }.getOrNull()?.let { loaded ->
                folders = loaded
                activeFolder = activeFolder?.let { current ->
                    loaded.firstOrNull { it.id == current.id } ?: current
                }
            }
        }
    }

    fun togglePinned(conversation: ConversationSummary) {
        val resolved = client ?: return
        error = null
        viewModelScope.launch {
            try {
                resolved.setPinned(conversation.id, !conversation.pinned)
                refreshConversationList()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                Log.w("NuiChat", "togglePinned failed", failure)
                error = userMessage(failure)
            }
        }
    }

    fun cloneConversation(conversation: ConversationSummary) {
        val resolved = client ?: return
        error = null
        viewModelScope.launch {
            try {
                resolved.cloneConversation(conversation.id)
                refreshConversationList()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                Log.w("NuiChat", "cloneConversation failed", failure)
                error = userMessage(failure)
            }
        }
    }

    fun archiveConversation(conversation: ConversationSummary) {
        val resolved = client ?: return
        error = null
        viewModelScope.launch {
            try {
                resolved.toggleArchived(conversation.id)
                if (activeConversationId == conversation.id) {
                    startNewChat()
                }
                refreshConversationList()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                Log.w("NuiChat", "archiveConversation failed", failure)
                error = userMessage(failure)
            }
        }
    }

    fun shareConversation(conversation: ConversationSummary, onReady: (String) -> Unit) {
        val resolved = client ?: return
        error = null
        viewModelScope.launch {
            try {
                onReady(resolved.shareConversation(conversation.id))
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                Log.w("NuiChat", "shareConversation failed", failure)
                error = userMessage(failure)
            }
        }
    }

    fun exportConversation(conversation: ConversationSummary, onReady: (File?) -> Unit) {
        val resolved = client ?: return
        error = null
        viewModelScope.launch {
            try {
                val json = resolved.exportConversation(conversation.id)
                val directory = File(container.appContext.cacheDir, "exports").apply { mkdirs() }
                val safeName = conversation.title
                    .ifBlank { "chat" }
                    .replace(Regex("[/\\\\?%*:|\"<>]"), "_")
                    .take(80)
                val file = File(directory, "$safeName.json")
                file.writeText(json)
                onReady(file)
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                Log.w("NuiChat", "exportConversation failed", failure)
                error = userMessage(failure)
                onReady(null)
            }
        }
    }

    fun retryLastTurn() {
        retryLastTurn(null)
    }

    fun retryLastTurn(modelId: String?) {
        if (isStreaming || pendingAskUser != null || pendingApproval != null) return
        val assistant = messages.lastOrNull { it.role == "assistant" } ?: return
        val range = ChatTurnPolicy.retryRange(messages, assistant.id) ?: return
        val user = messages[range.first]
        if (modelId != null) {
            models.firstOrNull { it.id == modelId }?.let { selectedModel = it }
        }
        messages = messages.take(range.first)
        composerText = ""
        pendingAttachments = emptyList()
        error = null
        send(user.content)
    }

    fun openNotes() {
        showNotes = true
        editingNote = null
        loadNotes()
    }

    fun closeNotes() {
        flushNoteDraft()
        noteAutosave.cancel()
        noteSyncJob?.cancel()
        noteSyncJob = null
        isNoteSaving = false
        showNotes = false
        editingNote = null
        noteStatus = ""
    }

    fun loadNotes() {
        val resolved = client ?: return
        viewModelScope.launch {
            isLoadingNotes = true
            try {
                notes = resolved.listNotes()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            } finally {
                isLoadingNotes = false
            }
        }
    }

    /** New notes are seeded as "Untitled" by Open WebUI; present a clean
     *  title field until the user (or server) supplies a real title. */
    private fun editableNoteTitle(title: String, markdown: String): String =
        if (title == "Untitled" && markdown.isBlank()) "" else title

    fun openNote(id: String) {
        val resolved = client ?: return
        if (editingNote?.id == id) return
        flushNoteDraft()
        noteAutosave.cancel()
        noteDirty = false
        isNoteSaving = false
        startNoteSync(id)
        viewModelScope.launch {
            try {
                val loaded = resolved.note(id)
                editingNote = loaded
                noteTitle = editableNoteTitle(loaded.title, loaded.markdown)
                noteMarkdown = loaded.markdown
                noteStatus = "Saved"
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    private fun startNoteSync(id: String) {
        noteSyncJob?.cancel()
        noteSyncJob = viewModelScope.launch {
            while (true) {
                delay(5_000)
                val resolved = client ?: return@launch
                if (noteDirty || isNoteSaving) continue
                val current = editingNote ?: continue
                if (editingNote?.id != id) return@launch
                val remote = runCatching { resolved.note(id) }.getOrNull() ?: continue
                if (remote.updatedAt != current.updatedAt) {
                    editingNote = remote
                    noteTitle = editableNoteTitle(remote.title, remote.markdown)
                    noteMarkdown = remote.markdown
                    noteStatus = "Updated elsewhere"
                }
            }
        }
    }

    fun createNote() {
        val resolved = client ?: return
        noteAutosave.cancel()
        noteDirty = false
        noteSyncJob?.cancel()
        viewModelScope.launch {
            try {
                val created = resolved.createNote()
                notes = listOf(created) + notes
                editingNote = created
                noteTitle = editableNoteTitle(created.title, created.markdown)
                noteMarkdown = created.markdown
                noteStatus = "Saved"
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun updateNoteDraft(title: String, markdown: String) {
        val current = editingNote ?: return
        noteTitle = title
        noteMarkdown = markdown
        noteStatus = "Saving…"
        isNoteSaving = true
        noteDirty = true
        noteAutosave.schedule(NoteDraft(current.id, title, markdown))
    }

    fun toggleNotePin() {
        editingNote?.id?.let(::toggleNotePin)
    }

    fun toggleNotePin(id: String) {
        val resolved = client ?: return
        viewModelScope.launch {
            try {
                val updated = resolved.toggleNotePin(id)
                notes = notes.map { if (it.id == updated.id) updated else it }
                if (editingNote?.id == updated.id) {
                    editingNote = updated
                }
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun deleteNote() {
        editingNote?.id?.let(::deleteNote)
    }

    fun deleteNote(id: String) {
        val resolved = client ?: return
        deletedNoteIds.add(id)
        if (editingNote?.id == id) {
            noteAutosave.cancel()
            noteDirty = false
            isNoteSaving = false
        }
        viewModelScope.launch {
            try {
                resolved.deleteNote(id)
                notes = notes.filterNot { it.id == id }
                if (editingNote?.id == id) {
                    editingNote = null
                    noteStatus = ""
                    showNotes = true
                }
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun backToNotes() {
        flushNoteDraft()
        noteAutosave.cancel()
        noteSyncJob?.cancel()
        noteSyncJob = null
        isNoteSaving = false
        editingNote = null
        noteStatus = ""
        loadNotes()
    }

    /** Persist a draft that is still inside the debounce window. */
    private fun flushNoteDraft() {
        val current = editingNote ?: return
        if (!noteDirty) return
        if (current.id in deletedNoteIds) return
        val draft = NoteDraft(current.id, noteTitle, noteMarkdown)
        noteAutosave.cancel()
        noteDirty = false
        viewModelScope.launch {
            persistNoteDraft(draft)
        }
    }

    private suspend fun persistNoteDraft(draft: NoteDraft) {
        val resolved = client ?: return
        try {
            val updated = resolved.updateNote(draft.id, draft.title, draft.markdown)
            if (draft.id in deletedNoteIds) return
            notes = notes.map { if (it.id == updated.id) updated else it }
            if (editingNote?.id == draft.id) {
                editingNote = updated
                noteStatus = "Saved"
            }
            if (noteTitle == updated.title && noteMarkdown == updated.markdown) {
                noteDirty = false
            }
        } catch (failure: CancellationException) {
            throw failure
        } catch (failure: Exception) {
            if (editingNote?.id == draft.id) {
                noteStatus = "Save failed"
                error = userMessage(failure)
            }
        } finally {
            isNoteSaving = false
        }
    }

    fun openAutomationEditor(automation: Automation?) {
        automationEditorTarget = automation
        showAutomationEditor = true
        loadChannelsIfNeeded()
        if (folders.isEmpty()) loadFolders()
    }

    fun closeAutomationEditor() {
        showAutomationEditor = false
        automationEditorTarget = null
    }

    fun openAutomations() {
        showAutomations = true
        editingAutomation = null
        loadAutomations()
    }

    fun closeAutomations() {
        showAutomations = false
        editingAutomation = null
        automationRuns = emptyList()
    }

    fun loadAutomations(
        query: String = "",
        status: String? = null,
        page: Int = 1,
        append: Boolean = false,
    ) {
        val resolved = client ?: return
        val requestId = ++automationRequestId
        if (!append) {
            automationQuery = query
            automationStatus = status
        }
        if (append) {
            isLoadingMoreAutomations = true
        } else {
            isLoadingAutomations = true
        }
        viewModelScope.launch {
            try {
                val response = resolved.listAutomations(
                    query = query.takeIf { it.isNotBlank() },
                    status = status,
                    page = page,
                )
                if (requestId != automationRequestId) return@launch
                val items = response.items.sortedByDescending { it.updatedAt }
                automations = if (append) {
                    val existing = automations.map { it.id }.toSet()
                    automations + items.filterNot { it.id in existing }
                } else {
                    items
                }
                automationsTotal = response.total
                automationsPage = page
                canLoadMoreAutomations = when {
                    response.total > 0 -> automations.size < response.total
                    else -> items.size >= 30 && items.isNotEmpty()
                }
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                if (requestId == automationRequestId) {
                    error = userMessage(failure)
                }
            } finally {
                if (requestId == automationRequestId) {
                    isLoadingAutomations = false
                    isLoadingMoreAutomations = false
                }
            }
        }
    }

    fun searchAutomations(query: String) {
        automationQuery = query
        automationSearchJob?.cancel()
        automationSearchJob = viewModelScope.launch {
            delay(300)
            loadAutomations(
                query = query,
                status = automationStatus,
                page = 1,
            )
        }
    }

    fun filterAutomations(status: String?) {
        automationSearchJob?.cancel()
        loadAutomations(
            query = automationQuery,
            status = status,
            page = 1,
        )
    }

    fun loadMoreAutomations() {
        if (!canLoadMoreAutomations || isLoadingMoreAutomations) return
        loadAutomations(
            query = automationQuery,
            status = automationStatus,
            page = automationsPage + 1,
            append = true,
        )
    }

    fun createAutomation(
        name: String,
        prompt: String,
        rrule: String,
        modelId: String = selectedModel?.id ?: "",
        folderId: String? = null,
        target: AutomationTarget? = null,
        onComplete: ((Boolean) -> Unit)? = null,
    ) {
        val resolved = client
        if (resolved == null || modelId.isBlank()) {
            onComplete?.invoke(false)
            return
        }
        viewModelScope.launch {
            try {
                val created = resolved.createAutomation(
                    name = name,
                    prompt = prompt,
                    modelId = modelId,
                    rrule = rrule,
                    folderId = folderId,
                    target = target,
                )
                automations = listOf(created) + automations
                automationsTotal += 1
                canLoadMoreAutomations = automations.size < automationsTotal
                loadChannelsIfNeeded()
                onComplete?.invoke(true)
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
                onComplete?.invoke(false)
            }
        }
    }

    fun updateAutomation(
        id: String,
        name: String,
        prompt: String,
        rrule: String,
        modelId: String,
        folderId: String?,
        target: AutomationTarget?,
        onComplete: ((Boolean) -> Unit)? = null,
    ) {
        val resolved = client
        if (resolved == null) {
            onComplete?.invoke(false)
            return
        }
        viewModelScope.launch {
            try {
                val updated = resolved.updateAutomation(
                    id = id,
                    name = name,
                    prompt = prompt,
                    modelId = modelId,
                    rrule = rrule,
                    folderId = folderId,
                    target = target,
                )
                editingAutomation = updated
                automations = automations.map { if (it.id == updated.id) updated else it }
                onComplete?.invoke(true)
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
                onComplete?.invoke(false)
            }
        }
    }

    fun duplicateAutomation(automation: Automation) {
        val resolved = client ?: return
        viewModelScope.launch {
            try {
                val copy = resolved.createAutomation(
                    name = "${automation.name} Copy",
                    prompt = automation.data.prompt,
                    modelId = automation.data.modelId,
                    rrule = automation.data.rrule,
                    folderId = automation.folderId,
                    target = automation.data.target,
                )
                val paused = runCatching { resolved.toggleAutomation(copy.id) }.getOrDefault(copy)
                automations = listOf(paused) + automations
                automationsTotal += 1
                canLoadMoreAutomations = automations.size < automationsTotal
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    private var channelsLoaded = false

    fun loadChannelsIfNeeded() {
        if (channelsLoaded) return
        loadChannels()
    }

    fun loadChannels() {
        val resolved = client ?: return
        channelsLoaded = true
        viewModelScope.launch {
            channels = runCatching { resolved.listChannels() }.getOrDefault(emptyList())
        }
    }

    fun openAutomation(id: String) {
        val resolved = client ?: return
        viewModelScope.launch {
            try {
                val loaded = resolved.automation(id)
                editingAutomation = loaded
                automationRuns = resolved.automationRuns(id)
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun runAutomationById(id: String) {
        val resolved = client ?: return
        viewModelScope.launch {
            runCatching {
                val updated = resolved.runAutomation(id)
                automations = automations.map { if (it.id == updated.id) updated else it }
                if (editingAutomation?.id == updated.id) {
                    editingAutomation = updated
                    automationRuns = resolved.automationRuns(id)
                }
            }.onFailure { error = userMessage(it) }
        }
    }

    fun toggleAutomationById(id: String) {
        val resolved = client ?: return
        viewModelScope.launch {
            runCatching {
                val updated = resolved.toggleAutomation(id)
                automations = automations.map { if (it.id == updated.id) updated else it }
                if (editingAutomation?.id == updated.id) editingAutomation = updated
            }.onFailure { error = userMessage(it) }
        }
    }

    fun runAutomation() {        val resolved = client ?: return
        val current = editingAutomation ?: return
        viewModelScope.launch {
            try {
                val updated = resolved.runAutomation(current.id)
                editingAutomation = updated
                automations = automations.map { if (it.id == updated.id) updated else it }
                automationRuns = resolved.automationRuns(current.id)
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun toggleAutomation() {
        val resolved = client ?: return
        val current = editingAutomation ?: return
        viewModelScope.launch {
            try {
                val updated = resolved.toggleAutomation(current.id)
                editingAutomation = updated
                automations = automations.map { if (it.id == updated.id) updated else it }
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun deleteAutomation() {
        val resolved = client ?: return
        val current = editingAutomation ?: return
        viewModelScope.launch {
            try {
                resolved.deleteAutomation(current.id)
                automations = automations.filterNot { it.id == current.id }
                automationsTotal = maxOf(0, automationsTotal - 1)
                canLoadMoreAutomations = automations.size < automationsTotal
                editingAutomation = null
                automationRuns = emptyList()
                showAutomations = true
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun backToAutomations() {
        editingAutomation = null
        automationRuns = emptyList()
        loadAutomations()
    }

    fun openFolders() {
        showFolders = true
        showConversationList = false
        activeFolder = null
        loadFolders()
    }

    fun closeFolders() {
        showFolders = false
        activeFolder = null
    }

    fun loadFolders() {
        val resolved = client ?: return
        isLoadingFolders = true
        viewModelScope.launch {
            try {
                folders = resolved.listFolders()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            } finally {
                isLoadingFolders = false
            }
        }
    }

    fun createFolder(name: String) {
        val resolved = client ?: return
        viewModelScope.launch {
            try {
                val created = resolved.createFolder(name)
                folders = (folders + created).sortedBy { it.name.lowercase() }
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun renameFolder(id: String, name: String) {
        val resolved = client ?: return
        viewModelScope.launch {
            try {
                val existing = folders.firstOrNull { it.id == id }
                val updated = resolved.renameFolder(id, name)
                    .let { if (existing != null) it.copy(unreadCount = existing.unreadCount) else it }
                folders = folders
                    .map { if (it.id == updated.id) updated else it }
                    .sortedBy { it.name.lowercase() }
                if (activeFolder?.id == updated.id) activeFolder = updated
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun updateFolder(
        id: String,
        name: String,
        systemPrompt: String?,
        files: JsonArray?,
    ) {
        val resolved = client ?: return
        viewModelScope.launch {
            try {
                if (name.isNotBlank() && name != folders.firstOrNull { it.id == id }?.name) {
                    resolved.renameFolder(id, name)
                }
                val existing = folders.firstOrNull { it.id == id }
                val updated = resolved.updateFolderData(id, systemPrompt, files)
                    .let { if (existing != null) it.copy(unreadCount = existing.unreadCount) else it }
                folders = folders
                    .map { if (it.id == updated.id) updated else it }
                    .sortedBy { it.name.lowercase() }
                if (activeFolder?.id == updated.id) activeFolder = updated
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun downloadAttachment(fileId: String, onResult: (ByteArray?) -> Unit) {
        val resolved = client ?: return
        viewModelScope.launch {
            try {
                onResult(resolved.downloadFile(fileId))
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
                onResult(null)
            }
        }
    }

    /**
     * Fetches an attachment for an inline transcript preview. Failures are
     * silent so a missing thumbnail does not interrupt a chat that otherwise
     * loaded fine.
     */
    suspend fun fetchAttachmentBytes(fileId: String): ByteArray? {
        attachmentBytesCache.get(fileId)?.let { return it }
        val resolved = client ?: return null
        val bytes = try {
            resolved.downloadFile(fileId)
        } catch (failure: CancellationException) {
            throw failure
        } catch (failure: Exception) {
            null
        } ?: return null
        attachmentBytesCache.put(fileId, bytes)
        return bytes
    }

    fun uploadFolderFile(        name: String,
        mimeType: String,
        bytes: ByteArray,
        onResult: (JsonObject?) -> Unit,
    ) {
        val resolved = client ?: return
        viewModelScope.launch {
            try {
                val attachment = ChatAttachment(name = name, mimeType = mimeType, bytes = bytes)
                val serverId = resolved.uploadFile(attachment)
                if (!mimeType.startsWith("image/")) {
                    resolved.waitForFileProcessing(serverId)
                }
                onResult(
                    buildJsonObject {
                        put("id", serverId)
                        put("name", name)
                        put("size", bytes.size)
                        put("type", if (mimeType.startsWith("image/")) "image" else "file")
                        put("content_type", mimeType)
                    },
                )
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
                onResult(null)
            }
        }
    }

    fun deleteFolder(id: String) {        val resolved = client ?: return
        viewModelScope.launch {
            try {
                resolved.deleteFolder(id)
                folders = folders.filterNot { it.id == id }
                if (activeFolder?.id == id) {
                    activeFolder = null
                    folderConversations = emptyList()
                }
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun openFolder(folder: Folder) {
        val resolved = client ?: return
        activeFolder = folder
        viewModelScope.launch {
            try {
                folderConversations = resolved.conversationsInFolder(folder.id)
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
            try {
                val response = resolved.listAutomations(folderId = folder.id)
                val merged = automations.associateBy { it.id }.toMutableMap()
                response.items.forEach { merged[it.id] = it }
                automations = merged.values.sortedByDescending { it.updatedAt }
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                Log.w("NuiChat", "loadFolderAutomations failed", failure)
            }
        }
    }

    fun closeFolderDetail() {
        activeFolder = null
        folderConversations = emptyList()
        loadFolders()
    }

    fun assignConversation(id: String, folderId: String?) {
        val resolved = client ?: return
        viewModelScope.launch {
            try {
                resolved.assignChat(id, folderId)
                if (id == activeConversationId) composerFolderId = folderId
                conversations = resolved.listConversations()
                persistConversationSummaries(conversations)
                activeFolder?.let { folder ->
                    folderConversations = resolved.conversationsInFolder(folder.id)
                }
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    data class RealtimeSession(
        val channel: RealtimeChannel,
        val sink: RealtimeChatSink,
        val turnRunner: RealtimeAssistantTurn,
        val decisions: RealtimeDecisionHost,
        val modelId: String,
    )

    fun importLegacyMigration(text: String) {
        legacyMigrationSummary = try {
            migration.summary(migration.import(text))
        } catch (error: Exception) {
            error.message ?: "The legacy import could not be completed."
        }
    }

    fun loadServerVoices() {
        val resolved = client ?: return
        isLoadingServerVoices = true
        viewModelScope.launch {
            try {
                serverVoices = resolved.listServerVoices()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            } finally {
                isLoadingServerVoices = false
            }
        }
    }

    val autoSpeakDictationReplies: Boolean
        get() = voicePreferences.autoSpeakDictationReplies

    fun setAutoSpeakDictationReplies(enabled: Boolean) {
        updateVoicePreferences { it.copy(autoSpeakDictationReplies = enabled) }
    }

    /** Stops streaming dictation auto-speak if it owns the active player. */
    fun stopDictationSpeech() {
        val turn = dictationSpeechTurn ?: return
        dictationSpeechTurn = null
        val voice = voiceControllerInstance
        if (voice?.speakingMessageId == turn.messageId) {
            voice.stopSpeaking()
        }
    }

    /** Barge-in from the composer mic: stop dictation speech (and any still
     *  streaming assistant turn) before capture begins. */
    fun interruptDictationSpeechForInput() {
        if (dictationSpeechTurn == null) return
        stopDictationSpeech()
        if (isStreaming) stop()
    }

    private fun beginDictationSpeech(messageId: String) {
        stopDictationSpeech()
        dictationSpeechTurn = DictationSpeechTurn(messageId)
        voiceController.beginAutoSpeak(
            messageId = messageId,
            title = null,
            onFinished = { finishedId -> handleDictationSpeechFinished(finishedId) },
        )
    }

    private fun feedDictationSpeech(delta: String, messageId: String) {
        val turn = dictationSpeechTurn ?: return
        if (turn.messageId != messageId || turn.pipelineFinished) return
        enqueueDictationSpeech(turn.pipeline.append(delta), messageId)
    }

    private fun replaceDictationSpeech(fullText: String, messageId: String) {
        val turn = dictationSpeechTurn ?: return
        if (turn.messageId != messageId || turn.pipelineFinished) return
        enqueueDictationSpeech(turn.pipeline.replace(fullText), messageId)
    }

    private fun enqueueDictationSpeech(chunks: List<String>, messageId: String) {
        if (chunks.isEmpty()) return
        val turn = dictationSpeechTurn ?: return
        if (turn.messageId != messageId) return
        if (!turn.hasStartedSpeaking) {
            turn.hasStartedSpeaking = true
            chunks.firstOrNull()?.let { voiceController.updateAutoSpeakTitle(it) }
        }
        chunks.forEach { voiceController.appendAutoSpeakChunk(it) }
    }

    private fun finishDictationSpeech(messageId: String) {
        val turn = dictationSpeechTurn ?: return
        if (turn.messageId != messageId || turn.pipelineFinished) return
        val chunks = turn.pipeline.finish()
        turn.pipelineFinished = true
        val started = turn.hasStartedSpeaking || chunks.isNotEmpty()
        turn.hasStartedSpeaking = started
        enqueueDictationSpeech(chunks, messageId)
        if (started) {
            voiceController.finishAutoSpeak()
        } else {
            dictationSpeechTurn = null
            if (voiceControllerInstance?.speakingMessageId == messageId) {
                voiceControllerInstance?.stopSpeaking()
            }
        }
    }

    private fun handleDictationSpeechFinished(messageId: String) {
        val turn = dictationSpeechTurn ?: return
        if (turn.messageId == messageId) dictationSpeechTurn = null
    }

    fun setVoiceSpeed(value: Double) {
        updateVoicePreferences { it.copy(speed = value) }
    }

    fun setVoiceSilence(milliseconds: Int) {
        updateVoicePreferences { it.copy(silenceHoldMilliseconds = milliseconds) }
    }

    fun setVoiceThreshold(dbfs: Double) {
        updateVoicePreferences { it.copy(thresholdDBFS = dbfs) }
    }

    fun setServerVoice(id: String?) {
        updateVoicePreferences { it.copy(serverVoiceID = id) }
    }

    private fun updateVoicePreferences(
        transform: (com.morphdev.nui.core.voice.StandardVoicePreferences) ->
            com.morphdev.nui.core.voice.StandardVoicePreferences,
    ) {
        voicePreferences = transform(voicePreferences).normalized()
        voiceStore.save(voicePreferences)
    }

    fun setVoiceAdapter(adapter: StandardVoiceAdapter) {
        voicePreferences = voicePreferences.copy(adapter = adapter).normalized()
        voiceStore.save(voicePreferences)
        handsFreeStartJob?.cancel()
        handsFreeStartJob = null
        handsFreeCueActive = false
        suppressHandsFreeEndCue = false
        handsFree?.destroy()
        handsFree = null
    }

    fun toggleServerVoiceTTS() {
        voicePreferences = voicePreferences.copy(
            serverTTSEnabled = !voicePreferences.serverTTSEnabled,
        ).normalized()
        voiceStore.save(voicePreferences)
    }

    fun makeSpeechPlayback(): SpeechPlayback =
        ReadAloudPlayback(
            context = container.appContext,
            clientProvider = { client },
            serverEnabled = { voicePreferences.serverTTSEnabled && client != null },
            voice = { voicePreferences.serverVoiceID },
            speed = { voicePreferences.speed },
        )

    fun toggleHandsFree() {
        stopDictationSpeech()
        if (handsFree?.isActive == true || handsFreeStartJob != null) {
            stopHandsFree()
            return
        }
        if (pendingAskUser != null || pendingApproval != null) return
        val controller = handsFree ?: buildHandsFreeController().also { handsFree = it }
        controller.onStateChange = { status, muted ->
            VoiceSessionService.update(
                container.appContext,
                standardVoiceStatusLabel(status),
                muted,
            )
            if (status == StandardVoiceStatus.Off || status is StandardVoiceStatus.Failed) {
                endVoiceSessionIfIdle()
                if (handsFreeCueActive) {
                    handsFreeCueActive = false
                    if (!suppressHandsFreeEndCue) {
                        chimePlayer.playConversationEnd()
                    }
                }
            }
        }
        beginVoiceSession("standard")
        handsFreeCueActive = true
        chimePlayer.playConversationStart()
        val cueDelay = chimePlayer.startCueMillis
        handsFreeStartJob?.cancel()
        handsFreeStartJob = viewModelScope.launch {
            // Open the microphone only after the start cue, so recognition
            // never captures the cue and the cue marks when speech is accepted.
            delay(cueDelay)
            handsFreeStartJob = null
            controller.start()
        }
    }

    /** One entry point for the composer: Realtime when supported, Standard otherwise. */
    fun startVoiceSession() {
        stopDictationSpeech()
        if (canStartRealtimeCall) {
            openRealtimeCall()
        } else {
            toggleHandsFree()
        }
    }

    fun stopVoiceSession() {
        stopHandsFree()
        closeRealtimeCall()
        stopVoiceDemo()
        endVoiceSessionIfIdle()
    }

    fun startStatusDemo(state: String = "active") {
        phase = Phase.Chat
        activeConversationId = "status-demo"
        val history = when (state) {
            "done" -> listOf(
                SocketStatus(
                    action = "web_search",
                    description = "Searched 5 sites",
                    done = true,
                ),
                SocketStatus(
                    action = "tool",
                    description = "Explored search_web, get_current_timestamp",
                    done = true,
                ),
            )
            "error" -> listOf(
                SocketStatus(
                    action = "web_search",
                    description = "Search failed — no results returned",
                    done = true,
                    error = true,
                ),
            )
            else -> listOf(
                SocketStatus(
                    action = "web_search",
                    description = "Searched 5 sites",
                    done = true,
                ),
                SocketStatus(
                    action = "tool",
                    description = "Exploring search_web, get_current_timestamp",
                    done = false,
                ),
            )
        }
        messages = listOf(
            ChatMessage(
                role = "user",
                content = "What's the latest Apple stock price?",
                done = true,
            ),
            ChatMessage(
                role = "assistant",
                content = if (state == "done") {
                    "Apple is trading at $281.14, up 1.2% today."
                } else {
                    ""
                },
                done = state != "active",
                reasoning = "The user wants the latest Apple stock price, so I should search the web.",
                statusHistory = history,
            ),
        )
        error = null
        isStreaming = false
    }

    fun startVoiceDemo(mode: String) {
        stopHandsFree()
        closeRealtimeCall()
        voiceDemoMode = mode
        voiceDemoMinimized = false
        voiceDemoApproval = false
        voiceDemoMuted = false
        voiceDemoSpeaking = false
        voiceDemoWorking = false
        voiceDemoLevel = 0.55f
        voiceDemoStatus = when (mode) {
            "standard_speaking" -> StandardVoiceStatus.Speaking
            "standard_muted" -> StandardVoiceStatus.Listening
            "standard_failed" -> StandardVoiceStatus.Failed("Speech recognition failed.")
            "standard_paused" -> StandardVoiceStatus.Paused
            else -> StandardVoiceStatus.Listening
        }
        when (mode) {
            "standard_speaking" -> voiceDemoLevel = 0.78f
            "standard_muted" -> voiceDemoMuted = true
            "realtime_speaking" -> {
                voiceDemoSpeaking = true
                voiceDemoLevel = 0.82f
            }
            "realtime_approval" -> voiceDemoApproval = true
            "realtime_working" -> voiceDemoWorking = true
            "realtime_minimized" -> voiceDemoMinimized = true
        }
    }

    fun stopVoiceDemo() {
        voiceDemoMode = null
        voiceDemoStatus = StandardVoiceStatus.Off
        voiceDemoMuted = false
        voiceDemoSpeaking = false
        voiceDemoWorking = false
        voiceDemoApproval = false
        voiceDemoMinimized = false
        voiceDemoLevel = 0f
    }

    fun toggleVoiceDemoMute() {
        if (voiceDemoMode == null) return
        voiceDemoMuted = !voiceDemoMuted
        voiceDemoLevel = if (voiceDemoMuted) 0f else 0.55f
    }

    fun interruptVoiceDemo() {
        if (voiceDemoMode == null) return
        voiceDemoSpeaking = false
        voiceDemoWorking = false
        voiceDemoLevel = if (voiceDemoMuted) 0f else 0.55f
        if (voiceDemoMode?.startsWith("standard") == true) {
            voiceDemoStatus = StandardVoiceStatus.Listening
        }
    }

    fun retryVoiceDemo() {
        if (voiceDemoMode == null) return
        voiceDemoStatus = StandardVoiceStatus.Listening
        voiceDemoMuted = false
        voiceDemoLevel = 0.55f
    }

    fun resumeVoiceDemo() {
        if (voiceDemoMode == null) return
        voiceDemoStatus = StandardVoiceStatus.Listening
        voiceDemoMuted = false
        voiceDemoLevel = 0.55f
    }

    fun toggleVoiceDemoMinimize(minimized: Boolean = !voiceDemoMinimized) {
        voiceDemoMinimized = minimized
    }

    fun interruptHandsFree() {
        handsFree?.interrupt()
    }

    fun playVoiceTurnChime() {
        runCatching {
            val tone = android.media.ToneGenerator(
                android.media.AudioManager.STREAM_NOTIFICATION,
                60,
            )
            tone.startTone(android.media.ToneGenerator.TONE_PROP_ACK, 140)
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed(
                { runCatching { tone.release() } },
                350,
            )
        }
    }

    fun retryHandsFree() {
        suppressHandsFreeEndCue = true
        stopHandsFree()
        suppressHandsFreeEndCue = false
        toggleHandsFree()
    }

    private fun buildHandsFreeController(): HandsFreeVoiceController {
        val api = client
        val resolved = voicePreferences.resolvedAdapter(
            deviceAvailable = true,
            serverAvailable = api != null,
        ) ?: StandardVoiceAdapter.DEVICE
        val input: StandardVoiceInputPort
        val destroyInput: () -> Unit
        if (resolved == StandardVoiceAdapter.SERVER && api != null) {
            val server = ServerSttVoiceInput(
                scope = viewModelScope,
                preferences = voicePreferences,
                transcribe = { audio, language ->
                    api.transcribeSpeech(audio = audio, language = language)
                },
                captureFactory = { MediaRecorderServerCapture(container.appContext) },
                permissionGranted = ServerSttVoiceInput.microphonePermission(container.appContext),
            )
            input = server
            destroyInput = { server.destroy() }
        } else {
            val dictation = AndroidSpeechDictation(container.appContext)
            input = DictationVoiceInput(dictation)
            destroyInput = { dictation.destroy() }
        }
        val playback = if (voicePreferences.serverTTSEnabled && api != null) {
            ServerSpeechPlayback(
                context = container.appContext,
                client = { api },
                voice = { voicePreferences.serverVoiceID },
                speed = { voicePreferences.speed },
            )
        } else {
            AndroidSpeechPlayback(container.appContext)
        }
        return HandsFreeVoiceController(
            scope = viewModelScope,
            input = input,
            chat = object : StandardVoiceChatPort {
                override suspend fun send(text: String): StandardVoiceReply =
                    sendVoiceTurn(text)

                override fun cancel() {
                    stop()
                }
            },
            speech = HandsFreeSpeech(playback),
            destroyInput = destroyInput,
        )
    }

    fun stopHandsFree() {
        handsFreeStartJob?.cancel()
        handsFreeStartJob = null
        handsFree?.stop()
        endVoiceSessionIfIdle()
    }

    private fun beginVoiceSession(mode: String) {
        VoiceSessionBridge.onEnd = { stopVoiceSession() }
        VoiceSessionBridge.onToggleMute = if (mode == "standard") {
            { handsFree?.toggleMute() }
        } else {
            null
        }
        VoiceSessionService.start(container.appContext, mode)
    }

    private fun endVoiceSessionIfIdle() {
        if (handsFree?.isActive == true || showRealtimeCall) return
        VoiceSessionBridge.onToggleMute = null
        VoiceSessionBridge.onEnd = null
        VoiceSessionService.stop(container.appContext)
    }

    fun toggleHandsFreeMute() {
        handsFree?.toggleMute()
    }

    fun resumeHandsFree() {
        handsFree?.resume()
    }

    private fun requestChatScrollTo(messageId: String) {
        chatScrollSequence += 1
        chatScrollRequest = ChatScrollRequest(chatScrollSequence, messageId)
    }

    suspend fun sendVoiceTurn(text: String): StandardVoiceReply {
        if (client == null || selectedModel == null || isStreaming) {
            return StandardVoiceReply(content = "", hadError = true)
        }
        val completion = CompletableDeferred<Unit>()
        sendCompletion = completion
        voiceDispatch = true
        try {
            send(text)
            withTimeoutOrNull(120_000) { completion.await() }
        } finally {
            voiceDispatch = false
            if (sendCompletion === completion) sendCompletion = null
        }
        if (pendingAskUser != null || pendingApproval != null) {
            return StandardVoiceReply(content = "", hasPendingDecision = true)
        }
        val content = messages.lastOrNull { it.role == "assistant" }?.content.orEmpty()
        return StandardVoiceReply(content = content, hadError = error != null)
    }

    fun makeRealtimeSession(): RealtimeSession? {
        val currentProfile = profile ?: return null
        if (currentProfile.kind != BackendKind.OPEN_WEB_UI) return null
        val token = token ?: return null
        val currentModel = selectedModel ?: return null
        val client = backend as? OpenWebUIClient ?: return null
        val conversation = RealtimeConversation(activeConversationId)
        val chatTitle = conversations.firstOrNull { it.id == activeConversationId }?.title
            ?: title(messages.firstOrNull { it.role == "user" }?.content ?: "Voice call")
        val recorder = RealtimeChatRecorder(
            saver = RealtimeChatSaver { id, savedTitle, savedModel, savedMessages ->
                client.saveChat(id, savedTitle, savedModel, savedMessages)
            },
            messagesProvider = { messages },
            applyMessages = { messages = it },
            conversation = conversation,
            title = chatTitle,
            model = currentModel.id,
            onUserMessage = { message -> requestChatScrollTo(message.id) },
        )
        val decisions = RealtimeDecisionHost()
        return RealtimeSession(
            channel = RealtimeBridge(
                baseUrl = currentProfile.baseUrl,
                token = token,
                chatId = activeConversationId,
                modelId = currentModel.id,
            ),
            sink = recorder,
            turnRunner = SocketRealtimeAssistantTurn(
                transport = SocketRealtimeTurnTransport(
                    client = client,
                    conversation = conversation,
                    messagesProvider = { messages },
                ),
                decisions = decisions,
            ),
            decisions = decisions,
            modelId = currentModel.id,
        )
    }

    fun openMCPServers() {
        showMCPServers = true
    }

    fun closeMCPServers() {
        showMCPServers = false
    }

    fun saveMCPServer(id: String?, name: String, url: String, token: String?) {
        val currentProfile = profile ?: return
        val currentAccount = account ?: return
        viewModelScope.launch {
            try {
                val normalized = ConnectionValidator.normalizedBaseUrl(url)
                val trimmedName = name.trim()
                if (trimmedName.isEmpty()) {
                    throw NuiError.InvalidConfiguration("Give this MCP server a name.")
                }
                val serverId = id ?: java.util.UUID.randomUUID().toString().lowercase()
                val existingConfig = currentProfile.mcpServers.firstOrNull { it.id == serverId }
                val config = MCPServerConfig(
                    id = serverId,
                    name = trimmedName,
                    url = normalized,
                    useOAuth = existingConfig?.useOAuth ?: false,
                )
                val updatedProfile = currentProfile.copy(
                    mcpServers = currentProfile.mcpServers
                        .filterNot { it.id == serverId } + config,
                )
                var registry = container.vault.loadRegistry()
                registry = registry.copy(
                    connections = registry.connections
                        .filterNot { it.id == updatedProfile.id } + updatedProfile,
                )
                container.vault.saveRegistry(registry)
                profile = updatedProfile
                val existing = container.vault.loadMCPServerSecrets(
                    currentAccount.scope,
                    serverId,
                )
                val resolvedToken = token?.trim()?.takeIf { it.isNotEmpty() }
                    ?: existing?.token
                container.vault.saveMCPServerSecrets(
                    currentAccount.scope,
                    serverId,
                    MCPServerSecrets(
                        headers = existing?.headers ?: emptyMap(),
                        token = resolvedToken,
                    ),
                )
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun deleteMCPServer(id: String) {
        val currentProfile = profile ?: return
        val currentAccount = account ?: return
        viewModelScope.launch {
            try {
                val updatedProfile = currentProfile.copy(
                    mcpServers = currentProfile.mcpServers.filterNot { it.id == id },
                )
                var registry = container.vault.loadRegistry()
                registry = registry.copy(
                    connections = registry.connections
                        .filterNot { it.id == updatedProfile.id } + updatedProfile,
                )
                container.vault.saveRegistry(registry)
                container.vault.deleteMCPServerSecrets(currentAccount.scope, id)
                profile = updatedProfile
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun startMCPOAuth(serverId: String) {
        val currentAccount = account ?: return
        val config = mcpServers.firstOrNull { it.id == serverId } ?: return
        viewModelScope.launch {
            try {
                val client = MCPOAuthClient(
                    endpointUrl = config.url,
                    redirectUri = "nui://mcp-auth",
                )
                val discovery = client.discover()
                val clientId = client.register(discovery)
                val authorization = client.authorizationRequest(discovery, clientId)
                container.vault.saveMCPOAuthPending(
                    currentAccount.scope,
                    serverId,
                    authorization.pending,
                )
                mcpOAuthServerId = serverId
                mcpOAuthUrl = authorization.url
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun consumeMCPOAuthUrl() {
        mcpOAuthUrl = null
    }

    fun completeMCPOAuth(callback: String) {
        val currentAccount = account ?: return
        val serverId = mcpOAuthServerId ?: return
        val config = mcpServers.firstOrNull { it.id == serverId } ?: return
        viewModelScope.launch {
            try {
                val pending = container.vault.loadMCPOAuthPending(currentAccount.scope, serverId)
                    ?: throw NuiError.InvalidConfiguration("No MCP OAuth request is pending.")
                val client = MCPOAuthClient(
                    endpointUrl = config.url,
                    redirectUri = "nui://mcp-auth",
                )
                val discovery = client.discover()
                val code = client.handleCallback(
                    callback = callback,
                    pending = pending,
                    expectedIssuer = pending.issuer,
                    issuerRequired = discovery.authorizationServer.responseIssSupported,
                )
                val token = client.exchange(
                    discovery = discovery,
                    clientId = pending.clientId,
                    code = code,
                    verifier = pending.verifier,
                )
                container.vault.saveMCPOAuthGrant(
                    currentAccount.scope,
                    serverId,
                    MCPOAuthGrant(
                        clientId = pending.clientId,
                        issuer = pending.issuer,
                        tokenEndpoint = discovery.authorizationServer.tokenEndpoint,
                        resource = pending.resource,
                        redirectUri = pending.redirectUri,
                        token = token,
                    ),
                )
                container.vault.deleteMCPOAuthPending(currentAccount.scope, serverId)
                mcpOAuthUrl = null
                mcpOAuthServerId = null
                updateMCPServerOAuth(serverId, true)
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    private fun updateMCPServerOAuth(serverId: String, enabled: Boolean) {
        val currentProfile = profile ?: return
        val updatedProfile = currentProfile.copy(
            mcpServers = currentProfile.mcpServers.map {
                if (it.id == serverId) it.copy(useOAuth = enabled) else it
            },
        )
        var registry = container.vault.loadRegistry()
        registry = registry.copy(
            connections = registry.connections
                .filterNot { it.id == updatedProfile.id } + updatedProfile,
        )
        runCatching {
            container.vault.saveRegistry(registry)
            profile = updatedProfile
        }
    }

    private suspend fun mcpServerDefinition(
        config: MCPServerConfig,
    ): MCPServerDefinition {
        val currentAccount = account
        if (config.useOAuth && currentAccount != null) {
            var grant = container.vault.loadMCPOAuthGrant(currentAccount.scope, config.id)
            if (grant != null) {
                val client = MCPOAuthClient(
                    endpointUrl = config.url,
                    redirectUri = grant.redirectUri,
                )
                val refreshToken = grant.token.refreshToken
                if (client.needsRefresh(grant.token) && refreshToken != null) {
                    val discovery = client.discover()
                    val refreshed = client.refresh(
                        discovery = discovery,
                        clientId = grant.clientId,
                        refreshToken = refreshToken,
                    )
                    grant = grant.copy(token = refreshed)
                    container.vault.saveMCPOAuthGrant(currentAccount.scope, config.id, grant)
                }
                return MCPServerDefinition(
                    id = config.id,
                    name = config.name,
                    url = config.url,
                    bearerToken = grant.token.accessToken,
                )
            }
        }
        val secrets = currentAccount?.let {
            container.vault.loadMCPServerSecrets(it.scope, config.id)
        }
        return MCPServerDefinition(
            id = config.id,
            name = config.name,
            url = config.url,
            headers = secrets?.headers ?: emptyMap(),
            bearerToken = secrets?.token,
        )
    }

    fun handleDeepLink(value: String) {
        when (val route = NuiDeepLink.parse(value)) {
            is NuiRoute.Chat -> openConversation(route.id)
            is NuiRoute.NewChat -> {
                startNewChat()
                composerText = route.prompt.orEmpty()
            }
            is NuiRoute.Share -> Unit
            NuiRoute.Voice -> {
                dismissOverlays()
                stopVoiceSession()
                startNewChat()
                pendingVoiceLaunch = true
            }
            NuiRoute.McpAuth -> completeMCPOAuth(value)
            NuiRoute.HermesAuth -> completeGatewayOAuth(value)
            null -> Unit
        }
    }

    fun consumeVoiceLaunch() {
        pendingVoiceLaunch = false
    }

    private fun dismissOverlays() {
        showSettings = false
        showMCPServers = false
        showGatewayBots = false
        showNotes = false
        editingNote = null
        showFolders = false
        activeFolder = null
        showAutomations = false
        editingAutomation = null
        showConversationList = false
    }

    fun ingestSharedContent(text: String?, attachments: List<ChatAttachment>) {
        startNewChat()
        composerText = text.orEmpty()
        pendingAttachments = attachments.take(10)
    }

    fun resolveMCPConsent(approve: Boolean) {
        pendingMCPConsent = null
        mcpConsentDeferred?.complete(approve)
        mcpConsentDeferred = null
    }

    fun clearError() {
        error = null
    }

    private fun appendAssistant(id: String, delta: String) {
        messages = messages.map { message ->
            if (message.id == id) message.copy(content = message.content + delta)
            else message
        }
        feedDictationSpeech(delta, id)
    }

    private fun appendReasoning(id: String, delta: String) {
        messages = messages.map { message ->
            if (message.id == id) {
                message.copy(reasoning = (message.reasoning ?: "") + delta)
            } else {
                message
            }
        }
    }

    private fun applySources(messageId: String, payload: JsonElement) {
        messages = messages.map { message ->
            if (message.id == messageId) message.copy(sources = payload) else message
        }
    }

    private fun recordStatus(messageId: String, status: SocketStatus) {
        val resolved = status.copy(
            description = friendlyToolStatusText(statusText(status)),
        )
        messages = messages.map { message ->
            if (message.id != messageId) return@map message
            val history = message.statusHistory.toMutableList()
            if (status.hidden) {
                val last = history.lastOrNull()
                if (last != null && !last.done &&
                    (status.action == null || last.action == status.action)
                ) {
                    history[history.lastIndex] = last.copy(done = true, hidden = true)
                } else {
                    return@map message
                }
            } else if (history.lastOrNull()?.done == false) {
                history[history.lastIndex] = resolved
            } else {
                history.add(resolved)
            }
            message.copy(statusHistory = history)
        }
    }

    private fun recordStatus(
        messageId: String,
        text: String,
        action: String? = null,
        done: Boolean,
        error: Boolean = false,
        hidden: Boolean = false,
    ) = recordStatus(
        messageId,
        SocketStatus(
            action = action,
            description = text,
            done = done,
            error = error,
            hidden = hidden,
        ),
    )

    private fun finishActiveStatus(messageId: String, error: Boolean) {
        messages = messages.map { message ->
            if (message.id != messageId) return@map message
            val history = message.statusHistory.toMutableList()
            val last = history.lastOrNull()
            if (last == null || last.done) return@map message
            history[history.lastIndex] = last.copy(done = true, error = last.error || error)
            message.copy(statusHistory = history)
        }
    }

    private fun statusText(status: SocketStatus): String {
        var text = status.description
        if (text.isBlank()) {
            text = when {
                status.queries.isNotEmpty() ->
                    "Searching: " + status.queries.joinToString(", ")
                !status.query.isNullOrBlank() -> "Searching: ${status.query}"
                status.done -> "Finished"
                else -> "Working…"
            }
        }
        val count = status.count
            ?: (if (status.urls.isEmpty()) status.itemCount else status.urls.size)
            ?: 0
        return text.replace("{{count}}", count.toString())
    }

    private fun toolStatusAction(name: String): String =
        if (name.contains("search", ignoreCase = true)) "web_search" else "tool"

    private fun replaceAssistant(id: String, content: String) {
        messages = messages.map { message ->
            if (message.id == id) message.copy(content = content)
            else message
        }
        replaceDictationSpeech(content, id)
    }

    fun queueCurrentMessage() {
        if (!isStreaming) return
        val text = composerText.trim()
        if (text.isEmpty() && pendingAttachments.isEmpty()) return
        val queued = QueuedUiMessage(
            id = java.util.UUID.randomUUID().toString().lowercase(),
            content = text,
            attachments = pendingAttachments,
            conversationId = activeConversationId,
        )
        queuedMessage = queued
        composerText = ""
        pendingAttachments = emptyList()
        viewModelScope.launch { persistQueued(queued) }
    }

    fun sendQueuedMessageNow() {
        val queued = queuedMessage ?: return
        if (QueueSendNowPolicy.action(true, isStreaming) !=
            QueueSendNowAction.SETTLE_ACTIVE_TURN_AND_SEND
        ) {
            return
        }
        queuedMessage = null
        viewModelScope.launch {
            val activeJob = sendJob
            val coordinator = QueueSendNowCoordinator(
                clearQueue = { clearStoredQueue(queued.conversationId) },
                settleActiveTurn = {
                    stop()
                    activeJob?.join()
                },
                send = { content, attachments ->
                    composerText = content
                    pendingAttachments = attachments
                    send(content)
                },
            )
            coordinator.promote(queued.content, queued.attachments)
        }
    }

    fun discardQueuedMessage() {
        val queued = queuedMessage ?: return
        queuedMessage = null
        viewModelScope.launch { clearStoredQueue(queued.conversationId) }
    }

    private suspend fun persistQueued(queued: QueuedUiMessage) {
        val scope = account?.scope ?: return
        val conversationId = queued.conversationId ?: "queued"
        queued.attachments.forEachIndexed { index, attachment ->
            persistAttachment(
                scope = scope,
                conversationId = conversationId,
                messageId = "queue-${queued.id}",
                attachment = attachment,
                ordinal = index,
            )
        }
        runCatching {
            container.store.saveQueuedMessage(
                QueuedMessageEntity(
                    recordKey = "${scope.connectionId}|${scope.accountId}|$conversationId",
                    connectionId = scope.connectionId,
                    accountId = scope.accountId,
                    conversationId = conversationId,
                    queueMessageId = queued.id,
                    content = queued.content,
                    createdAtMs = System.currentTimeMillis(),
                ),
            )
        }
    }

    private suspend fun clearStoredQueue(conversationId: String?) {
        val scope = account?.scope ?: return
        runCatching {
            container.store.clearQueue(
                scope.connectionId,
                scope.accountId,
                conversationId ?: "queued",
            )
        }
    }

    private fun attachGatewayDecisionSink(value: ChatBackend?) {
        val gateway = value as? HermesGatewayChatBackend ?: return
        scopeOrNull()?.let { scope ->
            gatewayMetadataStore.load(scope)?.let(gateway::restoreMetadata)
        }
        gateway.onDecision = { decision ->
            viewModelScope.launch { persistGatewayDecision(decision) }
        }
    }

    private suspend fun persistGatewayDecision(decision: HermesGatewayPendingDecision) {
        if (gatewayDecisions.none { it.id == decision.id }) {
            gatewayDecisions = gatewayDecisions + decision
        }
        val scope = account?.scope ?: return
        runCatching {
            val now = System.currentTimeMillis()
            container.store.saveGatewayDecision(
                GatewayDecisionEntity(
                    recordKey = "${scope.connectionId}|${scope.accountId}|" +
                        "${decision.sessionId}|${decision.requestId}",
                    connectionId = scope.connectionId,
                    accountId = scope.accountId,
                    sessionId = decision.sessionId,
                    decisionId = decision.requestId,
                    kind = decision.kind,
                    payloadJson = decisionPayload(decision),
                    createdAtMs = now,
                ),
            )
            container.store.pruneGatewayDecisions(scope.connectionId, scope.accountId, now)
            (backend as? HermesGatewayChatBackend)?.let { gateway ->
                gatewayMetadataStore.save(scope, gateway.metadataJson())
            }
        }
    }

    private suspend fun loadStoredGatewayDecisions() {
        val scope = account?.scope ?: return
        gatewayDecisions = runCatching {
            container.store.unresolvedGatewayDecisions(scope.connectionId, scope.accountId)
                .mapNotNull { stored -> decisionFromPayload(stored.payloadJson) }
        }.getOrDefault(emptyList())
    }

    fun startGatewayOAuth() {
        val currentProfile = profile ?: return
        if (currentProfile.kind != BackendKind.HERMES_DESKTOP) return
        val session = HermesGatewayOAuthSession(
            baseUrl = currentProfile.baseUrl,
            redirectUri = "nui://hermes-auth",
            clientId = "nui-native",
            connectionId = currentProfile.id,
            store = container.gatewayOAuthStore,
        )
        gatewayOAuthSession = session
        viewModelScope.launch {
            try {
                gatewayOAuthUrl = session.start()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    fun clearGatewayOAuthUrl() {
        gatewayOAuthUrl = null
    }

    fun completeGatewayOAuth(callback: String) {
        val session = gatewayOAuthSession ?: return
        viewModelScope.launch {
            try {
                val grant = session.complete(callback)
                gatewayOAuthSession = null
                gatewayOAuthConnected = true
                gatewayOAuthUrl = null
                token = grant.tokens.accessToken
                applyGatewayOAuthToken()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    private suspend fun applyGatewayOAuthToken() {
        val currentProfile = profile ?: return
        if (currentProfile.kind != BackendKind.HERMES_DESKTOP) return
        val access = token ?: return
        val resolved = container.backend(currentProfile, access)
        backend = resolved
        attachGatewayDecisionSink(resolved)
        models = runCatching { resolved.listModels() }.getOrDefault(models)
        applyStoredModel()
        phase = Phase.Chat
    }

    private suspend fun restoreGatewayOAuthIfAvailable() {
        val currentProfile = profile ?: return
        if (currentProfile.kind != BackendKind.HERMES_DESKTOP) return
        val session = HermesGatewayOAuthSession(
            baseUrl = currentProfile.baseUrl,
            redirectUri = "nui://hermes-auth",
            clientId = "nui-native",
            connectionId = currentProfile.id,
            store = container.gatewayOAuthStore,
        )
        val access = runCatching { session.validAccessToken() }.getOrNull()
        if (!access.isNullOrEmpty()) {
            token = access
            gatewayOAuthConnected = true
        }
    }

    fun openGatewayBots() {
        showGatewayBots = true
        loadGatewayBots()
    }

    fun openRealtimeCall() {
        if (canStartRealtimeCall) {
            realtimeMinimized = false
            realtimeGeneration += 1
            beginVoiceSession("realtime")
            showRealtimeCall = true
        }
    }

    fun closeRealtimeCall() {
        showRealtimeCall = false
        realtimeMinimized = false
        endVoiceSessionIfIdle()
    }

    fun restartRealtimeCall() {
        closeRealtimeCall()
        viewModelScope.launch {
            delay(80)
            openRealtimeCall()
        }
    }

    fun toggleRealtimeMinimize(minimized: Boolean = !realtimeMinimized) {
        realtimeMinimized = minimized
    }

    fun closeGatewayBots() {
        showGatewayBots = false
    }

    fun loadGatewayBots() {
        viewModelScope.launch {
            gatewayBots = runCatching {
                (backend as? HermesGatewayChatBackend)?.listBots().orEmpty()
            }.getOrDefault(emptyList())
        }
    }

    fun resolveGatewayDecision(
        decision: HermesGatewayPendingDecision,
        approve: Boolean,
        answer: String,
    ) {
        viewModelScope.launch {
            try {
                val backend = backend as? HermesGatewayChatBackend
                backend?.resolveDecision(decision, approve, answer)
                gatewayDecisions = gatewayDecisions.filterNot { it.id == decision.id }
                val scope = account?.scope
                if (scope != null) {
                    (backend as? HermesGatewayChatBackend)?.let { gateway ->
                        gatewayMetadataStore.save(scope, gateway.metadataJson())
                    }
                }
                if (scope != null) {
                    runCatching {
                        container.store.resolveGatewayDecision(
                            "${scope.connectionId}|${scope.accountId}|" +
                                "${decision.sessionId}|${decision.requestId}",
                        )
                    }
                }
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = userMessage(failure)
            }
        }
    }

    private fun decisionPayload(decision: HermesGatewayPendingDecision): String = buildJsonObject {
        put("session_id", decision.sessionId)
        put("request_id", decision.requestId)
        put("kind", decision.kind)
        put("prompt", decision.prompt)
        put(
            "choices",
            kotlinx.serialization.json.buildJsonArray {
                decision.choices.forEach { add(kotlinx.serialization.json.JsonPrimitive(it)) }
            },
        )
    }.toString()

    private fun decisionFromPayload(payload: String): HermesGatewayPendingDecision? {
        val root = runCatching {
            kotlinx.serialization.json.Json.parseToJsonElement(payload).jsonObject
        }.getOrNull() ?: return null
        val session = root["session_id"]?.jsonPrimitive?.contentOrNull ?: return null
        val request = root["request_id"]?.jsonPrimitive?.contentOrNull ?: return null
        val kind = root["kind"]?.jsonPrimitive?.contentOrNull ?: return null
        return HermesGatewayPendingDecision(
            sessionId = session,
            requestId = request,
            kind = kind,
            prompt = root["prompt"]?.jsonPrimitive?.contentOrNull ?: kind,
            choices = (root["choices"] as? kotlinx.serialization.json.JsonArray)
                ?.mapNotNull { it.jsonPrimitive.contentOrNull } ?: emptyList(),
        )
    }

    private suspend fun beginTurn(
        conversationId: String,
        userMessageId: String,
        assistantId: String,
    ) {
        val scope = account?.scope ?: return
        runCatching {
            container.store.saveTurn(
                TurnEntity(
                    recordKey = "${scope.connectionId}|${scope.accountId}|$assistantId",
                    connectionId = scope.connectionId,
                    accountId = scope.accountId,
                    turnId = assistantId,
                    conversationId = conversationId,
                    userMessageId = userMessageId,
                    assistantMessageId = assistantId,
                    state = "streaming",
                    updatedAtMs = System.currentTimeMillis(),
                ),
            )
        }
    }

    private suspend fun finishTurn(assistantId: String, state: String) {
        val scope = account?.scope ?: return
        val now = System.currentTimeMillis()
        val terminalAt = if (state in setOf("completed", "failed", "cancelled", "interrupted")) {
            now
        } else {
            null
        }
        runCatching {
            container.store.closeTurn(
                recordKey = "${scope.connectionId}|${scope.accountId}|$assistantId",
                state = state,
                error = null,
                updatedAtMs = now,
                terminalAtMs = terminalAt,
            )
        }
    }

    private suspend fun resumeActiveTurnIfNeeded() {
        val scope = account?.scope ?: return
        val turn = runCatching {
            container.store.activeTurns(scope.connectionId, scope.accountId)
        }.getOrDefault(emptyList()).firstOrNull() ?: return
        if (!resumedTurnIds.add(turn.turnId)) return
        val api = client
        val coordinator = TurnResumeCoordinator(container.store) { conversationId ->
            if (api != null) {
                runCatching { api.loadChat(conversationId).messages }.getOrNull()
            } else {
                loadStoredDirectMessages(conversationId).takeIf { it.isNotEmpty() }
            }
        }
        val outcome = coordinator.resume(scope, turn) ?: return
        activeConversationId = outcome.conversationId
        markConversationRead(outcome.conversationId)
        messages = outcome.messages
        if (!outcome.adopted) {
            error = "The previous turn was interrupted."
        }
    }

    private suspend fun loadStoredQueue() {
        val scope = account?.scope ?: return
        val conversationId = activeConversationId ?: "queued"
        val stored = runCatching {
            container.store.queuedMessage(scope.connectionId, scope.accountId, conversationId)
        }.getOrNull()
        if (stored == null) {
            queuedMessage = null
            return
        }
        val attachments = runCatching {
            container.store.attachments(
                scope.connectionId,
                scope.accountId,
                conversationId,
                "queue-${stored.queueMessageId}",
            ).mapNotNull { record -> attachmentFromRecord(record) }
        }.getOrDefault(emptyList())
        queuedMessage = QueuedUiMessage(
            id = stored.queueMessageId,
            content = stored.content,
            attachments = attachments,
            conversationId = stored.conversationId,
        )
    }

    private suspend fun persistAttachment(
        scope: com.morphdev.nui.core.connections.AccountScope,
        conversationId: String,
        messageId: String,
        attachment: ChatAttachment,
        ordinal: Int,
    ) {
        val directory = java.io.File(container.appContext.filesDir, "attachments").apply { mkdirs() }
        val file = java.io.File(directory, attachment.id)
        runCatching { file.writeBytes(attachment.bytes) }
        runCatching {
            container.store.saveAttachment(
                AttachmentEntity(
                    recordKey = "${scope.connectionId}|${scope.accountId}|" +
                        "$conversationId|$messageId|${attachment.id}",
                    connectionId = scope.connectionId,
                    accountId = scope.accountId,
                    conversationId = conversationId,
                    messageId = messageId,
                    attachmentKey = attachment.id,
                    ordinal = ordinal,
                    name = attachment.name,
                    sizeBytes = attachment.bytes.size.toLong(),
                    status = "ready",
                    uri = file.absolutePath,
                    mimeType = attachment.mimeType,
                ),
            )
        }
    }

    private fun attachmentFromRecord(record: AttachmentEntity): ChatAttachment? {
        val path = record.uri ?: return null
        val bytes = runCatching { java.io.File(path).readBytes() }.getOrNull() ?: return null
        return ChatAttachment(
            id = record.attachmentKey,
            name = record.name,
            mimeType = record.mimeType ?: "application/octet-stream",
            bytes = bytes,
        )
    }

    private suspend fun loadModelsWithCache(
        loader: suspend () -> List<ChatModel>,
    ): List<ChatModel> = try {
        val loaded = loader()
        scopeOrNull()?.let { modelCache.save(it, loaded) }
        loaded
    } catch (failure: kotlinx.coroutines.CancellationException) {
        throw failure
    } catch (failure: Exception) {
        val cached = scopeOrNull()?.let { modelCache.load(it) }.orEmpty()
        if (cached.isNotEmpty()) {
            this.error = "Using cached models. " + userMessage(failure)
            cached
        } else {
            throw failure
        }
    }

    private suspend fun cacheModels(models: List<ChatModel>) {
        val scope = scopeOrNull() ?: return
        modelCache.save(scope, models)
    }

    private suspend fun cachedModels(): List<ChatModel> {
        val scope = scopeOrNull() ?: return emptyList()
        return modelCache.load(scope)
    }

    private fun scopeOrNull(): com.morphdev.nui.core.connections.AccountScope? = account?.scope

    private suspend fun ensureAccountScope(
        currentProfile: ConnectionProfile,
        currentAccount: ConnectionAccount,
    ) {
        val backendKind = when (currentProfile.kind) {
            BackendKind.OPEN_WEB_UI -> "openwebui"
            BackendKind.OPEN_AI -> "openai"
            BackendKind.OPEN_ROUTER -> "openrouter"
            BackendKind.OLLAMA -> "ollama"
            BackendKind.HERMES -> "hermes"
            BackendKind.HERMES_DESKTOP -> "hermes-desktop"
        }
        runCatching {
            container.store.ensureAccount(
                AccountScopeEntity(
                    recordKey = "${currentAccount.connectionId}|${currentAccount.id}",
                    connectionId = currentAccount.connectionId,
                    accountId = currentAccount.id,
                    backendKind = backendKind,
                    label = currentAccount.label.ifBlank { currentProfile.name },
                    needsReauth = false,
                    origin = "native",
                    createdAtMs = System.currentTimeMillis(),
                    updatedAtMs = System.currentTimeMillis(),
                ),
            )
        }
    }

    private suspend fun applyStoredModel() {
        val scope = account?.scope
        val preference = scope?.let {
            runCatching {
                container.store.accountPreference(it.connectionId, it.accountId)
            }.getOrNull()
        }
        defaultModelId = preference?.defaultModelId
        val preferred = preference?.defaultModelId ?: preference?.selectedModelId
        selectedModel = preferred?.let { id -> models.firstOrNull { it.id == id } }
            ?: models.firstOrNull()
    }

    private suspend fun loadModelPreferences() {
        val scope = account?.scope ?: return
        pinnedModelIds = runCatching {
            container.store.modelPreferences(scope.connectionId, scope.accountId)
        }.getOrDefault(emptyList())
            .filter { it.pinnedOrder != null }
            .sortedBy { it.pinnedOrder }
            .map { it.modelId }
        defaultToolIds = preferences.getStringSet(
            "nui.defaultTools.${scope.connectionId}.${scope.accountId}",
            emptySet(),
        ) ?: emptySet()
        if (messages.isEmpty() && selectedToolIds.isEmpty()) {
            selectedToolIds = defaultToolIds
        }
    }

    fun isDefaultTool(id: String): Boolean = id in defaultToolIds

    fun toggleDefaultTool(id: String) {
        val scope = account?.scope ?: return
        val next = if (id in defaultToolIds) defaultToolIds - id else defaultToolIds + id
        defaultToolIds = next
        preferences.edit()
            .putStringSet(
                "nui.defaultTools.${scope.connectionId}.${scope.accountId}",
                next,
            )
            .apply()
    }

    fun isPinnedModel(id: String): Boolean = id in pinnedModelIds

    fun togglePinnedModel(id: String) {
        val scope = account?.scope ?: return
        val next = if (id in pinnedModelIds) {
            pinnedModelIds - id
        } else {
            pinnedModelIds + id
        }
        pinnedModelIds = next
        viewModelScope.launch {
            runCatching {
                if (id in next) {
                    container.store.saveModelPreference(
                        ModelPreferenceEntity(
                            recordKey = "${scope.connectionId}|${scope.accountId}|$id",
                            connectionId = scope.connectionId,
                            accountId = scope.accountId,
                            modelId = id,
                            pinnedOrder = next.indexOf(id),
                            updatedAtMs = System.currentTimeMillis(),
                        ),
                    )
                } else {
                    container.store.deleteModelPreference(
                        scope.connectionId,
                        scope.accountId,
                        id,
                    )
                }
            }
        }
    }

    fun setDefaultModel(id: String?) {
        defaultModelId = id
        val scope = account?.scope ?: return
        viewModelScope.launch {
            runCatching {
                val recordKey = "${scope.connectionId}|${scope.accountId}"
                val existing = container.store.accountPreference(
                    scope.connectionId,
                    scope.accountId,
                )
                container.store.saveAccountPreference(
                    (existing ?: AccountPreferenceEntity(
                        recordKey = recordKey,
                        connectionId = scope.connectionId,
                        accountId = scope.accountId,
                    )).copy(
                        defaultModelId = id,
                        updatedAtMs = System.currentTimeMillis(),
                    ),
                )
            }
        }
    }

    fun selectAppearance(value: String) {
        appearance = value
        preferences.edit().putString("nui.appearance", value).apply()
    }

    fun updateChatTextScale(value: Float) {
        chatTextScale = value
        preferences.edit().putFloat("nui.chatTextScale", value).apply()
    }

    fun updateChimeOnComplete(value: Boolean) {
        chimeOnComplete = value
        preferences.edit().putBoolean("nui.chimeOnComplete", value).apply()
    }

    fun updateVoiceModeChime(value: Boolean) {
        voiceModeChime = value
        preferences.edit().putBoolean("nui.voiceModeChime", value).apply()
    }

    fun updateHapticOnComplete(value: Boolean) {
        hapticOnComplete = value
        preferences.edit().putBoolean("nui.hapticOnComplete", value).apply()
    }

    fun updateToolApprovalMode(value: String) {
        toolApprovalMode = value
        preferences.edit().putString("nui.toolApprovalMode", value).apply()
    }

    fun updateThinkingEnabled(value: Boolean) {
        thinkingEnabled = value
        preferences.edit().putBoolean("nui.thinkingEnabled", value).apply()
    }

    fun updateThinkingEffort(value: String) {
        thinkingEffort = value
        preferences.edit().putString("nui.thinkingEffort", value).apply()
    }

    fun updateDeviceTtsRate(value: Float) {
        deviceTtsRate = value
        preferences.edit().putFloat("nui.deviceTtsRate", value).apply()
    }

    fun updateDeviceTtsPitch(value: Float) {
        deviceTtsPitch = value
        preferences.edit().putFloat("nui.deviceTtsPitch", value).apply()
    }

    fun updateDeviceTtsVolume(value: Float) {
        deviceTtsVolume = value
        preferences.edit().putFloat("nui.deviceTtsVolume", value).apply()
    }

    fun loadDeviceVoices() {
        viewModelScope.launch {
            deviceVoices = com.morphdev.nui.voice.deviceVoiceNames(container.appContext)
        }
    }

    fun updateDeviceTtsVoice(name: String?) {
        deviceTtsVoice = name
        preferences.edit().putString("nui.deviceTtsVoice", name).apply()
    }

    fun openSettings() {
        showSettings = true
    }

    fun openAccounts() {
        showAccounts = true
        val registry = container.vault.loadRegistry()
        savedConnections = registry.connections
        savedAccounts = registry.accounts
    }

    fun closeAccounts() {
        showAccounts = false
    }

    fun beginAddConnection() {
        stop()
        stopConversationListSocket()
        showAccounts = false
        showSettings = false
        profile = null
        account = null
        token = null
        client = null
        backend = null
        phase = Phase.Setup
    }

    fun activateAccount(accountId: String) {
        val registry = container.vault.loadRegistry()
        val target = registry.accounts.firstOrNull { it.id == accountId } ?: return
        val targetProfile = registry.connections.firstOrNull { it.id == target.connectionId } ?: return
        var credentials = container.vault.loadCredentials(target.scope) ?: return
        stop()
        stopConversationListSocket()
        this.profile = targetProfile
        this.account = target
        token = credentials.token
        client = null
        backend = null
        conversationPage = 0
        hasMoreConversations = false
        conversations = emptyList()
        firstPageConversationIds = emptySet()
        lastConversationRefreshAt = 0L
        archivedConversations = emptyList()
        messages = emptyList()
        models = emptyList()
        folders = emptyList()
        automations = emptyList()
        automationsTotal = 0
        canLoadMoreAutomations = false
        automationsPage = 1
        automationQuery = ""
        automationStatus = null
        notes = emptyList()
        activeConversationId = null
        composerFocusPending = true
        showAccounts = false
        showSettings = false
        phase = Phase.Chat
        viewModelScope.launch {
            if (targetProfile.kind == BackendKind.OPEN_WEB_UI) {
                credentials = upgradeLegacyOpenWebUICredentials(
                    targetProfile,
                    credentials,
                    target.scope,
                )
                if (account?.scope == target.scope) {
                    token = credentials.token
                }
            }
            ensureAccountScope(targetProfile, target)
            val resolved = container.backend(
                profile = targetProfile,
                token = credentials.token,
                refreshToken = credentials.refreshToken,
                expiresAt = credentials.expiresAt,
                sessionId = credentials.sessionKey,
                onSessionRefreshed = sessionRefreshCallback(target.scope),
            )
            backend = resolved
            attachGatewayDecisionSink(resolved)
            client = resolved as? OpenWebUIClient
            if (client != null) startConversationListSocket()
            restoreGatewayOAuthIfAvailable()
            models = runCatching {
                loadModelsWithCache { resolved.listModels() }
            }.getOrDefault(emptyList())
            applyStoredModel()
            cacheModels(models)
            loadModelPreferences()
            client?.let { resolvedClient ->
                runCatching {
                    val loaded = resolvedClient.listConversations(1)
                    conversations = loaded
                    conversationPage = 1
                    hasMoreConversations = loaded.size >= 60
                    firstPageConversationIds = loaded.map { it.id }.toSet()
                    lastConversationRefreshAt = System.currentTimeMillis()
                    persistConversationSummaries(loaded)
                }
            }
        }
    }

    fun closeSettings() {
        showSettings = false
    }

    fun openBackendAdmin() {
        showBackendAdmin = true
    }

    fun closeBackendAdmin() {
        showBackendAdmin = false
    }

    fun loadBackendAdmin() {
        if (backendLoading) return
        backendLoading = true
        backendError = null
        viewModelScope.launch {
            try {
                when (profile?.kind) {
                    BackendKind.OPEN_WEB_UI -> {
                        backendTools = client?.listTools().orEmpty()
                    }
                    BackendKind.OLLAMA -> {
                        val ollama = backend as? OllamaClient ?: return@launch
                        backendOllamaModels = ollama.listRunningModels()
                    }
                    BackendKind.HERMES -> {
                        val current = profile ?: return@launch
                        val hermes = HermesClient(
                            baseUrl = current.baseUrl,
                            token = token,
                            headers = current.headers,
                        )
                        backendHermesJobs = hermes.listJobs()
                        backendHermesSkills = hermes.listSkills()
                        backendHermesToolsets = hermes.listToolsets()
                    }
                    else -> Unit
                }
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                backendError = userMessage(failure)
            } finally {
                backendLoading = false
            }
        }
    }

    fun removeHostedOAuth(serverID: String) {
        val resolved = client ?: return
        backendError = null
        viewModelScope.launch {
            try {
                resolved.removeHostedMCPOAuth(serverID)
                backendTools = resolved.listTools()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                backendError = userMessage(failure)
            }
        }
    }

    fun pullOllamaModel(name: String) {
        val ollama = backend as? OllamaClient ?: return
        val model = name.trim()
        if (model.isEmpty() || isPullingModel) return
        isPullingModel = true
        ollamaPull = null
        backendError = null
        viewModelScope.launch {
            try {
                ollama.pullModel(model).collect { ollamaPull = it }
                backendOllamaModels = ollama.listRunningModels()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                backendError = userMessage(failure)
            } finally {
                isPullingModel = false
            }
        }
    }

    fun deleteOllamaModel(name: String) {
        val ollama = backend as? OllamaClient ?: return
        backendError = null
        viewModelScope.launch {
            try {
                ollama.deleteModel(name)
                backendOllamaModels = ollama.listRunningModels()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                backendError = userMessage(failure)
            }
        }
    }

    fun signOut() {
        val scope = account?.scope ?: return
        stop()
        stopConversationListSocket()
        container.vault.deleteCredentials(scope)
        token = null
        client = null
        backend = null
        messages = emptyList()
        activeConversationId = null
        selectedToolIds = emptySet()
        composerFolderId = null
        composerTools = emptyList()
        composerToolsError = null
        showSettings = false
        phase = Phase.SignIn
    }

    fun removeConnection() {
        val scope = account?.scope
        val removingProfileId = profile?.id
        viewModelScope.launch {
            stop()
            stopConversationListSocket()
            if (scope != null) {
                container.vault.deleteCredentials(scope)
                runCatching {
                    container.store.deleteAccount(scope.connectionId, scope.accountId)
                }
            }
            val registry = container.vault.loadRegistry()
            val remainingConnections = registry.connections.filterNot {
                it.id == removingProfileId
            }
            val remainingAccounts = registry.accounts.filterNot {
                it.connectionId == removingProfileId
            }
            val next = remainingAccounts.firstOrNull()
            val updated = registry.copy(
                connections = remainingConnections,
                accounts = remainingAccounts,
                activeConnectionId = next?.connectionId,
                activeAccountId = next?.id,
            )
            container.vault.saveRegistry(updated)
            savedConnections = updated.connections
            savedAccounts = updated.accounts
            if (next != null) {
                activateAccount(next.id)
            } else {
                profile = null
                account = null
                token = null
                client = null
                backend = null
                models = emptyList()
                conversations = emptyList()
                messages = emptyList()
                activeConversationId = null
                selectedToolIds = emptySet()
                composerFolderId = null
                composerTools = emptyList()
                composerToolsError = null
                showSettings = false
                phase = Phase.Setup
            }
        }
    }

    /** Persists the server's conversation list so the next launch is instant. */
    private suspend fun persistConversationSummaries(summaries: List<ConversationSummary>) {
        val scope = account?.scope ?: return
        // Prune server summaries that disappeared from the list (archived or
        // deleted elsewhere) without touching local direct-provider history.
        val keep = summaries.mapTo(mutableSetOf()) { it.id }
        runCatching {
            container.store.conversations(scope.connectionId, scope.accountId)
                .filter { it.origin == "server" && it.conversationId !in keep }
                .forEach {
                    container.store.deleteConversation(
                        scope.connectionId,
                        scope.accountId,
                        it.conversationId,
                    )
                }
        }
        summaries.forEach { summary ->
            runCatching {
                container.store.upsertConversation(
                    ConversationEntity(
                        recordKey = "${scope.connectionId}|${scope.accountId}|${summary.id}",
                        connectionId = scope.connectionId,
                        accountId = scope.accountId,
                        conversationId = summary.id,
                        ownership = "server",
                        title = summary.title,
                        model = "",
                        createdAtMs = summary.updatedAt,
                        updatedAtMs = summary.updatedAt,
                        pinned = summary.pinned,
                        archived = false,
                        rawEnvelopeJson = "{}",
                        origin = "server",
                    ),
                )
            }
        }
    }

    private suspend fun loadStoredConversations(): List<ConversationSummary> {
        val scope = account?.scope ?: return emptyList()
        return runCatching {
            container.store.conversations(scope.connectionId, scope.accountId).map {
                ConversationSummary(
                    id = it.conversationId,
                    title = it.title,
                    updatedAt = it.updatedAtMs,
                    pinned = it.pinned,
                    folderId = null,
                    lastReadAt = it.updatedAtMs,
                    active = false,
                )
            }
        }.getOrDefault(emptyList())
    }

    private suspend fun loadStoredDirectMessages(conversationId: String): List<ChatMessage> {
        val scope = account?.scope ?: return emptyList()
        return runCatching {
            container.store.messages(
                scope.connectionId,
                scope.accountId,
                conversationId,
            ).map { message ->
                val names = runCatching {
                    container.store.attachments(
                        scope.connectionId,
                        scope.accountId,
                        conversationId,
                        message.messageId,
                    ).map { attachment -> attachment.name }
                }.getOrDefault(emptyList())
                ChatMessage(
                    id = message.messageId,
                    role = message.role,
                    content = message.content,
                    parentId = message.parentMessageId,
                    timestamp = message.createdAtMs,
                    model = message.model,
                    done = message.doneState != 0,
                    attachmentNames = names,
                )
            }
        }.getOrDefault(emptyList())
    }

    private suspend fun persistDirectConversation(
        scope: com.morphdev.nui.core.connections.AccountScope,
        conversationId: String,
        title: String,
        modelId: String,
        messages: List<ChatMessage>,
    ) {
        val updatedAt = messages.lastOrNull()?.timestamp
            ?: (System.currentTimeMillis() / 1_000)
        runCatching {
            container.store.upsertConversation(
                ConversationEntity(
                    recordKey = "${scope.connectionId}|${scope.accountId}|$conversationId",
                    connectionId = scope.connectionId,
                    accountId = scope.accountId,
                    conversationId = conversationId,
                    ownership = "local",
                    title = title,
                    model = modelId,
                    createdAtMs = messages.firstOrNull()?.timestamp ?: updatedAt,
                    updatedAtMs = updatedAt,
                    rawEnvelopeJson = "{}",
                    origin = "native",
                ),
            )
            messages.forEach { message ->
                container.store.upsertMessage(
                    MessageEntity(
                        recordKey = "${scope.connectionId}|${scope.accountId}|" +
                            "$conversationId|${message.id}",
                        connectionId = scope.connectionId,
                        accountId = scope.accountId,
                        conversationId = conversationId,
                        messageId = message.id,
                        parentMessageId = message.parentId,
                        role = message.role,
                        content = message.content,
                        createdAtMs = message.timestamp,
                        model = message.model,
                        doneState = if (message.done) 1 else 0,
                        payloadJson = message.meta?.toString() ?: "{}",
                        origin = "native",
                    ),
                )
            }
        }
    }

    private suspend fun persistDirectTurn(
        scope: com.morphdev.nui.core.connections.AccountScope,
        conversationId: String,
        assistantId: String,
        userMessageId: String,
        state: String,
        error: String?,
    ) {
        val now = System.currentTimeMillis()
        runCatching {
            container.store.saveTurn(
                TurnEntity(
                    recordKey = "${scope.connectionId}|${scope.accountId}|$assistantId",
                    connectionId = scope.connectionId,
                    accountId = scope.accountId,
                    turnId = assistantId,
                    conversationId = conversationId,
                    userMessageId = userMessageId,
                    assistantMessageId = assistantId,
                    state = state,
                    updatedAtMs = now,
                    terminalAtMs = now,
                    error = error,
                ),
            )
        }
    }

    private fun notifyTurnCompleted() {
        if (chimeOnComplete) {
            chimePlayer.play()
        }
        if (hapticOnComplete) {
            runCatching {
                val vibrator = if (android.os.Build.VERSION.SDK_INT >= 31) {
                    val manager = container.appContext.getSystemService(
                        android.os.VibratorManager::class.java,
                    )
                    manager?.defaultVibrator
                } else {
                    @Suppress("DEPRECATION")
                    container.appContext.getSystemService(
                        android.content.Context.VIBRATOR_SERVICE,
                    ) as? android.os.Vibrator
                }
                if (vibrator != null && vibrator.hasVibrator()) {
                    if (android.os.Build.VERSION.SDK_INT >= 26) {
                        vibrator.vibrate(
                            android.os.VibrationEffect.createOneShot(
                                30,
                                android.os.VibrationEffect.DEFAULT_AMPLITUDE,
                            ),
                        )
                    } else {
                        @Suppress("DEPRECATION")
                        vibrator.vibrate(30)
                    }
                }
            }
        }
    }

    private fun title(prompt: String): String {
        val line = prompt.lineSequence().firstOrNull().orEmpty()
        return line.trim().take(100).ifEmpty { "New Chat" }
    }

    private fun userMessage(error: Throwable): String = when (error) {
        is NuiError -> error.message ?: "Something went wrong."
        else -> error.message ?: "Something went wrong."
    }

    override fun onCleared() {
        stop()
        voiceControllerInstance?.destroy()
        voiceControllerInstance = null
        handsFree?.destroy()
        handsFree = null
        super.onCleared()
    }
}
