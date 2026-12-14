import Foundation

/// Pending Hermes Gateway decision surfaced by approval/clarify/sudo/secret/MCP
/// request events.
public struct HermesGatewayPendingDecision: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable {
        case approval
        case clarify
        case sudo
        case secret
        case mcpSetup = "mcp-setup"

        public var displayName: String {
            switch self {
            case .approval: "Approval"
            case .clarify: "Clarification"
            case .sudo: "Sudo password"
            case .secret: "Secret"
            case .mcpSetup: "MCP setup"
            }
        }
    }

    public var sessionID: String
    public var requestID: String
    public var kind: Kind
    public var prompt: String
    public var choices: [String]

    public var id: String { "\(sessionID)|\(requestID)" }

    public init(
        sessionID: String,
        requestID: String,
        kind: Kind,
        prompt: String,
        choices: [String] = []
    ) {
        self.sessionID = sessionID
        self.requestID = requestID
        self.kind = kind
        self.prompt = prompt
        self.choices = choices
    }

    public init?(event: HermesGatewayEvent) {
        let type = event.type.lowercased()
        let kind: Kind
        switch type {
        case "approval.request": kind = .approval
        case "clarify.request": kind = .clarify
        case "sudo.request": kind = .sudo
        case "secret.request": kind = .secret
        case "mcp.setup.request": kind = .mcpSetup
        default: return nil
        }
        guard let payload = event.payload.objectValue else { return nil }
        let session = event.sessionID
            ?? payload["session_id"]?.stringValue
            ?? payload["sessionId"]?.stringValue
        let request = payload["request_id"]?.stringValue
            ?? payload["requestId"]?.stringValue
            ?? payload["id"]?.stringValue
        guard let session, let request else { return nil }
        let prompt = payload["prompt"]?.stringValue
            ?? payload["message"]?.stringValue
            ?? payload["question"]?.stringValue
            ?? payload["description"]?.stringValue
            ?? kind.displayName
        let choices = payload["choices"]?.arrayValue?.compactMap(\.stringValue)
            ?? payload["options"]?.arrayValue?.compactMap(\.stringValue)
            ?? []
        self.init(
            sessionID: session,
            requestID: request,
            kind: kind,
            prompt: prompt,
            choices: choices
        )
    }

    public func payloadJSON() -> String {
        let value = JSONValue.object([
            "session_id": .string(sessionID),
            "request_id": .string(requestID),
            "kind": .string(kind.rawValue),
            "prompt": .string(prompt),
            "choices": .array(choices.map { .string($0) }),
        ])
        guard let data = try? JSONEncoder.nui.encode(value),
              let text = String(data: data, encoding: .utf8)
        else { return "{}" }
        return text
    }

    public static func fromStoredPayload(_ payloadJSON: String) -> HermesGatewayPendingDecision? {
        guard let data = payloadJSON.data(using: .utf8),
              let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data),
              let object = root.objectValue,
              let session = object["session_id"]?.stringValue,
              let request = object["request_id"]?.stringValue,
              let kindRaw = object["kind"]?.stringValue,
              let kind = Kind(rawValue: kindRaw)
        else { return nil }
        return HermesGatewayPendingDecision(
            sessionID: session,
            requestID: request,
            kind: kind,
            prompt: object["prompt"]?.stringValue ?? kind.displayName,
            choices: object["choices"]?.arrayValue?.compactMap(\.stringValue) ?? []
        )
    }
}
