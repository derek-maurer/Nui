import Foundation

public struct FolderData: Codable, Sendable, Equatable {
    public var systemPrompt: String?
    public var files: [JSONValue]?
    public var extra: JSONObject

    public init(systemPrompt: String? = nil, files: [JSONValue]? = nil) {
        self.systemPrompt = systemPrompt
        self.files = files
        extra = [:]
    }

    private enum CodingKeys: String, CodingKey {
        case files
        case systemPrompt = "system_prompt"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        systemPrompt = try container.decodeIfPresent(String.self, forKey: .systemPrompt)
        files = try container.decodeIfPresent([JSONValue].self, forKey: .files)
        let all = try decoder.container(keyedBy: AnyCodingKey.self)
        let known: Set<String> = ["system_prompt", "files"]
        var raw: JSONObject = [:]
        for key in all.allKeys where !known.contains(key.stringValue) {
            raw[key.stringValue] = try all.decode(JSONValue.self, forKey: key)
        }
        extra = raw
    }

    public func encode(to encoder: Encoder) throws {
        var dynamic = encoder.container(keyedBy: AnyCodingKey.self)
        for (key, value) in extra {
            try dynamic.encode(value, forKey: AnyCodingKey(key))
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(systemPrompt, forKey: .systemPrompt)
        try container.encodeIfPresent(files, forKey: .files)
    }
}

public struct Folder: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var parentID: String?
    public var isExpanded: Bool
    public var data: FolderData?
    public var createdAt: Int64
    public var updatedAt: Int64
    public var extra: JSONObject

    /// Server-computed unread chat count for this folder (including nested
    /// folders), returned by the folders API and socket events.
    public var unreadCount: Int {
        extra["unread_count"]?.intValue.map(Int.init) ?? 0
    }

    public mutating func setUnreadCount(_ count: Int) {
        extra["unread_count"] = .number(Decimal(max(0, count)))
    }

    public init(
        id: String,
        name: String,
        parentID: String? = nil,
        isExpanded: Bool = false,
        data: FolderData? = nil,
        createdAt: Int64 = 0,
        updatedAt: Int64 = 0
    ) {
        self.id = id
        self.name = name
        self.parentID = parentID
        self.isExpanded = isExpanded
        self.data = data
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        extra = [:]
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, name, data
        case parentID = "parent_id"
        case isExpanded = "is_expanded"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Folder"
        parentID = try container.decodeIfPresent(String.self, forKey: .parentID)
        isExpanded = try container.decodeIfPresent(Bool.self, forKey: .isExpanded) ?? false
        data = try container.decodeIfPresent(FolderData.self, forKey: .data)
        createdAt = try container.decodeIfPresent(Int64.self, forKey: .createdAt) ?? 0
        updatedAt = try container.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? createdAt

        let all = try decoder.container(keyedBy: AnyCodingKey.self)
        let known = Set(CodingKeys.allCases.map(\.rawValue))
        var raw: JSONObject = [:]
        for key in all.allKeys where !known.contains(key.stringValue) {
            raw[key.stringValue] = try all.decode(JSONValue.self, forKey: key)
        }
        extra = raw
    }

    public func encode(to encoder: Encoder) throws {
        var dynamic = encoder.container(keyedBy: AnyCodingKey.self)
        for (key, value) in extra {
            try dynamic.encode(value, forKey: AnyCodingKey(key))
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(parentID, forKey: .parentID)
        try container.encode(isExpanded, forKey: .isExpanded)
        try container.encodeIfPresent(data, forKey: .data)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
    }
}
