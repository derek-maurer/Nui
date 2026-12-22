#if os(iOS)
import Foundation
import NuiCore
import WatchConnectivity

/// Sends the active account connection to the paired Apple Watch companion.
/// The watch keeps its own copy in its Keychain and talks to the server
/// directly; the phone only supplies and refreshes the connection details.
final class PhoneWatchSync: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = PhoneWatchSync()

    private let lock = NSLock()
    private var latestPayload: Data?
    private var clearRequested = false

    private override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    func sync(payload: NuiWatchConnectionPayload?) {
        guard let data = payload?.encoded() else { return }
        lock.withLock {
            latestPayload = data
            clearRequested = false
        }
        push()
    }

    func clear() {
        lock.withLock {
            latestPayload = nil
            clearRequested = true
        }
        push()
    }

    private func push() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let state = lock.withLock { (latestPayload, clearRequested) }
        let payload: Data
        if let data = state.0 {
            payload = data
        } else if state.1 {
            payload = Data()
        } else {
            return
        }
        do {
            try session.updateApplicationContext([NuiWatchSyncKey.payload: payload])
        } catch {
            #if DEBUG
            print("[NuiWatchSync] updateApplicationContext failed: \(error.localizedDescription)")
            #endif
        }
    }

    private func replyPayload() -> [String: Any] {
        let state = lock.withLock { (latestPayload, clearRequested) }
        if let data = state.0 {
            return [NuiWatchSyncKey.payload: data]
        }
        if state.1 {
            return [NuiWatchSyncKey.payload: Data()]
        }
        return [:]
    }

    // MARK: - WCSessionDelegate (iOS)

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        guard activationState == .activated else { return }
        push()
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        push()
    }

    func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        let payload = replyPayload()
        if payload.isEmpty {
            replyHandler([:])
        } else {
            replyHandler(payload)
        }
    }
}
#endif
