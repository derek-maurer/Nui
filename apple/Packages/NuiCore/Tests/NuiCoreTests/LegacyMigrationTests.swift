import Foundation
@testable import NuiCore
import XCTest

final class LegacyMigrationTests: XCTestCase {
    private let fixture = """
    {
      "format": "nui.native-import.v1",
      "exportedAt": 1767225600,
      "accounts": [
        {
          "connectionId": "conn-1",
          "accountId": "acct-1",
          "backendKind": "openAI",
          "label": "Direct",
          "needsReauth": true,
          "unknownAccountField": {"keep": true},
          "apiKey": "secret"
        },
        {
          "connectionId": "conn-1",
          "accountId": "acct-1",
          "backendKind": "openAI"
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
          "access_token": "dropped",
          "messages": [
            {
              "id": "m1",
              "role": "user",
              "content": "Hello",
              "createdAt": 1767225600,
              "unknownMessageField": true,
              "password": "dropped"
            },
            {
              "id": "m2",
              "parentId": "m1",
              "role": "assistant",
              "content": "Hi",
              "createdAtMs": 1767225601000
            }
          ]
        },
        {
          "connectionId": "conn-1",
          "accountId": "acct-1",
          "conversationId": "server-1",
          "backendKind": "openWebUI",
          "ownership": "remote",
          "title": "Server chat"
        },
        {
          "connectionId": "conn-1",
          "accountId": "acct-2",
          "conversationId": "conv-1",
          "backendKind": "ollama",
          "ownership": "local",
          "title": "Other account"
        }
      ]
    }
    """

    func testParsePreservesUnknownFieldsAndNormalizesTimestamps() throws {
        let envelope = try LegacyMigrationImporter().parse(Data(fixture.utf8))
        XCTAssertEqual(envelope.exportedAtMs, 1_767_225_600_000)
        XCTAssertEqual(envelope.accounts.count, 2)
        let account = try XCTUnwrap(envelope.accounts.first)
        XCTAssertEqual(account.scopeKey, "conn-1|acct-1")
        XCTAssertNotNil(account.raw.objectValue?["unknownAccountField"])
        XCTAssertNil(account.raw.objectValue?["apiKey"])
        XCTAssertGreaterThanOrEqual(envelope.droppedCredentials, 3)

        let conversation = try XCTUnwrap(
            envelope.conversations.first { $0.conversationID == "conv-1" && $0.accountID == "acct-1" }
        )
        XCTAssertEqual(conversation.updatedAtMs, 1_767_225_600_000)
        XCTAssertNotNil(conversation.raw.objectValue?["custom"])
        XCTAssertNil(conversation.raw.objectValue?["access_token"])
        XCTAssertEqual(conversation.messages.count, 2)
        XCTAssertNotNil(conversation.messages[0].raw.objectValue?["unknownMessageField"])
        XCTAssertNil(conversation.messages[0].raw.objectValue?["password"])
        XCTAssertEqual(conversation.messages[1].parentID, "m1")
        XCTAssertEqual(conversation.messages[1].createdAtMs, 1_767_225_601_000)
    }

    func testPlanKeepsOnlyDirectLocalConversationsAndIsolatesAccounts() throws {
        let importer = LegacyMigrationImporter()
        let envelope = try importer.parse(Data(fixture.utf8))
        let plan = importer.plan(envelope, journal: LegacyMigrationJournal())

        XCTAssertEqual(plan.accounts.count, 1)
        XCTAssertEqual(plan.conversations.count, 2)
        XCTAssertEqual(plan.skippedConversations, 1)
        XCTAssertEqual(plan.skippedJournalEntries, 1)
        XCTAssertEqual(
            Set(plan.conversations.map(\.recordKey)),
            ["conn-1|acct-1|conv-1", "conn-1|acct-2|conv-1"]
        )
    }

    func testCommitIsIdempotentAndResumable() throws {
        let importer = LegacyMigrationImporter()
        let envelope = try importer.parse(Data(fixture.utf8))
        var journal = LegacyMigrationJournal()
        let first = importer.plan(envelope, journal: journal)
        importer.commit(first, journal: &journal)
        XCTAssertTrue(journal.completed)
        XCTAssertEqual(journal.accountKeys, ["conn-1|acct-1"])
        XCTAssertEqual(journal.conversationKeys.count, 2)

        let second = importer.plan(envelope, journal: journal)
        XCTAssertTrue(second.accounts.isEmpty)
        XCTAssertTrue(second.conversations.isEmpty)
        XCTAssertEqual(second.skippedJournalEntries, 4)

        let encoded = try journal.jsonData()
        let decoded = LegacyMigrationJournal.decode(encoded)
        XCTAssertEqual(decoded, journal)
    }

    func testRedactionIsRecursive() throws {
        let value = JSONValue.object([
            "keep": .string("x"),
            "nested": .array([
                .object(["secret": .string("drop"), "stay": .number(1)]),
            ]),
            "authorization": .string("drop"),
        ])
        let redacted = LegacyMigrationImporter().redact(value)
        XCTAssertEqual(redacted.dropped, 2)
        let object = try XCTUnwrap(redacted.value.objectValue)
        XCTAssertEqual(object["keep"]?.stringValue, "x")
        XCTAssertNil(object["authorization"])
        let nested = try XCTUnwrap(object["nested"]?.arrayValue?.first?.objectValue)
        XCTAssertNil(nested["secret"])
        XCTAssertNotNil(nested["stay"])
    }

    func testRejectsUnsupportedFormatAndMalformedJSON() {
        XCTAssertThrowsError(
            try LegacyMigrationImporter().parse(Data("{\"format\":\"other\"}".utf8))
        ) { error in
            guard case LegacyMigrationError.unsupportedFormat = error else {
                return XCTFail("Expected unsupported format, got \(error)")
            }
        }
        XCTAssertThrowsError(try LegacyMigrationImporter().parse(Data("not json".utf8))) {
            guard case LegacyMigrationError.malformed = $0 else {
                return XCTFail("Expected malformed JSON, got \($0)")
            }
        }
    }
}
