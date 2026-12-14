import Foundation

public protocol DirectChatClient: Sendable {
    func listModels() async throws -> [ChatModel]
    func streamChat(
        model: String,
        messages: [ChatMessage],
        reasoningEffort: String?
    ) -> AsyncThrowingStream<ChatStreamEvent, Error>
}

public enum DirectProviderKind: String, Sendable, CaseIterable {
    case openAI = "openai"
    case openRouter = "openrouter"
    case ollama = "ollama"
}

public struct OpenAICompatibleClient: DirectChatClient, Sendable {
    public let baseURL: String
    public let kind: DirectProviderKind
    private let token: String?
    private let authMode: String
    private let apiVersion: String?
    private let customHeaders: [String: String]
    let session: URLSession

    public init(
        baseURL: String,
        kind: DirectProviderKind,
        token: String?,
        authMode: String = "bearer",
        apiVersion: String? = nil,
        customHeaders: [String: String] = [:],
        session: URLSession? = nil
    ) throws {
        self.baseURL = try ConnectionValidator.normalizedBaseURL(baseURL)
        self.kind = kind
        self.token = token
        self.authMode = authMode
        self.apiVersion = apiVersion
        try ConnectionValidator.validateHeaders(customHeaders)
        self.customHeaders = customHeaders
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

    public func listModels() async throws -> [ChatModel] {
        let path = kind == .openRouter ? "/models/user" : "/models"
        let data = try await get(path: path)
        do {
            return try JSONDecoder.nui.decode(ModelsEnvelope.self, from: data).data
                .filter { !$0.id.hasSuffix(":batch") }
        } catch {
            throw NuiError.decoding("The provider model list could not be read.")
        }
    }

    public func streamChat(
        model: String,
        messages: [ChatMessage],
        reasoningEffort: String? = nil
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var body: JSONObject = [
                        "model": .string(model),
                        "stream": .bool(true),
                        "messages": .array(
                            messages.map {
                                .object([
                                    "role": .string($0.role),
                                    "content": .string($0.content),
                                ])
                            }
                        ),
                    ]
                    if let reasoningEffort {
                        body["reasoning_effort"] = .string(reasoningEffort)
                    }
                    let request = try makeRequest(
                        path: "/chat/completions",
                        method: "POST",
                        body: try JSONEncoder.nui.encode(JSONValue.object(body))
                    )
                    let (bytes, response) = try await session.bytes(for: request)
                    try validate(response, data: nil)
                    var terminal = false
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" {
                            terminal = true
                            continuation.yield(.done)
                            break
                        }
                        guard let data = payload.data(using: .utf8),
                              let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data)
                        else { continue }
                        if let error = root["error"]?["message"]?.stringValue {
                            continuation.finish(throwing: NuiError.remote(error, code: nil))
                            return
                        }
                        if let choice = root["choices"]?.arrayValue?.first,
                           let delta = choice["delta"]?.objectValue {
                            if let reasoning = delta["reasoning_content"]?.stringValue
                                ?? delta["reasoning"]?.stringValue,
                               !reasoning.isEmpty {
                                continuation.yield(.reasoning(reasoning))
                            }
                            if let content = delta["content"]?.stringValue,
                               !content.isEmpty {
                                continuation.yield(.text(content))
                            }
                            if choice["finish_reason"]?.stringValue == "tool_calls" {
                                continuation.yield(.interrupted("Direct tool calls are not configured."))
                                terminal = true
                                break
                            }
                        }
                    }
                    if !terminal {
                        continuation.yield(.interrupted("The provider stream ended before completion."))
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: NuiError.cancelled)
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish(throwing: NuiError.cancelled)
                } catch {
                    continuation.finish(
                        throwing: (error as? NuiError)
                            ?? NuiError.network("The provider stream was interrupted.")
                    )
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func get(path: String) async throws -> Data {
        let request = try makeRequest(path: path, method: "GET", body: nil)
        do {
            let (data, response) = try await session.data(for: request)
            try validate(response, data: data)
            return data
        } catch let error as NuiError {
            throw error
        } catch {
            throw NuiError.network("The provider could not be reached.")
        }
    }

    func makeRequest(path: String, method: String, body: Data?) throws -> URLRequest {
        var path = path
        if let apiVersion {
            path += path.contains("?")
                ? "&api-version=\(apiVersion)"
                : "?api-version=\(apiVersion)"
        }
        guard let url = URL(string: baseURL + path) else {
            throw NuiError.invalidConfiguration("The provider URL is invalid.")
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
        if let token, !token.isEmpty {
            if authMode == "api-key-header" {
                request.setValue(token, forHTTPHeaderField: "api-key")
            } else {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
        }
        request.httpBody = body
        return request
    }

    func validate(_ response: URLResponse, data: Data?) throws {
        guard let http = response as? HTTPURLResponse else {
            throw NuiError.decoding("The provider returned a non-HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = data.flatMap {
                (try? JSONDecoder.nui.decode(JSONValue.self, from: $0))?["error"]?["message"]?.stringValue
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                throw NuiError.unauthenticated(detail ?? "The API key was rejected.")
            }
            throw NuiError.remote(
                detail ?? "The provider returned HTTP \(http.statusCode).",
                code: http.statusCode
            )
        }
    }
}

public struct OllamaClient: DirectChatClient, Sendable {
    public let baseURL: String
    private let token: String?
    private let customHeaders: [String: String]
    let session: URLSession

    public init(
        baseURL: String,
        token: String? = nil,
        customHeaders: [String: String] = [:],
        session: URLSession? = nil
    ) throws {
        var normalized = try ConnectionValidator.normalizedBaseURL(baseURL)
        if normalized.hasSuffix("/api") {
            normalized.removeLast(4)
        }
        self.baseURL = normalized
        self.token = token
        try ConnectionValidator.validateHeaders(customHeaders)
        self.customHeaders = customHeaders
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

    public func listModels() async throws -> [ChatModel] {
        let request = try makeRequest(path: "/api/tags", method: "GET", body: nil)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw NuiError.network("Ollama could not be reached.")
        }
        try validate(response, data: data)
        guard let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data),
              let models = root["models"]?.arrayValue
        else {
            throw NuiError.decoding("Ollama models could not be read.")
        }
        return models.compactMap { value in
            guard let object = value.objectValue,
                  let id = object["model"]?.stringValue ?? object["name"]?.stringValue
            else { return nil }
            return ChatModel(
                id: id,
                name: object["name"]?.stringValue ?? id,
                ownedBy: "Ollama"
            )
        }
    }

    public func streamChat(
        model: String,
        messages: [ChatMessage],
        reasoningEffort: String? = nil
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let body: JSONObject = [
                        "model": .string(model),
                        "stream": .bool(true),
                        "messages": .array(
                            messages.map {
                                .object([
                                    "role": .string($0.role),
                                    "content": .string($0.content),
                                ])
                            }
                        ),
                    ]
                    let request = try makeRequest(
                        path: "/api/chat",
                        method: "POST",
                        body: try JSONEncoder.nui.encode(JSONValue.object(body))
                    )
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw NuiError.decoding("Ollama returned no HTTP response.")
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        throw NuiError.remote("Ollama returned HTTP \(http.statusCode).", code: http.statusCode)
                    }
                    var terminal = false
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard !line.isEmpty,
                              let data = line.data(using: .utf8),
                              let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data)
                        else { continue }
                        if let message = root["message"]?.objectValue {
                            if let thinking = message["thinking"]?.stringValue, !thinking.isEmpty {
                                continuation.yield(.reasoning(thinking))
                            }
                            if let content = message["content"]?.stringValue, !content.isEmpty {
                                continuation.yield(.text(content))
                            }
                        }
                        if root["done"]?.boolValue == true {
                            terminal = true
                            continuation.yield(.done)
                            break
                        }
                    }
                    if !terminal {
                        continuation.yield(.interrupted("Ollama ended before the final done frame."))
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: NuiError.cancelled)
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish(throwing: NuiError.cancelled)
                } catch {
                    continuation.finish(
                        throwing: (error as? NuiError)
                            ?? NuiError.network("The Ollama stream was interrupted.")
                    )
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func makeRequest(path: String, method: String, body: Data?) throws -> URLRequest {
        guard let url = URL(string: baseURL + path) else {
            throw NuiError.invalidConfiguration("The Ollama URL is invalid.")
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
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = body
        return request
    }

    func validate(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw NuiError.decoding("Ollama returned no HTTP response.")
        }
        if !(200..<300).contains(http.statusCode) {
            let detail = (try? JSONDecoder.nui.decode(JSONValue.self, from: data))?["error"]?.stringValue
            throw NuiError.remote(
                detail ?? "Ollama returned HTTP \(http.statusCode).",
                code: http.statusCode
            )
        }
    }
}

private struct ModelsEnvelope: Codable {
    let data: [ChatModel]
}

public extension OllamaClient {
    /// Lists currently loaded models (`GET /api/ps`).
    func listRunningModels() async throws -> [OllamaModelInfo] {
        let request = try makeRequest(path: "/api/ps", method: "GET", body: nil)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw NuiError.network("Ollama could not be reached.")
        }
        try validate(response, data: data)
        guard let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data),
              let models = root["models"]?.arrayValue
        else {
            throw NuiError.decoding("Ollama running models could not be read.")
        }
        return models.compactMap(OllamaModelInfo.init(raw:))
    }

    /// Deletes a local model (`DELETE /api/delete`).
    func deleteModel(_ name: String) async throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NuiError.invalidConfiguration("Choose a model to delete.")
        }
        let body = try JSONEncoder.nui.encode(
            JSONValue.object(["model": .string(trimmed)])
        )
        let request = try makeRequest(path: "/api/delete", method: "DELETE", body: body)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw NuiError.network("Ollama could not be reached.")
        }
        try validate(response, data: data)
    }

    /// Streams pull progress (`POST /api/pull`).
    func pullModel(_ name: String) -> AsyncThrowingStream<OllamaPullProgress, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        throw NuiError.invalidConfiguration("Choose a model to pull.")
                    }
                    let body = try JSONEncoder.nui.encode(
                        JSONValue.object([
                            "model": .string(trimmed),
                            "stream": .bool(true),
                        ])
                    )
                    let request = try makeRequest(
                        path: "/api/pull",
                        method: "POST",
                        body: body
                    )
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw NuiError.decoding("Ollama returned no HTTP response.")
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        throw NuiError.remote(
                            "Ollama returned HTTP \(http.statusCode).",
                            code: http.statusCode
                        )
                    }
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard !line.isEmpty,
                              let data = line.data(using: .utf8),
                              let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data)
                        else { continue }
                        if let message = root["error"]?.stringValue {
                            throw NuiError.remote(message, code: nil)
                        }
                        continuation.yield(
                            OllamaPullProgress(
                                status: root["status"]?.stringValue ?? "",
                                completed: root["completed"]?.intValue ?? 0,
                                total: root["total"]?.intValue ?? 0
                            )
                        )
                        if root["status"]?.stringValue == "success" {
                            break
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: NuiError.cancelled)
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish(throwing: NuiError.cancelled)
                } catch {
                    continuation.finish(
                        throwing: (error as? NuiError)
                            ?? NuiError.network("The model pull was interrupted.")
                    )
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Convenience that drains pull progress and returns the last status.
    @discardableResult
    func pullModelFully(_ name: String) async throws -> OllamaPullProgress? {
        var last: OllamaPullProgress?
        for try await progress in pullModel(name) {
            last = progress
        }
        return last
    }
}

