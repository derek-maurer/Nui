import Foundation
import SwiftData

/// Runtime CRUD façade over the SwiftData v1 records.
@MainActor
public final class NuiStore {
    private let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
    }

    // MARK: Conversations & messages

    @discardableResult
    public func upsertConversation(_ record: ConversationRecord) throws -> Bool {
        let key = record.recordKey
        let existing = try context.fetch(
            FetchDescriptor<ConversationRecord>(
                predicate: #Predicate { $0.recordKey == key }
            )
        ).first
        guard let existing else {
            context.insert(record)
            try context.save()
            return true
        }
        existing.title = record.title
        existing.model = record.model
        existing.updatedAtMs = record.updatedAtMs
        existing.pinned = record.pinned
        existing.archived = record.archived
        existing.rawEnvelopeJSON = record.rawEnvelopeJSON
        existing.origin = record.origin
        try context.save()
        return false
    }

    /// Batch form for the paginated server conversation list. A single fetch
    /// and save avoids N full-table fetches/saves on the main actor after every
    /// turn (the store can hold hundreds of cached conversations).
    public func upsertConversations(_ records: [ConversationRecord]) throws {
        guard !records.isEmpty else { return }
        let existing = try context.fetch(FetchDescriptor<ConversationRecord>())
        var byKey = Dictionary(
            existing.map { ($0.recordKey, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for record in records {
            if let current = byKey[record.recordKey] {
                current.title = record.title
                current.model = record.model
                current.updatedAtMs = record.updatedAtMs
                current.pinned = record.pinned
                current.archived = record.archived
                current.rawEnvelopeJSON = record.rawEnvelopeJSON
                current.origin = record.origin
            } else {
                context.insert(record)
                byKey[record.recordKey] = record
            }
        }
        try context.save()
    }

    public func conversations(
        connectionID: String,
        accountID: String
    ) throws -> [ConversationRecord] {
        let connection = connectionID
        let account = accountID
        return try context.fetch(
            FetchDescriptor<ConversationRecord>(
                predicate: #Predicate {
                    $0.connectionID == connection && $0.accountID == account
                },
                sortBy: [SortDescriptor(\.updatedAtMs, order: .reverse)]
            )
        )
    }

    public func deleteConversation(recordKey: String) throws {
        guard let conversation = try context.fetch(FetchDescriptor<ConversationRecord>())
            .first(where: { $0.recordKey == recordKey })
        else { return }
        let scope = (conversation.connectionID, conversation.accountID, conversation.conversationID)
        for message in try context.fetch(FetchDescriptor<MessageRecord>()) where
            message.connectionID == scope.0 && message.accountID == scope.1 &&
            message.conversationID == scope.2 {
            context.delete(message)
        }
        for attachment in try context.fetch(FetchDescriptor<AttachmentRecord>()) where
            attachment.connectionID == scope.0 && attachment.accountID == scope.1 &&
            attachment.conversationID == scope.2 {
            context.delete(attachment)
        }
        context.delete(conversation)
        try context.save()
    }

    @discardableResult
    public func upsertMessage(_ record: MessageRecord) throws -> Bool {
        let existing = try context.fetch(FetchDescriptor<MessageRecord>())
            .first { $0.recordKey == record.recordKey }
        guard let existing else {
            context.insert(record)
            try context.save()
            return true
        }
        existing.parentMessageID = record.parentMessageID
        existing.content = record.content
        existing.createdAtMs = record.createdAtMs
        existing.model = record.model
        existing.doneState = record.doneState
        existing.payloadJSON = record.payloadJSON
        try context.save()
        return false
    }

    public func messages(
        connectionID: String,
        accountID: String,
        conversationID: String
    ) throws -> [MessageRecord] {
        try context.fetch(FetchDescriptor<MessageRecord>())
            .filter {
                $0.connectionID == connectionID && $0.accountID == accountID &&
                    $0.conversationID == conversationID
            }
            .sorted {
                $0.createdAtMs == $1.createdAtMs
                    ? $0.messageID < $1.messageID
                    : $0.createdAtMs < $1.createdAtMs
            }
    }

    // MARK: Attachments

    @discardableResult
    public func saveAttachment(_ record: AttachmentRecord) throws -> Bool {
        let existing = try context.fetch(FetchDescriptor<AttachmentRecord>())
            .first { $0.recordKey == record.recordKey }
        if existing != nil { return false }
        context.insert(record)
        try context.save()
        return true
    }

    public func attachments(
        connectionID: String,
        accountID: String,
        conversationID: String,
        messageID: String
    ) throws -> [AttachmentRecord] {
        try context.fetch(FetchDescriptor<AttachmentRecord>())
            .filter {
                $0.connectionID == connectionID && $0.accountID == accountID &&
                    $0.conversationID == conversationID && $0.messageID == messageID
            }
            .sorted { $0.ordinal < $1.ordinal }
    }

    public func updateAttachmentStatus(recordKey: String, status: String) throws {
        guard let record = try context.fetch(FetchDescriptor<AttachmentRecord>())
            .first(where: { $0.recordKey == recordKey })
        else { return }
        record.status = status
        try context.save()
    }

    // MARK: Turns

    @discardableResult
    public func saveTurn(_ record: TurnRecord) throws -> Bool {
        let existing = try context.fetch(FetchDescriptor<TurnRecord>())
            .first { $0.recordKey == record.recordKey }
        if existing != nil { return false }
        context.insert(record)
        try context.save()
        return true
    }

    public func turn(turnID: String, connectionID: String, accountID: String) throws -> TurnRecord? {
        try context.fetch(FetchDescriptor<TurnRecord>()).first {
            $0.turnID == turnID && $0.connectionID == connectionID && $0.accountID == accountID
        }
    }

    public func activeTurn(
        connectionID: String,
        accountID: String,
        conversationID: String
    ) throws -> TurnRecord? {
        let active = ["preparing", "accepted", "streaming", "awaitingDecision"]
        return try context.fetch(FetchDescriptor<TurnRecord>()).first {
            $0.connectionID == connectionID && $0.accountID == accountID &&
                $0.conversationID == conversationID && active.contains($0.state)
        }
    }

    public func activeTurns(
        connectionID: String,
        accountID: String
    ) throws -> [TurnRecord] {
        let active = ["preparing", "accepted", "streaming", "awaitingDecision"]
        return try context.fetch(FetchDescriptor<TurnRecord>())
            .filter {
                $0.connectionID == connectionID && $0.accountID == accountID &&
                    active.contains($0.state)
            }
            .sorted { $0.updatedAtMs > $1.updatedAtMs }
    }

    public func closeTurn(
        turnID: String,
        connectionID: String,
        accountID: String,
        state: String,
        error: String? = nil,
        atMs: Int64
    ) throws {
        guard let record = try context.fetch(FetchDescriptor<TurnRecord>())
            .first(where: {
                $0.turnID == turnID && $0.connectionID == connectionID &&
                    $0.accountID == accountID
            })
        else { return }
        try closeTurn(recordKey: record.recordKey, state: state, error: error, atMs: atMs)
    }

    public func closeTurn(
        recordKey: String,
        state: String,
        error: String? = nil,
        atMs: Int64
    ) throws {
        guard let record = try context.fetch(FetchDescriptor<TurnRecord>())
            .first(where: { $0.recordKey == recordKey })
        else { return }
        record.state = state
        record.error = error
        record.updatedAtMs = atMs
        let terminal = ["completed", "failed", "cancelled", "interrupted"]
        record.terminalAtMs = terminal.contains(state) ? atMs : nil
        try context.save()
    }

    // MARK: Queue

    @discardableResult
    public func saveQueuedMessage(_ record: QueuedMessageRecord) throws -> Bool {
        let existing = try context.fetch(FetchDescriptor<QueuedMessageRecord>())
            .first { $0.recordKey == record.recordKey }
        if let existing {
            existing.queueMessageID = record.queueMessageID
            existing.content = record.content
            existing.attachmentsJSON = record.attachmentsJSON
            existing.createdAtMs = record.createdAtMs
            try context.save()
            return false
        }
        context.insert(record)
        try context.save()
        return true
    }

    public func queuedMessage(
        connectionID: String,
        accountID: String,
        conversationID: String
    ) throws -> QueuedMessageRecord? {
        try context.fetch(FetchDescriptor<QueuedMessageRecord>()).first {
            $0.connectionID == connectionID && $0.accountID == accountID &&
                $0.conversationID == conversationID
        }
    }

    public func clearQueue(
        connectionID: String,
        accountID: String,
        conversationID: String
    ) throws {
        for record in try context.fetch(FetchDescriptor<QueuedMessageRecord>()) where
            record.connectionID == connectionID && record.accountID == accountID &&
            record.conversationID == conversationID {
            context.delete(record)
        }
        try context.save()
    }

    // MARK: Remote resources

    /// Summary rows never overwrite an existing detail representation.
    @discardableResult
    public func upsertRemoteResource(_ record: RemoteResourceRecord) throws -> Bool {
        let existing = try context.fetch(FetchDescriptor<RemoteResourceRecord>())
            .first { $0.recordKey == record.recordKey }
        guard let existing else {
            context.insert(record)
            try context.save()
            return true
        }
        if existing.representation == "detail" && record.representation == "summary" {
            return false
        }
        existing.representation = record.representation
        existing.payloadJSON = record.payloadJSON
        existing.fetchedAtMs = record.fetchedAtMs
        existing.refreshAfterMs = record.refreshAfterMs
        existing.lastUsedAtMs = record.lastUsedAtMs
        existing.etag = record.etag
        try context.save()
        return false
    }

    public func resources(
        connectionID: String,
        accountID: String,
        kind: String
    ) throws -> [RemoteResourceRecord] {
        try context.fetch(FetchDescriptor<RemoteResourceRecord>())
            .filter {
                $0.connectionID == connectionID && $0.accountID == accountID && $0.kind == kind
            }
            .sorted { $0.lastUsedAtMs > $1.lastUsedAtMs }
    }

    // MARK: Preferences

    public func saveAccountPreference(_ record: AccountPreferenceRecord) throws {
        let existing = try context.fetch(FetchDescriptor<AccountPreferenceRecord>())
            .first { $0.recordKey == record.recordKey }
        if let existing {
            existing.selectedModelID = record.selectedModelID
            existing.defaultModelID = record.defaultModelID
            existing.updatedAtMs = record.updatedAtMs
        } else {
            context.insert(record)
        }
        try context.save()
    }

    public func accountPreference(
        connectionID: String,
        accountID: String
    ) throws -> AccountPreferenceRecord? {
        try context.fetch(FetchDescriptor<AccountPreferenceRecord>()).first {
            $0.connectionID == connectionID && $0.accountID == accountID
        }
    }

    @discardableResult
    public func setModelPreference(
        connectionID: String,
        accountID: String,
        modelID: String,
        thinkingJSON: String?,
        pinnedOrder: Int?,
        updatedAtMs: Int64
    ) throws -> ModelPreferenceRecord {
        let record = try context.fetch(FetchDescriptor<ModelPreferenceRecord>())
            .first {
                $0.connectionID == connectionID && $0.accountID == accountID &&
                    $0.modelID == modelID
            }
            ?? ModelPreferenceRecord(
                connectionID: connectionID,
                accountID: accountID,
                modelID: modelID
            )
        if record.modelContext == nil {
            context.insert(record)
        }
        record.thinkingJSON = thinkingJSON
        record.pinnedOrder = pinnedOrder
        record.updatedAtMs = updatedAtMs
        try context.save()
        return record
    }

    public func modelPreferences(
        connectionID: String,
        accountID: String
    ) throws -> [ModelPreferenceRecord] {
        try context.fetch(FetchDescriptor<ModelPreferenceRecord>())
            .filter { $0.connectionID == connectionID && $0.accountID == accountID }
            .sorted { ($0.pinnedOrder ?? Int.max) < ($1.pinnedOrder ?? Int.max) }
    }

    // MARK: Gateway decisions

    @discardableResult
    public func saveGatewayDecision(_ record: GatewayDecisionRecord) throws -> Bool {
        let existing = try context.fetch(FetchDescriptor<GatewayDecisionRecord>())
            .first { $0.recordKey == record.recordKey }
        if existing != nil { return false }
        context.insert(record)
        try context.save()
        return true
    }

    public func gatewayDecisions(
        connectionID: String,
        accountID: String
    ) throws -> [GatewayDecisionRecord] {
        try context.fetch(FetchDescriptor<GatewayDecisionRecord>())
            .filter {
                $0.connectionID == connectionID && $0.accountID == accountID && !$0.resolved
            }
            .sorted { $0.createdAtMs > $1.createdAtMs }
    }

    public func gatewayDecisions(
        connectionID: String,
        accountID: String,
        sessionID: String
    ) throws -> [GatewayDecisionRecord] {
        try context.fetch(FetchDescriptor<GatewayDecisionRecord>())
            .filter {
                $0.connectionID == connectionID && $0.accountID == accountID &&
                    $0.sessionID == sessionID && !$0.resolved
            }
            .sorted { $0.createdAtMs > $1.createdAtMs }
    }

    public func resolveGatewayDecision(
        connectionID: String,
        accountID: String,
        sessionID: String,
        decisionID: String
    ) throws {
        guard let record = try context.fetch(FetchDescriptor<GatewayDecisionRecord>())
            .first(where: {
                $0.connectionID == connectionID && $0.accountID == accountID &&
                    $0.sessionID == sessionID && $0.decisionID == decisionID
            })
        else { return }
        record.resolved = true
        try context.save()
    }

    public static let gatewayDecisionLimit = 64
    public static let gatewayDecisionTTLMs: Int64 = 24 * 60 * 60 * 1_000

    /// Enforces the contract bounds for pending gateway decisions: newest 64 per
    /// account and a 24-hour TTL.
    public func pruneGatewayDecisions(
        connectionID: String,
        accountID: String,
        nowMs: Int64
    ) throws {
        let records = try context.fetch(FetchDescriptor<GatewayDecisionRecord>())
            .filter { $0.connectionID == connectionID && $0.accountID == accountID && !$0.resolved }
            .sorted { $0.createdAtMs > $1.createdAtMs }
        var kept = 0
        var changed = false
        for record in records {
            let expired = nowMs - record.createdAtMs > Self.gatewayDecisionTTLMs
            if expired || kept >= Self.gatewayDecisionLimit {
                context.delete(record)
                changed = true
            } else {
                kept += 1
            }
        }
        if changed {
            try context.save()
        }
    }

    public func resolveGatewayDecision(recordKey: String) throws {
        guard let record = try context.fetch(FetchDescriptor<GatewayDecisionRecord>())
            .first(where: { $0.recordKey == recordKey })
        else { return }
        record.resolved = true
        try context.save()
    }

    public func deleteGatewayDecisions(
        connectionID: String,
        accountID: String,
        sessionID: String
    ) throws {
        for record in try context.fetch(FetchDescriptor<GatewayDecisionRecord>())
        where record.connectionID == connectionID && record.accountID == accountID &&
            record.sessionID == sessionID {
            context.delete(record)
        }
        try context.save()
    }

    // MARK: Account deletion

    public func deleteAccount(connectionID: String, accountID: String) throws {
        let accounts = try context.fetch(FetchDescriptor<AccountScopeRecord>())
        accounts.filter {
            $0.connectionID == connectionID && $0.accountID == accountID
        }.forEach(context.delete)
        let conversations = try context.fetch(FetchDescriptor<ConversationRecord>())
        conversations.filter {
            $0.connectionID == connectionID && $0.accountID == accountID
        }.forEach(context.delete)
        let messages = try context.fetch(FetchDescriptor<MessageRecord>())
        messages.filter {
            $0.connectionID == connectionID && $0.accountID == accountID
        }.forEach(context.delete)
        let attachments = try context.fetch(FetchDescriptor<AttachmentRecord>())
        attachments.filter {
            $0.connectionID == connectionID && $0.accountID == accountID
        }.forEach(context.delete)
        let turns = try context.fetch(FetchDescriptor<TurnRecord>())
        turns.filter {
            $0.connectionID == connectionID && $0.accountID == accountID
        }.forEach(context.delete)
        let queues = try context.fetch(FetchDescriptor<QueuedMessageRecord>())
        queues.filter {
            $0.connectionID == connectionID && $0.accountID == accountID
        }.forEach(context.delete)
        let resources = try context.fetch(FetchDescriptor<RemoteResourceRecord>())
        resources.filter {
            $0.connectionID == connectionID && $0.accountID == accountID
        }.forEach(context.delete)
        let accountPreferences = try context.fetch(FetchDescriptor<AccountPreferenceRecord>())
        accountPreferences.filter {
            $0.connectionID == connectionID && $0.accountID == accountID
        }.forEach(context.delete)
        let modelPreferences = try context.fetch(FetchDescriptor<ModelPreferenceRecord>())
        modelPreferences.filter {
            $0.connectionID == connectionID && $0.accountID == accountID
        }.forEach(context.delete)
        let decisions = try context.fetch(FetchDescriptor<GatewayDecisionRecord>())
        decisions.filter {
            $0.connectionID == connectionID && $0.accountID == accountID
        }.forEach(context.delete)
        try context.save()
    }
}
