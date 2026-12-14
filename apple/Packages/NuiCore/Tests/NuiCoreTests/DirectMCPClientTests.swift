import Foundation
@testable import NuiCore
import XCTest

final class DirectMCPClientTests: XCTestCase {
    override func tearDown() {
        MCPMockURLProtocol.handler = nil
        super.tearDown()
    }

    func testInitializeListPaginationAndToolCall() async throws {
        let requests = MCPRequestBox()
        MCPMockURLProtocol.handler = { request in
            let body = mcpBody(request).flatMap {
                try? JSONDecoder.nui.decode(JSONValue.self, from: $0)
            }
            let method = body?["method"]?.stringValue
            let id = body?["id"]?.intValue
            requests.record(request, method: method, id: id)

            switch method {
            case "initialize":
                return (
                    mcpResponse(request, headers: ["Mcp-Session-Id": "sess-1"]),
                    Data(
                        #"{"jsonrpc":"2.0","id":\#(id ?? 0),"result":{"protocolVersion":"2025-03-26"}}"#
                            .utf8
                    )
                )
            case "notifications/initialized":
                return (mcpResponse(request, status: 202), Data())
            case "tools/list":
                let cursor = body?["params"]?["cursor"]?.stringValue
                if cursor == nil {
                    return (
                        mcpResponse(request),
                        Data(
                            #"{"jsonrpc":"2.0","id":\#(id ?? 0),"result":{"tools":[{"name":"read","description":"Read a file","inputSchema":{"type":"object"}}],"nextCursor":"c1"}}"#
                                .utf8
                        )
                    )
                }
                return (
                    mcpResponse(request),
                    Data(
                        #"{"jsonrpc":"2.0","id":\#(id ?? 0),"result":{"tools":[{"name":"write","inputSchema":{"type":"object"}}]}}"#
                            .utf8
                    )
                )
            case "tools/call":
                return (
                    mcpResponse(request),
                    Data(
                        #"{"jsonrpc":"2.0","id":\#(id ?? 0),"result":{"content":[{"type":"text","text":"ok"}],"isError":false}}"#
                            .utf8
                    )
                )
            default:
                return (mcpResponse(request, status: 404), Data())
            }
        }

        let client = try DirectMCPClient(
            server: MCPServerDefinition(
                name: "Files",
                url: "http://127.0.0.1:8765/mcp",
                bearerToken: "mcp-token"
            ),
            session: mcpSession()
        )

        let initialized = try await client.initialize()
        XCTAssertEqual(initialized.protocolVersion, "2025-03-26")
        XCTAssertEqual(initialized.sessionID, "sess-1")

        let tools = try await client.listTools()
        XCTAssertEqual(tools.map(\.name), ["read", "write"])
        XCTAssertEqual(tools[0].description, "Read a file")

        let result = try await client.callTool(
            name: "read",
            arguments: .object(["path": .string("/tmp/a")])
        )
        XCTAssertFalse(result.isError)
        XCTAssertEqual(result.content.first?["text"]?.stringValue, "ok")

        XCTAssertEqual(
            requests.methods,
            ["initialize", "notifications/initialized", "tools/list", "tools/list", "tools/call"]
        )
        XCTAssertEqual(requests.header("Authorization", for: "initialize"), "Bearer mcp-token")
        XCTAssertNil(requests.header("Mcp-Session-Id", for: "initialize"))
        XCTAssertEqual(requests.header("Mcp-Session-Id", for: "tools/list"), "sess-1")
        XCTAssertEqual(requests.header("Mcp-Session-Id", for: "tools/call"), "sess-1")
        XCTAssertEqual(
            requests.body(for: "tools/call")?["params"]?["arguments"]?["path"]?.stringValue,
            "/tmp/a"
        )
        XCTAssertEqual(requests.accept(for: "tools/call"), "application/json, text/event-stream")
    }

    func testSSEResponseSkipsNotificationsAndMatchesID() async throws {
        MCPMockURLProtocol.handler = { request in
            let body = mcpBody(request).flatMap {
                try? JSONDecoder.nui.decode(JSONValue.self, from: $0)
            }
            switch body?["method"]?.stringValue {
            case "initialize":
                return (
                    mcpResponse(request, headers: ["Mcp-Session-Id": "sess-sse"]),
                    Data(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-03-26"}}"#.utf8)
                )
            case "notifications/initialized":
                return (mcpResponse(request, status: 202), Data())
            case "tools/list":
                return (
                    mcpResponse(request, headers: ["Content-Type": "text/event-stream"]),
                    Data(
                        """
                        event: message
                        data: {"jsonrpc":"2.0","method":"notifications/progress","params":{}}

                        event: message
                        data: {"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"sse-tool"}]}}

                        """.utf8
                    )
                )
            default:
                return (mcpResponse(request, status: 404), Data())
            }
        }

        let client = try DirectMCPClient(
            server: MCPServerDefinition(name: "SSE", url: "https://mcp.test/mcp"),
            session: mcpSession()
        )
        _ = try await client.initialize()
        let tools = try await client.listTools()
        XCTAssertEqual(tools.map(\.name), ["sse-tool"])
    }

    func testJSONRPCErrorIsCappedAndSurfaced() async throws {
        MCPMockURLProtocol.handler = { request in
            let body = mcpBody(request).flatMap {
                try? JSONDecoder.nui.decode(JSONValue.self, from: $0)
            }
            if body?["method"]?.stringValue == "initialize" {
                return (
                    mcpResponse(request),
                    Data(
                        #"{"jsonrpc":"2.0","id":1,"error":{"code":-32602,"message":"\#(String(repeating: "x", count: 2_000))"}}"#
                            .utf8
                    )
                )
            }
            return (mcpResponse(request, status: 404), Data())
        }
        let client = try DirectMCPClient(
            server: MCPServerDefinition(name: "Err", url: "https://mcp.test/mcp"),
            session: mcpSession()
        )
        do {
            _ = try await client.initialize()
            XCTFail("Expected an MCP error.")
        } catch let error as NuiError {
            guard case .remote(let message, let code) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(code, -32602)
            XCTAssertEqual(message.count, 1_024)
        }
    }

    func testRedirectsAndUnauthorizedAreRejected() async throws {
        MCPMockURLProtocol.handler = { request in
            (mcpResponse(request, status: 302, headers: ["Location": "https://other.test"]), Data())
        }
        let redirecting = try DirectMCPClient(
            server: MCPServerDefinition(name: "Redirect", url: "https://mcp.test/mcp"),
            session: mcpSession()
        )
        do {
            _ = try await redirecting.initialize()
            XCTFail("Expected a redirect rejection.")
        } catch let error as NuiError {
            guard case .remote(_, let code) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(code, 302)
        }

        MCPMockURLProtocol.handler = { request in
            (mcpResponse(request, status: 401), Data(#"{"error":{"message":"no"}}"#.utf8))
        }
        let unauthorized = try DirectMCPClient(
            server: MCPServerDefinition(name: "Auth", url: "https://mcp.test/mcp"),
            session: mcpSession()
        )
        do {
            _ = try await unauthorized.initialize()
            XCTFail("Expected an auth rejection.")
        } catch let error as NuiError {
            guard case .unauthenticated = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testBoundsAndCredentialedHTTPPolicy() async throws {
        XCTAssertThrowsError(
            try DirectMCPClient(
                server: MCPServerDefinition(name: "Insecure", url: "http://example.test/mcp")
            )
        )
        XCTAssertTrue(DirectMCPClient.isLoopback("127.0.0.1"))
        XCTAssertTrue(DirectMCPClient.isLoopback("localhost"))
        XCTAssertTrue(DirectMCPClient.isLoopback("127.8.9.10"))
        XCTAssertFalse(DirectMCPClient.isLoopback("10.0.0.1"))
        XCTAssertFalse(DirectMCPClient.isLoopback("example.test"))
        XCTAssertTrue(DirectMCPClient.isVisibleASCII("abc-123"))
        XCTAssertFalse(DirectMCPClient.isVisibleASCII("a b"))
        XCTAssertFalse(DirectMCPClient.isVisibleASCII(""))

        MCPMockURLProtocol.handler = { request in
            let body = mcpBody(request).flatMap {
                try? JSONDecoder.nui.decode(JSONValue.self, from: $0)
            }
            let method = body?["method"]?.stringValue
            let id = body?["id"]?.intValue ?? 0
            if method == "initialize" {
                return (
                    mcpResponse(request, headers: ["Mcp-Session-Id": "s"]),
                    Data(#"{"jsonrpc":"2.0","id":\#(id),"result":{"protocolVersion":"2025-03-26"}}"#.utf8)
                )
            }
            if method == "notifications/initialized" {
                return (mcpResponse(request, status: 202), Data())
            }
            if method == "tools/list" {
                return (
                    mcpResponse(request),
                    Data(
                        #"{"jsonrpc":"2.0","id":\#(id),"result":{"tools":[{"name":"\#(String(repeating: "n", count: 300))"}]}}"#
                            .utf8
                    )
                )
            }
            return (mcpResponse(request), Data(#"{"jsonrpc":"2.0","id":\#(id),"result":{}}"#.utf8))
        }
        let client = try DirectMCPClient(
            server: MCPServerDefinition(name: "Bounds", url: "https://mcp.test/mcp"),
            session: mcpSession()
        )
        do {
            _ = try await client.listTools()
            XCTFail("Expected a name-bound rejection.")
        } catch let error as NuiError {
            guard case .decoding = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        do {
            _ = try await client.callTool(name: "x", arguments: .array([]))
            XCTFail("Expected an argument-shape rejection.")
        } catch let error as NuiError {
            guard case .invalidConfiguration = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testRepeatedCursorIsRejected() async throws {
        MCPMockURLProtocol.handler = { request in
            let body = mcpBody(request).flatMap {
                try? JSONDecoder.nui.decode(JSONValue.self, from: $0)
            }
            let method = body?["method"]?.stringValue
            let id = body?["id"]?.intValue ?? 0
            if method == "initialize" {
                return (
                    mcpResponse(request),
                    Data(#"{"jsonrpc":"2.0","id":\#(id),"result":{"protocolVersion":"2025-03-26"}}"#.utf8)
                )
            }
            if method == "notifications/initialized" {
                return (mcpResponse(request, status: 202), Data())
            }
            return (
                mcpResponse(request),
                Data(
                    #"{"jsonrpc":"2.0","id":\#(id),"result":{"tools":[],"nextCursor":"same"}}"#
                        .utf8
                )
            )
        }
        let client = try DirectMCPClient(
            server: MCPServerDefinition(name: "Loop", url: "https://mcp.test/mcp"),
            session: mcpSession()
        )
        do {
            _ = try await client.listTools()
            XCTFail("Expected a repeated-cursor rejection.")
        } catch let error as NuiError {
            guard case .remote = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }
}

// MARK: - Mock plumbing

private func mcpSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MCPMockURLProtocol.self]
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    return URLSession(configuration: configuration)
}

private func mcpResponse(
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

private func mcpBody(_ request: URLRequest) -> Data? {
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

private final class MCPRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private struct Record {
        var method: String?
        var headers: [String: String]
        var body: JSONValue?
    }
    private var records: [Record] = []

    var methods: [String] {
        lock.lock()
        defer { lock.unlock() }
        return records.compactMap(\.method)
    }

    func record(_ request: URLRequest, method: String?, id: Int64?) {
        let body = mcpBody(request).flatMap {
            try? JSONDecoder.nui.decode(JSONValue.self, from: $0)
        }
        lock.lock()
        records.append(
            Record(
                method: method,
                headers: request.allHTTPHeaderFields ?? [:],
                body: body
            )
        )
        lock.unlock()
    }

    func header(_ name: String, for method: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return records.first { $0.method == method }?.headers[name]
    }

    func body(for method: String) -> JSONValue? {
        lock.lock()
        defer { lock.unlock() }
        return records.first { $0.method == method }?.body
    }

    func accept(for method: String) -> String? {
        header("Accept", for: method)
    }
}

private final class MCPMockURLProtocol: URLProtocol, @unchecked Sendable {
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
