import Foundation

public struct ConversationSummary: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var createdAt: Int64
    public var updatedAt: Int64
    public var model: String?
    public var folderID: String?
    public var pinned: Bool
    public var archived: Bool
    /// Epoch seconds of the last time the user viewed this chat, matching
    /// Open WebUI's `Chat.last_read_at`.
    public var lastReadAt: Int64?
    /// True while the server has an active generation task for this chat.
    public var active: Bool

    public var isUnread: Bool {
        guard !active else { return false }
        guard let lastReadAt else { return true }
        return updatedAt > lastReadAt
    }

    public init(
        id: String,
        title: String,
        createdAt: Int64 = 0,
        updatedAt: Int64 = 0,
        model: String? = nil,
        folderID: String? = nil,
        pinned: Bool = false,
        archived: Bool = false,
        lastReadAt: Int64? = nil,
        active: Bool = false
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.model = model
        self.folderID = folderID
        self.pinned = pinned
        self.archived = archived
        self.lastReadAt = lastReadAt
        self.active = active
    }

    public mutating func markRead(at timestamp: Int64) {
        lastReadAt = max(lastReadAt ?? 0, timestamp)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, pinned, archived, active
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case folderID = "folder_id"
        case lastReadAt = "last_read_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? "New Chat"
        createdAt = try container.decodeIfPresent(Int64.self, forKey: .createdAt) ?? 0
        updatedAt = try container.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? createdAt
        folderID = try container.decodeIfPresent(String.self, forKey: .folderID)
        pinned = try container.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        archived = try container.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        lastReadAt = try container.decodeIfPresent(Int64.self, forKey: .lastReadAt)
        active = try container.decodeIfPresent(Bool.self, forKey: .active) ?? false
        model = nil
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encodeIfPresent(folderID, forKey: .folderID)
        try container.encode(pinned, forKey: .pinned)
        try container.encode(archived, forKey: .archived)
        try container.encodeIfPresent(lastReadAt, forKey: .lastReadAt)
        try container.encode(active, forKey: .active)
    }
}

public struct ChatMessage: Identifiable, Sendable, Equatable {
    public var id: String
    public var role: String
    public var content: String
    public var parentID: String?
    public var timestamp: Int64
    public var model: String?
    public var done: Bool
    public var reasoning: String?
    public var errorMessage: String?
    public var raw: JSONObject

    public init(
        id: String,
        role: String,
        content: String,
        parentID: String?,
        timestamp: Int64,
        model: String?,
        done: Bool,
        reasoning: String? = nil,
        errorMessage: String? = nil,
        raw: JSONObject
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.parentID = parentID
        self.timestamp = timestamp
        self.model = model
        self.done = done
        self.reasoning = reasoning
        self.errorMessage = errorMessage
        self.raw = raw
    }
}

public struct ChatSnapshot: Sendable, Equatable {
    public var conversationID: String
    public var title: String
    public var models: [String]
    public var messages: [ChatMessage]
    public var rawRoot: JSONObject?
    public var rawChat: JSONObject?

    public init(
        conversationID: String,
        title: String,
        models: [String],
        messages: [ChatMessage],
        rawRoot: JSONObject? = nil,
        rawChat: JSONObject? = nil
    ) {
        self.conversationID = conversationID
        self.title = title
        self.models = models
        self.messages = messages
        self.rawRoot = rawRoot
        self.rawChat = rawChat
    }
}

public struct ChatModel: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: String
    public var name: String
    public var ownedBy: String
    public var isDirect: Bool

    public init(id: String, name: String, ownedBy: String, isDirect: Bool = false) {
        self.id = id
        self.name = name
        self.ownedBy = ownedBy
        self.isDirect = isDirect
    }

    private enum CodingKeys: String, CodingKey {
        case id, name
        case ownedBy = "owned_by"
        case isDirect = "direct"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? id
        ownedBy = try container.decodeIfPresent(String.self, forKey: .ownedBy) ?? "unknown"
        isDirect = try container.decodeIfPresent(Bool.self, forKey: .isDirect) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(ownedBy, forKey: .ownedBy)
        try container.encode(isDirect, forKey: .isDirect)
    }
}

public enum ChatStreamEvent: Sendable, Equatable {
    case text(String)
    case reasoning(String)
    case sources(JSONValue)
    case status(String)
    case done
    case interrupted(String)
}
