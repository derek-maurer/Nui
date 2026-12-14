import Foundation

public enum NuiError: Error, Sendable, Equatable {
    case invalidConfiguration(String)
    case unauthenticated(String)
    case permissionDenied(String)
    case network(String)
    case tls(String)
    case timeout(String)
    case cancelled
    case interrupted(String)
    case remote(String, code: Int?)
    case unsupported(String)
    case decoding(String)
    case conflict(String)

    public var userMessage: String {
        switch self {
        case .invalidConfiguration(let message),
             .unauthenticated(let message),
             .permissionDenied(let message),
             .network(let message),
             .tls(let message),
             .timeout(let message),
             .interrupted(let message),
             .unsupported(let message),
             .decoding(let message),
             .conflict(let message):
            message
        case .cancelled:
            "The request was cancelled."
        case .remote(let message, _):
            message
        }
    }

    public var isAuthenticationRejection: Bool {
        if case .unauthenticated = self { return true }
        if case .remote(_, let code) = self, code == 401 || code == 403 { return true }
        return false
    }
}
