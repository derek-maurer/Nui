import Foundation
import SwiftData
@testable import NuiCore
import XCTest

@MainActor
final class StoreMigrationTests: XCTestCase {
    private let fixture = """
    {
      "format": "nui.native-import.v1",
      "accounts": [
        {
          "connectionId": "conn-1",
          "accountId": "acct-1",
          "backendKind": "openAI",
          "label": "Direct",
          "needsReauth": true
        },
        {
          "connectionId": "conn-1",
          "accountId": "acct-2",
          "backendKind": "ollama",
          "label": "Other",
          "needsReauth": true
        }
      ],
      "conversations": [
        {
          "connectionId": "conn-1",
          "accountId": "acct-1",
          "conversationId": "conv-1",
          "backendKind": "openai",
          "ownership": "local",
          "title": "Imported",
          "model": "gpt-test",
          "updatedAt": 1767225600,
          "custom": {"x": 1},
          "messages": [
            {"id": "m1", "role": "user", "content": "Hello", "createdAt": 1767225600, "extra": true},
            {"id": "m2", "parentId": "m1", "role": "assistant", "content": "Hi", "createdAt": 1767225601}
          ]
        },
        {
          "connectionId": "conn-1",
          "accountId": "acct-2",
          "conversationId": "conv-1",
          "backendKind": "ollama",
          "ownership": "local",
          "title": "Other account"
        },
        {
          "connectionId": "conn-1",
          "accountId": "acct-1",
          "conversationId": "server-1",
          "backendKind": "openWebUI",
          "ownership": "remote"
        }
      ]
    }
    """

    func testImportsScopedRowsWithRawJSONAndParentLinks() throws {
        let container = try container()
        let context = ModelContext(container)
        let envelope = try LegacyMigrationImporter().parse(Data(fixture.utf8))
        let plan = LegacyMigrationImporter().plan(envelope, journal: LegacyMigrationJournal())

        let importer = LegacyStoreImporter(context: context)
        let summary = try importer.importPlan(plan)
        XCTAssertEqual(summary.accountsInserted, 2)
        XCTAssertEqual(summary.conversationsInserted, 2)
        XCTAssertEqual(summary.messagesInserted, 2)

        let accounts = try context.fetch(FetchDescriptor<AccountScopeRecord>())
        XCTAssertEqual(accounts.count, 2)
        XCTAssertEqual(accounts.first?.origin, "legacy-rn")

        let conversations = try context.fetch(FetchDescriptor<ConversationRecord>())
        XCTAssertEqual(conversations.count, 2)
        XCTAssertEqual(
            Set(conversations.map { "\($0.accountID)|\($0.conversationID)" }),
            ["acct-1|conv-1", "acct-2|conv-1"]
        )
        let conv1 = try XCTUnwrap(conversations.first { $0.accountID == "acct-1" })
        XCTAssertTrue(conv1.rawEnvelopeJSON.contains("\"custom\""))
        XCTAssertEqual(conv1.updatedAtMs, 1_767_225_600_000)

        let messages = try context.fetch(FetchDescriptor<MessageRecord>())
        XCTAssertEqual(messages.count, 2)
        let reply = try XCTUnwrap(messages.first { $0.messageID == "m2" })
        XCTAssertEqual(reply.parentMessageID, "m1")
        XCTAssertTrue(reply.payloadJSON.contains("\"role\""))
        let user = try XCTUnwrap(messages.first { $0.messageID == "m1" })
        XCTAssertTrue(user.payloadJSON.contains("\"extra\""))
        XCTAssertEqual(user.origin, "legacy-rn")
    }

    func testSecondImportIsIdempotent() throws {
        let container = try container()
        let context = ModelContext(container)
        let envelope = try LegacyMigrationImporter().parse(Data(fixture.utf8))
        let plan = LegacyMigrationImporter().plan(envelope, journal: LegacyMigrationJournal())
        let importer = LegacyStoreImporter(context: context)
        _ = try importer.importPlan(plan)
        let before = try importer.counts()

        let second = try importer.importPlan(plan)
        XCTAssertEqual(second.accountsInserted, 0)
        XCTAssertEqual(second.conversationsInserted, 0)
        XCTAssertEqual(second.messagesInserted, 0)
        XCTAssertGreaterThan(second.skipped, 0)
        let after = try importer.counts()
        XCTAssertEqual(before.accounts, after.accounts)
        XCTAssertEqual(before.conversations, after.conversations)
        XCTAssertEqual(before.messages, after.messages)
    }

    func testCredentialImportIsIdempotentAndReadsKeychainSource() throws {
        let store = InMemorySecretStore()
        let vault = CredentialVault(store: store)
        let payload = """
        {
          "connections": [
            {
              "id": "conn-1",
              "name": "Legacy Direct",
              "kind": "openai",
              "baseURL": "https://legacy.test",
              "headers": {},
              "options": {
                "manualModels": [],
                "allowSelfSignedCertificates": false,
                "ollamaThinkingByModel": {},
                "ollamaKeepAliveByModel": {}
              }
            }
          ],
          "accounts": [
            {
              "connectionId": "conn-1",
              "accountId": "acct-1",
              "label": "Legacy user",
              "credentials": {"token": "legacy-token"},
              "user": {"id": "user-1", "email": "legacy@test", "name": "Legacy", "role": "user"}
            },
            {
              "connectionId": "conn-1",
              "accountId": "acct-2",
              "label": "Needs reauth",
              "credentials": {}
            }
          ]
        }
        """
        try store.write(Data(payload.utf8), key: "legacy-registry")
        let items = try LegacyKeychainSource(
            store: store,
            keys: ["legacy-registry", "missing"]
        ).items()
        XCTAssertEqual(items.count, 1)

        let importer = LegacyRegistryCredentialImporter(vault: vault)
        let report = try importer.importItems(items)
        XCTAssertEqual(report.connectionsImported, 1)
        XCTAssertEqual(report.accountsImported, 2)
        XCTAssertEqual(report.credentialsImported, 1)
        XCTAssertEqual(report.needsReauth, 1)

        let registry = try vault.loadRegistry()
        XCTAssertEqual(registry.connections.count, 1)
        XCTAssertEqual(registry.accounts.count, 2)
        let credentials = try vault.loadCredentials(
            scope: AccountScope(
                connectionID: ConnectionID("conn-1"),
                accountID: AccountID("acct-1")
            )
        )
        XCTAssertEqual(credentials?.token, "legacy-token")

        let second = try importer.importItems(items)
        XCTAssertEqual(second.connectionsImported, 0)
        XCTAssertEqual(second.accountsImported, 0)
        XCTAssertEqual(second.credentialsImported, 0)
        XCTAssertGreaterThan(second.skipped, 0)
    }

    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: AccountScopeRecord.self,
            ConversationRecord.self,
            MessageRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }
}

private final class InMemorySecretStore: SecretDataStore, @unchecked Sendable {
    private var values: [String: Data] = [:]

    func read(key: String) throws -> Data? { values[key] }

    func write(_ data: Data, key: String) throws { values[key] = data }

    func delete(key: String) throws { values[key] = nil }
}
