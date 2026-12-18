import Foundation

/// Accumulates a delegated Socket.IO chat turn into a terminal status plus the
/// visible answer text. Replace events reset the content; deltas append.
public struct DelegatedTurnAccumulator: Sendable {
    public private(set) var content: String = ""
    public private(set) var terminal: String?
    public private(set) var errorMessage: String?

    public init() {}

    public mutating func apply(_ event: SocketTurnEvent) {
        switch event {
        case .replace(let content):
            self.content = content
        case .text(let delta):
            content += delta
        case .reasoningReplace, .sources, .status, .askUser, .approval:
            break
        case .completed:
            terminal = "completed"
        case .cancelled:
            terminal = "cancelled"
        case .error(let message):
            terminal = "failed"
            errorMessage = message
            if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                content = message
            }
        }
    }

    /// Visible answer text, falling back to the contract message per status.
    public func answer() -> String {
        if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return content
        }
        switch terminal {
        case "cancelled":
            return "The backend request was cancelled. Completed actions have not been undone."
        default:
            return "The chat turn failed."
        }
    }

    public func status() -> String {
        terminal ?? "failed"
    }
}
