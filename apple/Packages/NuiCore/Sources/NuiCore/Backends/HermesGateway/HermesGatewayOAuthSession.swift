import Foundation

public struct HermesGatewayOAuthPending: Sendable, Equatable {
    public var metadata: HermesGatewayOAuthMetadata
    public var codeVerifier: String
    public var state: String

    public init(metadata: HermesGatewayOAuthMetadata, codeVerifier: String, state: String) {
        self.metadata = metadata
        self.codeVerifier = codeVerifier
        self.state = state
    }
}

/// High-level gateway OAuth flow: discovery → authorization URL → callback
/// exchange → secure grant storage → refresh/use.
public final class HermesGatewayOAuthSession: @unchecked Sendable {
    public let baseURL: String
    public let redirectURI: String
    public let clientID: String
    public let connectionID: String
    public let store: HermesGatewayOAuthStore
    private let client: HermesGatewayOAuthClient
    private let now: @Sendable () -> Int64
    private let queue = DispatchQueue(label: "nui.gateway.oauth")
    private var pending: HermesGatewayOAuthPending?

    public init(
        baseURL: String,
        redirectURI: String,
        clientID: String,
        connectionID: String,
        store: HermesGatewayOAuthStore,
        session: URLSession? = nil,
        now: @escaping @Sendable () -> Int64 = {
            Int64(Date().timeIntervalSince1970 * 1_000)
        }
    ) {
        self.baseURL = baseURL
        self.redirectURI = redirectURI
        self.clientID = clientID
        self.connectionID = connectionID
        self.store = store
        self.client = HermesGatewayOAuthClient(session: session)
        self.now = now
    }

    public func start() async throws -> URL {
        let metadata = try await client.discover(baseURL: baseURL)
        let verifier = HermesGatewayOAuthClient.codeVerifier()
        let state = UUID().uuidString.lowercased()
        let url = try client.authorizationURL(
            metadata: metadata,
            clientID: clientID,
            redirectURI: redirectURI,
            state: state,
            codeVerifier: verifier,
            scopes: ["gateway"]
        )
        queue.sync {
            pending = HermesGatewayOAuthPending(
                metadata: metadata,
                codeVerifier: verifier,
                state: state
            )
        }
        return url
    }

    public func complete(callback: URL) async throws -> HermesGatewayOAuthGrant {
        guard let components = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              let code = components.queryItems?.first(where: { $0.name == "code" })?.value,
              let state = components.queryItems?.first(where: { $0.name == "state" })?.value
        else {
            throw HermesGatewayOAuthError.token("The OAuth callback is missing code or state.")
        }
        let current = queue.sync { () -> HermesGatewayOAuthPending? in
            let value = pending
            pending = nil
            return value
        }
        guard let current else {
            throw HermesGatewayOAuthError.stateMismatch
        }
        let tokens = try await client.exchange(
            metadata: current.metadata,
            clientID: clientID,
            redirectURI: redirectURI,
            code: code,
            codeVerifier: current.codeVerifier,
            state: state,
            expectedState: current.state,
            nowMs: now()
        )
        let grant = HermesGatewayOAuthGrant(
            issuer: current.metadata.issuer,
            clientID: clientID,
            redirectURI: redirectURI,
            scope: "gateway",
            tokenEndpoint: current.metadata.tokenEndpoint,
            tokens: tokens
        )
        try store.save(grant, connectionID: connectionID)
        return grant
    }

    /// Returns a usable access token, refreshing and persisting when expired.
    public func validAccessToken() async throws -> String? {
        guard let grant = try store.load(connectionID: connectionID) else { return nil }
        if !HermesGatewayOAuthClient.isExpired(grant.tokens, nowMs: now()) {
            return grant.tokens.accessToken
        }
        guard let refreshToken = grant.tokens.refreshToken else {
            return nil
        }
        let refreshed = try await client.refresh(
            metadata: HermesGatewayOAuthMetadata(
                issuer: grant.issuer,
                authorizationEndpoint: "",
                tokenEndpoint: grant.tokenEndpoint ?? (grant.issuer + "/token")
            ),
            clientID: grant.clientID,
            refreshToken: refreshToken,
            nowMs: now()
        )
        let updated = HermesGatewayOAuthGrant(
            issuer: grant.issuer,
            clientID: grant.clientID,
            redirectURI: grant.redirectURI,
            scope: grant.scope,
            tokens: refreshed
        )
        try store.save(updated, connectionID: connectionID)
        return refreshed.accessToken
    }
}
