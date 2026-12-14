import Foundation

/// Administrative surfaces that are actually available for the active
/// backend and account. Anything flagged false must not be rendered.
public struct AdministrationCapabilities: Sendable, Equatable {
    public var jobs: Bool
    public var bots: Bool
    public var mcpServers: Bool
    public var mcpOAuth: Bool
    public var tools: Bool
    public var skills: Bool
    public var toolsets: Bool
    public var commands: Bool
    public var ollamaModels: Bool

    public init(
        jobs: Bool = false,
        bots: Bool = false,
        mcpServers: Bool = false,
        mcpOAuth: Bool = false,
        tools: Bool = false,
        skills: Bool = false,
        toolsets: Bool = false,
        commands: Bool = false,
        ollamaModels: Bool = false
    ) {
        self.jobs = jobs
        self.bots = bots
        self.mcpServers = mcpServers
        self.mcpOAuth = mcpOAuth
        self.tools = tools
        self.skills = skills
        self.toolsets = toolsets
        self.commands = commands
        self.ollamaModels = ollamaModels
    }

    public static let none = AdministrationCapabilities()

    public var hasAny: Bool {
        jobs || bots || mcpServers || mcpOAuth || tools || skills
            || toolsets || commands || ollamaModels
    }

    public static func resolve(
        kind: BackendKind,
        user: UserInfo? = nil,
        configuration: ServerConfiguration? = nil
    ) -> AdministrationCapabilities {
        switch kind {
        case .openWebUI:
            let isAdmin = user?.role.lowercased() == "admin"
            guard isAdmin else { return .none }
            return AdministrationCapabilities(
                mcpOAuth: true,
                tools: true
            )
        case .ollama:
            return AdministrationCapabilities(ollamaModels: true)
        case .openAI, .openRouter:
            return .none
        case .hermes:
            return AdministrationCapabilities(jobs: true, skills: true, toolsets: true)
        case .hermesDesktop:
            return AdministrationCapabilities(
                jobs: true,
                bots: true,
                mcpServers: true,
                skills: true,
                toolsets: true,
                commands: true
            )
        }
    }
}

/// Minimal, tolerant view of `GET /api/config`. Unknown fields are kept so
/// callers can inspect new server flags without a decoder change.
public struct ServerConfiguration: Sendable, Equatable {
    public var raw: JSONValue
    public var features: FeatureFlags
    public var audio: AudioFlags

    public init(raw: JSONValue) {
        self.raw = raw
        self.features = FeatureFlags(raw: raw["features"])
        self.audio = AudioFlags(raw: raw["audio"])
    }

    /// Web search must be enabled server-side and not denied by the user's
    /// permission set.
    public var webSearchAvailable: Bool {
        guard features.enableWebSearch == true else { return false }
        return raw["permissions"]?["features"]?["web_search"]?.boolValue != false
    }

    public struct FeatureFlags: Sendable, Equatable {
        public var enableWebSearch: Bool?
        public var enableNotes: Bool?
        public var enableAutomations: Bool?
        public var enableChannels: Bool?
        public var enableToolPermissions: Bool?

        public init(raw: JSONValue?) {
            enableWebSearch = raw?["enable_web_search"]?.boolValue
            enableNotes = raw?["enable_notes"]?.boolValue
            enableAutomations = raw?["enable_automations"]?.boolValue
            enableChannels = raw?["enable_channels"]?.boolValue
            enableToolPermissions = raw?["enable_tool_permissions"]?.boolValue
        }
    }

    public struct AudioFlags: Sendable, Equatable {
        public var realtimeEnabled: Bool

        public init(raw: JSONValue?) {
            realtimeEnabled = raw?["realtime"]?["enabled"]?.boolValue ?? false
        }
    }
}

public struct OpenWebUITool: Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var toolDescription: String?
    public var content: String?
    public var authenticated: Bool
    public var raw: JSONObject

    public init(
        id: String,
        name: String,
        toolDescription: String? = nil,
        content: String? = nil,
        authenticated: Bool = true,
        raw: JSONObject = [:]
    ) {
        self.id = id
        self.name = name
        self.toolDescription = toolDescription
        self.content = content
        self.authenticated = authenticated
        self.raw = raw
    }

    public init?(raw value: JSONValue) {
        guard let object = value.objectValue,
              let id = object["id"]?.stringValue,
              !id.isEmpty
        else { return nil }
        self.id = id
        self.name = object["name"]?.stringValue ?? id
        self.toolDescription = object["meta"]?["description"]?.stringValue
        self.content = object["content"]?.stringValue
        self.authenticated = object["authenticated"]?.boolValue ?? true
        self.raw = object
    }
}

public struct OllamaModelInfo: Identifiable, Sendable, Equatable {
    public var id: String
    public var size: Int64
    public var vramSize: Int64
    public var expiresAt: String?

    public init(id: String, size: Int64 = 0, vramSize: Int64 = 0, expiresAt: String? = nil) {
        self.id = id
        self.size = size
        self.vramSize = vramSize
        self.expiresAt = expiresAt
    }

    public init?(raw value: JSONValue) {
        guard let object = value.objectValue,
              let name = object["name"]?.stringValue ?? object["model"]?.stringValue
        else { return nil }
        self.id = name
        self.size = object["size"]?.intValue ?? 0
        self.vramSize = object["size_vram"]?.intValue ?? 0
        self.expiresAt = object["expires_at"]?.stringValue
    }
}

public struct OllamaPullProgress: Sendable, Equatable {
    public var status: String
    public var completed: Int64
    public var total: Int64

    public init(status: String, completed: Int64 = 0, total: Int64 = 0) {
        self.status = status
        self.completed = completed
        self.total = total
    }

    public var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1, Double(completed) / Double(total))
    }
}
