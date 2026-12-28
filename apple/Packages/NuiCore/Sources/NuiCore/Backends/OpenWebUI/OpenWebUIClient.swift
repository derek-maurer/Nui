import Foundation

public struct OpenWebUISignInResult: Sendable, Equatable {
    public var token: String
    public var user: UserInfo

    public init(token: String, user: UserInfo) {
        self.token = token
        self.user = user
    }
}

public final class OpenWebUIClient: Sendable {
    let baseURL: String
    private let sessionState: OpenWebUISessionState
    var token: String? { sessionState.token }
    private let customHeaders: [String: String]
    private let session: URLSession
    private let onSessionRefreshed: (@Sendable (OpenWebUISessionCredentials) async -> Void)?

    public init(
        baseURL: String,
        token: String? = nil,
        refreshToken: String? = nil,
        expiresAt: Int64? = nil,
        refreshExpiresAt: Int64? = nil,
        sessionID: String? = nil,
        customHeaders: [String: String] = [:],
        session: URLSession? = nil,
        onSessionRefreshed: (@Sendable (OpenWebUISessionCredentials) async -> Void)? = nil
    ) throws {
        self.baseURL = try ConnectionValidator.normalizedBaseURL(baseURL)
        self.sessionState = OpenWebUISessionState(
            token: token,
            refreshToken: refreshToken,
            expiresAt: expiresAt,
            refreshExpiresAt: refreshExpiresAt,
            sessionID: sessionID
        )
        self.onSessionRefreshed = onSessionRefreshed
        try ConnectionValidator.validateHeaders(customHeaders)
        self.customHeaders = customHeaders

        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 120
            configuration.timeoutIntervalForResource = 120
            configuration.httpCookieStorage = nil
            configuration.httpCookieAcceptPolicy = .never
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(
                configuration: configuration,
                delegate: OpenWebUINoRedirectDelegate(),
                delegateQueue: nil
            )
        }
    }

    public static func signIn(
        baseURL: String,
        email: String,
        password: String,
        customHeaders: [String: String] = [:],
        session: URLSession? = nil
    ) async throws -> OpenWebUISignInResult {
        let client = try OpenWebUIClient(
            baseURL: baseURL,
            customHeaders: customHeaders,
            session: session
        )
        let body = SignInBody(email: email, password: password)
        let data = try JSONEncoder.nui.encode(body)
        let response = try await client.request(
            path: "/api/v1/auths/signin",
            method: "POST",
            body: data,
            bearerToken: nil
        )
        let payload: SignInResponse
        do {
            payload = try JSONDecoder.nui.decode(SignInResponse.self, from: response.data)
        } catch {
            throw NuiError.decoding("The server returned an invalid sign-in response.")
        }
        guard !payload.token.isEmpty else {
            throw NuiError.decoding("The server did not return an access token.")
        }
        return OpenWebUISignInResult(
            token: payload.token,
            user: UserInfo(
                id: payload.id,
                email: payload.email,
                name: payload.name,
                role: payload.role,
                profileImageURL: payload.profileImageURL,
                permissions: payload.permissions
            )
        )
    }

    public func validateSession() async throws -> UserInfo {
        let response = try await request(path: "/api/v1/auths/", method: "GET", bearerToken: token)
        do {
            let payload = try JSONDecoder.nui.decode(SessionResponse.self, from: response.data)
            return UserInfo(
                id: payload.id,
                email: payload.email,
                name: payload.name,
                role: payload.role,
                profileImageURL: payload.profileImageURL,
                permissions: payload.permissions
            )
        } catch {
            throw NuiError.decoding("The server returned an invalid account response.")
        }
    }

    public func makeServerAudioClient() throws -> ServerAudioClient {
        try ServerAudioClient(
            baseURL: baseURL,
            token: token,
            customHeaders: customHeaders,
            session: session
        )
    }

    public func makeSocketClient() async throws -> OpenWebUISocketClient {
        let freshToken = try await ensureFreshToken()
        return try OpenWebUISocketClient(
            baseURL: baseURL,
            token: freshToken,
            customHeaders: customHeaders
        )
    }

    /// Exchanges a short-lived sign-in token for a renewable native session.
    public func createNativeSession(name: String = "Nui") async throws -> OpenWebUISessionCredentials {
        let body = try JSONEncoder.nui.encode(
            JSONValue.object(["name": .string(name)])
        )
        let response = try await request(
            path: "/api/v1/auths/sessions",
            method: "POST",
            body: body,
            bearerToken: token
        )
        let session = try decodeNativeSession(response.data)
        let credentials = OpenWebUISessionCredentials(
            token: session.token,
            refreshToken: session.refreshToken,
            expiresAt: session.expiresAt,
            refreshExpiresAt: session.refreshExpiresAt,
            sessionID: session.sessionID
        )
        sessionState.apply(credentials)
        return credentials
    }

    /// Returns the current access token, rotating the session first when the
    /// short-lived bearer token is at or near expiry.
    public func ensureFreshToken() async throws -> String {
        guard let current = token, !current.isEmpty else {
            throw NuiError.unauthenticated("Socket.IO requires a bearer token.")
        }
        let now = Int64(Date().timeIntervalSince1970)
        if sessionState.needsRefresh(now: now) {
            let refreshed = try await refreshSession(failedToken: nil)
            return refreshed.token
        }
        return current
    }

    /// Rotates the native session using the stored refresh token. Concurrent
    /// callers share one refresh request so the rotating refresh token is
    /// never consumed twice.
    @discardableResult
    public func refreshSession(
        failedToken: String? = nil
    ) async throws -> OpenWebUISessionCredentials {
        guard let credentials = try await sessionState.requestRefresh(
            failedToken: failedToken,
            makeTask: { refreshToken, requestID in
                Task {
                    try await self.performSessionRefresh(
                        refreshToken: refreshToken,
                        requestID: requestID
                    )
                }
            }
        ) else {
            throw NuiError.unauthenticated("Sign in again.")
        }
        return credentials
    }

    private func performSessionRefresh(
        refreshToken: String,
        requestID: String
    ) async throws -> OpenWebUISessionCredentials {
        let body = try JSONEncoder.nui.encode(
            JSONValue.object([
                "refresh_token": .string(refreshToken),
                "request_id": .string(requestID),
            ])
        )
        let request = try makeRequest(
            path: "/api/v1/auths/sessions/refresh",
            method: "POST",
            body: body,
            bearerToken: nil
        )
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled { throw NuiError.cancelled }
            if error.code == .timedOut { throw NuiError.timeout("The server did not respond in time.") }
            throw NuiError.network("The server could not be reached.")
        } catch {
            throw NuiError.network("The server could not be reached.")
        }
        guard let http = response as? HTTPURLResponse else {
            throw NuiError.decoding("The server returned a non-HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = (try? JSONDecoder.nui.decode(JSONValue.self, from: data))?["detail"]?.stringValue
            if http.statusCode == 401 || http.statusCode == 403 {
                throw NuiError.unauthenticated(detail ?? "The session expired. Please sign in again.")
            }
            throw NuiError.remote(
                detail ?? "The server returned HTTP \(http.statusCode).",
                code: http.statusCode
            )
        }
        let session = try decodeNativeSession(data)
        let credentials = OpenWebUISessionCredentials(
            token: session.token,
            refreshToken: session.refreshToken ?? refreshToken,
            expiresAt: session.expiresAt,
            refreshExpiresAt: session.refreshExpiresAt,
            sessionID: session.sessionID ?? sessionState.current.sessionID
        )
        sessionState.apply(credentials)
        if let onSessionRefreshed {
            await onSessionRefreshed(credentials)
        }
        return credentials
    }

    private func decodeNativeSession(_ data: Data) throws -> NativeSessionResponse {
        do {
            let payload = try JSONDecoder.nui.decode(NativeSessionResponse.self, from: data)
            guard !payload.token.isEmpty else {
                throw NuiError.decoding("The server did not return a session token.")
            }
            return payload
        } catch let error as NuiError {
            throw error
        } catch {
            throw NuiError.decoding("The session response could not be read.")
        }
    }

    public func listModels() async throws -> [ChatModel] {
        let response = try await request(path: "/api/models", method: "GET", bearerToken: token)
        let payload: ModelsResponse
        do {
            payload = try JSONDecoder.nui.decode(ModelsResponse.self, from: response.data)
        } catch {
            throw NuiError.decoding("The model list could not be read.")
        }
        return payload.data.filter { !$0.id.hasSuffix(":batch") }
    }

    /// Open WebUI pages the chat list 60 at a time when `page` is supplied.
    public func listConversations(page: Int = 1) async throws -> [ConversationSummary] {
        let safePage = max(1, page)
        let response = try await request(
            path: "/api/v1/chats/?page=\(safePage)&include_folders=true",
            method: "GET",
            bearerToken: token
        )
        do {
            return try JSONDecoder.nui.decode([ConversationSummary].self, from: response.data)
        } catch {
            throw NuiError.decoding("The conversation list could not be read.")
        }
    }

    /// Archived chats are a separate server list. They are not included in
    /// the active `page=N` response, so the archive screen has to ask for them
    /// explicitly (and can then toggle each one back).
    public func listArchivedConversations() async throws -> [ConversationSummary] {
        let response = try await request(
            path: "/api/v1/chats/archived",
            method: "GET",
            bearerToken: token
        )
        do {
            return try JSONDecoder.nui.decode([ConversationSummary].self, from: response.data)
                .map { conversation in
                    var archived = conversation
                    archived.archived = true
                    return archived
                }
        } catch {
            throw NuiError.decoding("The archived conversations could not be read.")
        }
    }

    public func loadChat(id: String) async throws -> ChatSnapshot {
        let encodedID = try encodedPathID(id)
        let response = try await request(
            path: "/api/v1/chats/\(encodedID)",
            method: "GET",
            bearerToken: token
        )
        let root: JSONValue
        do {
            root = try JSONDecoder.nui.decode(JSONValue.self, from: response.data)
        } catch {
            throw NuiError.decoding("The conversation could not be read.")
        }
        guard let object = root.objectValue else {
            throw NuiError.decoding("The conversation response is not an object.")
        }
        return try Self.mapChat(object, fallbackID: id)
    }

    /// The full server conversation document, pretty-printed for export.
    /// Unlike `loadChat`, this keeps every server field and does not remap the
    /// history.
    public func exportConversation(id: String) async throws -> Data {
        let encodedID = try encodedPathID(id)
        let response = try await request(
            path: "/api/v1/chats/\(encodedID)",
            method: "GET",
            bearerToken: token
        )
        let root: JSONValue
        do {
            root = try JSONDecoder.nui.decode(JSONValue.self, from: response.data)
        } catch {
            throw NuiError.decoding("The conversation could not be exported.")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            return try encoder.encode(root)
        } catch {
            throw NuiError.decoding("The conversation could not be exported.")
        }
    }

    public func streamChat(
        model: String,
        messages: [ChatMessage],
        attachments: [ChatAttachment] = [],
        webSearch: Bool = false,
        toolIDs: [String] = [],
        params: JSONObject = [:]
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var wireMessages = messages.map {
                        WireMessage(role: $0.role, content: .string($0.content))
                    }
                    let images = attachments.filter(\.isImage)
                    if !attachments.isEmpty,
                       let last = wireMessages.indices.last,
                       wireMessages[last].role == "user" {
                        var parts: [JSONValue] = [
                            .object([
                                "type": .string("text"),
                                "text": .string(wireMessages[last].content.stringValue ?? ""),
                            ]),
                        ]
                        for image in images {
                            guard let url = image.dataURL ?? image.serverID else { continue }
                            parts.append(
                                .object([
                                    "type": .string("image_url"),
                                    "image_url": .object([
                                        "url": .string(url),
                                    ]),
                                ])
                            )
                        }
                        if images.count > 0 {
                            wireMessages[last].content = .array(parts)
                        }
                    }
                    let documents = attachments.filter { !$0.isImage }.compactMap { attachment -> WireFile? in
                        guard let id = attachment.serverID else { return nil }
                        return WireFile(type: "file", id: id)
                    }
                    let body = try JSONEncoder.nui.encode(
                        ChatCompletionBody(
                            model: model,
                            messages: wireMessages,
                            stream: true,
                            features: .init(web_search: webSearch),
                            files: documents.isEmpty ? nil : documents,
                            tool_ids: toolIDs.isEmpty ? nil : toolIDs,
                            params: params.isEmpty ? nil : params
                        )
                    )
                    var streamToken = try await ensureFreshToken()
                    var request = try makeRequest(
                        path: "/api/chat/completions",
                        method: "POST",
                        body: body,
                        bearerToken: streamToken
                    )
                    var (bytes, response) = try await session.bytes(for: request)
                    guard var http = response as? HTTPURLResponse else {
                        throw NuiError.decoding("The server returned a non-HTTP response.")
                    }
                    if http.statusCode == 401 {
                        do {
                            let refreshed = try await refreshSession(failedToken: streamToken)
                            streamToken = refreshed.token
                            request = try makeRequest(
                                path: "/api/chat/completions",
                                method: "POST",
                                body: body,
                                bearerToken: streamToken
                            )
                            (bytes, response) = try await session.bytes(for: request)
                            guard let retried = response as? HTTPURLResponse else {
                                throw NuiError.decoding("The server returned a non-HTTP response.")
                            }
                            http = retried
                        } catch let error as NuiError where error.isAuthenticationRejection {
                            // Fall through and surface the original rejection.
                        } catch {
                            // Network, timeout, rate-limit or server errors are
                            // transient; don't turn them into a sign-out.
                            throw error
                        }
                    }
                    if !(200..<300).contains(http.statusCode) {
                        let data = try await Self.collect(bytes, limit: 65_536)
                        let detail = (try? JSONDecoder.nui.decode(JSONValue.self, from: data))?["detail"]?.stringValue
                        if http.statusCode == 401 || http.statusCode == 403 {
                            throw NuiError.unauthenticated(detail ?? "The server rejected this account.")
                        }
                        throw NuiError.remote(
                            detail ?? "The server returned HTTP \(http.statusCode).",
                            code: http.statusCode
                        )
                    }

                    var sawTerminal = false
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" {
                            sawTerminal = true
                            continuation.yield(.done)
                            break
                        }
                        guard let data = payload.data(using: .utf8),
                              let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data)
                        else { continue }

                        if let error = root["error"] {
                            let message = error["message"]?.stringValue
                                ?? error["detail"]?.stringValue
                                ?? "The server could not complete this response."
                            continuation.finish(throwing: NuiError.remote(message, code: nil))
                            return
                        }
                        if root["type"]?.stringValue == "status" {
                            let inner = root["data"]?.objectValue
                                ?? root.objectValue
                                ?? [:]
                            if let description = inner["description"]?.stringValue,
                               !description.isEmpty {
                                continuation.yield(
                                    .status(
                                        NuiToolStatusText.friendly(description)
                                    )
                                )
                            }
                        }
                        if let sources = root["sources"] {
                            continuation.yield(.sources(sources))
                        }
                        if let choice = root["choices"]?.arrayValue?.first,
                           let object = choice.objectValue {
                            if let finish = object["finish_reason"]?.stringValue,
                               finish == "tool_calls" {
                                continuation.yield(
                                    .interrupted("Tool calls require the Socket.IO transport.")
                                )
                                sawTerminal = true
                                break
                            }
                            if let delta = object["delta"]?.objectValue {
                                if let reasoning = delta["reasoning_content"]?.stringValue
                                    ?? delta["reasoning"]?.stringValue,
                                   !reasoning.isEmpty {
                                    continuation.yield(.reasoning(reasoning))
                                }
                                if let content = delta["content"]?.stringValue,
                                   !content.isEmpty {
                                    continuation.yield(.text(content))
                                }
                            }
                        }
                    }

                    if !sawTerminal {
                        continuation.yield(
                            .interrupted("The response ended before completion.")
                        )
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: NuiError.cancelled)
                } catch {
                    continuation.finish(
                        throwing: (error as? NuiError)
                            ?? NuiError.network("The response stream was interrupted.")
                    )
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    @discardableResult
    public func saveChat(
        conversationID: String?,
        title: String,
        model: String,
        messages: [ChatMessage],
        rawChat: JSONObject? = nil
    ) async throws -> String {
        let id = conversationID ?? UUID().uuidString.lowercased()
        let now = Int64(Date().timeIntervalSince1970)

        var map: [String: JSONObject] = [:]
        var ordered: [JSONObject] = []
        var previousID: String?
        var lastUserID: String?

        for message in messages {
            let derivedParent = message.role == "assistant"
                ? (lastUserID ?? previousID)
                : previousID
            let parentID = message.parentID ?? derivedParent
            var entry = message.raw
            entry["id"] = .string(message.id)
            entry["parentId"] = parentID.map(JSONValue.string) ?? .null
            entry["childrenIds"] = .array([])
            entry["role"] = .string(message.role)
            entry["content"] = .string(message.content)
            entry["timestamp"] = .number(
                Decimal(message.timestamp > 0 ? message.timestamp : now)
            )
            if message.role == "user" {
                entry["models"] = .array([.string(model)])
            }
            if message.role == "assistant" {
                entry["model"] = .string(message.model ?? model)
                entry["modelName"] = .string(message.model ?? model)
                entry["modelIdx"] = .number(0)
                entry["done"] = .bool(true)
            }
            map[message.id] = entry
            ordered.append(entry)
            previousID = message.id
            if message.role == "user" { lastUserID = message.id }
        }

        for entry in ordered {
            guard let id = entry["id"]?.stringValue,
                  let parentID = entry["parentId"]?.stringValue,
                  var parent = map[parentID]
            else { continue }
            var children = parent["childrenIds"]?.arrayValue ?? []
            children.append(.string(id))
            parent["childrenIds"] = .array(children)
            map[parentID] = parent
        }

        let history: JSONObject = [
            "messages": .object(map.mapValues(JSONValue.object)),
            "currentId": ordered.last?["id"] ?? .null,
        ]
        var chat = rawChat ?? [:]
        chat["id"] = .string(id)
        chat["title"] = .string(title)
        chat["models"] = .array([.string(model)])
        chat["history"] = .object(history)
        chat["messages"] = .array(ordered.map(JSONValue.object))
        if rawChat == nil {
            chat["params"] = .object([:])
            chat["tags"] = .array([])
            chat["timestamp"] = .number(Decimal(now))
        }
        let payload = try JSONEncoder.nui.encode(
            JSONValue.object(["chat": .object(chat)])
        )

        let response: (data: Data, response: HTTPURLResponse)
        if conversationID == nil {
            response = try await request(
                path: "/api/v1/chats/new",
                method: "POST",
                body: payload,
                bearerToken: token
            )
        } else {
            response = try await request(
                path: "/api/v1/chats/\(id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id)",
                method: "POST",
                body: payload,
                bearerToken: token
            )
        }
        // Open WebUI may assign its own chat ID; always return the server identity.
        if let root = try? JSONDecoder.nui.decode(JSONValue.self, from: response.data),
           let serverID = root["id"]?.stringValue
               ?? root["chat"]?["id"]?.stringValue,
           !serverID.isEmpty {
            return serverID
        }
        return id
    }

    public func uploadFile(_ attachment: ChatAttachment) async throws -> String {
        guard attachment.size <= 25 * 1_024 * 1_024 else {
            throw NuiError.invalidConfiguration("Attachments must be 25 MB or smaller.")
        }
        let boundary = "NuiBoundary-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(
            Data(
                "Content-Disposition: form-data; name=\"file\"; filename=\"\(attachment.name.replacingOccurrences(of: "\"", with: ""))\"\r\n".utf8
            )
        )
        body.append(Data("Content-Type: \(attachment.mimeType)\r\n\r\n".utf8))
        body.append(attachment.data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        guard let url = URL(string: baseURL + "/api/v1/files/") else {
            throw NuiError.invalidConfiguration("The upload URL is invalid.")
        }
        func makeUploadRequest(token: String) -> URLRequest {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 120
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue(
                "multipart/form-data; boundary=\(boundary)",
                forHTTPHeaderField: "Content-Type"
            )
            for (name, value) in customHeaders {
                request.setValue(value, forHTTPHeaderField: name)
            }
            if !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            request.httpBody = body
            return request
        }

        var uploadToken = try await ensureFreshToken()
        func load(token: String) async throws -> (data: Data, response: HTTPURLResponse) {
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: makeUploadRequest(token: token))
            } catch {
                throw NuiError.network("The attachment could not be uploaded.")
            }
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode)
            else {
                throw NuiError.remote("The server rejected the attachment.", code: nil)
            }
            return (data, http)
        }
        let uploaded: Data
        do {
            uploaded = try await load(token: uploadToken).data
        } catch let error as NuiError where error.isAuthenticationRejection {
            do {
                let refreshed = try await refreshSession(failedToken: uploadToken)
                uploadToken = refreshed.token
            } catch let refreshError as NuiError where refreshError.isAuthenticationRejection {
                throw error
            } catch let transientError {
                throw transientError
            }
            uploaded = try await load(token: uploadToken).data
        }
        let data = uploaded
        guard let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data),
              let id = root["id"]?.stringValue
                ?? root["file"]?["id"]?.stringValue
        else {
            throw NuiError.decoding("The upload response did not include a file identifier.")
        }
        return id
    }

    /// Downloads a server-side file's raw bytes. Used by transcript image
    /// thumbnails, which need the bearer token that `AsyncImage` cannot send.
    public func downloadFile(id: String) async throws -> Data {
        let encoded = try encodedPathID(id)
        guard let url = URL(string: baseURL + "/api/v1/files/\(encoded)/content") else {
            throw NuiError.invalidConfiguration("The file URL is invalid.")
        }
        func makeDownloadRequest(token: String) -> URLRequest {
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 120
            request.setValue("*/*", forHTTPHeaderField: "Accept")
            for (name, value) in customHeaders {
                request.setValue(value, forHTTPHeaderField: name)
            }
            if !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            return request
        }

        var downloadToken = try await ensureFreshToken()
        func load(token: String) async throws -> (Data, HTTPURLResponse) {
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: makeDownloadRequest(token: token))
            } catch let error as URLError {
                if error.code == .cancelled { throw NuiError.cancelled }
                if error.code == .timedOut { throw NuiError.timeout("The server did not respond in time.") }
                throw NuiError.network("The attachment could not be downloaded.")
            } catch {
                throw NuiError.network("The attachment could not be downloaded.")
            }
            guard let http = response as? HTTPURLResponse else {
                throw NuiError.decoding("The server returned a non-HTTP response.")
            }
            guard (200..<300).contains(http.statusCode) else {
                if http.statusCode == 401 || http.statusCode == 403 {
                    throw NuiError.unauthenticated("The server rejected this account.")
                }
                throw NuiError.remote(
                    "The attachment could not be downloaded.",
                    code: http.statusCode
                )
            }
            return (data, http)
        }
        do {
            return try await load(token: downloadToken).0
        } catch let error as NuiError where error.isAuthenticationRejection {
            do {
                let refreshed = try await refreshSession(failedToken: downloadToken)
                downloadToken = refreshed.token
            } catch let refreshError as NuiError where refreshError.isAuthenticationRejection {
                throw error
            } catch let transientError {
                throw transientError
            }
            return try await load(token: downloadToken).0
        }
    }

    public func waitForFileProcessing(id: String) async throws {
        let encoded = try encodedPathID(id)
        for _ in 0..<20 {
            let response = try await request(
                path: "/api/v1/files/\(encoded)/process/status",
                method: "GET",
                bearerToken: token
            )
            if let root = try? JSONDecoder.nui.decode(JSONValue.self, from: response.data) {
                let status = root["status"]?.stringValue
                    ?? root["data"]?["status"]?.stringValue
                if status == "completed" || status == "ready" { return }
                if status == "error" || status == "failed" {
                    throw NuiError.remote("The attachment could not be processed.", code: nil)
                }
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw NuiError.timeout("The attachment is still processing.")
    }

    public func pinnedStatus(id: String) async throws -> Bool {
        let encoded = try encodedPathID(id)
        let response = try await request(
            path: "/api/v1/chats/\(encoded)/pinned",
            method: "GET",
            bearerToken: token
        )
        return (try? JSONDecoder.nui.decode(Bool.self, from: response.data)) ?? false
    }

    public func setPinned(id: String, pinned: Bool) async throws {
        let current = try await pinnedStatus(id: id)
        guard current != pinned else { return }
        let encoded = try encodedPathID(id)
        _ = try await request(
            path: "/api/v1/chats/\(encoded)/pin",
            method: "POST",
            body: try JSONEncoder.nui.encode(
                JSONValue.object(["is_pinned": .bool(pinned)])
            ),
            bearerToken: token
        )
    }

    public func toggleArchived(id: String) async throws {
        let encoded = try encodedPathID(id)
        _ = try await request(
            path: "/api/v1/chats/\(encoded)/archive",
            method: "POST",
            body: Data("{}".utf8),
            bearerToken: token
        )
    }

    public func deleteConversation(id: String) async throws {
        let encoded = try encodedPathID(id)
        _ = try await request(
            path: "/api/v1/chats/\(encoded)",
            method: "DELETE",
            bearerToken: token
        )
    }

    public func renameConversation(id: String, title: String) async throws {
        let snapshot = try await loadChat(id: id)
        _ = try await saveChat(
            conversationID: id,
            title: title,
            model: snapshot.models.first ?? "unknown",
            messages: snapshot.messages,
            rawChat: snapshot.rawChat
        )
    }

    public func cloneConversation(id: String) async throws -> String {
        let encoded = try encodedPathID(id)
        let response = try await request(
            path: "/api/v1/chats/\(encoded)/clone",
            method: "POST",
            body: Data("{}".utf8),
            bearerToken: token
        )
        let root = try? JSONDecoder.nui.decode(JSONValue.self, from: response.data)
        return root?["id"]?.stringValue
            ?? root?["chat"]?["id"]?.stringValue
            ?? id
    }

    public func shareConversation(id: String) async throws -> String {
        let encoded = try encodedPathID(id)
        let response = try await request(
            path: "/api/v1/chats/\(encoded)/share",
            method: "POST",
            body: Data("{}".utf8),
            bearerToken: token
        )
        let root = try? JSONDecoder.nui.decode(JSONValue.self, from: response.data)
        guard let shareID = root?["share_id"]?.stringValue, !shareID.isEmpty else {
            throw NuiError.decoding("The server did not return a share identifier.")
        }
        return "\(baseURL)/s/\(shareID)"
    }

    public func request(
        path: String,
        method: String,
        body: Data? = nil,
        bearerToken: String?
    ) async throws -> (data: Data, response: HTTPURLResponse) {
        try await performRequest(
            path: path,
            method: method,
            body: body,
            bearerToken: bearerToken,
            allowRefresh: true
        )
    }

    private func performRequest(
        path: String,
        method: String,
        body: Data?,
        bearerToken: String?,
        allowRefresh: Bool
    ) async throws -> (data: Data, response: HTTPURLResponse) {
        var effectiveToken = bearerToken
        if allowRefresh, let bearerToken, !bearerToken.isEmpty {
            effectiveToken = try await ensureFreshToken()
        }
        let request = try makeRequest(
            path: path,
            method: method,
            body: body,
            bearerToken: effectiveToken
        )
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled { throw NuiError.cancelled }
            if error.code == .timedOut { throw NuiError.timeout("The server did not respond in time.") }
            throw NuiError.network("The server could not be reached.")
        } catch {
            throw NuiError.network("The server could not be reached.")
        }

        guard let http = response as? HTTPURLResponse else {
            throw NuiError.decoding("The server returned a non-HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401, allowRefresh, let effectiveToken {
                do {
                    let refreshed = try await refreshSession(failedToken: effectiveToken)
                    return try await performRequest(
                        path: path,
                        method: method,
                        body: body,
                        bearerToken: refreshed.token,
                        allowRefresh: false
                    )
                } catch let error as NuiError where error.isAuthenticationRejection {
                    // Fall through and surface the original rejection.
                    _ = error
                } catch {
                    // Keep transient refresh failures distinct from an expired
                    // session so callers show an error instead of signing out.
                    throw error
                }
            }
            let detail = (try? JSONDecoder.nui.decode(JSONValue.self, from: data))?["detail"]?.stringValue
            if http.statusCode == 401 || http.statusCode == 403 {
                throw NuiError.unauthenticated(detail ?? "The server rejected this account.")
            }
            throw NuiError.remote(
                detail ?? "The server returned HTTP \(http.statusCode).",
                code: http.statusCode
            )
        }
        return (data, http)
    }

    private func makeRequest(
        path: String,
        method: String,
        body: Data?,
        bearerToken: String?
    ) throws -> URLRequest {
        guard let url = URL(string: baseURL + path) else {
            throw NuiError.invalidConfiguration("The request URL is invalid.")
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
        if let bearerToken, !bearerToken.isEmpty {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = body
        return request
    }

    func encodedPathID(_ id: String) throws -> String {
        guard !id.isEmpty,
              let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              !encoded.contains("/")
        else {
            throw NuiError.invalidConfiguration("The conversation identifier is invalid.")
        }
        return encoded
    }

    private static func collect(
        _ bytes: URLSession.AsyncBytes,
        limit: Int
    ) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { break }
            data.append(byte)
        }
        return data
    }

    private static func mapChat(_ root: JSONObject, fallbackID: String) throws -> ChatSnapshot {
        let chat = root["chat"]?.objectValue ?? root
        let history = chat["history"]?.objectValue
        let rawMessages = history?["messages"]?.objectValue ?? [:]
        let currentID = history?["currentId"]?.stringValue
        let title = root["title"]?.stringValue
            ?? chat["title"]?.stringValue
            ?? "New Chat"
        let models = chat["models"]?.arrayValue?.compactMap(\.stringValue) ?? []

        var messages: [ChatMessage] = []
        var seen = Set<String>()
        var cursor = currentID
        while let id = cursor, let raw = rawMessages[id]?.objectValue {
            guard seen.insert(id).inserted else {
                throw NuiError.decoding("The conversation history contains a cycle.")
            }
            messages.append(mapMessage(id: id, raw: raw))
            cursor = raw["parentId"]?.stringValue ?? raw["parent_id"]?.stringValue
        }
        messages.reverse()

        if messages.isEmpty, !rawMessages.isEmpty {
            messages = rawMessages.map { mapMessage(id: $0.key, raw: $0.value.objectValue ?? [:]) }
                .sorted { $0.timestamp < $1.timestamp }
        }
        return ChatSnapshot(
            conversationID: root["id"]?.stringValue ?? fallbackID,
            title: title,
            models: models,
            messages: messages,
            rawRoot: root,
            rawChat: chat
        )
    }

    private static func mapMessage(id: String, raw: JSONObject) -> ChatMessage {
        let timestamp = raw["timestamp"]?.intValue ?? 0
        let errorMessage = raw["error"]?.stringValue
            ?? raw["error"]?["content"]?.stringValue
        return ChatMessage(
            id: id,
            role: raw["role"]?.stringValue ?? "assistant",
            content: extractContent(raw),
            parentID: raw["parentId"]?.stringValue ?? raw["parent_id"]?.stringValue,
            timestamp: timestamp,
            model: raw["model"]?.stringValue,
            done: errorMessage == nil ? (raw["done"]?.boolValue ?? true) : true,
            reasoning: extractReasoning(raw),
            errorMessage: errorMessage,
            raw: raw
        )
    }

    /// Reasoning is persisted either as a top-level string (older Open WebUI
    /// builds and the native socket path) or as an `output` item of type
    /// `reasoning` (the current output-items shape). Losing it on the
    /// post-stream reload used to make the disclosure row vanish and the
    /// response jump upward.
    private static func extractReasoning(_ raw: JSONObject) -> String? {
        if let reasoning = raw["reasoning"]?.stringValue, !reasoning.isEmpty {
            return reasoning
        }
        if let reasoning = raw["reasoning_content"]?.stringValue, !reasoning.isEmpty {
            return reasoning
        }
        guard let output = raw["output"]?.arrayValue else { return nil }

        var contentParts: [String] = []
        var summaryParts: [String] = []
        for item in output {
            guard let object = item.objectValue,
                  object["type"]?.stringValue == "reasoning"
            else { continue }
            if let content = object["content"]?.stringValue {
                contentParts.append(content)
            } else if let content = object["content"]?.arrayValue {
                for part in content {
                    if let text = part.objectValue?["text"]?.stringValue {
                        contentParts.append(text)
                    }
                }
            }
            if let summary = object["summary"]?.arrayValue {
                for part in summary {
                    if let text = part.objectValue?["text"]?.stringValue {
                        summaryParts.append(text)
                    }
                }
            }
        }

        let content = contentParts.joined()
        if !content.isEmpty { return content }
        let summary = summaryParts.joined()
        return summary.isEmpty ? nil : summary
    }

    private static func extractContent(_ raw: JSONObject) -> String {
        if let content = raw["content"]?.stringValue {
            return content
        }
        guard let output = raw["output"]?.arrayValue else { return "" }
        var parts: [String] = []
        for item in output {
            guard let object = item.objectValue,
                  object["type"]?.stringValue == "message",
                  let content = object["content"]?.arrayValue
            else { continue }
            for part in content {
                if let text = part.objectValue?["text"]?.stringValue {
                    parts.append(text)
                }
            }
        }
        return parts.joined()
    }
}

final class OpenWebUINoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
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

private struct ModelsResponse: Codable {
    let data: [ChatModel]
}

private struct WireMessage: Codable {
    let role: String
    var content: JSONValue
}

private struct WireFile: Codable {
    let type: String
    let id: String
}

private struct CompletionFeatures: Codable {
    let web_search: Bool
}

private struct ChatCompletionBody: Codable {
    let model: String
    let messages: [WireMessage]
    let stream: Bool
    let features: CompletionFeatures
    let files: [WireFile]?
    let tool_ids: [String]?
    let params: JSONObject?
}

private struct SignInBody: Codable {
    let email: String
    let password: String
}

private struct NativeSessionResponse: Codable {
    let token: String
    let refresh_token: String?
    let expires_at: Int64?
    let refresh_expires_at: Int64?
    let session_id: String?

    var refreshToken: String? { refresh_token }
    var expiresAt: Int64? { expires_at }
    var refreshExpiresAt: Int64? { refresh_expires_at }
    var sessionID: String? { session_id }
}

private struct SignInResponse: Codable {
    let token: String
    let id: String
    let email: String
    let name: String
    let role: String
    let profileImageURL: String?
    let permissions: JSONValue?

    private enum CodingKeys: String, CodingKey {
        case token, id, email, name, role, permissions
        case profileImageURL = "profile_image_url"
    }
}

private struct SessionResponse: Codable {
    let id: String
    let email: String
    let name: String
    let role: String
    let profileImageURL: String?
    let permissions: JSONValue?

    private enum CodingKeys: String, CodingKey {
        case id, email, name, role, permissions
        case profileImageURL = "profile_image_url"
    }
}


