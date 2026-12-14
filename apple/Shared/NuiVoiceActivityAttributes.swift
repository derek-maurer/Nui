import ActivityKit
import Foundation

/// Shared by the app (to request/update the activity) and the widget extension
/// (to render the Lock Screen / Dynamic Island presentation).
struct NuiVoiceActivityAttributes: ActivityAttributes, Sendable {
    struct ContentState: Codable, Hashable, Sendable {
        enum Phase: String, Codable, Hashable, Sendable {
            case connecting
            case live
            case reconnecting
            case ended
        }

        var phase: Phase
        var isMuted: Bool
        /// When the call first connected; the system counts the timer from here.
        var startedAt: Date?
        /// "standard" or "realtime".
        var mode: String
    }

    var title: String
}
