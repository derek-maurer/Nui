import Foundation

public struct DirectToolDefinition: Identifiable, Sendable, Equatable {
    public var name: String
    public var description: String
    public var parameters: JSONValue

    public init(name: String, description: String, parameters: JSONValue) {
        self.name = name
        self.description = description
        self.parameters = parameters
    }

    public var id: String { name }

    public var openAIJSON: JSONValue {
        .object([
            "type": .string("function"),
            "function": .object([
                "name": .string(name),
                "description": .string(description),
                "parameters": parameters,
            ]),
        ])
    }

    public var ollamaJSON: JSONValue { openAIJSON }
}

public struct DirectToolCall: Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var arguments: JSONValue

    public init(id: String, name: String, arguments: JSONValue) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}

public struct DirectToolMessage: Sendable, Equatable {
    public var role: String
    public var content: String
    public var toolCalls: [DirectToolCall]
    public var toolCallID: String?
    public var toolName: String?

    public init(
        role: String,
        content: String,
        toolCalls: [DirectToolCall] = [],
        toolCallID: String? = nil,
        toolName: String? = nil
    ) {
        self.role = role
        self.content = content
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
        self.toolName = toolName
    }

    public init(_ message: ChatMessage) {
        self.init(role: message.role, content: message.content)
    }

    public static func assistant(
        content: String,
        toolCalls: [DirectToolCall]
    ) -> DirectToolMessage {
        DirectToolMessage(role: "assistant", content: content, toolCalls: toolCalls)
    }

    public static func tool(
        callID: String,
        name: String,
        content: String
    ) -> DirectToolMessage {
        DirectToolMessage(
            role: "tool",
            content: content,
            toolCallID: callID,
            toolName: name
        )
    }
}

public enum DirectToolRoundEvent: Sendable, Equatable {
    case text(String)
    case reasoning(String)
    case toolCalls([DirectToolCall])
    case completed
    case interrupted(String)
}

public protocol DirectToolRoundProvider: Sendable {
    func streamToolRound(
        model: String,
        messages: [DirectToolMessage],
        tools: [DirectToolDefinition],
        reasoningEffort: String?
    ) -> AsyncThrowingStream<DirectToolRoundEvent, Error>
}

public enum DirectMCPLoopEvent: Sendable, Equatable {
    case text(String)
    case reasoning(String)
    case awaitingApproval(DirectMCPConsentRequest)
    case toolStarted(name: String)
    case toolCompleted(name: String, output: String)
    case toolFailed(name: String, message: String)
    case completed
    case interrupted(String)
}

public struct DirectMCPConsentRequest: Sendable, Equatable {
    public var call: DirectToolCall
    public var serverID: String
    public var serverName: String
    public var serverURL: String
    public var enabled: Bool
    public var headers: [String: String]
    public var staticToken: String?
    public var remoteName: String
}

public enum MCPProviderToolName {
    public static func fnv1a(_ value: String) -> UInt32 {
        var hash: UInt32 = 0x811c_9dc5
        for unit in value.utf16 {
            hash ^= UInt32(unit)
            hash = hash &* 0x0100_0193
        }
        return hash
    }

    public static func hex(_ value: UInt32) -> String {
        String(format: "%08x", value)
    }

    public static func sanitized(_ remote: String, limit: Int = 51) -> String {
        var output = ""
        for scalar in remote.unicodeScalars {
            let value = scalar.value
            let allowed = (48...57).contains(value)
                || (65...90).contains(value)
                || (97...122).contains(value)
                || value == 95
                || value == 45
            output.append(allowed ? Character(String(scalar)) : "_")
        }
        return String(output.prefix(limit))
    }

    public static func base(serverID: String, remote: String) -> String {
        let prefix = "mcp_" + hex(fnv1a(serverID)) + "_" + sanitized(remote)
        return String(prefix.prefix(64))
    }

    public static func collisionName(
        serverID: String,
        remote: String,
        index: Int
    ) -> String {
        let base = String(base(serverID: serverID, remote: remote).prefix(55))
        let suffix = hex(fnv1a("\(serverID)\0\(remote)\0\(index)"))
        return base + "_" + suffix
    }
}
