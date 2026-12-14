import Foundation

/// Ties discovery, registration, PKCE authorization, callback exchange, and
/// secure grant persistence into one app-facing flow.
public final class MCPOAuthSession: Sendable {
    public let endpointURL: String
    public let redirectURI: String
    public let scope: AccountScope
    public let serverID: String
    private let vault: CredentialVault
    private let session: URLSession
    private let now: @Sendable () -> Int64

    public init(
        endpointURL: String,
        redirectURI: String,
        vault: CredentialVault,
        scope: AccountScope,
        serverID: String,
        session: URLSession? = nil,
        now: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    ) {
        self.endpointURL = endpointURL
        self.redirectURI = redirectURI
        self.vault = vault
        self.scope = scope
        self.serverID = serverID
        self.session = session ?? URLSession(configuration: .ephemeral)
        self.now = now
    }

    public func start() async throws -> MCPOAuthAuthorizationRequest {
        let client = try makeClient()
        let discovery = try await client.discover()
        let clientID = try await client.register(discovery: discovery)
        let authorization = try client.authorizationRequest(
            discovery: discovery,
            clientID: clientID
        )
        try vault.saveMCPOAuthPending(
            authorization.pending,
            scope: scope,
            serverID: serverID
        )
        return authorization
    }

    public func complete(callback: URL) async throws -> MCPOAuthGrant {
        guard let pending = try vault.loadMCPOAuthPending(
            scope: scope,
            serverID: serverID
        ) else {
            throw NuiError.invalidConfiguration("No MCP OAuth request is pending.")
        }
        let client = try MCPOAuthClient(
            endpointURL: pending.resource,
            redirectURI: pending.redirectURI,
            session: session,
            now: now
        )
        let discovery = try await client.discover()
        let code = try client.handleCallback(
            callback,
            pending: pending,
            expectedIssuer: pending.issuer,
            issuerRequired: discovery.authorizationServer.responseIssSupported
        )
        let token = try await client.exchange(
            discovery: discovery,
            clientID: pending.clientID,
            code: code,
            verifier: pending.verifier
        )
        let grant = MCPOAuthGrant(
            clientID: pending.clientID,
            issuer: pending.issuer,
            tokenEndpoint: discovery.authorizationServer.tokenEndpoint.absoluteString,
            resource: pending.resource,
            redirectURI: pending.redirectURI,
            token: token
        )
        try vault.saveMCPOAuthGrant(grant, scope: scope, serverID: serverID)
        try vault.deleteMCPOAuthPending(scope: scope, serverID: serverID)
        return grant
    }

    public func grant() -> MCPOAuthGrant? {
        try? vault.loadMCPOAuthGrant(scope: scope, serverID: serverID)
    }

    /// Returns a usable access token, refreshing when inside the 60s window.
    public func validAccessToken() async throws -> String? {
        guard var grant = grant() else { return nil }
        let client = try MCPOAuthClient(
            endpointURL: grant.resource,
            redirectURI: grant.redirectURI,
            session: session,
            now: now
        )
        guard client.needsRefresh(grant.token) else {
            return grant.token.accessToken
        }
        guard let refreshToken = grant.token.refreshToken, !refreshToken.isEmpty else {
            return nil
        }
        let discovery = try await client.discover()
        grant.token = try await client.refresh(
            discovery: discovery,
            clientID: grant.clientID,
            refreshToken: refreshToken
        )
        try vault.saveMCPOAuthGrant(grant, scope: scope, serverID: serverID)
        return grant.token.accessToken
    }

    public func invalidate() throws {
        try vault.deleteMCPOAuthGrant(scope: scope, serverID: serverID)
        try vault.deleteMCPOAuthPending(scope: scope, serverID: serverID)
    }

    private func makeClient() throws -> MCPOAuthClient {
        try MCPOAuthClient(
            endpointURL: endpointURL,
            redirectURI: redirectURI,
            session: session,
            now: now
        )
    }
}
