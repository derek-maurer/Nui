import Foundation
import NuiCore
import WatchConnectivity

/// Receives the active phone connection over WatchConnectivity and keeps a
/// copy in the watch's own Keychain so the app can start before the phone
/// answers.
final class WatchSync: NSObject, WCSessionDelegate, @unchecked Sendable {
    private let onPayload: @MainActor @Sendable (NuiWatchConnectionPayload?) -> Void
    private let lock = NSLock()
    private var lastPayloadData: Data?

    init(onPayload: @escaping @MainActor @Sendable (NuiWatchConnectionPayload?) -> Void) {
        self.onPayload = onPayload
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    func requestConnection() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage(
            [NuiWatchSyncKey.request: NuiWatchSyncKey.requestConnection],
            replyHandler: { [weak self] reply in
                self?.handle(reply)
            },
            errorHandler: { _ in }
        )
    }

    // MARK: - WCSessionDelegate (watchOS)

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        handle(session.receivedApplicationContext)
        if session.isReachable {
            requestConnection()
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        if session.isReachable {
            requestConnection()
        }
    }

    func session(
        _ session: WCSession,
        didReceiveApplicationContext applicationContext: [String: Any]
    ) {
        handle(applicationContext)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handle(message)
    }

    func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        handle(message)
        replyHandler([:])
    }

    private func handle(_ dictionary: [String: Any]) {
        guard let data = dictionary[NuiWatchSyncKey.payload] as? Data else { return }
        let payload: NuiWatchConnectionPayload?
        if data.isEmpty {
            payload = nil
        } else {
            guard let decoded = NuiWatchConnectionPayload.decode(data) else { return }
            payload = decoded
        }
        let changed: Bool = lock.withLock {
            if lastPayloadData == data { return false }
            lastPayloadData = data
            return true
        }
        guard changed else { return }
        let callback = onPayload
        Task { @MainActor in
            callback(payload)
        }
    }
}

enum WatchConnectionStore {
    private static let account = "watch.connection"
    private static let store = KeychainCredentialStore(
        service: "com.morphdev.nui.watch-secrets",
        legacyServices: []
    )

    static func load() -> NuiWatchConnectionPayload? {
        guard let data = try? store.read(key: account) else { return nil }
        return NuiWatchConnectionPayload.decode(data)
    }

    static func save(_ payload: NuiWatchConnectionPayload) {
        guard let data = payload.encoded() else { return }
        try? store.write(data, key: account)
    }

    static func clear() {
        try? store.delete(key: account)
    }
}
