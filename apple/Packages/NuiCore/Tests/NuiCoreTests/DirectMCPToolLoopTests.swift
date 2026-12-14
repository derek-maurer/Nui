import Foundation
@testable import NuiCore
import XCTest

final class DirectMCPToolLoopTests: XCTestCase {
    override func tearDown() {
        LoopMCPMockURLProtocol.handler = nil
        super.tearDown()
    }

    func testNameGenerationAndCollision() {
        XCTAssertEqual(MCPProviderToolName.hex(MCPProviderToolName.fnv1a("")), "811c9dc5")
        XCTAssertEqual(MCPProviderToolName.sanitized("a.b c/d"), "a_b_c_d")
        let base = MCPProviderToolName.base(serverID: "s-1", remote: "read file")
        XCTAssertTrue(base.hasPrefix("mcp_"))
        XCTAssertTrue(base.hasSuffix("_read_file"))
        XCTAssertLessThanOrEqual(base.count, 64)

        let long = MCPProviderToolName.base(
            serverID: "s-1",
            remote: String(repeating: "x", count: 200)
        )
        XCTAssertEqual(long.count, 64)

        let collision = MCPProviderToolName.collisionName(
            serverID: "s-1",
            remote: "read file",
            index: 1
        )
        XCTAssertNotEqual(base, collision)
        XCTAssertLessThanOrEqual(collision.count, 64)
    }

    func testApprovedCallExecutesAndContinues() async throws {
        let recorder = MCPRequestLog()
        LoopMCPMockURLProtocol.handler = { request in
            let body = loopMCPBody(request).flatMap {
                try? JSONDecoder.nui.decode(JSONValue.self, from: $0)
            }
            let method = body?["method"]?.stringValue
            let id = body?["id"]?.intValue ?? 0
            recorder.record(method: method, body: body)
            switch method {
            case "initialize":
                return (
                    loopMCPResponse(request, headers: ["Mcp-Session-Id": "s"]),
                    Data(#"{"jsonrpc":"2.0","id":\#(id),"result":{"protocolVersion":"2025-03-26"}}"#.utf8)
                )
            case "notifications/initialized":
                return (loopMCPResponse(request, status: 202), Data())
            case "tools/list":
                return (
                    loopMCPResponse(request),
                    Data(
                        #"{"jsonrpc":"2.0","id":\#(id),"result":{"tools":[{"name":"read","description":"Read","inputSchema":{"type":"object"}}]}}"#
                            .utf8
                    )
                )
            case "tools/call":
                return (
                    loopMCPResponse(request),
                    Data(
                        #"{"jsonrpc":"2.0","id":\#(id),"result":{"content":[{"type":"text","text":"ok"}],"isError":false}}"#
                            .utf8
                    )
                )
            default:
                return (loopMCPResponse(request, status: 404), Data())
            }
        }

        let loop = DirectMCPToolLoop(
            servers: [
                MCPServerDefinition(
                    id: "s-1",
                    name: "Files",
                    url: "https://mcp.test/mcp",
                    bearerToken: "tok"
                ),
            ],
            mcpSession: loopMCPSession()
        )
        try await loop.refreshInventory()
        let definitions = await loop.toolDefinitions
        let toolName = try XCTUnwrap(definitions.first?.name)
        XCTAssertTrue(toolName.hasSuffix("_read"))

        let provider = ScriptedToolProvider(
            rounds: [
                [
                    .text("Calling "),
                    .toolCalls([
                        DirectToolCall(
                            id: "call-1",
                            name: toolName,
                            arguments: .object(["path": .string("/tmp/a")])
                        ),
                    ]),
                ],
                [.text("Done"), .completed],
            ]
        )

        var events: [DirectMCPLoopEvent] = []
        let stream = await loop.run(
            provider: provider,
            model: "gpt",
            messages: [.init(role: "user", content: "Read it")],
            consent: { _ in true }
        )
        for try await event in stream {
            events.append(event)
        }

        XCTAssertTrue(events.contains(.toolStarted(name: toolName)))
        XCTAssertTrue(
            events.contains { event in
                if case .toolCompleted(let name, let output) = event {
                    return name == toolName
                        && output.contains(#""text":"ok""#)
                }
                return false
            }
        )
        XCTAssertTrue(events.contains(.text("Done")))
        XCTAssertEqual(events.last, .completed)
        XCTAssertEqual(recorder.count("tools/call"), 1)

        let rounds = provider.recordedRounds
        XCTAssertEqual(rounds.count, 2)
        let secondRound = try XCTUnwrap(rounds.last)
        let toolMessage = try XCTUnwrap(secondRound.last { $0.role == "tool" })
        XCTAssertEqual(toolMessage.toolName, toolName)
        XCTAssertEqual(toolMessage.toolCallID, "call-1")
        let result = try XCTUnwrap(
            JSONDecoder.nui.decode(
                JSONValue.self,
                from: Data(toolMessage.content.utf8)
            ).arrayValue
        )
        XCTAssertEqual(result.first?["text"]?.stringValue, "ok")
        XCTAssertEqual(
            secondRound.first { $0.role == "assistant" }?.toolCalls.first?.id,
            "call-1"
        )
        XCTAssertEqual(recorder.callArguments?["path"]?.stringValue, "/tmp/a")
    }

    func testDeniedCallFeedsErrorBackWithoutExecuting() async throws {
        let recorder = MCPRequestLog()
        LoopMCPMockURLProtocol.handler = { request in
            let body = loopMCPBody(request).flatMap {
                try? JSONDecoder.nui.decode(JSONValue.self, from: $0)
            }
            let method = body?["method"]?.stringValue
            let id = body?["id"]?.intValue ?? 0
            recorder.record(method: method, body: body)
            if method == "initialize" {
                return (
                    loopMCPResponse(request),
                    Data(#"{"jsonrpc":"2.0","id":\#(id),"result":{"protocolVersion":"2025-03-26"}}"#.utf8)
                )
            }
            if method == "notifications/initialized" {
                return (loopMCPResponse(request, status: 202), Data())
            }
            if method == "tools/list" {
                return (
                    loopMCPResponse(request),
                    Data(
                        #"{"jsonrpc":"2.0","id":\#(id),"result":{"tools":[{"name":"danger"}]}}"#
                            .utf8
                    )
                )
            }
            return (
                loopMCPResponse(request),
                Data(#"{"jsonrpc":"2.0","id":\#(id),"result":{"content":[]}}"#.utf8)
            )
        }

        let loop = DirectMCPToolLoop(
            servers: [
                MCPServerDefinition(id: "s", name: "S", url: "https://mcp.test/mcp"),
            ],
            mcpSession: loopMCPSession()
        )
        try await loop.refreshInventory()
        let toolDefinitions = await loop.toolDefinitions
        let name = try XCTUnwrap(toolDefinitions.first?.name)
        let provider = ScriptedToolProvider(
            rounds: [
                [.toolCalls([DirectToolCall(id: "c1", name: name, arguments: .object([:]))])],
                [.completed],
            ]
        )

        var events: [DirectMCPLoopEvent] = []
        let stream = await loop.run(
            provider: provider,
            model: "m",
            messages: [.init(role: "user", content: "go")],
            consent: { _ in false }
        )
        for try await event in stream {
            events.append(event)
        }

        XCTAssertTrue(
            events.contains(.toolFailed(name: name, message: "The user declined this tool call."))
        )
        XCTAssertEqual(recorder.count("tools/call"), 0)
        let toolMessage = try XCTUnwrap(
            provider.recordedRounds.last?.last { $0.role == "tool" }
        )
        let payload = try JSONDecoder.nui.decode(
            JSONValue.self,
            from: Data(toolMessage.content.utf8)
        )
        XCTAssertEqual(payload["error"]?.stringValue, "The user declined this tool call.")
    }

    func testConfigurationChangeAfterConsentAborts() async throws {
        let recorder = MCPRequestLog()
        LoopMCPMockURLProtocol.handler = { request in
            let body = loopMCPBody(request).flatMap {
                try? JSONDecoder.nui.decode(JSONValue.self, from: $0)
            }
            let method = body?["method"]?.stringValue
            let id = body?["id"]?.intValue ?? 0
            recorder.record(method: method, body: body)
            if method == "initialize" {
                return (
                    loopMCPResponse(request),
                    Data(#"{"jsonrpc":"2.0","id":\#(id),"result":{"protocolVersion":"2025-03-26"}}"#.utf8)
                )
            }
            if method == "notifications/initialized" {
                return (loopMCPResponse(request, status: 202), Data())
            }
            if method == "tools/list" {
                return (
                    loopMCPResponse(request),
                    Data(#"{"jsonrpc":"2.0","id":\#(id),"result":{"tools":[{"name":"read"}]}}"#.utf8)
                )
            }
            return (
                loopMCPResponse(request),
                Data(#"{"jsonrpc":"2.0","id":\#(id),"result":{"content":[]}}"#.utf8)
            )
        }

        let loop = DirectMCPToolLoop(
            servers: [
                MCPServerDefinition(id: "s", name: "S", url: "https://mcp.test/mcp"),
            ],
            mcpSession: loopMCPSession()
        )
        try await loop.refreshInventory()
        let toolDefinitions = await loop.toolDefinitions
        let name = try XCTUnwrap(toolDefinitions.first?.name)
        let provider = ScriptedToolProvider(
            rounds: [
                [.toolCalls([DirectToolCall(id: "c1", name: name, arguments: .object([:]))])],
            ]
        )

        var events: [DirectMCPLoopEvent] = []
        let stream = await loop.run(
            provider: provider,
            model: "m",
            messages: [.init(role: "user", content: "go")],
            consent: { _ in
                await loop.invalidate()
                return true
            }
        )
        for try await event in stream {
            events.append(event)
        }

        XCTAssertEqual(
            events.last,
            .interrupted(
                "The MCP server changed. Retry the request to use its current configuration."
            )
        )
        XCTAssertEqual(recorder.count("tools/call"), 0)
    }

    func testNinthToolRequestIsNotExecuted() async throws {
        let recorder = MCPRequestLog()
        LoopMCPMockURLProtocol.handler = { request in
            let body = loopMCPBody(request).flatMap {
                try? JSONDecoder.nui.decode(JSONValue.self, from: $0)
            }
            let method = body?["method"]?.stringValue
            let id = body?["id"]?.intValue ?? 0
            recorder.record(method: method, body: body)
            if method == "initialize" {
                return (
                    loopMCPResponse(request),
                    Data(#"{"jsonrpc":"2.0","id":\#(id),"result":{"protocolVersion":"2025-03-26"}}"#.utf8)
                )
            }
            if method == "notifications/initialized" {
                return (loopMCPResponse(request, status: 202), Data())
            }
            if method == "tools/list" {
                return (
                    loopMCPResponse(request),
                    Data(#"{"jsonrpc":"2.0","id":\#(id),"result":{"tools":[{"name":"tick"}]}}"#.utf8)
                )
            }
            return (
                loopMCPResponse(request),
                Data(#"{"jsonrpc":"2.0","id":\#(id),"result":{"content":[{"type":"text","text":"tick"}]}}"#.utf8)
            )
        }

        let loop = DirectMCPToolLoop(
            servers: [
                MCPServerDefinition(id: "s", name: "S", url: "https://mcp.test/mcp"),
            ],
            mcpSession: loopMCPSession()
        )
        try await loop.refreshInventory()
        let toolDefinitions = await loop.toolDefinitions
        let name = try XCTUnwrap(toolDefinitions.first?.name)
        let provider = ScriptedToolProvider(
            rounds: [
                [.toolCalls([DirectToolCall(id: "c", name: name, arguments: .object([:]))])],
            ]
        )

        var events: [DirectMCPLoopEvent] = []
        let stream = await loop.run(
            provider: provider,
            model: "m",
            messages: [.init(role: "user", content: "go")],
            consent: { _ in true }
        )
        for try await event in stream {
            events.append(event)
        }

        XCTAssertEqual(
            events.last,
            .interrupted("The MCP tool continuation limit was reached.")
        )
        XCTAssertEqual(recorder.count("tools/call"), 8)
        XCTAssertEqual(provider.roundCount, 9)
    }
}

// MARK: - Scripted provider

private final class ScriptedToolProvider: DirectToolRoundProvider, @unchecked Sendable {
    private let rounds: [[DirectToolRoundEvent]]
    private let lock = NSLock()
    private var calls = 0
    private var recorded: [[DirectToolMessage]] = []

    init(rounds: [[DirectToolRoundEvent]]) {
        self.rounds = rounds
    }

    var roundCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    var recordedRounds: [[DirectToolMessage]] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func streamToolRound(
        model: String,
        messages: [DirectToolMessage],
        tools: [DirectToolDefinition],
        reasoningEffort: String?
    ) -> AsyncThrowingStream<DirectToolRoundEvent, Error> {
        lock.lock()
        let index = calls
        calls += 1
        recorded.append(messages)
        lock.unlock()
        let events = rounds[min(index, rounds.count - 1)]
        return AsyncThrowingStream { continuation in
            for event in events { continuation.yield(event) }
            continuation.finish()
        }
    }
}

// MARK: - MCP mock

private func loopMCPSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [LoopMCPMockURLProtocol.self]
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    return URLSession(configuration: configuration)
}

private func loopMCPResponse(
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

private func loopMCPBody(_ request: URLRequest) -> Data? {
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

private final class MCPRequestLog: @unchecked Sendable {
    private let lock = NSLock()
    private var methods: [String] = []
    private var storedCallArguments: JSONValue?

    func record(method: String?, body: JSONValue?) {
        lock.lock()
        if let method { methods.append(method) }
        if method == "tools/call" {
            storedCallArguments = body?["params"]?["arguments"]
        }
        lock.unlock()
    }

    func count(_ method: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return methods.filter { $0 == method }.count
    }

    var callArguments: JSONValue? {
        lock.lock()
        defer { lock.unlock() }
        return storedCallArguments
    }
}

private final class LoopMCPMockURLProtocol: URLProtocol, @unchecked Sendable {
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
