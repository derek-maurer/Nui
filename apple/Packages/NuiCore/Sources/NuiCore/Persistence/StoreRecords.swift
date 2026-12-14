import Foundation
import SwiftData

private func storeRecordKey(_ entity: String, _ parts: [String]) -> String {
    entity + "|" + parts.map { "\($0.utf8.count):\($0)" }.joined()
}

@Model
public final class AttachmentRecord {
    @Attribute(.unique) public var recordKey: String
    public var connectionID: String
    public var accountID: String
    public var conversationID: String
    public var messageID: String
    public var attachmentKey: String
    public var ordinal: Int
    public var serverID: String?
    public var name: String
    public var sizeBytes: Int64
    public var status: String
    public var uri: String?
    public var mimeType: String?
    public var payloadJSON: String

    public init(
        connectionID: String,
        accountID: String,
        conversationID: String,
        messageID: String,
        attachmentKey: String,
        ordinal: Int = 0,
        serverID: String? = nil,
        name: String,
        sizeBytes: Int64 = 0,
        status: String = "ready",
        uri: String? = nil,
        mimeType: String? = nil,
        payloadJSON: String = "{}"
    ) {
        self.recordKey = storeRecordKey(
            "AttachmentEntity",
            [connectionID, accountID, conversationID, messageID, attachmentKey]
        )
        self.connectionID = connectionID
        self.accountID = accountID
        self.conversationID = conversationID
        self.messageID = messageID
        self.attachmentKey = attachmentKey
        self.ordinal = ordinal
        self.serverID = serverID
        self.name = name
        self.sizeBytes = sizeBytes
        self.status = status
        self.uri = uri
        self.mimeType = mimeType
        self.payloadJSON = payloadJSON
    }
}

@Model
public final class TurnRecord {
    @Attribute(.unique) public var recordKey: String
    public var connectionID: String
    public var accountID: String
    public var turnID: String
    public var conversationID: String
    public var userMessageID: String
    public var assistantMessageID: String
    public var state: String
    public var updatedAtMs: Int64
    public var terminalAtMs: Int64?
    public var error: String?

    public init(
        connectionID: String,
        accountID: String,
        turnID: String,
        conversationID: String,
        userMessageID: String,
        assistantMessageID: String,
        state: String = "preparing",
        updatedAtMs: Int64 = 0,
        terminalAtMs: Int64? = nil,
        error: String? = nil
    ) {
        self.recordKey = storeRecordKey("TurnEntity", [connectionID, accountID, turnID])
        self.connectionID = connectionID
        self.accountID = accountID
        self.turnID = turnID
        self.conversationID = conversationID
        self.userMessageID = userMessageID
        self.assistantMessageID = assistantMessageID
        self.state = state
        self.updatedAtMs = updatedAtMs
        self.terminalAtMs = terminalAtMs
        self.error = error
    }
}

@Model
public final class QueuedMessageRecord {
    @Attribute(.unique) public var recordKey: String
    public var connectionID: String
    public var accountID: String
    public var conversationID: String
    public var queueMessageID: String
    public var content: String
    public var attachmentsJSON: String
    public var createdAtMs: Int64

    public init(
        connectionID: String,
        accountID: String,
        conversationID: String,
        queueMessageID: String,
        content: String,
        attachmentsJSON: String = "[]",
        createdAtMs: Int64 = 0
    ) {
        self.recordKey = storeRecordKey(
            "QueuedMessageEntity",
            [connectionID, accountID, conversationID]
        )
        self.connectionID = connectionID
        self.accountID = accountID
        self.conversationID = conversationID
        self.queueMessageID = queueMessageID
        self.content = content
        self.attachmentsJSON = attachmentsJSON
        self.createdAtMs = createdAtMs
    }
}

@Model
public final class RemoteResourceRecord {
    @Attribute(.unique) public var recordKey: String
    public var connectionID: String
    public var accountID: String
    public var kind: String
    public var resourceID: String
    public var representation: String
    public var payloadJSON: String
    public var fetchedAtMs: Int64
    public var refreshAfterMs: Int64
    public var lastUsedAtMs: Int64
    public var etag: String?

    public init(
        connectionID: String,
        accountID: String,
        kind: String,
        resourceID: String,
        representation: String = "detail",
        payloadJSON: String,
        fetchedAtMs: Int64 = 0,
        refreshAfterMs: Int64 = 0,
        lastUsedAtMs: Int64 = 0,
        etag: String? = nil
    ) {
        self.recordKey = storeRecordKey(
            "RemoteResourceEntity",
            [connectionID, accountID, kind, resourceID]
        )
        self.connectionID = connectionID
        self.accountID = accountID
        self.kind = kind
        self.resourceID = resourceID
        self.representation = representation
        self.payloadJSON = payloadJSON
        self.fetchedAtMs = fetchedAtMs
        self.refreshAfterMs = refreshAfterMs
        self.lastUsedAtMs = lastUsedAtMs
        self.etag = etag
    }
}

@Model
public final class AccountPreferenceRecord {
    @Attribute(.unique) public var recordKey: String
    public var connectionID: String
    public var accountID: String
    public var selectedModelID: String?
    public var defaultModelID: String?
    public var updatedAtMs: Int64

    public init(
        connectionID: String,
        accountID: String,
        selectedModelID: String? = nil,
        defaultModelID: String? = nil,
        updatedAtMs: Int64 = 0
    ) {
        self.recordKey = storeRecordKey("AccountPreferenceEntity", [connectionID, accountID])
        self.connectionID = connectionID
        self.accountID = accountID
        self.selectedModelID = selectedModelID
        self.defaultModelID = defaultModelID
        self.updatedAtMs = updatedAtMs
    }
}

@Model
public final class ModelPreferenceRecord {
    @Attribute(.unique) public var recordKey: String
    public var connectionID: String
    public var accountID: String
    public var modelID: String
    public var thinkingJSON: String?
    public var pinnedOrder: Int?
    public var updatedAtMs: Int64

    public init(
        connectionID: String,
        accountID: String,
        modelID: String,
        thinkingJSON: String? = nil,
        pinnedOrder: Int? = nil,
        updatedAtMs: Int64 = 0
    ) {
        self.recordKey = storeRecordKey(
            "ModelPreferenceEntity",
            [connectionID, accountID, modelID]
        )
        self.connectionID = connectionID
        self.accountID = accountID
        self.modelID = modelID
        self.thinkingJSON = thinkingJSON
        self.pinnedOrder = pinnedOrder
        self.updatedAtMs = updatedAtMs
    }
}

@Model
public final class GatewayDecisionRecord {
    @Attribute(.unique) public var recordKey: String
    public var connectionID: String
    public var accountID: String
    public var sessionID: String
    public var decisionID: String
    public var kind: String
    public var payloadJSON: String
    public var createdAtMs: Int64
    public var expiresAtMs: Int64
    public var resolved: Bool

    public init(
        connectionID: String,
        accountID: String,
        sessionID: String,
        decisionID: String,
        kind: String,
        payloadJSON: String,
        createdAtMs: Int64 = 0,
        expiresAtMs: Int64 = 0,
        resolved: Bool = false
    ) {
        self.recordKey = storeRecordKey(
            "GatewayDecisionEntity",
            [connectionID, accountID, sessionID, decisionID]
        )
        self.connectionID = connectionID
        self.accountID = accountID
        self.sessionID = sessionID
        self.decisionID = decisionID
        self.kind = kind
        self.payloadJSON = payloadJSON
        self.createdAtMs = createdAtMs
        self.expiresAtMs = expiresAtMs
        self.resolved = resolved
    }
}

public extension NuiStoreSchema {
    static let allModels: [any PersistentModel.Type] = [
        AccountScopeRecord.self,
        ConversationRecord.self,
        MessageRecord.self,
        AttachmentRecord.self,
        TurnRecord.self,
        QueuedMessageRecord.self,
        RemoteResourceRecord.self,
        AccountPreferenceRecord.self,
        ModelPreferenceRecord.self,
        GatewayDecisionRecord.self,
    ]
}
