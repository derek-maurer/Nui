import CryptoKit
import Foundation

public struct MCPOAuthProtectedResource: Sendable, Equatable {
    public var resource: URL
    public var authorizationServers: [URL]
    public var scopes: [String]
    public var raw: JSONValue
}

public struct MCPOAuthAuthorizationServer: Sendable, Equatable {
    public var issuer: URL
    public var authorizationEndpoint: URL
    public var tokenEndpoint: URL
    public var registrationEndpoint: URL?
    public var codeChallengeMethods: [String]
    public var tokenAuthMethods: [String]
    public var responseIssSupported: Bool
    public var raw: JSONValue
}

public struct MCPOAuthDiscovery: Sendable, Equatable {
    public var endpoint: URL
    public var protectedResource: MCPOAuthProtectedResource
    public var authorizationServer: MCPOAuthAuthorizationServer
    public var scope: String?
}

public struct MCPOAuthToken: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String?
    public var tokenType: String
    public var expiresAtMillis: Int64?
    public var scope: String?

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        tokenType: String = "Bearer",
        expiresAtMillis: Int64? = nil,
        scope: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenType = tokenType
        self.expiresAtMillis = expiresAtMillis
        self.scope = scope
    }
}

public struct MCPOAuthGrant: Codable, Sendable, Equatable {
    public var clientID: String
    public var issuer: String
    public var tokenEndpoint: String
    public var resource: String
    public var redirectURI: String
    public var token: MCPOAuthToken

    public init(
        clientID: String,
        issuer: String,
        tokenEndpoint: String,
        resource: String,
        redirectURI: String,
        token: MCPOAuthToken
    ) {
        self.clientID = clientID
        self.issuer = issuer
        self.tokenEndpoint = tokenEndpoint
        self.resource = resource
        self.redirectURI = redirectURI
        self.token = token
    }
}

public struct MCPOAuthPending: Codable, Sendable, Equatable {
    public var state: String
    public var verifier: String
    public var clientID: String
    public var issuer: String
    public var resource: String
    public var redirectURI: String

    public init(
        state: String,
        verifier: String,
        clientID: String,
        issuer: String,
        resource: String,
        redirectURI: String
    ) {
        self.state = state
        self.verifier = verifier
        self.clientID = clientID
        self.issuer = issuer
        self.resource = resource
        self.redirectURI = redirectURI
    }
}

public struct MCPOAuthAuthorizationRequest: Sendable, Equatable {
    public var url: URL
    public var pending: MCPOAuthPending
    public var scope: String?
}

public struct MCPOAuthGrantStore: Sendable {
    private let store: any SecretDataStore

    public init(store: any SecretDataStore) {
        self.store = store
    }

    public func load(scope: String, serverID: String) throws -> MCPOAuthGrant? {
        guard let data = try store.read(key: key(scope: scope, serverID: serverID)) else {
            return nil
        }
        return try JSONDecoder.nui.decode(MCPOAuthGrant.self, from: data)
    }

    public func save(
        _ grant: MCPOAuthGrant,
        scope: String,
        serverID: String
    ) throws {
        let data = try JSONEncoder.nui.encode(grant)
        try store.write(data, key: key(scope: scope, serverID: serverID))
    }

    public func delete(scope: String, serverID: String) throws {
        try store.delete(key: key(scope: scope, serverID: serverID))
    }

    private func key(scope: String, serverID: String) -> String {
        "mcp-oauth-grant-\(scope)-\(serverID)"
    }
}

public struct MCPOAuthPendingStore: Sendable {
    private let store: any SecretDataStore

    public init(store: any SecretDataStore) {
        self.store = store
    }

    public func load(scope: String, serverID: String) throws -> MCPOAuthPending? {
        guard let data = try store.read(key: key(scope: scope, serverID: serverID)) else {
            return nil
        }
        return try JSONDecoder.nui.decode(MCPOAuthPending.self, from: data)
    }

    public func save(
        _ pending: MCPOAuthPending,
        scope: String,
        serverID: String
    ) throws {
        try store.write(
            try JSONEncoder.nui.encode(pending),
            key: key(scope: scope, serverID: serverID)
        )
    }

    public func delete(scope: String, serverID: String) throws {
        try store.delete(key: key(scope: scope, serverID: serverID))
    }

    private func key(scope: String, serverID: String) -> String {
        "mcp-oauth-pending-\(scope)-\(serverID)"
    }
}

public final class MCPOAuthClient: Sendable {
    private let endpoint: URL
    private let session: URLSession
    private let redirectURI: URL
    private let now: @Sendable () -> Int64

    public init(
        endpointURL: String,
        redirectURI: String,
        session: URLSession? = nil,
        now: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    ) throws {
        let normalized = try ConnectionValidator.normalizedBaseURL(endpointURL)
        guard let url = URL(string: normalized),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host
        else {
            throw NuiError.invalidConfiguration("The MCP endpoint URL is invalid.")
        }
        if scheme == "http", !Self.isLoopback(host) {
            throw NuiError.invalidConfiguration(
                "Credentialed MCP endpoints must use HTTPS outside loopback."
            )
        }
        guard let redirect = URL(string: redirectURI) else {
            throw NuiError.invalidConfiguration("The MCP OAuth redirect URI is invalid.")
        }
        self.endpoint = url
        self.redirectURI = redirect
        self.now = now
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 15
            configuration.timeoutIntervalForResource = 15
            configuration.httpCookieStorage = nil
            configuration.urlCache = nil
            self.session = URLSession(
                configuration: configuration,
                delegate: MCPNoRedirectDelegate(),
                delegateQueue: nil
            )
        }
    }

    // MARK: - Discovery

    public func discover() async throws -> MCPOAuthDiscovery {
        let (challenge, challengeScope) = try await challengeMetadata()
        let resource = try await fetchProtectedResource(challenge: challenge)
        guard Self.sameOrigin(resource.resource, endpoint),
              resource.resource.path == "/" || resource.resource.path == endpoint.path
        else {
            throw NuiError.decoding("The MCP protected resource does not match the endpoint.")
        }
        guard let issuerURL = resource.authorizationServers.first else {
            throw NuiError.decoding("The MCP resource has no authorization server.")
        }
        let authorizationServer = try await fetchAuthorizationServer(issuerURL)
        return MCPOAuthDiscovery(
            endpoint: endpoint,
            protectedResource: resource,
            authorizationServer: authorizationServer,
            scope: challengeScope
        )
    }

    public func register(
        discovery: MCPOAuthDiscovery,
        redirectURI: URL? = nil
    ) async throws -> String {
        let redirect = redirectURI ?? self.redirectURI
        guard let registration = discovery.authorizationServer.registrationEndpoint else {
            throw NuiError.invalidConfiguration(
                "This MCP authorization server does not support dynamic registration."
            )
        }
        try Self.requireSecure(registration)
        let body: JSONValue = .object([
            "client_name": .string("OpenNativeUI"),
            "redirect_uris": .array([.string(redirect.absoluteString)]),
            "grant_types": .array([
                .string("authorization_code"),
                .string("refresh_token"),
            ]),
            "response_types": .array([.string("code")]),
            "application_type": .string("native"),
            "token_endpoint_auth_method": .string("none"),
        ])
        let data = try await postJSON(registration, body: body)
        guard let clientID = data["client_id"]?.stringValue, !clientID.isEmpty else {
            throw NuiError.decoding("The MCP registration response is missing a client ID.")
        }
        return clientID
    }

    public func authorizationRequest(
        discovery: MCPOAuthDiscovery,
        clientID: String,
        state: String? = nil,
        verifier: String? = nil,
        scope: String? = nil
    ) throws -> MCPOAuthAuthorizationRequest {
        let state = state ?? Self.randomBase64URL(byteCount: 32)
        let verifier = verifier ?? Self.randomBase64URL(byteCount: 48)
        guard (43...128).contains(verifier.count) else {
            throw NuiError.invalidConfiguration("The PKCE verifier length is invalid.")
        }
        let challenge = Self.pkceChallenge(verifier)
        var components = URLComponents(
            url: discovery.authorizationServer.authorizationEndpoint,
            resolvingAgainstBaseURL: false
        )
        var items = components?.queryItems ?? []
        items.append(contentsOf: [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI.absoluteString),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "resource", value: discovery.protectedResource.resource.absoluteString),
        ])
        let resolvedScope = scope ?? discovery.scope
        if let resolvedScope, !resolvedScope.isEmpty {
            items.append(URLQueryItem(name: "scope", value: resolvedScope))
        }
        components?.queryItems = items
        guard let url = components?.url else {
            throw NuiError.invalidConfiguration("The MCP authorization URL is invalid.")
        }
        return MCPOAuthAuthorizationRequest(
            url: url,
            pending: MCPOAuthPending(
                state: state,
                verifier: verifier,
                clientID: clientID,
                issuer: discovery.authorizationServer.issuer.absoluteString,
                resource: discovery.protectedResource.resource.absoluteString,
                redirectURI: redirectURI.absoluteString
            ),
            scope: resolvedScope
        )
    }

    public func handleCallback(
        _ callback: URL,
        pending: MCPOAuthPending,
        expectedIssuer: String?,
        issuerRequired: Bool
    ) throws -> String {
        guard let target = URL(string: pending.redirectURI) else {
            throw NuiError.invalidConfiguration("The MCP redirect URI is invalid.")
        }
        guard Self.sameCallbackTarget(callback, target) else {
            throw NuiError.invalidConfiguration("The MCP callback does not match the redirect URI.")
        }
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
            .queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value
        }
        guard value("state") == pending.state else {
            throw NuiError.invalidConfiguration("The MCP OAuth state did not match.")
        }
        if issuerRequired {
            guard let expectedIssuer,
                  value("iss") == expectedIssuer
            else {
                throw NuiError.invalidConfiguration("The MCP OAuth issuer did not match.")
            }
        }
        guard let code = value("code"),
              !code.isEmpty,
              code.count <= 4_096,
              !code.contains(where: { $0 == "\r" || $0 == "\n" })
        else {
            throw NuiError.invalidConfiguration("The MCP OAuth code is invalid.")
        }
        return code
    }

    // MARK: - Tokens

    public func exchange(
        discovery: MCPOAuthDiscovery,
        clientID: String,
        code: String,
        verifier: String,
        redirectURI: URL? = nil
    ) async throws -> MCPOAuthToken {
        let fields: [(String, String)] = [
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", (redirectURI ?? self.redirectURI).absoluteString),
            ("client_id", clientID),
            ("code_verifier", verifier),
            ("resource", discovery.protectedResource.resource.absoluteString),
        ]
        return try await tokenRequest(
            endpoint: discovery.authorizationServer.tokenEndpoint,
            fields: fields
        )
    }

    public func refresh(
        discovery: MCPOAuthDiscovery,
        clientID: String,
        refreshToken: String
    ) async throws -> MCPOAuthToken {
        let fields: [(String, String)] = [
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", clientID),
            ("resource", discovery.protectedResource.resource.absoluteString),
        ]
        let token = try await tokenRequest(
            endpoint: discovery.authorizationServer.tokenEndpoint,
            fields: fields
        )
        return MCPOAuthToken(
            accessToken: token.accessToken,
            refreshToken: token.refreshToken ?? refreshToken,
            tokenType: token.tokenType,
            expiresAtMillis: token.expiresAtMillis,
            scope: token.scope
        )
    }

    public func needsRefresh(_ token: MCPOAuthToken, nowMillis: Int64? = nil) -> Bool {
        guard let expiresAt = token.expiresAtMillis else { return false }
        return expiresAt <= (nowMillis ?? now()) + 60_000
    }

    // MARK: - Protected resource discovery

    private func challengeMetadata() async throws -> (URL?, String?) {
        let body: JSONValue = .object([
            "jsonrpc": .string("2.0"),
            "id": .number(1),
            "method": .string("initialize"),
            "params": .object([
                "protocolVersion": .string("2025-03-26"),
                "capabilities": .object([:]),
                "clientInfo": .object([
                    "name": .string("OpenNativeUI"),
                    "version": .string("1.0"),
                ]),
            ]),
        ])
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder.nui.encode(body)
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { return (nil, nil) }
        guard http.statusCode == 401 || http.statusCode == 403 else {
            return (nil, nil)
        }
        let header = http.value(forHTTPHeaderField: "WWW-Authenticate")
        return Self.parseChallenge(header)
    }

    private func fetchProtectedResource(challenge: URL?) async throws -> MCPOAuthProtectedResource {
        var candidates: [URL] = []
        if let challenge { candidates.append(challenge) }
        if let base = Self.originURL(endpoint) {
            let path = endpoint.path
            if !path.isEmpty, path != "/" {
                Self.url(base, "/.well-known/oauth-protected-resource\(path)").map {
                    candidates.append($0)
                }
            }
            Self.url(base, "/.well-known/oauth-protected-resource").map {
                candidates.append($0)
            }
        }
        for candidate in candidates {
            guard let data = try? await getJSON(candidate) else { continue }
            guard let resource = data["resource"]?.stringValue,
                  let resourceURL = URL(string: resource),
                  let servers = data["authorization_servers"]?.arrayValue,
                  let issuer = servers.first?.stringValue,
                  let issuerURL = URL(string: issuer)
            else { continue }
            let scopes = data["scopes_supported"]?.arrayValue?.compactMap(\.stringValue) ?? []
            return MCPOAuthProtectedResource(
                resource: resourceURL,
                authorizationServers: [issuerURL],
                scopes: scopes,
                raw: data
            )
        }
        throw NuiError.decoding("The MCP protected-resource metadata could not be discovered.")
    }

    private func fetchAuthorizationServer(_ issuer: URL) async throws -> MCPOAuthAuthorizationServer {
        try Self.requireSecure(issuer)
        guard let origin = Self.originURL(issuer) else {
            throw NuiError.invalidConfiguration("The MCP issuer URL is invalid.")
        }
        let issuerPath = issuer.path == "/" ? "" : issuer.path
        let candidates = [
            Self.url(origin, "/.well-known/oauth-authorization-server\(issuerPath)"),
            Self.url(origin, "/.well-known/openid-configuration\(issuerPath)"),
            Self.url(origin, "\(issuerPath)/.well-known/openid-configuration"),
            Self.url(origin, "\(issuerPath)/.well-known/oauth-authorization-server"),
        ].compactMap { $0 }
        for candidate in candidates {
            guard let data = try? await getJSON(candidate) else { continue }
            guard data["issuer"]?.stringValue == issuer.absoluteString,
                  let auth = data["authorization_endpoint"]?.stringValue,
                  let token = data["token_endpoint"]?.stringValue,
                  let authURL = URL(string: auth),
                  let tokenURL = URL(string: token)
            else { continue }
            let methods = data["code_challenge_methods_supported"]?.arrayValue?
                .compactMap(\.stringValue) ?? []
            guard methods.contains("S256") else {
                throw NuiError.invalidConfiguration(
                    "The MCP authorization server does not advertise PKCE S256."
                )
            }
            let tokenAuth = data["token_endpoint_auth_methods_supported"]?.arrayValue?
                .compactMap(\.stringValue) ?? []
            guard tokenAuth.isEmpty || tokenAuth.contains("none") else {
                throw NuiError.invalidConfiguration(
                    "The MCP authorization server requires confidential-client auth."
                )
            }
            let registration = data["registration_endpoint"]?.stringValue
                .flatMap(URL.init(string:))
            if let registration { try Self.requireSecure(registration) }
            return MCPOAuthAuthorizationServer(
                issuer: issuer,
                authorizationEndpoint: authURL,
                tokenEndpoint: tokenURL,
                registrationEndpoint: registration,
                codeChallengeMethods: methods,
                tokenAuthMethods: tokenAuth,
                responseIssSupported: data["authorization_response_iss_parameter_supported"]?
                    .boolValue ?? false,
                raw: data
            )
        }
        throw NuiError.decoding("The MCP authorization-server metadata could not be discovered.")
    }

    // MARK: - Token HTTP

    private func tokenRequest(
        endpoint: URL,
        fields: [(String, String)]
    ) async throws -> MCPOAuthToken {
        try Self.requireSecure(endpoint)
        var components = URLComponents()
        components.queryItems = fields.map { URLQueryItem(name: $0.0, value: $0.1) }
        let body = components.percentEncodedQuery ?? ""
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue(
            "application/x-www-form-urlencoded",
            forHTTPHeaderField: "Content-Type"
        )
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = body.data(using: .utf8)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NuiError.decoding("The MCP token endpoint returned no HTTP response.")
        }
        if http.statusCode == 400 {
            throw NuiError.conflict("MCP OAuth reconnect is required.")
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw NuiError.unauthenticated("The MCP token endpoint rejected the request.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw NuiError.remote(
                "The MCP token endpoint returned HTTP \(http.statusCode).",
                code: http.statusCode
            )
        }
        guard data.count <= 256 * 1_024,
              let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data)
        else {
            throw NuiError.decoding("The MCP token response could not be read.")
        }
        guard let access = root["access_token"]?.stringValue, !access.isEmpty else {
            throw NuiError.decoding("The MCP token response is missing an access token.")
        }
        let expiresIn = root["expires_in"]?.intValue
        if let expiresIn {
            guard expiresIn > 0, expiresIn <= 315_360_000 else {
                throw NuiError.decoding("The MCP token expiry is invalid.")
            }
        }
        return MCPOAuthToken(
            accessToken: access,
            refreshToken: root["refresh_token"]?.stringValue,
            tokenType: root["token_type"]?.stringValue ?? "Bearer",
            expiresAtMillis: expiresIn.map { now() + $0 * 1_000 },
            scope: root["scope"]?.stringValue
        )
    }

    private func getJSON(_ url: URL) async throws -> JSONValue {
        try Self.requireSecure(url)
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NuiError.decoding("The MCP metadata endpoint returned no HTTP response.")
        }
        if (300..<400).contains(http.statusCode) {
            throw NuiError.remote("The MCP metadata endpoint redirected.", code: http.statusCode)
        }
        guard (200..<300).contains(http.statusCode), data.count <= 256 * 1_024 else {
            throw NuiError.remote(
                "The MCP metadata request failed.",
                code: http.statusCode
            )
        }
        guard let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data),
              root.objectValue != nil
        else {
            throw NuiError.decoding("The MCP metadata could not be read.")
        }
        return root
    }

    private func postJSON(_ url: URL, body: JSONValue) async throws -> JSONValue {
        try Self.requireSecure(url)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder.nui.encode(body)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              data.count <= 256 * 1_024,
              let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data)
        else {
            throw NuiError.remote("The MCP registration request failed.", code: nil)
        }
        return root
    }

    // MARK: - Helpers

    static func parseChallenge(_ header: String?) -> (URL?, String?) {
        guard let header else { return (nil, nil) }
        let value = header.trimmingCharacters(in: .whitespaces)
        guard value.lowercased().hasPrefix("bearer ") else { return (nil, nil) }
        let parameters = value.dropFirst("Bearer ".count)
        var metadata: URL?
        var scope: String?
        for part in splitParameters(String(parameters)) {
            let pieces = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard pieces.count == 2 else { continue }
            let name = pieces[0].trimmingCharacters(in: .whitespaces).lowercased()
            var val = pieces[1].trimmingCharacters(in: .whitespaces)
            if val.hasPrefix("\""), val.hasSuffix("\""), val.count >= 2 {
                val.removeFirst()
                val.removeLast()
            }
            if name == "resource_metadata" { metadata = URL(string: val) }
            if name == "scope" { scope = val }
        }
        return (metadata, scope)
    }

    private static func splitParameters(_ value: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var inQuotes = false
        for character in value {
            if character == "\"" { inQuotes.toggle() }
            if character == "," && !inQuotes {
                parts.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty {
            parts.append(current.trimmingCharacters(in: .whitespaces))
        }
        return parts
    }

    static func randomBase64URL(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        var generator = SystemRandomNumberGenerator()
        for index in bytes.indices { bytes[index] = UInt8.random(in: 0...255, using: &generator) }
        return Data(bytes).base64URLEncodedString()
    }

    static func pkceChallenge(_ verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64URLEncodedString()
    }

    static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.scheme?.lowercased() == rhs.scheme?.lowercased()
            && lhs.host?.lowercased() == rhs.host?.lowercased()
            && effectivePort(lhs) == effectivePort(rhs)
    }

    static func sameCallbackTarget(_ callback: URL, _ target: URL) -> Bool {
        callback.scheme?.lowercased() == target.scheme?.lowercased()
            && (callback.host ?? "").lowercased() == (target.host ?? "").lowercased()
            && effectivePort(callback) == effectivePort(target)
            && normalizedPath(callback) == normalizedPath(target)
    }

    private static func effectivePort(_ url: URL) -> Int {
        if let port = url.port { return port }
        return url.scheme?.lowercased() == "https" ? 443 : 80
    }

    private static func normalizedPath(_ url: URL) -> String {
        let path = url.path
        return path.isEmpty || path == "/" ? "/" : path
    }

    private static func url(_ base: URL, _ path: String) -> URL? {
        URL(string: base.absoluteString + path)
    }

    private static func originURL(_ url: URL) -> URL? {
        var components = URLComponents()
        components.scheme = url.scheme
        components.host = url.host
        components.port = url.port
        return components.url
    }

    private static func requireSecure(_ url: URL) throws {
        if url.scheme?.lowercased() == "https" { return }
        if url.scheme?.lowercased() == "http", let host = url.host, isLoopback(host) { return }
        throw NuiError.invalidConfiguration("MCP OAuth endpoints must use HTTPS outside loopback.")
    }

    static func isLoopback(_ host: String) -> Bool {
        let value = host.lowercased()
        if value == "localhost" || value == "::1" || value == "[::1]" { return true }
        let parts = value.split(separator: ".")
        return parts.count == 4 && parts[0] == "127"
            && parts.allSatisfy { Int($0).map { $0 >= 0 && $0 <= 255 } ?? false }
    }
}

private final class MCPNoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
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
