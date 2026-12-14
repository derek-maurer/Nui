import Foundation
@testable import NuiCore
import XCTest

final class TurnResumePolicyTests: XCTestCase {
    func testActiveTurnWithTerminalAssistantIsAdopted() {
        let action = TurnResumePolicy.decide(
            active: true,
            assistantMessageID: "a1",
            assistantDone: true
        )
        XCTAssertEqual(action, .adopt(assistantMessageID: "a1"))
        XCTAssertEqual(TurnResumePolicy.terminalState(for: action), "completed")
    }

    func testActiveTurnWithoutTerminalAssistantInterrupts() {
        let streaming = TurnResumePolicy.decide(
            active: true,
            assistantMessageID: "a1",
            assistantDone: false
        )
        XCTAssertEqual(streaming, .interrupt(assistantMessageID: "a1"))
        XCTAssertEqual(TurnResumePolicy.terminalState(for: streaming), "interrupted")

        let missing = TurnResumePolicy.decide(
            active: true,
            assistantMessageID: nil,
            assistantDone: nil
        )
        XCTAssertEqual(missing, .interrupt(assistantMessageID: nil))
    }

    func testInactiveTurnDoesNothing() {
        XCTAssertEqual(
            TurnResumePolicy.decide(
                active: false,
                assistantMessageID: "a1",
                assistantDone: true
            ),
            .none
        )
    }

    func testActiveAndTerminalStateSetsMatchContract() {
        XCTAssertTrue(TurnResumePolicy.isActive("streaming"))
        XCTAssertTrue(TurnResumePolicy.isActive("awaitingDecision"))
        XCTAssertFalse(TurnResumePolicy.isActive("completed"))
        XCTAssertEqual(
            TurnResumePolicy.activeStates.union(TurnResumePolicy.terminalStates).count,
            8
        )
    }
}
