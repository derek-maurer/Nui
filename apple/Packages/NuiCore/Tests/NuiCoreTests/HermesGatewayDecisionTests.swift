import Foundation
@testable import NuiCore
import XCTest

final class HermesGatewayDecisionTests: XCTestCase {
    func testParsesApprovalDecision() {
        let event = HermesGatewayEvent(
            type: "approval.request",
            payload: .object([
                "session_id": .string("s1"),
                "request_id": .string("r1"),
                "prompt": .string("Run the tool?"),
                "choices": .array([.string("once"), .string("deny")]),
            ])
        )
        let decision = try? XCTUnwrap(HermesGatewayPendingDecision(event: event))
        XCTAssertEqual(decision?.sessionID, "s1")
        XCTAssertEqual(decision?.requestID, "r1")
        XCTAssertEqual(decision?.kind, .approval)
        XCTAssertEqual(decision?.prompt, "Run the tool?")
        XCTAssertEqual(decision?.choices, ["once", "deny"])
        XCTAssertEqual(decision?.id, "s1|r1")
    }

    func testParsesClarifyWithEventSessionAndDefaults() {
        let event = HermesGatewayEvent(
            type: "clarify.request",
            payload: .object([
                "requestId": .string("r2"),
                "question": .string("Which profile?"),
            ]),
            sessionID: "s2"
        )
        let decision = HermesGatewayPendingDecision(event: event)
        XCTAssertEqual(decision?.sessionID, "s2")
        XCTAssertEqual(decision?.requestID, "r2")
        XCTAssertEqual(decision?.kind, .clarify)
        XCTAssertEqual(decision?.prompt, "Which profile?")
        XCTAssertEqual(decision?.choices, [])
    }

    func testIgnoresNonDecisionEvents() {
        XCTAssertNil(
            HermesGatewayPendingDecision(
                event: HermesGatewayEvent(type: "message.delta", payload: .object([:]))
            )
        )
    }

    func testStoredPayloadRoundTrip() throws {
        let original = HermesGatewayPendingDecision(
            sessionID: "s1",
            requestID: "r1",
            kind: .secret,
            prompt: "Enter token",
            choices: ["a", "b"]
        )
        let restored = try XCTUnwrap(
            HermesGatewayPendingDecision.fromStoredPayload(original.payloadJSON())
        )
        XCTAssertEqual(restored, original)
    }
}
