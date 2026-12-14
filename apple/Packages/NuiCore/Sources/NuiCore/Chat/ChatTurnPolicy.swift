import Foundation

public enum ChatTurnPolicy {
    public static func retryRange(
        messages: [ChatMessage],
        assistantID: String
    ) -> Range<Int>? {
        guard let assistantIndex = messages.firstIndex(where: { $0.id == assistantID }),
              let userIndex = messages[..<assistantIndex].lastIndex(where: { $0.role == "user" })
        else { return nil }
        return userIndex..<messages.count
    }

    public static func shouldDrainQueue(
        terminalError: String?,
        cancelled: Bool,
        hasPendingAskUser: Bool,
        hasPendingApproval: Bool,
        queuedConversationID: String?,
        activeConversationID: String?
    ) -> Bool {
        terminalError == nil
            && !cancelled
            && !hasPendingAskUser
            && !hasPendingApproval
            && queuedConversationID == activeConversationID
    }

    public enum Termination: Sendable, Equatable {
        case completed
        case cancelled
        case interrupted
        case failed
    }

    public static func classify(_ error: Error?) -> Termination {
        guard let error else { return .completed }
        if let error = error as? NuiError {
            switch error {
            case .cancelled: return .cancelled
            case .interrupted, .network, .timeout, .tls: return .interrupted
            default: return .failed
            }
        }
        return .failed
    }
}
