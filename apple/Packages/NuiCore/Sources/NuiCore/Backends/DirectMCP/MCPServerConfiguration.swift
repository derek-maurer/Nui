import Foundation

/// Non-secret MCP server settings persisted with the connection profile.
/// Headers and bearer tokens live only in the Keychain secret record.
public struct MCPServerConfiguration: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var url: String
    public var enabled: Bool
    public var resourceURL: String?
    public var useOAuth: Bool?

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        url: String,
        enabled: Bool = true,
        resourceURL: String? = nil,
        useOAuth: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.enabled = enabled
        self.resourceURL = resourceURL
        self.useOAuth = useOAuth
    }
}

public struct MCPServerSecrets: Codable, Sendable, Equatable {
    public var headers: [String: String]
    public var bearerToken: String?

    public init(headers: [String: String] = [:], bearerToken: String? = nil) {
        self.headers = headers
        self.bearerToken = bearerToken
    }
}
