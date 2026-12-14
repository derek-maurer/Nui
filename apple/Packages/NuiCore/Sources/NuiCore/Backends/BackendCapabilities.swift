import Foundation

/// Feature surface exposed by a backend kind. The UI uses this to hide
/// server-only features instead of presenting actions that cannot work.
public struct BackendCapabilities: Sendable, Equatable {
    public var signIn: Bool
    public var modelDiscovery: Bool
    public var chatStreaming: Bool
    public var serverConversations: Bool
    public var folders: Bool
    public var notes: Bool
    public var automations: Bool
    public var attachments: Bool
    public var realtimeVoice: Bool
    public var toolApprovals: Bool
    public var administration: Bool

    public init(
        signIn: Bool,
        modelDiscovery: Bool,
        chatStreaming: Bool,
        serverConversations: Bool,
        folders: Bool,
        notes: Bool,
        automations: Bool,
        attachments: Bool,
        realtimeVoice: Bool,
        toolApprovals: Bool,
        administration: Bool
    ) {
        self.signIn = signIn
        self.modelDiscovery = modelDiscovery
        self.chatStreaming = chatStreaming
        self.serverConversations = serverConversations
        self.folders = folders
        self.notes = notes
        self.automations = automations
        self.attachments = attachments
        self.realtimeVoice = realtimeVoice
        self.toolApprovals = toolApprovals
        self.administration = administration
    }

    public static let none = BackendCapabilities(
        signIn: false,
        modelDiscovery: false,
        chatStreaming: false,
        serverConversations: false,
        folders: false,
        notes: false,
        automations: false,
        attachments: false,
        realtimeVoice: false,
        toolApprovals: false,
        administration: false
    )
}

public extension BackendKind {
    var capabilities: BackendCapabilities {
        switch self {
        case .openWebUI:
            BackendCapabilities(
                signIn: true,
                modelDiscovery: true,
                chatStreaming: true,
                serverConversations: true,
                folders: true,
                notes: true,
                automations: true,
                attachments: true,
                realtimeVoice: true,
                toolApprovals: true,
                administration: true
            )
        case .hermes:
            BackendCapabilities(
                signIn: false,
                modelDiscovery: true,
                chatStreaming: true,
                serverConversations: false,
                folders: false,
                notes: false,
                automations: false,
                attachments: false,
                realtimeVoice: false,
                toolApprovals: true,
                administration: true
            )
        case .hermesDesktop:
            BackendCapabilities(
                signIn: false,
                modelDiscovery: true,
                chatStreaming: true,
                serverConversations: false,
                folders: false,
                notes: false,
                automations: false,
                attachments: true,
                realtimeVoice: false,
                toolApprovals: true,
                administration: true
            )
        case .openAI, .openRouter:
            BackendCapabilities(
                signIn: false,
                modelDiscovery: true,
                chatStreaming: true,
                serverConversations: false,
                folders: false,
                notes: false,
                automations: false,
                attachments: false,
                realtimeVoice: false,
                toolApprovals: false,
                administration: false
            )
        case .ollama:
            BackendCapabilities(
                signIn: false,
                modelDiscovery: true,
                chatStreaming: true,
                serverConversations: false,
                folders: false,
                notes: false,
                automations: false,
                attachments: false,
                realtimeVoice: false,
                toolApprovals: false,
                administration: false
            )
        }
    }

    /// Whether this build has a native client for the backend.
    var isImplemented: Bool {
        switch self {
        case .openWebUI, .openAI, .openRouter, .ollama, .hermes, .hermesDesktop: true
        }
    }

    /// Direct providers speak their own HTTP API and have no Open WebUI
    /// server features.
    var isDirectProvider: Bool {
        switch self {
        case .openAI, .openRouter, .ollama, .hermes, .hermesDesktop: true
        case .openWebUI: false
        }
    }
}

public enum DirectClientFactory {
    public static func make(
        profile: ConnectionProfile,
        token: String?,
        session: URLSession? = nil,
        onGatewayDecision: (@Sendable (HermesGatewayPendingDecision) -> Void)? = nil
    ) throws -> DirectChatClient? {
        switch profile.kind {
        case .openAI:
            return try OpenAICompatibleClient(
                baseURL: profile.baseURL,
                kind: .openAI,
                token: token,
                authMode: profile.options.apiKeyAuthMode ?? "bearer",
                apiVersion: profile.options.apiVersion,
                customHeaders: profile.headers,
                session: session
            )
        case .openRouter:
            return try OpenAICompatibleClient(
                baseURL: profile.baseURL,
                kind: .openRouter,
                token: token,
                authMode: "bearer",
                apiVersion: nil,
                customHeaders: profile.headers,
                session: session
            )
        case .ollama:
            return try OllamaClient(
                baseURL: profile.baseURL,
                token: token,
                customHeaders: profile.headers,
                session: session
            )
        case .hermes:
            return HermesDirectChatAdapter(
                client: try HermesResponsesClient(
                    baseURL: profile.baseURL,
                    token: token,
                    customHeaders: profile.headers,
                    session: session
                )
            )
        case .hermesDesktop:
            let adapter = HermesGatewayDirectChatAdapter(
                client: try HermesGatewayClient(
                    baseURL: profile.baseURL,
                    token: token,
                    customHeaders: profile.headers,
                    session: session
                )
            )
            adapter.onDecision = onGatewayDecision
            return adapter
        case .openWebUI:
            return nil
        }
    }
}
