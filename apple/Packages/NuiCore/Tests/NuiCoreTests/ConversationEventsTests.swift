import Foundation
@testable import NuiCore
import XCTest

final class ConversationEventsTests: XCTestCase {
    func testConversationDecodesReadStateAndComputesUnread() throws {
        let data = Data(
            """
            {
              "id": "chat-1",
              "title": "Unread chat",
              "created_at": 100,
              "updated_at": 200,
              "last_read_at": 150,
              "active": false
            }
            """.utf8
        )
        let summary = try JSONDecoder.nui.decode(ConversationSummary.self, from: data)
        XCTAssertEqual(summary.lastReadAt, 150)
        XCTAssertFalse(summary.active)
        XCTAssertTrue(summary.isUnread)

        var read = summary
        read.markRead(at: 200)
        XCTAssertFalse(read.isUnread)

        var generating = summary
        generating.active = true
        XCTAssertFalse(generating.isUnread)

        var neverRead = summary
        neverRead.lastReadAt = nil
        XCTAssertTrue(neverRead.isUnread)
    }

    func testParsesChatActiveEvent() {
        let payload: JSONValue = .object([
            "chat_id": .string("chat-1"),
            "data": .object([
                "type": .string("chat:active"),
                "data": .object([
                    "active": .bool(true),
                    "folder_id": .string("folder-1"),
                ]),
            ]),
        ])
        XCTAssertEqual(
            ConversationListSocketEvent(payload: payload),
            .chatActive(chatID: "chat-1", active: true, folderID: "folder-1")
        )
    }

    func testParsesChatListReadEventWithFolderCounts() {
        let payload: JSONValue = .object([
            "chat_id": .string("chat-1"),
            "data": .object([
                "type": .string("chat:list"),
                "data": .object([
                    "chat_id": .string("chat-1"),
                    "last_read_at": .number(1200),
                    "folder_unread_counts": .object([
                        "folder-1": .number(0),
                        "folder-2": .number(3),
                    ]),
                ]),
            ]),
        ])
        XCTAssertEqual(
            ConversationListSocketEvent(payload: payload),
            .chatList(
                chatID: "chat-1",
                lastReadAt: 1200,
                folderID: nil,
                folderUnreadCounts: ["folder-1": 0, "folder-2": 3]
            )
        )
    }

    func testIgnoresUnrelatedEvents() {
        let payload: JSONValue = .object([
            "chat_id": .string("chat-1"),
            "data": .object([
                "type": .string("status"),
                "data": .object(["description": .string("Searching")]),
            ]),
        ])
        XCTAssertNil(ConversationListSocketEvent(payload: payload))
    }

    func testFolderDecodesUnreadCount() throws {
        let data = Data(
            """
            {"id":"folder-1","name":"Work","unread_count":4,"created_at":1,"updated_at":2}
            """.utf8
        )
        var folder = try JSONDecoder.nui.decode(Folder.self, from: data)
        XCTAssertEqual(folder.unreadCount, 4)
        folder.setUnreadCount(0)
        XCTAssertEqual(folder.unreadCount, 0)
    }
}
