import Foundation
@testable import NuiCore
import XCTest

final class HermesGatewayOAuthTests: XCTestCase {
    override func tearDown() {
        OAuthMockURLProtocol.handler = nil
        super.tearDown()
    }

    private func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OAuthMockURLProtocol.self]
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }

    private func metadata() -> HermesGatewayOAuthMetadata {
        HermesGatewayOAuthMetadata(
            issuer: "https://gateway.test",
            authorizationEndpoint: "https://gateway.test/authorize",
            tokenEndpoint: "https://gateway.test/token"
        )
    }

    func testDiscoveryAndIssuerValidation() async throws {
        OAuthMockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/.well-known/oauth-authorization-server")
            return (
                oauthResponse(request),
                Data(
                    """
                    {"issuer":"https://gateway.test","authorization_endpoint":"https://gateway.test/authorize","token_endpoint":"https://gateway.test/token"}
                    """.utf8
                )
            )
        }
        let client = HermesGatewayOAuthClient(session: session())
        let discovered = try await client.discover(baseURL: "https://gateway.test")
        XCTAssertEqual(discovered, metadata())

        OAuthMockURLProtocol.handler = { request in
            (
                oauthResponse(request),
                Data(
                    """
                    {"issuer":"https://evil.test","authorization_endpoint":"https://evil.test/a","token_endpoint":"https://evil.test/t"}
                    """.utf8
                )
            )
        }
        do {
            _ = try await client.discover(baseURL: "https://gateway.test")
            XCTFail("Expected issuer mismatch")
        } catch let error as HermesGatewayOAuthError {
            XCTAssertEqual(error, .issuerMismatch)
        }
    }

    func testAuthorizationURLCarriesS256StateAndScopes() throws {
        let verifier = "verifier-123"
        let url = try HermesGatewayOAuthClient(session: session()).authorizationURL(
            metadata: metadata(),
            clientID: "client-1",
            redirectURI: "opennativeui://gateway-auth",
            state: "state-1",
            codeVerifier: verifier,
            scopes: ["gateway.read", "gateway.write"]
        )
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") }
        )
        XCTAssertEqual(items["response_type"], "code")
        XCTAssertEqual(items["client_id"], "client-1")
        XCTAssertEqual(items["state"], "state-1")
        XCTAssertEqual(items["code_challenge_method"], "S256")
        XCTAssertEqual(
            items["code_challenge"],
            HermesGatewayOAuthClient.codeChallenge(verifier)
        )
        XCTAssertEqual(items["scope"], "gateway.read gateway.write")
        XCTAssertEqual(url.path, "/authorize")
    }

    func testExchangeAndStateMismatch() async throws {
        let requestedBox = OAuthBodyBox()
        OAuthMockURLProtocol.handler = { request in
            requestedBox.value = oauthBody(request)
            return (
                oauthResponse(request),
                Data(#"{"access_token":"at","refresh_token":"rt","expires_in":3600,"token_type":"Bearer"}"#.utf8)
            )
        }
        let client = HermesGatewayOAuthClient(session: session())
        do {
            _ = try await client.exchange(
                metadata: metadata(),
                clientID: "client-1",
                redirectURI: "opennativeui://gateway-auth",
                code: "code-1",
                codeVerifier: "verifier",
                state: "wrong",
                expectedState: "state-1",
                nowMs: 1_000
            )
            XCTFail("Expected state mismatch")
        } catch let error as HermesGatewayOAuthError {
            XCTAssertEqual(error, .stateMismatch)
        }
        XCTAssertNil(requestedBox.value)

        let tokens = try await client.exchange(
            metadata: metadata(),
            clientID: "client-1",
            redirectURI: "opennativeui://gateway-auth",
            code: "code-1",
            codeVerifier: "verifier",
            state: "state-1",
            expectedState: "state-1",
            nowMs: 1_000
        )
        XCTAssertEqual(tokens.accessToken, "at")
        XCTAssertEqual(tokens.refreshToken, "rt")
        XCTAssertEqual(tokens.expiresAtMs, 3_601_000)
        let body = try XCTUnwrap(requestedBox.value)
        XCTAssertTrue(body.contains("grant_type=authorization_code"))
        XCTAssertTrue(body.contains("code=code-1"))
        XCTAssertTrue(body.contains("code_verifier=verifier"))
        XCTAssertTrue(body.contains("client_id=client-1"))
    }

    func testRefreshPreservesRefreshTokenAndExpiry() async throws {
        OAuthMockURLProtocol.handler = { request in
            (
                oauthResponse(request),
                Data(#"{"access_token":"new","expires_in":60}"#.utf8)
            )
        }
        let client = HermesGatewayOAuthClient(session: session())
        let tokens = try await client.refresh(
            metadata: metadata(),
            clientID: "client-1",
            refreshToken: "rt-old",
            nowMs: 5_000
        )
        XCTAssertEqual(tokens.accessToken, "new")
        XCTAssertEqual(tokens.refreshToken, "rt-old")
        XCTAssertEqual(tokens.expiresAtMs, 65_000)

        XCTAssertTrue(
            HermesGatewayOAuthClient.isExpired(tokens, nowMs: 10_000)
        )
        XCTAssertFalse(
            HermesGatewayOAuthClient.isExpired(tokens, nowMs: 1_000)
        )
        XCTAssertFalse(
            HermesGatewayOAuthClient.isExpired(
                HermesGatewayOAuthTokens(accessToken: "a", expiresAtMs: nil),
                nowMs: Int64.max
            )
        )
    }

    func testSessionStartCompleteAndRefresh() async throws {
        let tokenCalls = OAuthBodyBox()
        OAuthMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/.well-known/oauth-authorization-server":
                return (
                    oauthResponse(request),
                    Data(
                        """
                        {"issuer":"https://gateway.test","authorization_endpoint":"https://gateway.test/authorize","token_endpoint":"https://gateway.test/token"}
                        """.utf8
                    )
                )
            case "/token":
                tokenCalls.value = oauthBody(request)
                return (
                    oauthResponse(request),
                    Data(#"{"access_token":"at","refresh_token":"rt","expires_in":60}"#.utf8)
                )
            default:
                return (oauthResponse(request, status: 404), Data())
            }
        }
        let store = OAuthInMemoryStore()
        let oauthStore = HermesGatewayOAuthStore(store: store)
        let session = HermesGatewayOAuthSession(
            baseURL: "https://gateway.test",
            redirectURI: "opennativeui://hermes-auth",
            clientID: "client-1",
            connectionID: "conn-1",
            store: oauthStore,
            session: session(),
            now: { 1_000 }
        )
        let url = try await session.start()
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let state = try XCTUnwrap(
            components.queryItems?.first { $0.name == "state" }?.value
        )
        let callback = try XCTUnwrap(
            URL(string: "opennativeui://hermes-auth?code=code-1&state=\(state)")
        )
        let grant = try await session.complete(callback: callback)
        XCTAssertEqual(grant.tokens.accessToken, "at")
        XCTAssertEqual(grant.tokenEndpoint, "https://gateway.test/token")
        XCTAssertEqual(try oauthStore.load(connectionID: "conn-1"), grant)
        XCTAssertTrue(tokenCalls.value?.contains("code_verifier=") == true)

        let valid = try await session.validAccessToken()
        XCTAssertEqual(valid, "at")

        let expired = HermesGatewayOAuthGrant(
            issuer: "https://gateway.test",
            clientID: "client-1",
            redirectURI: "opennativeui://hermes-auth",
            tokenEndpoint: "https://gateway.test/token",
            tokens: HermesGatewayOAuthTokens(
                accessToken: "old",
                refreshToken: "rt",
                expiresAtMs: 1_000
            )
        )
        try oauthStore.save(expired, connectionID: "conn-1")
        OAuthMockURLProtocol.handler = { request in
            (
                oauthResponse(request),
                Data(#"{"access_token":"fresh","expires_in":3600}"#.utf8)
            )
        }
        let refreshed = try await session.validAccessToken()
        XCTAssertEqual(refreshed, "fresh")
        XCTAssertEqual(
            try oauthStore.load(connectionID: "conn-1")?.tokens.refreshToken,
            "rt"
        )
    }

    func testGrantStoreRoundTrip() throws {
        let store = OAuthInMemoryStore()
        let oauthStore = HermesGatewayOAuthStore(store: store)
        let grant = HermesGatewayOAuthGrant(
            issuer: "https://gateway.test",
            clientID: "client-1",
            redirectURI: "opennativeui://gateway-auth",
            tokens: HermesGatewayOAuthTokens(accessToken: "at", refreshToken: "rt")
        )
        try oauthStore.save(grant, connectionID: "conn-1")
        XCTAssertEqual(try oauthStore.load(connectionID: "conn-1"), grant)
        try oauthStore.delete(connectionID: "conn-1")
        XCTAssertNil(try oauthStore.load(connectionID: "conn-1"))
    }
}

private func oauthResponse(_ request: URLRequest, status: Int = 200) -> HTTPURLResponse {
    HTTPURLResponse(
        url: request.url!,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": "application/json"]
    )!
}

private func oauthBody(_ request: URLRequest) -> String? {
    if let body = request.httpBody {
        return String(decoding: body, as: UTF8.self)
    }
    guard let stream = request.httpBodyStream else { return nil }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4_096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count <= 0 { break }
        data.append(buffer, count: count)
    }
    return String(decoding: data, as: UTF8.self)
}

private final class OAuthBodyBox: @unchecked Sendable {
    var value: String?
}

private final class OAuthInMemoryStore: SecretDataStore, @unchecked Sendable {
    private var values: [String: Data] = [:]

    func read(key: String) throws -> Data? { values[key] }
    func write(_ data: Data, key: String) throws { values[key] = data }
    func delete(key: String) throws { values[key] = nil }
}

private final class OAuthMockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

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
