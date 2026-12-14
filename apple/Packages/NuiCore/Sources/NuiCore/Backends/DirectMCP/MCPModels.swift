import Foundation

public struct MCPServerDefinition: Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var url: String
    public var headers: [String: String]
    public var bearerToken: String?
    public var enabled: Bool
    public var resourceURL: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        url: String,
        headers: [String: String] = [:],
        bearerToken: String? = nil,
        enabled: Bool = true,
        resourceURL: String? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.headers = headers
        self.bearerToken = bearerToken
        self.enabled = enabled
        self.resourceURL = resourceURL
    }
}

public struct MCPTool: Identifiable, Sendable, Equatable {
    public var name: String
    public var description: String
    public var inputSchema: JSONValue
    public var raw: JSONObject

    public init(
        name: String,
        description: String = "",
        inputSchema: JSONValue = .object([:]),
        raw: JSONObject = [:]
    ) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
        self.raw = raw
    }

    public var id: String { name }
}

public struct MCPToolResult: Sendable, Equatable {
    public var content: [JSONValue]
    public var isError: Bool
    public var raw: JSONObject

    public init(content: [JSONValue], isError: Bool = false, raw: JSONObject = [:]) {
        self.content = content
        self.isError = isError
        self.raw = raw
    }
}

public struct MCPInitializeResult: Sendable, Equatable {
    public var protocolVersion: String
    public var sessionID: String?
    public var raw: JSONValue
}
