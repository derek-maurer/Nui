import Foundation
@testable import NuiCore
import XCTest

final class QueueSendNowPolicyTests: XCTestCase {
    func testPromotesOnlyWhileStreamingWithQueuedMessage() {
        XCTAssertEqual(
            QueueSendNowPolicy.action(hasQueued: true, isStreaming: true),
            .settleActiveTurnAndSend
        )
        XCTAssertEqual(
            QueueSendNowPolicy.action(hasQueued: false, isStreaming: true),
            .none
        )
        XCTAssertEqual(
            QueueSendNowPolicy.action(hasQueued: true, isStreaming: false),
            .none
        )
    }

    func testSettledTurnIsCancelled() {
        XCTAssertEqual(QueueSendNowPolicy.settledTurnState, "cancelled")
    }
}
