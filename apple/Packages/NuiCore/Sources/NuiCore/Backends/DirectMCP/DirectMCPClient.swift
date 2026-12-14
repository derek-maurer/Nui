import Foundation

/// Streamable HTTP MCP client (protocol 2025-03-26).
public actor DirectMCPClient {
    public static let protocolVersion = "2025-03-26"

    private let server: MCPServerDefinition
    private let endpoint: URL
    private let session: URLSession
    private var mcpSessionID: String?
    private var nextID = 0
    private var initialized = false

    public init(
        server: MCPServerDefinition,
        session: URLSession? = nil
    ) throws {
        let normalized = try ConnectionValidator.normalizedBaseURL(server.url)
        guard let url = URL(string: normalized) else {
            throw NuiError.invalidConfiguration("The MCP endpoint URL is invalid.")
        }
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            throw NuiError.invalidConfiguration("The MCP endpoint must use HTTP or HTTPS.")
        }
        if scheme == "http" {
            guard DirectMCPClient.isLoopback(url.host) else {
                throw NuiError.invalidConfiguration(
                    "Credentialed MCP endpoints must use HTTPS outside loopback."
                )
            }
        }
        try ConnectionValidator.validateHeaders(server.headers)
        self.server = server
        self.endpoint = url
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 30
            configuration.timeoutIntervalForResource = 30
            configuration.httpCookieStorage = nil
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(
                configuration: configuration,
                delegate: MCPNoRedirectDelegate(),
                delegateQueue: nil
            )
        }
    }

    // MARK: - Lifecycle

    public func initialize() async throws -> MCPInitializeResult {
        guard !initialized else {
            return MCPInitializeResult(
                protocolVersion: Self.protocolVersion,
                sessionID: mcpSessionID,
                raw: .object([:])
            )
        }
        let params: JSONObject = [
            "protocolVersion": .string(Self.protocolVersion),
            "capabilities": .object([:]),
            "clientInfo": .object([
                "name": .string("OpenNativeUI"),
                "version": .string("1.0"),
            ]),
        ]
        let response = try await rpc(method: "initialize", params: params)
        guard let version = response.value["protocolVersion"]?.stringValue,
              !version.isEmpty
        else {
            throw NuiError.decoding("The MCP initialize result is missing a protocol version.")
        }
        if let value = response.sessionID {
            guard Self.isVisibleASCII(value) else {
                throw NuiError.decoding("The MCP session identifier is invalid.")
            }
            mcpSessionID = value
        }
        try await notify(method: "notifications/initialized", params: [:])
        initialized = true
        return MCPInitializeResult(
            protocolVersion: version,
            sessionID: mcpSessionID,
            raw: response.value
        )
    }

    // MARK: - Tools

    public func listTools() async throws -> [MCPTool] {
        try await ensureInitialized()
        var tools: [MCPTool] = []
        var cursor: String?
        var seenCursors = Set<String>()
        var pages = 0
        var inventoryBytes = 0

        repeat {
            pages += 1
            guard pages <= 32 else {
                throw NuiError.remote("The MCP server returned too many tool pages.", code: nil)
            }
            var params: JSONObject = [:]
            if let cursor {
                params["cursor"] = .string(cursor)
            }
            let response = try await rpc(method: "tools/list", params: params)
            guard let rows = response.value["tools"]?.arrayValue else {
                throw NuiError.decoding("The MCP tool list is missing its tools array.")
            }
            for row in rows {
                guard let object = row.objectValue,
                      let name = object["name"]?.stringValue?.trimmingCharacters(
                          in: .whitespacesAndNewlines
                      ),
                      !name.isEmpty,
                      name.count <= 256
                else {
                    throw NuiError.decoding("An MCP tool has an invalid name.")
                }
                let description = String(
                    (object["description"]?.stringValue ?? "").prefix(4_096)
                )
                let schema = object["inputSchema"]
                    ?? object["input_schema"]
                    ?? .object([:])
                guard serializedSize(schema) <= 64 * 1_024 else {
                    throw NuiError.remote("An MCP tool schema exceeds the 64 KiB limit.", code: nil)
                }
                let tool = MCPTool(
                    name: name,
                    description: description,
                    inputSchema: schema,
                    raw: object
                )
                inventoryBytes += serializedSize(JSONValue.object(object))
                guard inventoryBytes <= 512 * 1_024 else {
                    throw NuiError.remote("The MCP tool inventory exceeds 512 KiB.", code: nil)
                }
                tools.append(tool)
            }

            let next = response.value["nextCursor"]?.stringValue
            if let next {
                guard next.count <= 4_096 else {
                    throw NuiError.remote("The MCP cursor exceeds its limit.", code: nil)
                }
                guard seenCursors.insert(next).inserted else {
                    throw NuiError.remote("The MCP server repeated a pagination cursor.", code: nil)
                }
            }
            cursor = next
        } while cursor != nil

        return tools
    }

    public func callTool(
        name: String,
        arguments: JSONValue = .object([:])
    ) async throws -> MCPToolResult {
        try await ensureInitialized()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 256 else {
            throw NuiError.invalidConfiguration("The MCP tool name is invalid.")
        }
        guard arguments.objectValue != nil else {
            throw NuiError.invalidConfiguration("MCP tool arguments must be an object.")
        }
        guard serializedSize(arguments) <= 64 * 1_024 else {
            throw NuiError.invalidConfiguration("MCP tool arguments exceed 64 KiB.")
        }
        let response = try await rpc(
            method: "tools/call",
            params: [
                "name": .string(trimmed),
                "arguments": arguments,
            ]
        )
        let object = response.value.objectValue ?? [:]
        let content: [JSONValue]
        if let rows = object["content"]?.arrayValue {
            content = rows
        } else if let rows = response.value.arrayValue {
            content = rows
        } else {
            content = []
        }
        let isError = object["isError"]?.boolValue
            ?? object["is_error"]?.boolValue
            ?? false
        return MCPToolResult(content: content, isError: isError, raw: object)
    }

    // MARK: - Transport

    private struct RPCResponse {
        var value: JSONValue
        var sessionID: String?
    }

    private func ensureInitialized() async throws {
        if !initialized {
            _ = try await initialize()
        }
    }

    private func notify(method: String, params: JSONObject) async throws {
        let frame = JSONValue.object([
            "jsonrpc": .string("2.0"),
            "method": .string(method),
            "params": .object(params),
        ])
        let body = try JSONEncoder.nui.encode(frame)
        let (bytes, http) = try await perform(body)
        guard (200..<300).contains(http.statusCode) || http.statusCode == 204 else {
            throw try await error(from: bytes, status: http.statusCode)
        }
        // Notifications need no result.
    }

    private func rpc(method: String, params: JSONObject) async throws -> RPCResponse {
        nextID += 1
        let id = nextID
        let frame = JSONValue.object([
            "jsonrpc": .string("2.0"),
            "id": .number(Decimal(id)),
            "method": .string(method),
            "params": .object(params),
        ])
        let body = try JSONEncoder.nui.encode(frame)
        let (bytes, http) = try await perform(body)
        if http.statusCode == 401 || http.statusCode == 403 {
            throw NuiError.unauthenticated("The MCP server rejected these credentials.")
        }
        if (300..<400).contains(http.statusCode) {
            throw NuiError.remote("The MCP endpoint redirected the request.", code: http.statusCode)
        }
        guard (200..<300).contains(http.statusCode), http.statusCode != 204 else {
            throw try await error(from: bytes, status: http.statusCode)
        }
        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        let value: JSONValue
        if contentType.contains("text/event-stream") {
            value = try await matchingResponse(
                bytes: bytes,
                requestID: id,
                sessionID: http.value(forHTTPHeaderField: "Mcp-Session-Id")
            )
        } else {
            let data = try await collect(bytes, limit: 256 * 1_024)
            value = try decodeObject(data)
            if let error = value["error"] {
                throw Self.rpcError(error)
            }
            guard let result = value["result"] else {
                throw NuiError.decoding("The MCP response had no result.")
            }
            return RPCResponse(
                value: result,
                sessionID: http.value(forHTTPHeaderField: "Mcp-Session-Id")
            )
        }
        return RPCResponse(
            value: value,
            sessionID: http.value(forHTTPHeaderField: "Mcp-Session-Id")
        )
    }

    private func perform(
        _ body: Data
    ) async throws -> (URLSession.AsyncBytes, HTTPURLResponse) {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(
            "application/json, text/event-stream",
            forHTTPHeaderField: "Accept"
        )
        for (name, value) in server.headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let token = server.bearerToken, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let mcpSessionID {
            request.setValue(mcpSessionID, forHTTPHeaderField: "Mcp-Session-Id")
        }
        request.httpBody = body

        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw NuiError.decoding("The MCP server returned no HTTP response.")
            }
            return (bytes, http)
        } catch let error as NuiError {
            throw error
        } catch {
            throw NuiError.network("The MCP server could not be reached.")
        }
    }

    private func matchingResponse(
        bytes: URLSession.AsyncBytes,
        requestID: Int,
        sessionID: String?
    ) async throws -> JSONValue {
        var dataLines: [String] = []
        var total = 0
        for try await line in bytes.lines {
            total += line.utf8.count + 1
            guard total <= 256 * 1_024 else {
                throw NuiError.remote("The MCP response exceeds 256 KiB.", code: nil)
            }
            if line.isEmpty {
                if let payload = ssePayload(dataLines),
                   let result = try match(payload: payload, requestID: requestID) {
                    return result
                }
                dataLines.removeAll()
            } else if line.hasPrefix("event:") {
                if let payload = ssePayload(dataLines),
                   let result = try match(payload: payload, requestID: requestID) {
                    return result
                }
                dataLines.removeAll()
            } else if line.hasPrefix("data:") {
                dataLines.append(
                    line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                )
            }
        }
        if let payload = ssePayload(dataLines),
           let result = try match(payload: payload, requestID: requestID) {
            return result
        }
        throw NuiError.remote("The MCP event stream ended without a result.", code: nil)
    }

    private func ssePayload(_ lines: [String]) -> String? {
        guard !lines.isEmpty else { return nil }
        let payload = lines.joined(separator: "\n")
        return payload.isEmpty ? nil : payload
    }

    private func match(payload: String, requestID: Int) throws -> JSONValue? {
        guard let data = payload.data(using: .utf8),
              let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data)
        else {
            throw NuiError.decoding("An MCP event carried invalid JSON.")
        }
        guard root["id"]?.intValue == Int64(requestID) else {
            return nil
        }
        if let error = root["error"] {
            throw Self.rpcError(error)
        }
        guard root["jsonrpc"]?.stringValue == "2.0",
              let result = root["result"]
        else {
            throw NuiError.decoding("The MCP event had no result.")
        }
        return result
    }

    private func error(
        from bytes: URLSession.AsyncBytes,
        status: Int
    ) async throws -> NuiError {
        let data = (try? await collect(bytes, limit: 32 * 1_024)) ?? Data()
        let message = (try? decodeObject(data))?["error"]?["message"]?.stringValue
            ?? (try? decodeObject(data))?["detail"]?.stringValue
            ?? "The MCP server returned HTTP \(status)."
        return NuiError.remote(String(message.prefix(1_024)), code: status)
    }

    private func collect(_ bytes: URLSession.AsyncBytes, limit: Int) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else {
                throw NuiError.remote("The MCP response exceeds its size limit.", code: nil)
            }
            data.append(byte)
        }
        return data
    }

    private func decodeObject(_ data: Data) throws -> JSONValue {
        guard let value = try? JSONDecoder.nui.decode(JSONValue.self, from: data) else {
            throw NuiError.decoding("The MCP response could not be read.")
        }
        return value
    }

    private func serializedSize(_ value: JSONValue) -> Int {
        (try? JSONEncoder.nui.encode(value))?.count ?? 0
    }

    private static func rpcError(_ error: JSONValue) -> NuiError {
        let message = error["message"]?.stringValue ?? "The MCP server returned an error."
        return NuiError.remote(
            String(message.prefix(1_024)),
            code: error["code"]?.intValue.map(Int.init)
        )
    }

    static func isVisibleASCII(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 512 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            scalar.value >= 0x21 && scalar.value <= 0x7e
        }
    }

    static func isLoopback(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        if host == "localhost" || host == "::1" || host == "[::1]" { return true }
        let parts = host.split(separator: ".")
        guard parts.count == 4,
              parts[0] == "127",
              parts.allSatisfy({ Int($0).map { $0 >= 0 && $0 <= 255 } ?? false })
        else { return false }
        return true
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
