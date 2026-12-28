import Foundation

/// A user-room `events` frame that affects the conversation list. Open WebUI
/// publishes both single-chat read updates and active-generation state over
/// Socket.IO rather than REST.
public enum ConversationListSocketEvent: Sendable, Equatable {
    case chatActive(chatID: String?, active: Bool, folderID: String?)
    case chatList(
        chatID: String?,
        lastReadAt: Int64?,
        folderID: String?,
        folderUnreadCounts: [String: Int]
    )

    public init?(payload: JSONValue) {
        guard let object = payload.objectValue,
              let envelope = object["data"]?.objectValue,
              let type = envelope["type"]?.stringValue
        else { return nil }

        let topChatID = object["chat_id"]?.stringValue
        switch type {
        case "chat:active":
            let data = envelope["data"]?.objectValue ?? [:]
            self = .chatActive(
                chatID: topChatID ?? data["chat_id"]?.stringValue,
                active: data["active"]?.boolValue ?? false,
                folderID: data["folder_id"]?.stringValue
            )
        case "chat:list":
            let data = envelope["data"]?.objectValue ?? [:]
            var unreadCounts: [String: Int] = [:]
            if case .object(let raw)? = data["folder_unread_counts"] {
                for (folderID, value) in raw {
                    if let count = value.intValue {
                        unreadCounts[folderID] = Int(count)
                    }
                }
            }
            self = .chatList(
                chatID: data["chat_id"]?.stringValue ?? topChatID,
                lastReadAt: data["last_read_at"]?.intValue,
                folderID: data["folder_id"]?.stringValue,
                folderUnreadCounts: unreadCounts
            )
        default:
            return nil
        }
    }
}

public extension OpenWebUISocketClient {
    /// Marks one conversation read on the server. Open WebUI only exposes this
    /// over Socket.IO (`events:chat`); there is no per-chat REST read endpoint.
    func sendConversationRead(chatID: String) async throws {
        try await sendEvent(
            "events:chat",
            payload: .object([
                "chat_id": .string(chatID),
                "data": .object([
                    "type": .string("last_read_at"),
                ]),
            ])
        )
    }
}
