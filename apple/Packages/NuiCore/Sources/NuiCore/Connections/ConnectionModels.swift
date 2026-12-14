import Foundation

public enum BackendKind: String, Codable, CaseIterable, Sendable {
    case openWebUI = "openwebui"
    case hermes
    case hermesDesktop = "hermes-desktop"
    case openAI = "openai"
    case ollama
    case openRouter = "openrouter"

    public var displayName: String {
        switch self {
        case .openWebUI: "Open WebUI"
        case .hermes: "Hermes"
        case .hermesDesktop: "Hermes Desktop Gateway"
        case .openAI: "OpenAI compatible"
        case .ollama: "Ollama"
        case .openRouter: "OpenRouter"
        }
    }
}

public struct ConnectionOptions: Codable, Sendable, Equatable {
    public var authMode: String?
    public var apiMode: String?
    public var apiKeyAuthMode: String?
    public var apiVersion: String?
    public var manualModels: [String]
    public var desktopProfile: String?
    public var allowSelfSignedCertificates: Bool
    public var mtlsCertificateChainPEM: String?
    public var mtlsPrivateKeyPEM: String?
    public var mtlsPrivateKeyPassword: String?
    public var ollamaThinkingByModel: [String: Bool]
    public var ollamaKeepAliveByModel: [String: String]
    public var mcpServerConfigs: [MCPServerConfiguration]?

    public init(
        authMode: String? = nil,
        apiMode: String? = nil,
        apiKeyAuthMode: String? = nil,
        apiVersion: String? = nil,
        manualModels: [String] = [],
        desktopProfile: String? = nil,
        allowSelfSignedCertificates: Bool = false,
        mtlsCertificateChainPEM: String? = nil,
        mtlsPrivateKeyPEM: String? = nil,
        mtlsPrivateKeyPassword: String? = nil,
        ollamaThinkingByModel: [String: Bool] = [:],
        ollamaKeepAliveByModel: [String: String] = [:],
        mcpServerConfigs: [MCPServerConfiguration]? = nil
    ) {
        self.authMode = authMode
        self.apiMode = apiMode
        self.apiKeyAuthMode = apiKeyAuthMode
        self.apiVersion = apiVersion
        self.manualModels = manualModels
        self.desktopProfile = desktopProfile
        self.allowSelfSignedCertificates = allowSelfSignedCertificates
        self.mtlsCertificateChainPEM = mtlsCertificateChainPEM
        self.mtlsPrivateKeyPEM = mtlsPrivateKeyPEM
        self.mtlsPrivateKeyPassword = mtlsPrivateKeyPassword
        self.ollamaThinkingByModel = ollamaThinkingByModel
        self.ollamaKeepAliveByModel = ollamaKeepAliveByModel
        self.mcpServerConfigs = mcpServerConfigs
    }
}

public struct ConnectionProfile: Codable, Identifiable, Sendable, Equatable {
    public let id: ConnectionID
    public var name: String
    public let kind: BackendKind
    public let baseURL: String
    public var headers: [String: String]
    public var options: ConnectionOptions

    public init(
        id: ConnectionID = ConnectionID(UUID().uuidString.lowercased()),
        name: String,
        kind: BackendKind,
        baseURL: String,
        headers: [String: String] = [:],
        options: ConnectionOptions = .init()
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.baseURL = baseURL
        self.headers = headers
        self.options = options
    }
}

public struct UserInfo: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var email: String
    public var name: String
    public var role: String
    public var profileImageURL: String?
    public var permissions: JSONValue?

    public init(
        id: String,
        email: String,
        name: String,
        role: String,
        profileImageURL: String? = nil,
        permissions: JSONValue? = nil
    ) {
        self.id = id
        self.email = email
        self.name = name
        self.role = role
        self.profileImageURL = profileImageURL
        self.permissions = permissions
    }

    private enum CodingKeys: String, CodingKey {
        case id, email, name, role, permissions
        case profileImageURL = "profile_image_url"
    }
}

public struct ConnectionAccount: Codable, Identifiable, Sendable, Equatable {
    public let id: AccountID
    public let connectionID: ConnectionID
    public var label: String
    public var user: UserInfo?

    public init(
        id: AccountID = AccountID(UUID().uuidString.lowercased()),
        connectionID: ConnectionID,
        label: String,
        user: UserInfo? = nil
    ) {
        self.id = id
        self.connectionID = connectionID
        self.label = label
        self.user = user
    }

    public var scope: AccountScope {
        AccountScope(connectionID: connectionID, accountID: id)
    }
}

public struct ConnectionRegistry: Codable, Sendable, Equatable {
    public var version: Int
    public var revision: Int
    public var connections: [ConnectionProfile]
    public var accounts: [ConnectionAccount]
    public var activeConnectionID: ConnectionID?
    public var activeAccountID: AccountID?

    public init(
        version: Int = 1,
        revision: Int = 0,
        connections: [ConnectionProfile] = [],
        accounts: [ConnectionAccount] = [],
        activeConnectionID: ConnectionID? = nil,
        activeAccountID: AccountID? = nil
    ) {
        self.version = version
        self.revision = revision
        self.connections = connections
        self.accounts = accounts
        self.activeConnectionID = activeConnectionID
        self.activeAccountID = activeAccountID
    }

    public var activeProfile: ConnectionProfile? {
        guard let activeConnectionID else { return nil }
        return connections.first { $0.id == activeConnectionID }
    }

    public var activeAccount: ConnectionAccount? {
        guard let activeAccountID else { return nil }
        return accounts.first { $0.id == activeAccountID }
    }
}

public struct ConnectionCredentials: Codable, Sendable, Equatable {
    public var token: String?
    public var sessionKey: String?
    public var refreshToken: String?
    public var cookies: String?
    public var expiresAt: Int64?

    public init(
        token: String? = nil,
        sessionKey: String? = nil,
        refreshToken: String? = nil,
        cookies: String? = nil,
        expiresAt: Int64? = nil
    ) {
        self.token = token
        self.sessionKey = sessionKey
        self.refreshToken = refreshToken
        self.cookies = cookies
        self.expiresAt = expiresAt
    }
}
