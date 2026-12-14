import Foundation

public enum QueueSendNowAction: Equatable, Sendable {
    case none
    case settleActiveTurnAndSend
}

/// Send-now promotes the one-slot queue: cancel/settle the active turn, clear the
/// queue, then send the queued prompt. The active prompt is never resubmitted.
public enum QueueSendNowPolicy {
    public static let settledTurnState = "cancelled"

    public static func action(hasQueued: Bool, isStreaming: Bool) -> QueueSendNowAction {
        hasQueued && isStreaming ? .settleActiveTurnAndSend : .none
    }
}
