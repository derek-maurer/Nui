@testable import NuiCore
import XCTest

final class ChatTurnPolicyTests: XCTestCase {
    func testRetryRangeIncludesTriggeringUserAndFollowingAssistant() {
        let messages = [
            message("u1", "user"),
            message("a1", "assistant"),
            message("u2", "user"),
            message("a2", "assistant"),
        ]
        XCTAssertEqual(
            ChatTurnPolicy.retryRange(messages: messages, assistantID: "a2"),
            2..<4
        )
        XCTAssertNil(ChatTurnPolicy.retryRange(messages: messages, assistantID: "missing"))
    }

    func testQueueDrainsOnlyForSettledMatchingConversation() {
        XCTAssertTrue(
            ChatTurnPolicy.shouldDrainQueue(
                terminalError: nil,
                cancelled: false,
                hasPendingAskUser: false,
                hasPendingApproval: false,
                queuedConversationID: "chat-1",
                activeConversationID: "chat-1"
            )
        )
        XCTAssertFalse(
            ChatTurnPolicy.shouldDrainQueue(
                terminalError: "failed",
                cancelled: false,
                hasPendingAskUser: false,
                hasPendingApproval: false,
                queuedConversationID: "chat-1",
                activeConversationID: "chat-1"
            )
        )
        XCTAssertFalse(
            ChatTurnPolicy.shouldDrainQueue(
                terminalError: nil,
                cancelled: false,
                hasPendingAskUser: true,
                hasPendingApproval: false,
                queuedConversationID: "chat-1",
                activeConversationID: "chat-1"
            )
        )
        XCTAssertFalse(
            ChatTurnPolicy.shouldDrainQueue(
                terminalError: nil,
                cancelled: false,
                hasPendingAskUser: false,
                hasPendingApproval: false,
                queuedConversationID: "chat-1",
                activeConversationID: "chat-2"
            )
        )
    }

    func testReconnectTerminationClassification() {
        XCTAssertEqual(ChatTurnPolicy.classify(nil), .completed)
        XCTAssertEqual(ChatTurnPolicy.classify(NuiError.cancelled), .cancelled)
        XCTAssertEqual(ChatTurnPolicy.classify(NuiError.network("offline")), .interrupted)
        XCTAssertEqual(ChatTurnPolicy.classify(NuiError.timeout("slow")), .interrupted)
        XCTAssertEqual(ChatTurnPolicy.classify(NuiError.remote("bad", code: 400)), .failed)
    }

    private func message(_ id: String, _ role: String) -> ChatMessage {
        ChatMessage(
            id: id,
            role: role,
            content: id,
            parentID: nil,
            timestamp: 0,
            model: nil,
            done: true,
            raw: [:]
        )
    }
}
