import Foundation

/// High-level Hermes Desktop Gateway client. JSON-RPC is primary; REST is used
/// for sessions, jobs, status, and for MCP operations when the gateway reports
/// method-not-found (-32601).
public actor HermesGatewayClient {
    public let baseURL: String
    public let profile: String?

    private let token: String?
    private let customHeaders: [String: String]
    private let session: URLSession
    private let transportFactory: @Sendable () -> HermesGatewayTransport

    private var rpc: HermesGatewayJSONRPC?
    private var cachedStatus: HermesGatewayStatus?
    private var runtimeByStored: [String: String] = [:]
    private var negotiatedContract = 1
    public private(set) var pendingMetadata = GatewayPendingMetadata()

    public init(
        baseURL: String,
        token: String? = nil,
        customHeaders: [String: String] = [:],
        profile: String? = nil,
        session: URLSession? = nil,
        transportFactory: @escaping @Sendable () -> HermesGatewayTransport = {
            URLSessionHermesGatewayTransport()
        }
    ) throws {
        var normalized = try ConnectionValidator.normalizedBaseURL(baseURL)
        while normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        self.baseURL = normalized
        self.token = token
        try ConnectionValidator.validateHeaders(customHeaders)
        self.customHeaders = customHeaders
        self.profile = profile?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.transportFactory = transportFactory
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 120
            configuration.httpCookieStorage = nil
            configuration.urlCache = nil
            self.session = URLSession(configuration: configuration)
        }
    }

    // MARK: - Status and connection

    public func status(forceRefresh: Bool = false) async throws -> HermesGatewayStatus {
        if !forceRefresh, let cachedStatus {
            return cachedStatus
        }
        let request = try restRequest(
            path: "/api/status",
            method: "GET",
            body: nil,
            status: HermesGatewayStatus(),
            requiresAuth: false
        )
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw NuiError.network("The Hermes Gateway could not be reached.")
        }
        guard let http = response as? HTTPURLResponse else {
            throw NuiError.decoding("The Hermes Gateway returned no HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw NuiError.unauthenticated(
                    "The Hermes Gateway rejected these credentials."
                )
            }
            throw NuiError.remote(
                "The Hermes Gateway returned HTTP \(http.statusCode).",
                code: http.statusCode
            )
        }
        let status = HermesGatewayStatus(raw: try decode(data))
        cachedStatus = status
        negotiatedContract = status.desktopContract
        return status
    }

    public var supportsAttachments: Bool {
        negotiatedContract >= 2
    }

    public func connect() async throws -> HermesGatewayStatus {
        let status = try await status(forceRefresh: true)
        let client = HermesGatewayJSONRPC(transport: transportFactory())
        let url = try await webSocketURL(status: status)
        var headers: [String: String] = customHeaders
        headers["User-Agent"] = "OpenNativeUI/1.0"
        try await client.connect(url: url, headers: headers)
        rpc = client
        return status
    }

    public func ensureConnected() async throws -> HermesGatewayStatus {
        if rpc != nil {
            return try await status()
        }
        return try await connect()
    }

    public func disconnect() async {
        await rpc?.disconnect()
        rpc = nil
    }

    public func events() async -> AsyncThrowingStream<HermesGatewayEvent, Error> {
        guard let rpc else {
            return AsyncThrowingStream { $0.finish() }
        }
        return await rpc.events()
    }

    /// Reconnects with a fresh ticket/token, then resumes every known stored
    /// session. Prompts are never resubmitted.
    public func reconnectAndResume(attempts: Int = 3) async throws {
        let delays: [UInt64] = [250_000_000, 500_000_000, 750_000_000]
        var lastError: Error?
        for attempt in 0..<max(1, attempts) {
            do {
                await disconnect()
                _ = try await connect()
                for stored in runtimeByStored.keys {
                    let runtime = try await resumeSession(storedID: stored)
                    runtimeByStored[stored] = runtime
                }
                return
            } catch {
                lastError = error
                if attempt < attempts - 1 {
                    try? await Task.sleep(
                        nanoseconds: delays[min(attempt, delays.count - 1)]
                    )
                }
            }
        }
        throw lastError ?? NuiError.network("The Hermes Gateway could not reconnect.")
    }

    public func runtimeID(forStored storedID: String) -> String? {
        runtimeByStored[storedID] ?? pendingMetadata.runtimeID(forStored: storedID)
    }

    public func metadataData() throws -> Data {
        try pendingMetadata.jsonData()
    }

    public func restoreMetadata(_ data: Data) {
        pendingMetadata = GatewayPendingMetadata.decode(data)
    }

    // MARK: - Session RPC

    public func createSession(
        title: String? = nil,
        model: String? = nil,
        reasoningEffort: String? = nil,
        hidden: Bool = false
    ) async throws -> String {
        var params: JSONObject = [
            "source": .string("opennative"),
            "close_on_disconnect": .bool(false),
        ]
        if let title, !title.isEmpty { params["title"] = .string(title) }
        if let model, !model.isEmpty { params["model"] = .string(model) }
        if let reasoningEffort, !reasoningEffort.isEmpty {
            params["reasoning_effort"] = .string(reasoningEffort)
        }
        if hidden { params["hidden"] = .bool(true) }
        if let profile { params["profile"] = .string(profile) }
        let result = try await call("session.create", params: params)
        return try requireID(result, keys: ["session_id", "id"])
    }

    @discardableResult
    public func resumeSession(storedID: String) async throws -> String {
        var params: JSONObject = [
            "session_id": .string(storedID),
            "omit_messages": .bool(true),
        ]
        if let profile { params["profile"] = .string(profile) }
        let result = try await call("session.resume", params: params)
        let runtime = try requireID(result, keys: ["session_id", "runtime_id", "id"])
        runtimeByStored[storedID] = runtime
        pendingMetadata.upsertRoute(
            storedID: storedID,
            runtimeID: runtime,
            profile: profile,
            nowMs: Int64(Date().timeIntervalSince1970 * 1_000)
        )
        pendingMetadata.applyResume(
            result,
            profile: profile,
            sessionID: runtime,
            nowMs: Int64(Date().timeIntervalSince1970 * 1_000)
        )
        return runtime
    }

    public func closeSession(runtimeID: String) async throws {
        _ = try await call(
            "session.close",
            params: ["session_id": .string(runtimeID)]
        )
    }

    public func branchSession(runtimeID: String) async throws -> String {
        let result = try await call(
            "session.branch",
            params: ["session_id": .string(runtimeID)]
        )
        return try requireID(result, keys: ["session_id", "id"])
    }

    public func setSessionTitle(runtimeID: String, title: String) async throws {
        _ = try await call(
            "session.title",
            params: [
                "session_id": .string(runtimeID),
                "title": .string(title),
            ]
        )
    }

    public func sessionHistory(runtimeID: String) async throws -> JSONValue {
        var params: JSONObject = ["session_id": .string(runtimeID)]
        if let profile { params["profile"] = .string(profile) }
        return try await call("session.history", params: params)
    }

    public func submitPrompt(
        runtimeID: String,
        text: String,
        queued: Bool = false
    ) async throws {
        var params: JSONObject = [
            "session_id": .string(runtimeID),
            "text": .string(text),
        ]
        if queued { params["queued"] = .bool(true) }
        if let profile { params["profile"] = .string(profile) }
        _ = try await call("prompt.submit", params: params)
    }

    public func interrupt(runtimeID: String) async throws {
        _ = try await call(
            "session.interrupt",
            params: ["session_id": .string(runtimeID)]
        )
    }

    public func steer(runtimeID: String, text: String) async throws -> String {
        let result = try await call(
            "session.steer",
            params: [
                "session_id": .string(runtimeID),
                "text": .string(text),
            ]
        )
        return result["status"]?.stringValue ?? "immediate"
    }

    public func setConfig(runtimeID: String, key: String, value: String) async throws {
        _ = try await call(
            "config.set",
            params: [
                "session_id": .string(runtimeID),
                "key": .string(key),
                "value": .string(value),
            ]
        )
    }

    // MARK: - Decisions

    public func respondApproval(
        runtimeID: String,
        requestID: String,
        approve: Bool
    ) async throws {
        _ = try await call(
            "approval.respond",
            params: [
                "session_id": .string(runtimeID),
                "request_id": .string(requestID),
                "choice": .string(approve ? "once" : "deny"),
            ]
        )
        pendingMetadata.resolve(id: requestID, sessionID: runtimeID)
    }

    public func respondClarify(
        runtimeID: String,
        requestID: String,
        answer: String
    ) async throws {
        _ = try await call(
            "clarify.respond",
            params: [
                "session_id": .string(runtimeID),
                "request_id": .string(requestID),
                "answer": .string(answer),
            ]
        )
        pendingMetadata.resolve(id: requestID, sessionID: runtimeID)
    }

    public func respondSudo(
        runtimeID: String,
        requestID: String,
        password: String
    ) async throws {
        _ = try await call(
            "sudo.respond",
            params: [
                "session_id": .string(runtimeID),
                "request_id": .string(requestID),
                "password": .string(password),
            ]
        )
    }

    public func respondSecret(
        runtimeID: String,
        requestID: String,
        value: String
    ) async throws {
        _ = try await call(
            "secret.respond",
            params: [
                "session_id": .string(runtimeID),
                "request_id": .string(requestID),
                "value": .string(value),
            ]
        )
    }

    public func respondMCPSetup(
        runtimeID: String,
        requestID: String,
        approved: Bool
    ) async throws {
        let result = try JSONEncoder.nui.encode(
            JSONValue.object([
                "status": .string(approved ? "approved" : "declined"),
            ])
        )
        _ = try await call(
            "mcp.setup.respond",
            params: [
                "session_id": .string(runtimeID),
                "request_id": .string(requestID),
                "result": .string(String(decoding: result, as: UTF8.self)),
            ]
        )
    }

    // MARK: - Skills, tools, commands, bots

    public func listSkills() async throws -> JSONValue {
        try await call("skills.manage", params: ["action": .string("list")])
    }

    public func reloadSkills() async throws {
        _ = try await call("skills.reload")
    }

    public func listTools() async throws -> JSONValue {
        try await call("tools.list")
    }

    public func configureTools(action: String, names: [String]) async throws {
        guard action == "enable" || action == "disable" else {
            throw NuiError.invalidConfiguration("Unknown tool action.")
        }
        _ = try await call(
            "tools.configure",
            params: [
                "action": .string(action),
                "names": .array(names.map(JSONValue.string)),
            ]
        )
    }

    public func commandsCatalog() async throws -> JSONValue {
        try await call("commands.catalog")
    }

    public func listProfiles() async throws -> [JSONValue] {
        let result = try await call(
            "profiles.list",
            params: ["include_sessions": .bool(true)]
        )
        let rows = result.arrayValue
            ?? result["profiles"]?.arrayValue
            ?? result["data"]?.arrayValue
            ?? []
        return Array(rows.prefix(256))
    }

    public func listBots() async throws -> [HermesGatewayBot] {
        try await listProfiles().compactMap { profile in
            let name = profile["name"]?.stringValue
                ?? profile["id"]?.stringValue
                ?? profile["profile"]?.stringValue
            guard let name else { return nil }
            return HermesGatewayBot(
                name: name,
                displayName: profile["display_name"]?.stringValue
                    ?? profile["title"]?.stringValue
                    ?? name,
                avatarDataURL: profile["avatar"]?.stringValue
            )
        }
    }

    public func profileAvatar(name: String) async throws -> String? {
        let result = try await call(
            "profiles.get_asset",
            params: [
                "name": .string(name),
                "asset": .string("avatar"),
            ]
        )
        guard let data = result["data"]?.stringValue,
              data.hasPrefix("data:image/"),
              data.utf8.count <= 3 * 1_024 * 1_024
        else { return nil }
        return data
    }

    // MARK: - Attachments

    public func attachImage(runtimeID: String, base64: String) async throws {
        try requireAttachmentContract()
        _ = try await call(
            "image.attach_bytes",
            params: [
                "session_id": .string(runtimeID),
                "content_base64": .string(base64),
            ]
        )
    }

    public func attachPDF(
        runtimeID: String,
        base64: String,
        filename: String
    ) async throws {
        try requireAttachmentContract()
        let result = try await call(
            "pdf.attach",
            params: [
                "session_id": .string(runtimeID),
                "content_base64": .string(base64),
                "filename": .string(filename),
            ]
        )
        guard result["attached"]?.boolValue == true else {
            throw NuiError.remote("The Hermes Gateway did not accept the PDF.", code: nil)
        }
    }

    public func attachFile(
        runtimeID: String,
        name: String,
        dataURL: String
    ) async throws {
        try requireAttachmentContract()
        let result = try await call(
            "file.attach",
            params: [
                "session_id": .string(runtimeID),
                "name": .string(name),
                "data_url": .string(dataURL),
            ]
        )
        guard result["attached"]?.boolValue == true else {
            throw NuiError.remote("The Hermes Gateway did not accept the file.", code: nil)
        }
    }

    public func detachImage(runtimeID: String, path: String) async throws {
        _ = try await call(
            "image.detach",
            params: [
                "session_id": .string(runtimeID),
                "path": .string(path),
            ]
        )
    }

    // MARK: - REST sessions and models

    public func listSessions() async throws -> [HermesSession] {
        let root = try await rest(path: "/api/sessions", method: "GET", body: nil)
        let rows = root["sessions"]?.arrayValue
            ?? root["data"]?.arrayValue
            ?? root["items"]?.arrayValue
            ?? root.arrayValue
            ?? []
        return rows.compactMap(HermesSession.init(raw:))
    }

    public func sessionMessages(storedID: String) async throws -> [JSONValue] {
        let root = try await rest(
            path: "/api/sessions/\(try pathID(storedID))/messages",
            method: "GET",
            body: nil
        )
        return root["messages"]?.arrayValue
            ?? root["data"]?.arrayValue
            ?? root["items"]?.arrayValue
            ?? root.arrayValue
            ?? []
    }

    public func deleteSession(storedID: String) async throws {
        _ = try await rest(
            path: "/api/sessions/\(try pathID(storedID))",
            method: "DELETE",
            body: nil
        )
        runtimeByStored.removeValue(forKey: storedID)
    }

    public func modelsFallback() async throws -> [ChatModel] {
        let root = try await rest(path: "/api/models", method: "GET", body: nil)
        let rows = root["data"]?.arrayValue
            ?? root["models"]?.arrayValue
            ?? root.arrayValue
            ?? []
        return rows.compactMap { value in
            guard let object = value.objectValue,
                  let id = object["id"]?.stringValue ?? object["name"]?.stringValue
            else { return nil }
            return ChatModel(
                id: id,
                name: object["name"]?.stringValue ?? id,
                ownedBy: object["owned_by"]?.stringValue ?? "Hermes"
            )
        }
    }

    // MARK: - Jobs (REST-only)

    public func listJobs(includeDisabled: Bool = true) async throws -> [HermesJob] {
        let suffix = includeDisabled ? "?include_disabled=true" : ""
        let root = try await rest(
            path: "/api/cron/jobs\(suffix)",
            method: "GET",
            body: nil
        )
        let rows = root["jobs"]?.arrayValue
            ?? root["data"]?.arrayValue
            ?? root["items"]?.arrayValue
            ?? root.arrayValue
            ?? []
        return rows.compactMap(HermesJob.init(raw:))
    }

    public func createJob(name: String, prompt: String, schedule: String) async throws -> HermesJob {
        let root = try await rest(
            path: "/api/cron/jobs",
            method: "POST",
            body: [
                "name": .string(name),
                "prompt": .string(prompt),
                "schedule": .string(schedule),
                "deliver": .string("local"),
            ]
        )
        guard let job = HermesJob(raw: root["job"] ?? root) else {
            throw NuiError.decoding("The Hermes Gateway job is missing an identifier.")
        }
        return job
    }

    public func updateJob(id: String, changes: JSONObject) async throws -> HermesJob {
        let root = try await rest(
            path: "/api/cron/jobs/\(try pathID(id))",
            method: "PUT",
            body: ["updates": .object(changes)]
        )
        guard let job = HermesJob(raw: root["job"] ?? root) else {
            throw NuiError.decoding("The Hermes Gateway job is missing an identifier.")
        }
        return job
    }

    public func deleteJob(id: String) async throws {
        _ = try await rest(
            path: "/api/cron/jobs/\(try pathID(id))",
            method: "DELETE",
            body: nil
        )
    }

    public func jobAction(id: String, action: String) async throws {
        guard ["pause", "resume", "run"].contains(action) else {
            throw NuiError.invalidConfiguration("Unknown job action.")
        }
        _ = try await rest(
            path: "/api/cron/jobs/\(try pathID(id))/\(action)",
            method: "POST",
            body: [:]
        )
    }

    public func jobRuns(id: String) async throws -> [JSONValue] {
        let root = try await rest(
            path: "/api/cron/jobs/\(try pathID(id))/runs",
            method: "GET",
            body: nil
        )
        return root["runs"]?.arrayValue ?? root["data"]?.arrayValue ?? root.arrayValue ?? []
    }

    // MARK: - MCP (RPC first, REST fallback on -32601)

    public func listMCP() async throws -> JSONValue {
        try await rpcOrFallback(
            method: "mcp.servers.list",
            params: [:],
            fallback: { try await self.rest(path: "/api/mcp/servers", method: "GET", body: nil) }
        )
    }

    public func catalogMCP() async throws -> JSONValue {
        try await rpcOrFallback(
            method: "mcp.servers.catalog",
            params: [:],
            fallback: { try await self.rest(path: "/api/mcp/catalog", method: "GET", body: nil) }
        )
    }

    public func addMCP(name: String, config: JSONObject) async throws -> JSONValue {
        var params: JSONObject = ["name": .string(name)]
        for (key, value) in config { params[key] = value }
        return try await rpcOrFallback(
            method: "mcp.servers.add",
            params: params,
            fallback: {
                try await self.rest(path: "/api/mcp/servers", method: "POST", body: params)
            }
        )
    }

    public func installMCPPreset(name: String) async throws -> JSONValue {
        try await rest(
            path: "/api/mcp/catalog/install",
            method: "POST",
            body: ["name": .string(name), "enable": .bool(true)]
        )
    }

    public func removeMCP(name: String) async throws {
        _ = try await rpcOrFallback(
            method: "mcp.servers.remove",
            params: ["name": .string(name)],
            fallback: {
                try await self.rest(
                    path: "/api/mcp/servers/\(try self.pathID(name))",
                    method: "DELETE",
                    body: nil
                )
            }
        )
    }

    public func testMCP(name: String) async throws -> JSONValue {
        try await rpcOrFallback(
            method: "mcp.servers.test",
            params: ["name": .string(name)],
            fallback: {
                try await self.rest(
                    path: "/api/mcp/servers/\(try self.pathID(name))/test",
                    method: "POST",
                    body: [:]
                )
            }
        )
    }

    public func setMCPAPIKey(name: String, key: String) async throws {
        _ = try await rpcOrFallback(
            method: "mcp.servers.set_api_key",
            params: ["name": .string(name), "api_key": .string(key)],
            fallback: {
                try await self.rest(
                    path: "/api/mcp/servers/\(try self.pathID(name))",
                    method: "PUT",
                    body: ["api_key": .string(key)]
                )
            }
        )
    }

    public func enableMCP(name: String, enabled: Bool) async throws {
        _ = try await rest(
            path: "/api/mcp/servers/\(try pathID(name))/enabled",
            method: "PUT",
            body: ["enabled": .bool(enabled)]
        )
    }

    public func startMCPOAuth(name: String) async throws -> HermesGatewayOAuthFlow {
        let result: JSONValue
        do {
            result = try await rpcOrFallback(
                method: "mcp.servers.oauth.start",
                params: ["name": .string(name)],
                fallback: {
                    try await self.rest(
                        path: "/api/mcp/servers/\(try self.pathID(name))/auth",
                        method: "POST",
                        body: [:]
                    )
                }
            )
        } catch {
            throw error
        }
        let sessionID = result["session_id"]?.stringValue
            ?? result["flow_id"]?.stringValue
        let authURL = result["auth_url"]?.stringValue
            ?? result["authorization_url"]?.stringValue
        guard let sessionID, let authURL else {
            throw NuiError.decoding("The MCP OAuth flow response is incomplete.")
        }
        return HermesGatewayOAuthFlow(sessionID: sessionID, authorizationURL: authURL)
    }

    public func pollMCPOAuth(name: String, sessionID: String) async throws -> JSONValue {
        try await rpcOrFallback(
            method: "mcp.servers.oauth.poll",
            params: [
                "name": .string(name),
                "session_id": .string(sessionID),
            ],
            fallback: {
                try await self.rest(
                    path: "/api/mcp/oauth/flows/\(try self.pathID(sessionID))",
                    method: "GET",
                    body: nil
                )
            }
        )
    }

    public func reloadMCP(runtimeID: String) async throws {
        _ = try await call(
            "reload.mcp",
            params: [
                "session_id": .string(runtimeID),
                "confirm": .bool(true),
            ]
        )
    }

    // MARK: - RPC helpers

    public func rpcRequest(
        method: String,
        params: JSONObject = [:]
    ) async throws -> JSONValue {
        try await call(method, params: params)
    }

    private func call(_ method: String, params: JSONObject = [:]) async throws -> JSONValue {
        guard let rpc else {
            throw NuiError.network("The Hermes Gateway is not connected.")
        }
        return try await rpc.request(method: method, params: params)
    }

    private func rpcOrFallback(
        method: String,
        params: JSONObject,
        fallback: () async throws -> JSONValue
    ) async throws -> JSONValue {
        do {
            return try await call(method, params: params)
        } catch let error as NuiError {
            if case .remote(_, let code) = error, code == -32601 {
                return try await fallback()
            }
            throw error
        }
    }

    private func requireID(_ value: JSONValue, keys: [String]) throws -> String {
        for key in keys {
            if let id = value[key]?.stringValue, !id.isEmpty {
                return id
            }
        }
        throw NuiError.decoding("The Hermes Gateway response is missing an identifier.")
    }

    private func requireAttachmentContract() throws {
        guard supportsAttachments else {
            throw NuiError.unsupported(
                "Hermes Desktop Gateway contract 2 is required for attachments."
            )
        }
    }

    // MARK: - WebSocket auth

    private func webSocketURL(status: HermesGatewayStatus) async throws -> URL {
        var components = try baseComponents()
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        components.path = components.path + "/api/ws"
        if status.authRequired {
            let ticket = try await webSocketTicket(status: status)
            components.queryItems = [URLQueryItem(name: "ticket", value: ticket)]
        } else {
            guard let token, !token.isEmpty else {
                throw NuiError.invalidConfiguration(
                    "The Hermes Gateway requires a session token."
                )
            }
            components.queryItems = [URLQueryItem(name: "token", value: token)]
        }
        guard let url = components.url else {
            throw NuiError.invalidConfiguration("The Hermes Gateway URL is invalid.")
        }
        return url
    }

    private func webSocketTicket(status: HermesGatewayStatus) async throws -> String {
        let request = try restRequest(
            path: "/api/auth/ws-ticket",
            method: "POST",
            body: Data("{}".utf8),
            status: status
        )
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NuiError.decoding("The Hermes Gateway returned no HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw NuiError.remote(
                "The Hermes Gateway rejected the WebSocket ticket.",
                code: http.statusCode
            )
        }
        let root = try decode(data)
        guard let ticket = root["ticket"]?.stringValue, !ticket.isEmpty else {
            throw NuiError.decoding("The Hermes Gateway ticket response is incomplete.")
        }
        return ticket
    }

    // MARK: - REST transport

    private func rest(
        path: String,
        method: String,
        body: JSONObject?,
        requiresAuth: Bool = true
    ) async throws -> JSONValue {
        let status = try await status()
        let request = try restRequest(
            path: path,
            method: method,
            body: body.map { try JSONEncoder.nui.encode(JSONValue.object($0)) },
            status: status,
            requiresAuth: requiresAuth
        )
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw NuiError.network("The Hermes Gateway could not be reached.")
        }
        guard let http = response as? HTTPURLResponse else {
            throw NuiError.decoding("The Hermes Gateway returned no HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = (try? decode(data))?["detail"]?.stringValue
                ?? (try? decode(data))?["error"]?.stringValue
            if http.statusCode == 401 || http.statusCode == 403 {
                throw NuiError.unauthenticated(
                    detail ?? "The Hermes Gateway rejected these credentials."
                )
            }
            throw NuiError.remote(
                detail ?? "The Hermes Gateway returned HTTP \(http.statusCode).",
                code: http.statusCode
            )
        }
        if data.isEmpty { return .null }
        return try decode(data)
    }

    private func restRequest(
        path: String,
        method: String,
        body: Data?,
        status: HermesGatewayStatus,
        requiresAuth: Bool = true
    ) throws -> URLRequest {
        guard let url = URL(string: baseURL + profilePath(path)) else {
            throw NuiError.invalidConfiguration("The Hermes Gateway URL is invalid.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        for (name, value) in customHeaders {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if requiresAuth {
            if status.authRequired {
                if let token, !token.isEmpty {
                    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                }
            } else if let token, !token.isEmpty {
                request.setValue(token, forHTTPHeaderField: "X-Hermes-Session-Token")
            }
        }
        request.httpBody = body
        return request
    }

    private func profilePath(_ path: String) -> String {
        guard let profile, !profile.isEmpty else { return path }
        guard path.hasPrefix("/api/sessions")
            || path.hasPrefix("/api/cron")
            || path.hasPrefix("/api/mcp")
        else { return path }
        let separator = path.contains("?") ? "&" : "?"
        return path + separator + "profile="
            + (profile.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? profile)
    }

    private func baseComponents() throws -> URLComponents {
        guard var components = URLComponents(string: baseURL),
              components.host != nil
        else {
            throw NuiError.invalidConfiguration("The Hermes Gateway URL is invalid.")
        }
        if components.path == "/" { components.path = "" }
        while components.path.hasSuffix("/") { components.path.removeLast() }
        return components
    }

    private func decode(_ data: Data) throws -> JSONValue {
        guard let value = try? JSONDecoder.nui.decode(JSONValue.self, from: data) else {
            throw NuiError.decoding("The Hermes Gateway response could not be read.")
        }
        return value
    }

    private func pathID(_ id: String) throws -> String {
        guard !id.isEmpty,
              let encoded = id.addingPercentEncoding(
                  withAllowedCharacters: CharacterSet.alphanumerics.union(
                      CharacterSet(charactersIn: "-._~")
                  )
              )
        else {
            throw NuiError.invalidConfiguration("The Hermes Gateway identifier is invalid.")
        }
        return encoded
    }
}

public struct HermesGatewayOAuthFlow: Sendable, Equatable {
    public var sessionID: String
    public var authorizationURL: String

    public init(sessionID: String, authorizationURL: String) {
        self.sessionID = sessionID
        self.authorizationURL = authorizationURL
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
