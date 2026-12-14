#if os(iOS)
import Foundation

/// In-process handoff from the background voice App Intent to the running app.
/// The intent only claims to start a call while the app is listening; a cold
/// launch falls back to opening the app like the regular voice intent.
@MainActor
final class NuiVoiceLaunchInbox {
    static let shared = NuiVoiceLaunchInbox()

    private var handler: (() -> Bool)?
    private(set) var isListening = false

    private init() {}

    func listen(_ handler: @escaping () -> Bool) {
        self.handler = handler
        isListening = true
    }

    /// False when the app cannot take a new call yet. An already-active session
    /// counts as handled so the intent doesn't dismiss its Live Activity.
    @discardableResult
    func post() -> Bool {
        handler?() ?? false
    }
}
#endif
