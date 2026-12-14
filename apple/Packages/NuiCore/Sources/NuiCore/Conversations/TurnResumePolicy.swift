import Foundation

public enum TurnResumeAction: Equatable, Sendable {
    /// No active turn to resume.
    case none
    /// The assistant row reached a terminal state: adopt it and close the turn.
    case adopt(assistantMessageID: String)
    /// The transport was lost before a terminal row: keep partial content and
    /// finalize as interrupted. The prompt is never resubmitted.
    case interrupt(assistantMessageID: String?)
}

/// Decides how to recover a persisted accepted/streaming turn after relaunch or
/// reconnect. Resubmission is never an option.
public enum TurnResumePolicy {
    public static let activeStates: Set<String> = [
        "preparing", "accepted", "streaming", "awaitingDecision",
    ]
    public static let terminalStates: Set<String> = [
        "completed", "failed", "cancelled", "interrupted",
    ]

    public static func isActive(_ state: String) -> Bool {
        activeStates.contains(state)
    }

    public static func decide(
        active: Bool,
        assistantMessageID: String?,
        assistantDone: Bool?
    ) -> TurnResumeAction {
        guard active else { return .none }
        if let assistantMessageID, assistantDone == true {
            return .adopt(assistantMessageID: assistantMessageID)
        }
        return .interrupt(assistantMessageID: assistantMessageID)
    }

    /// Terminal state to persist for a resume action.
    public static func terminalState(for action: TurnResumeAction) -> String? {
        switch action {
        case .none: nil
        case .adopt: "completed"
        case .interrupt: "interrupted"
        }
    }
}
