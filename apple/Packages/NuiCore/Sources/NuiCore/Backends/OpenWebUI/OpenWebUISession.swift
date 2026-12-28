import Foundation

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
        makeTask: @escaping @Sendable (String) -> Task<OpenWebUISessionCredentials, Error>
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
        makeTask: @escaping @Sendable (String) -> Task<OpenWebUISessionCredentials, Error>
    ) -> Task<OpenWebUISessionCredentials, Error>? {
        withLock {
            if let refreshTask {
                return refreshTask
            }
            guard let refreshToken, !refreshToken.isEmpty else {
                return nil
            }
            let task = makeTask(refreshToken)
            refreshTask = task
            return task
        }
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
