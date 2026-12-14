import Foundation

public struct NoteContent: Codable, Sendable, Equatable {
    public var json: JSONValue?
    public var html: String?
    public var md: String?

    public init(json: JSONValue? = nil, html: String? = nil, md: String? = nil) {
        self.json = json
        self.html = html
        self.md = md
    }
}

public struct NoteData: Codable, Sendable, Equatable {
    public var content: NoteContent?
    public var files: [JSONValue]?
    public var versions: [NoteContent]?
    public var extra: JSONObject

    public init(content: NoteContent? = nil, files: [JSONValue]? = nil, versions: [NoteContent]? = nil) {
        self.content = content
        self.files = files
        self.versions = versions
        extra = [:]
    }

    private enum CodingKeys: String, CodingKey {
        case content, files, versions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        content = try container.decodeIfPresent(NoteContent.self, forKey: .content)
        files = try container.decodeIfPresent([JSONValue].self, forKey: .files)
        versions = try container.decodeIfPresent([NoteContent].self, forKey: .versions)
        let all = try decoder.container(keyedBy: AnyCodingKey.self)
        let known: Set<String> = ["content", "files", "versions"]
        var raw: JSONObject = [:]
        for key in all.allKeys where !known.contains(key.stringValue) {
            raw[key.stringValue] = try all.decode(JSONValue.self, forKey: key)
        }
        extra = raw
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: AnyCodingKey.self)
        for (key, value) in extra {
            try container.encode(value, forKey: AnyCodingKey(key))
        }
        var known = encoder.container(keyedBy: CodingKeys.self)
        try known.encodeIfPresent(content, forKey: .content)
        try known.encodeIfPresent(files, forKey: .files)
        try known.encodeIfPresent(versions, forKey: .versions)
    }

    public var markdown: String {
        content?.md ?? ""
    }
}

public struct Note: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var userID: String?
    public var title: String
    public var data: NoteData?
    public var isPinned: Bool
    public var createdAt: Int64
    public var updatedAt: Int64
    public var extra: JSONObject

    public init(
        id: String,
        userID: String? = nil,
        title: String,
        data: NoteData? = nil,
        isPinned: Bool = false,
        createdAt: Int64 = 0,
        updatedAt: Int64 = 0
    ) {
        self.id = id
        self.userID = userID
        self.title = title
        self.data = data
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        extra = [:]
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, title, data
        case userID = "user_id"
        case isPinned = "is_pinned"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        userID = try container.decodeIfPresent(String.self, forKey: .userID)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? "Untitled"
        data = try container.decodeIfPresent(NoteData.self, forKey: .data)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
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
        try container.encodeIfPresent(userID, forKey: .userID)
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(data, forKey: .data)
        try container.encode(isPinned, forKey: .isPinned)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
    }

    public var markdown: String { data?.markdown ?? "" }
}
