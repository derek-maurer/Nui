import Foundation

public struct LegacyImportAccount: Sendable, Equatable {
    public var connectionID: String
    public var accountID: String
    public var backendKind: String
    public var label: String
    public var needsReauth: Bool
    public var raw: JSONValue

    public var scopeKey: String { "\(connectionID)|\(accountID)" }
}

public struct LegacyImportMessage: Sendable, Equatable {
    public var id: String
    public var parentID: String?
    public var role: String
    public var content: String
    public var createdAtMs: Int64
    public var raw: JSONValue
}

public struct LegacyImportConversation: Sendable, Equatable {
    public var connectionID: String
    public var accountID: String
    public var conversationID: String
    public var ownership: String
    public var title: String
    public var model: String
    public var updatedAtMs: Int64
    public var raw: JSONValue
    public var messages: [LegacyImportMessage]

    public var scopeKey: String { "\(connectionID)|\(accountID)" }
    public var recordKey: String { "\(scopeKey)|\(conversationID)" }
}

public struct LegacyImportEnvelope: Sendable, Equatable {
    public var exportedAtMs: Int64?
    public var accounts: [LegacyImportAccount]
    public var conversations: [LegacyImportConversation]
    public var droppedCredentials: Int
}

public struct LegacyImportPlan: Sendable, Equatable {
    public var accounts: [LegacyImportAccount]
    public var conversations: [LegacyImportConversation]
    public var skippedConversations: Int
    public var droppedCredentials: Int
    public var skippedJournalEntries: Int
}

public struct LegacyMigrationJournal: Codable, Sendable, Equatable {
    public var completed: Bool
    public var accountKeys: [String]
    public var conversationKeys: [String]

    public init(
        completed: Bool = false,
        accountKeys: [String] = [],
        conversationKeys: [String] = []
    ) {
        self.completed = completed
        self.accountKeys = accountKeys
        self.conversationKeys = conversationKeys
    }

    public var accountKeySet: Set<String> { Set(accountKeys) }
    public var conversationKeySet: Set<String> { Set(conversationKeys) }

    public func jsonData() throws -> Data {
        try JSONEncoder.nui.encode(self)
    }

    public static func decode(_ data: Data) -> LegacyMigrationJournal {
        (try? JSONDecoder.nui.decode(LegacyMigrationJournal.self, from: data))
            ?? LegacyMigrationJournal()
    }
}

public enum LegacyMigrationError: Error, Equatable, Sendable {
    case unsupportedFormat(String)
    case malformed(String)
}

/// Parses `nui.native-import.v1` and plans an idempotent, account-scoped import.
/// Credentials are stripped and Open WebUI/Hermes remote history is never imported.
public struct LegacyMigrationImporter: Sendable {
    public static let format = "nui.native-import.v1"
    public static let directBackends: Set<String> = ["openai", "openrouter", "ollama"]
    public static let credentialKeys: Set<String> = [
        "token", "access_token", "refresh_token", "password", "secret",
        "client_secret", "cookie", "authorization", "api_key", "apikey",
        "private_key", "privatekey", "session",
    ]

    public init() {}

    public func parse(_ data: Data) throws -> LegacyImportEnvelope {
        let root: JSONValue
        do {
            root = try JSONDecoder.nui.decode(JSONValue.self, from: data)
        } catch {
            throw LegacyMigrationError.malformed("The import file is not valid JSON.")
        }
        guard let object = root.objectValue else {
            throw LegacyMigrationError.malformed("The import file must be a JSON object.")
        }
        let formatValue = object["format"]?.stringValue
            ?? object["version"]?.stringValue
        guard formatValue == Self.format || formatValue == "1" else {
            throw LegacyMigrationError.unsupportedFormat(
                "Unsupported import format; expected \(Self.format)."
            )
        }

        var dropped = 0
        let accounts = (object["accounts"]?.arrayValue ?? []).compactMap { element in
            parseAccount(element, droppedCredentials: &dropped)
        }
        var conversations: [LegacyImportConversation] = []
        for element in object["conversations"]?.arrayValue ?? [] {
            if let conversation = parseConversation(element, droppedCredentials: &dropped) {
                conversations.append(conversation)
            }
        }
        return LegacyImportEnvelope(
            exportedAtMs: timestampMs(object["exportedAtMs"] ?? object["exportedAt"]),
            accounts: accounts,
            conversations: conversations,
            droppedCredentials: dropped
        )
    }

    public func plan(
        _ envelope: LegacyImportEnvelope,
        journal: LegacyMigrationJournal
    ) -> LegacyImportPlan {
        let knownAccounts = journal.accountKeySet
        let knownConversations = journal.conversationKeySet
        var accountKeys = Set<String>()
        var conversationKeys = Set<String>()
        var skipped = 0
        var skippedJournal = 0

        let accounts = envelope.accounts.filter { account in
            guard !knownAccounts.contains(account.scopeKey),
                  accountKeys.insert(account.scopeKey).inserted
            else {
                skippedJournal += 1
                return false
            }
            return true
        }

        var planned: [LegacyImportConversation] = []
        for conversation in envelope.conversations {
            guard Self.directBackends.contains(conversation.backendKindNormalized) else {
                skipped += 1
                continue
            }
            guard conversation.ownership == "local" else {
                skipped += 1
                continue
            }
            guard !knownConversations.contains(conversation.recordKey),
                  conversationKeys.insert(conversation.recordKey).inserted
            else {
                skippedJournal += 1
                continue
            }
            planned.append(conversation)
        }

        return LegacyImportPlan(
            accounts: accounts,
            conversations: planned,
            skippedConversations: skipped,
            droppedCredentials: envelope.droppedCredentials,
            skippedJournalEntries: skippedJournal
        )
    }

    /// Applies a plan to the journal. Safe to call after a crash: re-planning the
    /// same envelope yields no new records.
    public func commit(
        _ plan: LegacyImportPlan,
        journal: inout LegacyMigrationJournal
    ) {
        journal.accountKeys.append(contentsOf: plan.accounts.map(\.scopeKey))
        journal.conversationKeys.append(contentsOf: plan.conversations.map(\.recordKey))
        journal.completed = true
    }

    public func redact(_ value: JSONValue) -> (value: JSONValue, dropped: Int) {
        switch value {
        case .object(let object):
            var result: JSONObject = [:]
            var dropped = 0
            for (key, entry) in object {
                if Self.credentialKeys.contains(key.lowercased()) {
                    dropped += 1
                    continue
                }
                let redacted = redact(entry)
                result[key] = redacted.value
                dropped += redacted.dropped
            }
            return (.object(result), dropped)
        case .array(let array):
            var result: [JSONValue] = []
            var dropped = 0
            for entry in array {
                let redacted = redact(entry)
                result.append(redacted.value)
                dropped += redacted.dropped
            }
            return (.array(result), dropped)
        default:
            return (value, 0)
        }
    }

    private func parseAccount(
        _ element: JSONValue,
        droppedCredentials: inout Int
    ) -> LegacyImportAccount? {
        guard let object = element.objectValue else { return nil }
        guard let connectionID = object["connectionId"]?.stringValue,
              let accountID = object["accountId"]?.stringValue,
              !connectionID.isEmpty, !accountID.isEmpty
        else { return nil }
        let redacted = redact(element)
        droppedCredentials += redacted.dropped
        return LegacyImportAccount(
            connectionID: connectionID,
            accountID: accountID,
            backendKind: (object["backendKind"]?.stringValue ?? "openWebUI").lowercased(),
            label: object["label"]?.stringValue ?? "",
            needsReauth: object["needsReauth"]?.boolValue ?? true,
            raw: redacted.value
        )
    }

    private func parseConversation(
        _ element: JSONValue,
        droppedCredentials: inout Int
    ) -> LegacyImportConversation? {
        guard let object = element.objectValue else { return nil }
        guard let connectionID = object["connectionId"]?.stringValue,
              let accountID = object["accountId"]?.stringValue,
              let conversationID = object["conversationId"]?.stringValue,
              !connectionID.isEmpty, !accountID.isEmpty, !conversationID.isEmpty
        else { return nil }
        let redacted = redact(element)
        droppedCredentials += redacted.dropped
        var messages: [LegacyImportMessage] = []
        for messageElement in object["messages"]?.arrayValue ?? [] {
            guard let messageObject = messageElement.objectValue,
                  let id = messageObject["id"]?.stringValue,
                  !id.isEmpty,
                  let role = messageObject["role"]?.stringValue
            else { continue }
            let messageRedacted = redact(messageElement)
            droppedCredentials += messageRedacted.dropped
            messages.append(
                LegacyImportMessage(
                    id: id,
                    parentID: messageObject["parentId"]?.stringValue,
                    role: role,
                    content: messageObject["content"]?.stringValue ?? "",
                    createdAtMs: timestampMs(
                        messageObject["createdAtMs"] ?? messageObject["createdAt"]
                    ) ?? 0,
                    raw: messageRedacted.value
                )
            )
        }
        return LegacyImportConversation(
            connectionID: connectionID,
            accountID: accountID,
            conversationID: conversationID,
            ownership: (object["ownership"]?.stringValue ?? "local").lowercased(),
            title: object["title"]?.stringValue ?? "Imported Chat",
            model: object["model"]?.stringValue ?? "",
            updatedAtMs: timestampMs(object["updatedAtMs"] ?? object["updatedAt"]) ?? 0,
            raw: redacted.value,
            messages: messages
        )
    }

    private func timestampMs(_ value: JSONValue?) -> Int64? {
        guard let raw = value?.intValue else { return nil }
        // Legacy seconds are accepted and normalized; native values are ms.
        return raw > 0 && raw < 100_000_000_000 ? raw * 1_000 : raw
    }
}

private extension LegacyImportConversation {
    var backendKindNormalized: String {
        // Backend kind lives in the raw conversation or the owning account; the
        // plan uses an explicit field for deterministic filtering.
        (raw.objectValue?["backendKind"]?.stringValue ?? "openai").lowercased()
    }
}

public extension LegacyImportEnvelope {
    /// Convenience summary for migration UI.
    var directConversationCount: Int {
        conversations.filter {
            LegacyMigrationImporter.directBackends.contains(
                ($0.raw.objectValue?["backendKind"]?.stringValue ?? "openai").lowercased()
            ) && $0.ownership == "local"
        }.count
    }
}
