import CryptoKit
import Foundation
import Security

public struct HermesGatewayOAuthMetadata: Codable, Sendable, Equatable {
    public var issuer: String
    public var authorizationEndpoint: String
    public var tokenEndpoint: String
    public var registrationEndpoint: String?

    public init(
        issuer: String,
        authorizationEndpoint: String,
        tokenEndpoint: String,
        registrationEndpoint: String? = nil
    ) {
        self.issuer = issuer
        self.authorizationEndpoint = authorizationEndpoint
        self.tokenEndpoint = tokenEndpoint
        self.registrationEndpoint = registrationEndpoint
    }

    private enum CodingKeys: String, CodingKey {
        case issuer
        case authorizationEndpoint = "authorization_endpoint"
        case tokenEndpoint = "token_endpoint"
        case registrationEndpoint = "registration_endpoint"
    }
}

public struct HermesGatewayOAuthTokens: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String?
    public var tokenType: String
    public var expiresAtMs: Int64?

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        tokenType: String = "Bearer",
        expiresAtMs: Int64? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenType = tokenType
        self.expiresAtMs = expiresAtMs
    }
}

public struct HermesGatewayOAuthGrant: Codable, Sendable, Equatable {
    public var issuer: String
    public var clientID: String
    public var redirectURI: String
    public var scope: String?
    public var tokenEndpoint: String?
    public var tokens: HermesGatewayOAuthTokens

    public init(
        issuer: String,
        clientID: String,
        redirectURI: String,
        scope: String? = nil,
        tokenEndpoint: String? = nil,
        tokens: HermesGatewayOAuthTokens
    ) {
        self.issuer = issuer
        self.clientID = clientID
        self.redirectURI = redirectURI
        self.scope = scope
        self.tokenEndpoint = tokenEndpoint
        self.tokens = tokens
    }
}

public enum HermesGatewayOAuthError: Error, Equatable, Sendable {
    case discovery(String)
    case issuerMismatch
    case stateMismatch
    case token(String)
    case invalidGrant
}

/// Native OAuth 2.1 PKCE client for the Hermes Desktop Gateway.
public struct HermesGatewayOAuthClient: Sendable {
    private let session: URLSession

    public init(session: URLSession? = nil) {
        self.session = session ?? URLSession(configuration: .ephemeral)
    }

    public func discover(baseURL: String) async throws -> HermesGatewayOAuthMetadata {
        let normalized = try ConnectionValidator.normalizedBaseURL(baseURL)
        let candidates = [
            "/.well-known/oauth-authorization-server",
            "/.well-known/openid-configuration",
        ]
        var lastError: Error?
        for path in candidates {
            do {
                guard let url = URL(string: normalized + path) else { continue }
                var request = URLRequest(url: url)
                request.timeoutInterval = 15
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    continue
                }
                let metadata = try JSONDecoder.nui.decode(HermesGatewayOAuthMetadata.self, from: data)
                guard try Self.issuerMatches(metadata.issuer, baseURL: normalized) else {
                    throw HermesGatewayOAuthError.issuerMismatch
                }
                return metadata
            } catch HermesGatewayOAuthError.issuerMismatch {
                throw HermesGatewayOAuthError.issuerMismatch
            } catch let error as HermesGatewayOAuthError {
                lastError = error
            } catch {
                lastError = error
            }
        }
        throw HermesGatewayOAuthError.discovery(
            (lastError as? NuiError)?.userMessage
                ?? "The gateway authorization server could not be discovered."
        )
    }

    public func authorizationURL(
        metadata: HermesGatewayOAuthMetadata,
        clientID: String,
        redirectURI: String,
        state: String,
        codeVerifier: String,
        scopes: [String] = []
    ) throws -> URL {
        guard var components = URLComponents(string: metadata.authorizationEndpoint) else {
            throw HermesGatewayOAuthError.discovery("The authorization endpoint is invalid.")
        }
        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: "response_type", value: "code"))
        items.append(URLQueryItem(name: "client_id", value: clientID))
        items.append(URLQueryItem(name: "redirect_uri", value: redirectURI))
        items.append(URLQueryItem(name: "state", value: state))
        items.append(
            URLQueryItem(name: "code_challenge", value: Self.codeChallenge(codeVerifier))
        )
        items.append(URLQueryItem(name: "code_challenge_method", value: "S256"))
        if !scopes.isEmpty {
            items.append(URLQueryItem(name: "scope", value: scopes.joined(separator: " ")))
        }
        components.queryItems = items
        guard let url = components.url else {
            throw HermesGatewayOAuthError.discovery("The authorization URL is invalid.")
        }
        return url
    }

    public func exchange(
        metadata: HermesGatewayOAuthMetadata,
        clientID: String,
        redirectURI: String,
        code: String,
        codeVerifier: String,
        state: String,
        expectedState: String,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1_000)
    ) async throws -> HermesGatewayOAuthTokens {
        guard state == expectedState else {
            throw HermesGatewayOAuthError.stateMismatch
        }
        let body = [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI,
            "client_id": clientID,
            "code_verifier": codeVerifier,
        ]
        return try await tokenRequest(
            endpoint: metadata.tokenEndpoint,
            form: body,
            previousRefreshToken: nil,
            nowMs: nowMs
        )
    }

    public func refresh(
        metadata: HermesGatewayOAuthMetadata,
        clientID: String,
        refreshToken: String,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1_000)
    ) async throws -> HermesGatewayOAuthTokens {
        try await tokenRequest(
            endpoint: metadata.tokenEndpoint,
            form: [
                "grant_type": "refresh_token",
                "refresh_token": refreshToken,
                "client_id": clientID,
            ],
            previousRefreshToken: refreshToken,
            nowMs: nowMs
        )
    }

    public static func isExpired(
        _ tokens: HermesGatewayOAuthTokens,
        nowMs: Int64,
        leewayMs: Int64 = 60_000
    ) -> Bool {
        guard let expiresAt = tokens.expiresAtMs else { return false }
        return expiresAt - leewayMs <= nowMs
    }

    public static func codeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 64)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URLEncodedString()
    }

    public static func codeChallenge(_ verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64URLEncodedString()
    }

    static func issuerMatches(_ issuer: String, baseURL: String) throws -> Bool {
        guard let issuerURL = URL(string: issuer),
              let base = URL(string: baseURL),
              let issuerHost = issuerURL.host,
              let baseHost = base.host
        else { return false }
        return issuerURL.scheme?.lowercased() == base.scheme?.lowercased()
            && issuerHost.lowercased() == baseHost.lowercased()
            && (issuerURL.port ?? defaultPort(issuerURL.scheme))
                == (base.port ?? defaultPort(base.scheme))
    }

    private static func defaultPort(_ scheme: String?) -> Int? {
        switch scheme?.lowercased() {
        case "https": 443
        case "http": 80
        default: nil
        }
    }

    private func tokenRequest(
        endpoint: String,
        form: [String: String],
        previousRefreshToken: String?,
        nowMs: Int64
    ) async throws -> HermesGatewayOAuthTokens {
        guard let url = URL(string: endpoint) else {
            throw HermesGatewayOAuthError.token("The token endpoint is invalid.")
        }
        var body = URLComponents()
        body.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(
            "application/x-www-form-urlencoded",
            forHTTPHeaderField: "Content-Type"
        )
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = body.percentEncodedQuery?.data(using: .utf8)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw HermesGatewayOAuthError.token("The token endpoint returned no response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 400 || http.statusCode == 401 {
                throw HermesGatewayOAuthError.invalidGrant
            }
            throw HermesGatewayOAuthError.token("The token endpoint rejected the request.")
        }
        guard let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data),
              let access = root["access_token"]?.stringValue,
              !access.isEmpty
        else {
            throw HermesGatewayOAuthError.token("The token response did not include an access token.")
        }
        let expiresIn = root["expires_in"]?.intValue
        return HermesGatewayOAuthTokens(
            accessToken: access,
            refreshToken: root["refresh_token"]?.stringValue ?? previousRefreshToken,
            tokenType: root["token_type"]?.stringValue ?? "Bearer",
            expiresAtMs: expiresIn.map { nowMs + $0 * 1_000 }
        )
    }
}

public struct HermesGatewayOAuthStore: Sendable {
    private let store: any SecretDataStore

    public init(store: any SecretDataStore) {
        self.store = store
    }

    public func load(connectionID: String) throws -> HermesGatewayOAuthGrant? {
        guard let data = try store.read(key: Self.key(connectionID)) else { return nil }
        return try JSONDecoder.nui.decode(HermesGatewayOAuthGrant.self, from: data)
    }

    public func save(_ grant: HermesGatewayOAuthGrant, connectionID: String) throws {
        try store.write(try JSONEncoder.nui.encode(grant), key: Self.key(connectionID))
    }

    public func delete(connectionID: String) throws {
        try store.delete(key: Self.key(connectionID))
    }

    private static func key(_ connectionID: String) -> String {
        "hermes-gateway-oauth-grant-v1.\(connectionID)"
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
