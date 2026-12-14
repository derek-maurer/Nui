import Foundation
@testable import NuiCore
import XCTest

final class JSONValueTests: XCTestCase {
    func testUnknownFieldsAndLargeNumbersRoundTripWithoutFloatLoss() throws {
        let source = """
        {
          "id": "message-1",
          "timestamp": 1767225600123456789,
          "unknown": {
            "nested": true,
            "count": 9007199254740993
          }
        }
        """
        let value = try JSONDecoder.nui.decode(JSONValue.self, from: Data(source.utf8))
        XCTAssertEqual(value["timestamp"]?.intValue, 1_767_225_600_123_456_789)
        XCTAssertEqual(value["unknown"]?["count"]?.intValue, 9_007_199_254_740_993)

        let encoded = try JSONEncoder.nui.encode(value)
        let text = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        XCTAssertTrue(text.contains("9007199254740993"))
        XCTAssertTrue(text.contains("1767225600123456789"))
    }

    func testAbsentAndNullRemainDistinct() throws {
        let absent = try JSONDecoder.nui.decode(
            JSONValue.self,
            from: Data(#"{"parentId":"root"}"#.utf8)
        )
        let presentNull = try JSONDecoder.nui.decode(
            JSONValue.self,
            from: Data(#"{"parentId":null}"#.utf8)
        )

        XCTAssertNil(absent["parentId"]?.objectValue)
        XCTAssertEqual(absent["parentId"]?.stringValue, "root")
        XCTAssertEqual(presentNull["parentId"], .null)
    }

    func testTimestampNormalization() {
        XCTAssertEqual(NuiTimestamp.milliseconds(from: 1_767_225_600), 1_767_225_600_000)
        XCTAssertEqual(NuiTimestamp.milliseconds(from: 1_767_225_600_123), 1_767_225_600_123)
        XCTAssertEqual(NuiTimestamp.milliseconds(from: 1_767_225_600_123_456_789), 1_767_225_600_123)
    }

    func testConversationSummaryDecodesOmittedFlags() throws {
        let summary = try JSONDecoder.nui.decode(
            ConversationSummary.self,
            from: Data(#"{"id":"chat-1","title":"Stored chat","updated_at":1767225600}"#.utf8)
        )
        XCTAssertEqual(summary.id, "chat-1")
        XCTAssertEqual(summary.title, "Stored chat")
        XCTAssertFalse(summary.pinned)
        XCTAssertFalse(summary.archived)
    }
}
