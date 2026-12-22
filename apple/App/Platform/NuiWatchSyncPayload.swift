import Foundation
import NuiCore

/// The active phone connection sent to the Apple Watch companion. The watch
/// stores it in its own Keychain and talks to the server directly.
struct NuiWatchConnectionPayload: Codable, Sendable, Equatable {
    var connection: ConnectionProfile
    var token: String
    var accountID: String?
    var accountLabel: String?
    var selectedModelID: String?
    var syncedAt: Date

    /// The watch app currently speaks the Open WebUI API only.
    var isSupported: Bool {
        connection.kind == .openWebUI && !token.isEmpty
    }

    /// Stable scope for watch-side preferences (per account and connection).
    var scopeKey: String {
        "\(connection.id.rawValue)|\(accountID ?? "account")"
    }

    func encoded() -> Data? {
        try? JSONEncoder().encode(self)
    }

    static func decode(_ data: Data) -> NuiWatchConnectionPayload? {
        try? JSONDecoder().decode(Self.self, from: data)
    }
}

enum NuiWatchSyncKey {
    static let payload = "nui.watch.payload"
    static let request = "nui.watch.request"
    static let requestConnection = "connection"
}
