import Foundation
import SwiftData

/// SwiftData schema v1 (subset used by migration): account scopes, conversations,
/// and messages with raw JSON preservation and import provenance.
@Model
public final class AccountScopeRecord {
    @Attribute(.unique) public var recordKey: String
    public var connectionID: String
    public var accountID: String
    public var backendKind: String
    public var label: String
    public var registryRevision: Int
    public var needsReauth: Bool
    public var cachedUserJSON: String?
    public var origin: String
    public var createdAtMs: Int64
    public var updatedAtMs: Int64

    public init(
        connectionID: String,
        accountID: String,
        backendKind: String,
        label: String,
        registryRevision: Int = 0,
        needsReauth: Bool,
        cachedUserJSON: String? = nil,
        origin: String = "native",
        createdAtMs: Int64 = 0,
        updatedAtMs: Int64 = 0
    ) {
        self.recordKey = "AccountScopeEntity|\(connectionID.utf8.count):\(connectionID)\(accountID.utf8.count):\(accountID)"
        self.connectionID = connectionID
        self.accountID = accountID
        self.backendKind = backendKind
        self.label = label
        self.registryRevision = registryRevision
        self.needsReauth = needsReauth
        self.cachedUserJSON = cachedUserJSON
        self.origin = origin
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
    }
}

@Model
public final class ConversationRecord {
    @Attribute(.unique) public var recordKey: String
    public var connectionID: String
    public var accountID: String
    public var conversationID: String
    public var ownership: String
    public var title: String
    public var model: String
    public var createdAtMs: Int64
    public var updatedAtMs: Int64
    public var pinned: Bool
    public var archived: Bool
    public var rawEnvelopeJSON: String
    public var origin: String
    public var sourceImportID: String?

    public init(
        connectionID: String,
        accountID: String,
        conversationID: String,
        ownership: String,
        title: String,
        model: String,
        createdAtMs: Int64,
        updatedAtMs: Int64,
        pinned: Bool = false,
        archived: Bool = false,
        rawEnvelopeJSON: String,
        origin: String = "native",
        sourceImportID: String? = nil
    ) {
        self.recordKey = "ConversationEntity|\(connectionID.utf8.count):\(connectionID)\(accountID.utf8.count):\(accountID)\(conversationID.utf8.count):\(conversationID)"
        self.connectionID = connectionID
        self.accountID = accountID
        self.conversationID = conversationID
        self.ownership = ownership
        self.title = title
        self.model = model
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
        self.pinned = pinned
        self.archived = archived
        self.rawEnvelopeJSON = rawEnvelopeJSON
        self.origin = origin
        self.sourceImportID = sourceImportID
    }
}

@Model
public final class MessageRecord {
    @Attribute(.unique) public var recordKey: String
    public var connectionID: String
    public var accountID: String
    public var conversationID: String
    public var messageID: String
    public var parentMessageID: String?
    public var role: String
    public var content: String
    public var createdAtMs: Int64
    public var model: String?
    public var doneState: Int
    public var payloadJSON: String
    public var origin: String
    public var sourceImportID: String?

    public init(
        connectionID: String,
        accountID: String,
        conversationID: String,
        messageID: String,
        parentMessageID: String?,
        role: String,
        content: String,
        createdAtMs: Int64,
        model: String?,
        doneState: Int = 1,
        payloadJSON: String,
        origin: String = "native",
        sourceImportID: String? = nil
    ) {
        self.recordKey = "MessageEntity|\(connectionID.utf8.count):\(connectionID)\(accountID.utf8.count):\(accountID)\(conversationID.utf8.count):\(conversationID)\(messageID.utf8.count):\(messageID)"
        self.connectionID = connectionID
        self.accountID = accountID
        self.conversationID = conversationID
        self.messageID = messageID
        self.parentMessageID = parentMessageID
        self.role = role
        self.content = content
        self.createdAtMs = createdAtMs
        self.model = model
        self.doneState = doneState
        self.payloadJSON = payloadJSON
        self.origin = origin
        self.sourceImportID = sourceImportID
    }
}

public enum NuiStoreSchema {
    public static let models: [any PersistentModel.Type] = allModels
}

public struct LegacyStoreImportSummary: Sendable, Equatable {
    public var accountsInserted: Int
    public var conversationsInserted: Int
    public var messagesInserted: Int
    public var skipped: Int
}

/// Applies a `LegacyImportPlan` to SwiftData in one transaction. Message parents
/// are linked in a second pass so malformed/cyclic legacy graphs still import.
@MainActor
public final class LegacyStoreImporter {
    private let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
    }

    @discardableResult
    public func importPlan(_ plan: LegacyImportPlan) throws -> LegacyStoreImportSummary {
        let existingAccounts = Set(
            try context.fetch(FetchDescriptor<AccountScopeRecord>()).map(\.recordKey)
        )
        let existingConversations = Set(
            try context.fetch(FetchDescriptor<ConversationRecord>()).map(\.recordKey)
        )
        let existingMessages = Set(
            try context.fetch(FetchDescriptor<MessageRecord>()).map(\.recordKey)
        )

        var summary = LegacyStoreImportSummary(
            accountsInserted: 0,
            conversationsInserted: 0,
            messagesInserted: 0,
            skipped: 0
        )
        for account in plan.accounts {
            let record = AccountScopeRecord(
                connectionID: account.connectionID,
                accountID: account.accountID,
                backendKind: account.backendKind,
                label: account.label,
                needsReauth: account.needsReauth,
                cachedUserJSON: nil,
                origin: "legacy-rn",
                updatedAtMs: 0
            )
            if existingAccounts.contains(record.recordKey) {
                summary.skipped += 1
                continue
            }
            context.insert(record)
            summary.accountsInserted += 1
        }

        for conversation in plan.conversations {
            let conversationRecord = ConversationRecord(
                connectionID: conversation.connectionID,
                accountID: conversation.accountID,
                conversationID: conversation.conversationID,
                ownership: conversation.ownership,
                title: conversation.title,
                model: conversation.model,
                createdAtMs: 0,
                updatedAtMs: conversation.updatedAtMs,
                rawEnvelopeJSON: encode(conversation.raw),
                origin: "legacy-rn",
                sourceImportID: conversation.recordKey
            )
            if existingConversations.contains(conversationRecord.recordKey) {
                summary.skipped += 1
                continue
            }
            context.insert(conversationRecord)
            summary.conversationsInserted += 1

            var messageRecords: [MessageRecord] = []
            for message in conversation.messages {
                let record = MessageRecord(
                    connectionID: conversation.connectionID,
                    accountID: conversation.accountID,
                    conversationID: conversation.conversationID,
                    messageID: message.id,
                    parentMessageID: nil,
                    role: message.role,
                    content: message.content,
                    createdAtMs: message.createdAtMs,
                    model: nil,
                    payloadJSON: encode(message.raw),
                    origin: "legacy-rn",
                    sourceImportID: conversation.recordKey
                )
                if existingMessages.contains(record.recordKey) {
                    summary.skipped += 1
                    continue
                }
                context.insert(record)
                messageRecords.append(record)
                summary.messagesInserted += 1
            }
            let byID = Dictionary(uniqueKeysWithValues: messageRecords.map { ($0.messageID, $0) })
            for message in conversation.messages {
                guard let parentID = message.parentID,
                      let record = byID[message.id]
                else { continue }
                record.parentMessageID = parentID
            }
        }

        do {
            try context.save()
        } catch {
            context.rollback()
            throw NuiError.invalidConfiguration("The legacy import transaction failed.")
        }
        return summary
    }

    public func counts() throws -> (accounts: Int, conversations: Int, messages: Int) {
        (
            try context.fetchCount(FetchDescriptor<AccountScopeRecord>()),
            try context.fetchCount(FetchDescriptor<ConversationRecord>()),
            try context.fetchCount(FetchDescriptor<MessageRecord>())
        )
    }

    private func encode(_ value: JSONValue) -> String {
        guard let data = try? JSONEncoder.nui.encode(value),
              let text = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return text
    }
}
