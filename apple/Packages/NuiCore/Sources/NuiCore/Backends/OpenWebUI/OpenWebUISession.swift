import CryptoKit
import Foundation

/// Whether a stored credential can be exchanged for a renewable native
/// session. Older servers and API keys cannot use `/api/v1/auths/sessions`.
public enum OpenWebUISessionToken {
    public static func canUpgradeToNativeSession(_ token: String) -> Bool {
        guard !token.isEmpty, !token.hasPrefix("sk-") else { return false }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return false }
        var encoded = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while encoded.count % 4 != 0 {
            encoded.append("=")
        }
        guard let data = Data(base64Encoded: encoded),
              let payload = try? JSONDecoder.nui.decode(JSONValue.self, from: data),
              let sessionID = payload["sid"]?.stringValue
        else {
            return false
        }
        return !sessionID.isEmpty
    }
}

/// Credentials for a renewable Open WebUI human session. Native clients get
/// the access token and its rotated refresh token from `/api/v1/auths/sessions`.
public struct OpenWebUISessionCredentials: Sendable, Equatable {
    public var token: String
    public var refreshToken: String?
    public var expiresAt: Int64?
    public var refreshExpiresAt: Int64?
    public var sessionID: String?

    public init(
        token: String,
        refreshToken: String? = nil,
        expiresAt: Int64? = nil,
        refreshExpiresAt: Int64? = nil,
        sessionID: String? = nil
    ) {
        self.token = token
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.refreshExpiresAt = refreshExpiresAt
        self.sessionID = sessionID
    }
}

final class OpenWebUISessionState: @unchecked Sendable {
    private let lock = NSLock()
    private var _token: String?
    private var refreshToken: String?
    private var expiresAt: Int64?
    private var refreshExpiresAt: Int64?
    private var sessionID: String?
    private var refreshTask: Task<OpenWebUISessionCredentials, Error>?

    init(
        token: String?,
        refreshToken: String?,
        expiresAt: Int64?,
        refreshExpiresAt: Int64?,
        sessionID: String?
    ) {
        _token = token
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.refreshExpiresAt = refreshExpiresAt
        self.sessionID = sessionID
    }

    var token: String? {
        withLock { _token }
    }

    var current: OpenWebUISessionCredentials {
        withLock { snapshotLocked() }
    }

    func needsRefresh(now: Int64) -> Bool {
        withLock {
            guard let refreshToken, !refreshToken.isEmpty, let expiresAt else {
                return false
            }
            return expiresAt <= now + 30
        }
    }

    func apply(_ credentials: OpenWebUISessionCredentials) {
        withLock {
            _token = credentials.token
            if let refreshToken = credentials.refreshToken, !refreshToken.isEmpty {
                self.refreshToken = refreshToken
            }
            if let expiresAt = credentials.expiresAt {
                self.expiresAt = expiresAt
            }
            if let refreshExpiresAt = credentials.refreshExpiresAt {
                self.refreshExpiresAt = refreshExpiresAt
            }
            if let sessionID = credentials.sessionID {
                self.sessionID = sessionID
            }
        }
    }

    /// Returns existing credentials if another caller already rotated past
    /// `failedToken`; otherwise runs one shared refresh task.
    func requestRefresh(
        failedToken: String?,
        makeTask: @escaping @Sendable (String, String) -> Task<OpenWebUISessionCredentials, Error>
    ) async throws -> OpenWebUISessionCredentials? {
        if let snapshot = resolvedSnapshot(failedToken: failedToken) {
            return snapshot
        }
        guard let task = beginOrGetRefreshTask(makeTask: makeTask) else {
            return nil
        }
        do {
            let credentials = try await task.value
            clearRefreshTask()
            return credentials
        } catch {
            clearRefreshTask()
            throw error
        }
    }

    private func resolvedSnapshot(
        failedToken: String?
    ) -> OpenWebUISessionCredentials? {
        withLock {
            if let failedToken, let current = _token, current != failedToken {
                return snapshotLocked()
            }
            return nil
        }
    }

    private func beginOrGetRefreshTask(
        makeTask: @escaping @Sendable (String, String) -> Task<OpenWebUISessionCredentials, Error>
    ) -> Task<OpenWebUISessionCredentials, Error>? {
        withLock {
            if let refreshTask {
                return refreshTask
            }
            guard let refreshToken, !refreshToken.isEmpty else {
                return nil
            }
            // Derive one request_id from the refresh token itself so retries
            // after a lost response reuse it even across app restarts. Open
            // WebUI returns the already-rotated credentials for a repeated
            // request_id; a different one looks like replay and revokes the
            // whole session.
            let requestID = Self.requestID(for: refreshToken)
            let task = makeTask(refreshToken, requestID)
            refreshTask = task
            return task
        }
    }

    private static func requestID(for refreshToken: String) -> String {
        var bytes = Array(SHA256.hash(data: Data(refreshToken.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let uuid = UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
        return uuid.uuidString.lowercased()
    }

    private func clearRefreshTask() {
        withLock {
            refreshTask = nil
        }
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func snapshotLocked() -> OpenWebUISessionCredentials {
        OpenWebUISessionCredentials(
            token: _token ?? "",
            refreshToken: refreshToken,
            expiresAt: expiresAt,
            refreshExpiresAt: refreshExpiresAt,
            sessionID: sessionID
        )
    }
}
