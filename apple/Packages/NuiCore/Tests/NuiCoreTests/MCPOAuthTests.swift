import Foundation
@testable import NuiCore
import XCTest

final class MCPOAuthTests: XCTestCase {
    override func tearDown() {
        OAuthMockURLProtocol.handler = nil
        super.tearDown()
    }

    func testDiscoveryChallengeRegistrationAndAuthorization() async throws {
        let requests = OAuthRequestBox()
        OAuthMockURLProtocol.handler = { request in
            requests.record(request)
            switch (request.url?.host, request.url?.path) {
            case ("mcp.test", "/mcp"):
                XCTAssertEqual(request.httpMethod, "POST")
                return (
                    oauthResponse(
                        request,
                        status: 401,
                        headers: [
                            "WWW-Authenticate": #"Bearer resource_metadata="https://mcp.test/.well-known/oauth-protected-resource/mcp", scope="read write""#,
                        ]
                    ),
                    Data()
                )
            case ("mcp.test", "/.well-known/oauth-protected-resource/mcp"):
                return (
                    oauthResponse(request),
                    Data(
                        #"{"resource":"https://mcp.test/mcp","authorization_servers":["https://auth.test"],"scopes_supported":["read","write"]}"#
                            .utf8
                    )
                )
            case ("auth.test", "/.well-known/oauth-authorization-server"):
                return (
                    oauthResponse(request),
                    Data(
                        """
                        {"issuer":"https://auth.test",
                         "authorization_endpoint":"https://auth.test/authorize",
                         "token_endpoint":"https://auth.test/token",
                         "registration_endpoint":"https://auth.test/register",
                         "code_challenge_methods_supported":["S256"],
                         "token_endpoint_auth_methods_supported":["none"],
                         "authorization_response_iss_parameter_supported":true}
                        """.utf8
                    )
                )
            case ("auth.test", "/register"):
                let body = try JSONSerialization.jsonObject(
                    with: XCTUnwrap(oauthBody(request))
                ) as! [String: Any]
                XCTAssertEqual(body["client_name"] as? String, "OpenNativeUI")
                XCTAssertEqual(body["application_type"] as? String, "native")
                XCTAssertEqual(
                    (body["redirect_uris"] as? [String])?.first,
                    "https://app.test/mcp-auth"
                )
                return (
                    oauthResponse(request),
                    Data(#"{"client_id":"client-1"}"#.utf8)
                )
            default:
                return (oauthResponse(request, status: 404), Data())
            }
        }

        let client = try MCPOAuthClient(
            endpointURL: "https://mcp.test/mcp",
            redirectURI: "https://app.test/mcp-auth",
            session: oauthSession()
        )
        let discovery = try await client.discover()
        XCTAssertEqual(discovery.protectedResource.resource.absoluteString, "https://mcp.test/mcp")
        XCTAssertEqual(discovery.authorizationServer.issuer.absoluteString, "https://auth.test")
        XCTAssertEqual(discovery.scope, "read write")
        XCTAssertTrue(discovery.authorizationServer.responseIssSupported)

        let clientID = try await client.register(discovery: discovery)
        XCTAssertEqual(clientID, "client-1")

        let authorization = try client.authorizationRequest(
            discovery: discovery,
            clientID: clientID
        )
        let components = try XCTUnwrap(
            URLComponents(url: authorization.url, resolvingAgainstBaseURL: false)
        )
        let items = Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
                item.value.map { (item.name, $0) }
            }
        )
        XCTAssertEqual(items["response_type"], "code")
        XCTAssertEqual(items["code_challenge_method"], "S256")
        XCTAssertEqual(items["resource"], "https://mcp.test/mcp")
        XCTAssertEqual(items["scope"], "read write")
        XCTAssertEqual(items["client_id"], "client-1")
        XCTAssertEqual(authorization.pending.state, items["state"])
        XCTAssertGreaterThanOrEqual(authorization.pending.verifier.count, 43)
        XCTAssertLessThanOrEqual(authorization.pending.verifier.count, 128)
        XCTAssertNotEqual(items["code_challenge"], authorization.pending.verifier)
    }

    func testCallbackValidationAndTokenExchange() async throws {
        let requests = OAuthRequestBox()
        OAuthMockURLProtocol.handler = { request in
            requests.record(request)
            switch (request.url?.host, request.url?.path) {
            case ("mcp.test", "/mcp"):
                return (
                    oauthResponse(
                        request,
                        status: 401,
                        headers: [
                            "WWW-Authenticate": #"Bearer resource_metadata="https://mcp.test/.well-known/oauth-protected-resource/mcp", scope="read""#,
                        ]
                    ),
                    Data()
                )
            case ("mcp.test", "/.well-known/oauth-protected-resource/mcp"):
                return (
                    oauthResponse(request),
                    Data(
                        #"{"resource":"https://mcp.test/mcp","authorization_servers":["https://auth.test"]}"#
                            .utf8
                    )
                )
            case ("auth.test", "/.well-known/oauth-authorization-server"):
                return (
                    oauthResponse(request),
                    Data(
                        """
                        {"issuer":"https://auth.test",
                         "authorization_endpoint":"https://auth.test/authorize",
                         "token_endpoint":"https://auth.test/token",
                         "code_challenge_methods_supported":["S256"],
                         "token_endpoint_auth_methods_supported":["none"]}
                        """.utf8
                    )
                )
            case ("auth.test", "/token"):
                let body = String(
                    decoding: try XCTUnwrap(oauthBody(request)),
                    as: UTF8.self
                )
                if body.contains("grant_type=refresh_token") {
                    return (
                        oauthResponse(request),
                        Data(
                            #"{"access_token":"access-2","token_type":"Bearer","expires_in":3600}"#
                                .utf8
                        )
                    )
                }
                XCTAssertTrue(body.contains("code_verifier=verifier-1"))
                XCTAssertTrue(body.contains("code=code-1"))
                XCTAssertTrue(body.contains("resource=https"))
                XCTAssertTrue(body.contains("mcp.test"))
                return (
                    oauthResponse(request),
                    Data(
                        #"{"access_token":"access-1","refresh_token":"refresh-1","token_type":"Bearer","expires_in":3600,"scope":"read"}"#
                            .utf8
                    )
                )
            default:
                return (oauthResponse(request, status: 404), Data())
            }
        }
        let client = try MCPOAuthClient(
            endpointURL: "https://mcp.test/mcp",
            redirectURI: "opennativeui://mcp-auth",
            session: oauthSession(),
            now: { 1_000_000 }
        )
        let discovery = try await client.discover()
        let pending = MCPOAuthPending(
            state: "state-1",
            verifier: "verifier-1",
            clientID: "client-1",
            issuer: "https://auth.test",
            resource: "https://mcp.test/mcp",
            redirectURI: "opennativeui://mcp-auth"
        )

        let callback = try XCTUnwrap(
            URL(string: "opennativeui://mcp-auth?code=code-1&state=state-1&iss=https%3A%2F%2Fauth.test")
        )
        let code = try client.handleCallback(
            callback,
            pending: pending,
            expectedIssuer: "https://auth.test",
            issuerRequired: true
        )
        XCTAssertEqual(code, "code-1")

        let token = try await client.exchange(
            discovery: discovery,
            clientID: "client-1",
            code: code,
            verifier: pending.verifier
        )
        XCTAssertEqual(token.accessToken, "access-1")
        XCTAssertEqual(token.refreshToken, "refresh-1")
        XCTAssertEqual(token.expiresAtMillis, 1_000_000 + 3_600_000)
        XCTAssertFalse(client.needsRefresh(token, nowMillis: 1_000_000))

        let refreshed = try await client.refresh(
            discovery: discovery,
            clientID: "client-1",
            refreshToken: try XCTUnwrap(token.refreshToken)
        )
        XCTAssertEqual(refreshed.accessToken, "access-2")
        XCTAssertEqual(refreshed.refreshToken, "refresh-1", "Missing rotation keeps the old token")

        XCTAssertThrowsError(
            try client.handleCallback(
                try XCTUnwrap(URL(string: "opennativeui://mcp-auth?code=code-1&state=wrong")),
                pending: pending,
                expectedIssuer: "https://auth.test",
                issuerRequired: true
            )
        )
        XCTAssertThrowsError(
            try client.handleCallback(
                try XCTUnwrap(URL(string: "opennativeui://mcp-auth?code=code-1&state=state-1&iss=https%3A%2F%2Fevil.test")),
                pending: pending,
                expectedIssuer: "https://auth.test",
                issuerRequired: true
            )
        )
    }

    func testFallbackProtectedResourceAndGrantStorage() async throws {
        OAuthMockURLProtocol.handler = { request in
            switch (request.url?.host, request.url?.path) {
            case ("mcp.test", "/mcp"):
                return (oauthResponse(request), Data(#"{"jsonrpc":"2.0","id":1,"result":{}}"#.utf8))
            case ("mcp.test", "/.well-known/oauth-protected-resource/mcp"):
                return (
                    oauthResponse(request),
                    Data(
                        #"{"resource":"https://mcp.test/mcp","authorization_servers":["https://auth.test"]}"#
                            .utf8
                    )
                )
            case ("auth.test", "/.well-known/oauth-authorization-server"):
                return (
                    oauthResponse(request),
                    Data(
                        """
                        {"issuer":"https://auth.test",
                         "authorization_endpoint":"https://auth.test/authorize",
                         "token_endpoint":"https://auth.test/token",
                         "code_challenge_methods_supported":["S256"]}
                        """.utf8
                    )
                )
            default:
                return (oauthResponse(request, status: 404), Data())
            }
        }
        let client = try MCPOAuthClient(
            endpointURL: "https://mcp.test/mcp",
            redirectURI: "https://app.test/mcp-auth",
            session: oauthSession()
        )
        let discovery = try await client.discover()
        XCTAssertEqual(discovery.authorizationServer.issuer.absoluteString, "https://auth.test")
        XCTAssertNil(discovery.scope)

        let store = OAuthMemoryStore()
        let grants = MCPOAuthGrantStore(store: store)
        let token = MCPOAuthToken(
            accessToken: "access",
            refreshToken: "refresh",
            tokenType: "Bearer",
            expiresAtMillis: 123,
            scope: "read"
        )
        let grant = MCPOAuthGrant(
            clientID: "client",
            issuer: "https://auth.test",
            tokenEndpoint: "https://auth.test/token",
            resource: "https://mcp.test/mcp",
            redirectURI: "https://app.test/mcp-auth",
            token: token
        )
        try grants.save(grant, scope: "account-1", serverID: "server-1")
        XCTAssertEqual(
            try grants.load(scope: "account-1", serverID: "server-1"),
            grant
        )
        XCTAssertNil(try grants.load(scope: "account-2", serverID: "server-1"))
        try grants.delete(scope: "account-1", serverID: "server-1")
        XCTAssertNil(try grants.load(scope: "account-1", serverID: "server-1"))

        let pendingStore = MCPOAuthPendingStore(store: store)
        let pending = MCPOAuthPending(
            state: "s",
            verifier: "v",
            clientID: "c",
            issuer: "https://auth.test",
            resource: "https://mcp.test/mcp",
            redirectURI: "https://app.test/mcp-auth"
        )
        try pendingStore.save(pending, scope: "account-1", serverID: "server-1")
        XCTAssertEqual(try pendingStore.load(scope: "account-1", serverID: "server-1"), pending)
        try pendingStore.delete(scope: "account-1", serverID: "server-1")
        XCTAssertNil(try pendingStore.load(scope: "account-1", serverID: "server-1"))
    }

    func testSessionEndToEndPersistsGrantAndRefreshes() async throws {
        OAuthMockURLProtocol.handler = { request in
            switch (request.url?.host, request.url?.path) {
            case ("mcp.test", "/mcp"):
                return (
                    oauthResponse(
                        request,
                        status: 401,
                        headers: [
                            "WWW-Authenticate": #"Bearer resource_metadata="https://mcp.test/.well-known/oauth-protected-resource/mcp", scope="read""#,
                        ]
                    ),
                    Data()
                )
            case ("mcp.test", "/.well-known/oauth-protected-resource/mcp"):
                return (
                    oauthResponse(request),
                    Data(
                        #"{"resource":"https://mcp.test/mcp","authorization_servers":["https://auth.test"]}"#
                            .utf8
                    )
                )
            case ("auth.test", "/.well-known/oauth-authorization-server"):
                return (
                    oauthResponse(request),
                    Data(
                        """
                        {"issuer":"https://auth.test",
                         "authorization_endpoint":"https://auth.test/authorize",
                         "token_endpoint":"https://auth.test/token",
                         "registration_endpoint":"https://auth.test/register",
                         "code_challenge_methods_supported":["S256"],
                         "token_endpoint_auth_methods_supported":["none"],
                         "authorization_response_iss_parameter_supported":false}
                        """.utf8
                    )
                )
            case ("auth.test", "/register"):
                return (oauthResponse(request), Data(#"{"client_id":"client-1"}"#.utf8))
            case ("auth.test", "/token"):
                let body = String(decoding: oauthBody(request) ?? Data(), as: UTF8.self)
                if body.contains("grant_type=refresh_token") {
                    return (
                        oauthResponse(request),
                        Data(#"{"access_token":"access-2","token_type":"Bearer","expires_in":3600}"#.utf8)
                    )
                }
                return (
                    oauthResponse(request),
                    Data(
                        #"{"access_token":"access-1","refresh_token":"refresh-1","token_type":"Bearer","expires_in":3600}"#
                            .utf8
                    )
                )
            default:
                return (oauthResponse(request, status: 404), Data())
            }
        }
        let vault = CredentialVault(store: OAuthMemoryStore())
        let scope = AccountScope(
            connectionID: ConnectionID("connection-1"),
            accountID: AccountID("account-1")
        )
        let session = MCPOAuthSession(
            endpointURL: "https://mcp.test/mcp",
            redirectURI: "opennativeui://mcp-auth",
            vault: vault,
            scope: scope,
            serverID: "server-1",
            session: oauthSession(),
            now: { 1_000_000 }
        )
        let authorization = try await session.start()
        XCTAssertNotNil(
            try vault.loadMCPOAuthPending(scope: scope, serverID: "server-1")
        )
        let callback = try XCTUnwrap(
            URL(string: "opennativeui://mcp-auth?code=code-1&state=\(authorization.pending.state)")
        )
        let grant = try await session.complete(callback: callback)
        XCTAssertEqual(grant.token.accessToken, "access-1")
        XCTAssertEqual(grant.token.refreshToken, "refresh-1")
        XCTAssertNil(
            try vault.loadMCPOAuthPending(scope: scope, serverID: "server-1")
        )
        let valid = try await session.validAccessToken()
        XCTAssertEqual(valid, "access-1")

        let later = MCPOAuthSession(
            endpointURL: "https://mcp.test/mcp",
            redirectURI: "opennativeui://mcp-auth",
            vault: vault,
            scope: scope,
            serverID: "server-1",
            session: oauthSession(),
            now: { 1_000_000 + 3_600_000 }
        )
        let refreshed = try await later.validAccessToken()
        XCTAssertEqual(refreshed, "access-2")
    }

    func testRejectsInsecureNonLoopbackEndpoints() {
        XCTAssertThrowsError(
            try MCPOAuthClient(
                endpointURL: "http://mcp.test/mcp",
                redirectURI: "https://app.test/mcp-auth"
            )
        )
        XCTAssertNoThrow(
            try MCPOAuthClient(
                endpointURL: "http://127.0.0.1:8765/mcp",
                redirectURI: "https://app.test/mcp-auth"
            )
        )
    }

    func testChallengeParsing() {
        let parsed = MCPOAuthClient.parseChallenge(
            #"Bearer resource_metadata="https://mcp.test/meta", scope="read write""#
        )
        XCTAssertEqual(parsed.0?.absoluteString, "https://mcp.test/meta")
        XCTAssertEqual(parsed.1, "read write")
        XCTAssertNil(MCPOAuthClient.parseChallenge("Basic abc").0)
    }
}

private func oauthBody(_ request: URLRequest) -> Data? {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return nil }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 1024)
    while stream.hasBytesAvailable {
        let read = stream.read(&buffer, maxLength: buffer.count)
        if read <= 0 { break }
        data.append(buffer, count: read)
    }
    return data
}

private func oauthSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [OAuthMockURLProtocol.self]
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    return URLSession(configuration: configuration)
}

private func oauthResponse(
    _ request: URLRequest,
    status: Int = 200,
    headers: [String: String] = [:]
) -> HTTPURLResponse {
    var fields = ["Content-Type": "application/json"]
    for (key, value) in headers { fields[key] = value }
    return HTTPURLResponse(
        url: request.url!,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: fields
    )!
}

private final class OAuthRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [URLRequest] = []

    func record(_ request: URLRequest) {
        lock.lock()
        values.append(request)
        lock.unlock()
    }
}

private final class OAuthMemoryStore: SecretDataStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]

    func read(key: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return values[key]
    }

    func write(_ data: Data, key: String) throws {
        lock.lock()
        values[key] = data
        lock.unlock()
    }

    func delete(key: String) throws {
        lock.lock()
        values.removeValue(forKey: key)
        lock.unlock()
    }
}

private final class OAuthMockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler:
        (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
