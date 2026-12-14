import Foundation
import SwiftData
@testable import NuiCore
import XCTest

@MainActor
final class StoreCrudTests: XCTestCase {
    private func store() throws -> NuiStore {
        let container = try ModelContainer(
            for: Schema(NuiStoreSchema.allModels),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return NuiStore(context: ModelContext(container))
    }

    func testConversationAndMessageRoundTrip() throws {
        let store = try store()
        let conversation = ConversationRecord(
            connectionID: "c", accountID: "a", conversationID: "chat",
            ownership: "local", title: "First", model: "m", createdAtMs: 0,
            updatedAtMs: 5, rawEnvelopeJSON: "{}", origin: "native"
        )
        XCTAssertTrue(try store.upsertConversation(conversation))
        try store.upsertMessage(
            MessageRecord(
                connectionID: "c", accountID: "a", conversationID: "chat",
                messageID: "b", parentMessageID: "a", role: "assistant",
                content: "second", createdAtMs: 2, model: "m", payloadJSON: "{}"
            )
        )
        try store.upsertMessage(
            MessageRecord(
                connectionID: "c", accountID: "a", conversationID: "chat",
                messageID: "a", parentMessageID: nil, role: "user",
                content: "first", createdAtMs: 1, model: nil, payloadJSON: "{\"x\":1}"
            )
        )
        var loaded = try store.conversations(connectionID: "c", accountID: "a")
        XCTAssertEqual(loaded.map(\.conversationID), ["chat"])
        let messages = try store.messages(connectionID: "c", accountID: "a", conversationID: "chat")
        XCTAssertEqual(messages.map(\.messageID), ["a", "b"])
        XCTAssertEqual(messages[1].parentMessageID, "a")

        // Update on re-save, then delete cascades messages.
        let renamed = ConversationRecord(
            connectionID: "c", accountID: "a", conversationID: "chat",
            ownership: "local", title: "Renamed", model: "m2", createdAtMs: 0,
            updatedAtMs: 9, rawEnvelopeJSON: "{\"v\":2}", origin: "native"
        )
        XCTAssertFalse(try store.upsertConversation(renamed))
        loaded = try store.conversations(connectionID: "c", accountID: "a")
        XCTAssertEqual(loaded.first?.title, "Renamed")
        XCTAssertEqual(loaded.first?.model, "m2")

        try store.deleteConversation(recordKey: conversation.recordKey)
        XCTAssertTrue(try store.conversations(connectionID: "c", accountID: "a").isEmpty)
        XCTAssertTrue(
            try store.messages(connectionID: "c", accountID: "a", conversationID: "chat").isEmpty
        )
    }

    func testBatchConversationUpsertInsertsAndUpdates() throws {
        let store = try store()
        let first = ConversationRecord(
            connectionID: "c", accountID: "a", conversationID: "chat-1",
            ownership: "server", title: "First", model: "m", createdAtMs: 1,
            updatedAtMs: 5, rawEnvelopeJSON: "{}", origin: "server"
        )
        let second = ConversationRecord(
            connectionID: "c", accountID: "a", conversationID: "chat-2",
            ownership: "server", title: "Second", model: "m", createdAtMs: 2,
            updatedAtMs: 8, rawEnvelopeJSON: "{}", origin: "server"
        )
        try store.upsertConversations([first, second])
        var loaded = try store.conversations(connectionID: "c", accountID: "a")
        XCTAssertEqual(loaded.map(\.conversationID), ["chat-2", "chat-1"])

        let renamed = ConversationRecord(
            connectionID: "c", accountID: "a", conversationID: "chat-1",
            ownership: "server", title: "Renamed", model: "m2", createdAtMs: 1,
            updatedAtMs: 9, rawEnvelopeJSON: "{\"v\":2}", origin: "server"
        )
        try store.upsertConversations([renamed])
        loaded = try store.conversations(connectionID: "c", accountID: "a")
        XCTAssertEqual(loaded.count, 2)
        XCTAssertEqual(loaded.first?.conversationID, "chat-1")
        XCTAssertEqual(loaded.first?.title, "Renamed")
        XCTAssertEqual(loaded.first?.model, "m2")
    }

    func testAttachmentCrudAndOrdering() throws {
        let store = try store()
        let first = AttachmentRecord(
            connectionID: "c", accountID: "a", conversationID: "chat",
            messageID: "m", attachmentKey: "one", ordinal: 1, name: "one.png"
        )
        let second = AttachmentRecord(
            connectionID: "c", accountID: "a", conversationID: "chat",
            messageID: "m", attachmentKey: "zero", ordinal: 0, name: "zero.png"
        )
        XCTAssertTrue(try store.saveAttachment(first))
        XCTAssertTrue(try store.saveAttachment(second))
        XCTAssertFalse(try store.saveAttachment(first))
        let rows = try store.attachments(
            connectionID: "c", accountID: "a", conversationID: "chat", messageID: "m"
        )
        XCTAssertEqual(rows.map(\.name), ["zero.png", "one.png"])
        try store.updateAttachmentStatus(recordKey: first.recordKey, status: "failed")
        XCTAssertEqual(
            try store.attachments(
                connectionID: "c", accountID: "a", conversationID: "chat", messageID: "m"
            ).first { $0.attachmentKey == "one" }?.status,
            "failed"
        )
    }

    func testTurnLifecycle() throws {
        let store = try store()
        let turn = TurnRecord(
            connectionID: "c", accountID: "a", turnID: "t1", conversationID: "chat",
            userMessageID: "u", assistantMessageID: "asst", state: "streaming", updatedAtMs: 10
        )
        XCTAssertTrue(try store.saveTurn(turn))
        XCTAssertFalse(try store.saveTurn(turn))
        XCTAssertEqual(
            try store.activeTurn(connectionID: "c", accountID: "a", conversationID: "chat")?.turnID,
            "t1"
        )
        try store.closeTurn(recordKey: turn.recordKey, state: "completed", atMs: 20)
        XCTAssertNil(
            try store.activeTurn(connectionID: "c", accountID: "a", conversationID: "chat")
        )
        let loaded = try store.turn(turnID: "t1", connectionID: "c", accountID: "a")
        XCTAssertEqual(loaded?.state, "completed")
        XCTAssertEqual(loaded?.terminalAtMs, 20)
    }

    func testQueueUpsertAndClear() throws {
        let store = try store()
        let queued = QueuedMessageRecord(
            connectionID: "c", accountID: "a", conversationID: "chat",
            queueMessageID: "q1", content: "first"
        )
        XCTAssertTrue(try store.saveQueuedMessage(queued))
        let updated = QueuedMessageRecord(
            connectionID: "c", accountID: "a", conversationID: "chat",
            queueMessageID: "q2", content: "second"
        )
        XCTAssertFalse(try store.saveQueuedMessage(updated))
        XCTAssertEqual(
            try store.queuedMessage(connectionID: "c", accountID: "a", conversationID: "chat")?.content,
            "second"
        )
        try store.clearQueue(connectionID: "c", accountID: "a", conversationID: "chat")
        XCTAssertNil(
            try store.queuedMessage(connectionID: "c", accountID: "a", conversationID: "chat")
        )
    }

    func testRemoteResourceSummaryDoesNotOverwriteDetail() throws {
        let store = try store()
        let detail = RemoteResourceRecord(
            connectionID: "c", accountID: "a", kind: "model", resourceID: "m1",
            representation: "detail", payloadJSON: "{\"detail\":true}", lastUsedAtMs: 5
        )
        XCTAssertTrue(try store.upsertRemoteResource(detail))
        let summary = RemoteResourceRecord(
            connectionID: "c", accountID: "a", kind: "model", resourceID: "m1",
            representation: "summary", payloadJSON: "{\"summary\":true}", lastUsedAtMs: 9
        )
        XCTAssertFalse(try store.upsertRemoteResource(summary))
        let rows = try store.resources(connectionID: "c", accountID: "a", kind: "model")
        XCTAssertEqual(rows.single?.payloadJSON, "{\"detail\":true}")
        XCTAssertEqual(rows.single?.representation, "detail")
    }

    func testPreferencesAndModelPins() throws {
        let store = try store()
        try store.saveAccountPreference(
            AccountPreferenceRecord(
                connectionID: "c", accountID: "a", selectedModelID: "m1", updatedAtMs: 1
            )
        )
        try store.saveAccountPreference(
            AccountPreferenceRecord(
                connectionID: "c", accountID: "a", selectedModelID: "m2", updatedAtMs: 2
            )
        )
        XCTAssertEqual(
            try store.accountPreference(connectionID: "c", accountID: "a")?.selectedModelID,
            "m2"
        )

        try store.setModelPreference(
            connectionID: "c", accountID: "a", modelID: "m2",
            thinkingJSON: "null", pinnedOrder: 1, updatedAtMs: 2
        )
        try store.setModelPreference(
            connectionID: "c", accountID: "a", modelID: "m1",
            thinkingJSON: nil, pinnedOrder: 0, updatedAtMs: 2
        )
        let pins = try store.modelPreferences(connectionID: "c", accountID: "a")
        XCTAssertEqual(pins.map(\.modelID), ["m1", "m2"])
        XCTAssertEqual(pins.last?.thinkingJSON, "null")
    }

    func testGatewayDecisionsResolveAndClear() throws {
        let store = try store()
        let decision = GatewayDecisionRecord(
            connectionID: "c", accountID: "a", sessionID: "s", decisionID: "d1",
            kind: "approval", payloadJSON: "{}", createdAtMs: 10
        )
        XCTAssertTrue(try store.saveGatewayDecision(decision))
        XCTAssertFalse(try store.saveGatewayDecision(decision))
        XCTAssertEqual(
            try store.gatewayDecisions(connectionID: "c", accountID: "a", sessionID: "s").count,
            1
        )
        XCTAssertEqual(
            try store.gatewayDecisions(connectionID: "c", accountID: "a").count,
            1
        )
        try store.resolveGatewayDecision(recordKey: decision.recordKey)
        XCTAssertTrue(
            try store.gatewayDecisions(connectionID: "c", accountID: "a", sessionID: "s").isEmpty
        )
        XCTAssertTrue(
            try store.gatewayDecisions(connectionID: "c", accountID: "a").isEmpty
        )
        try store.deleteGatewayDecisions(connectionID: "c", accountID: "a", sessionID: "s")
    }

    func testGatewayDecisionBoundsAndTTL() throws {
        let store = try store()
        for index in 0..<70 {
            _ = try store.saveGatewayDecision(
                GatewayDecisionRecord(
                    connectionID: "c", accountID: "a", sessionID: "s",
                    decisionID: "d\(index)", kind: "approval", payloadJSON: "{}",
                    createdAtMs: Int64(index)
                )
            )
        }
        try store.pruneGatewayDecisions(connectionID: "c", accountID: "a", nowMs: 100)
        let kept = try store.gatewayDecisions(connectionID: "c", accountID: "a")
        XCTAssertEqual(kept.count, 64)
        XCTAssertFalse(kept.contains { $0.decisionID == "d0" })
        XCTAssertTrue(kept.contains { $0.decisionID == "d69" })

        _ = try store.saveGatewayDecision(
            GatewayDecisionRecord(
                connectionID: "c", accountID: "a", sessionID: "s",
                decisionID: "expired", kind: "approval", payloadJSON: "{}",
                createdAtMs: 0
            )
        )
        try store.pruneGatewayDecisions(
            connectionID: "c", accountID: "a",
            nowMs: NuiStore.gatewayDecisionTTLMs + 1
        )
        XCTAssertFalse(
            try store.gatewayDecisions(connectionID: "c", accountID: "a")
                .contains { $0.decisionID == "expired" }
        )
    }

    func testDeleteAccountScopesAllRecords() throws {
        let store = try store()
        try store.saveAttachment(
            AttachmentRecord(
                connectionID: "c", accountID: "a", conversationID: "chat",
                messageID: "m", attachmentKey: "k", name: "n"
            )
        )
        try store.saveAttachment(
            AttachmentRecord(
                connectionID: "c", accountID: "b", conversationID: "chat",
                messageID: "m", attachmentKey: "k", name: "n"
            )
        )
        try store.saveTurn(
            TurnRecord(
                connectionID: "c", accountID: "a", turnID: "t", conversationID: "chat",
                userMessageID: "u", assistantMessageID: "m"
            )
        )
        try store.saveQueuedMessage(
            QueuedMessageRecord(
                connectionID: "c", accountID: "a", conversationID: "chat",
                queueMessageID: "q", content: "x"
            )
        )
        try store.saveGatewayDecision(
            GatewayDecisionRecord(
                connectionID: "c", accountID: "a", sessionID: "s", decisionID: "d",
                kind: "approval", payloadJSON: "{}"
            )
        )
        try store.deleteAccount(connectionID: "c", accountID: "a")

        XCTAssertTrue(
            try store.attachments(
                connectionID: "c", accountID: "a", conversationID: "chat", messageID: "m"
            ).isEmpty
        )
        XCTAssertEqual(
            try store.attachments(
                connectionID: "c", accountID: "b", conversationID: "chat", messageID: "m"
            ).count,
            1
        )
        XCTAssertNil(try store.activeTurn(connectionID: "c", accountID: "a", conversationID: "chat"))
        XCTAssertNil(try store.queuedMessage(connectionID: "c", accountID: "a", conversationID: "chat"))
        XCTAssertTrue(
            try store.gatewayDecisions(connectionID: "c", accountID: "a", sessionID: "s").isEmpty
        )
    }
}

private extension Array {
    var single: Element? { count == 1 ? first : nil }
}
