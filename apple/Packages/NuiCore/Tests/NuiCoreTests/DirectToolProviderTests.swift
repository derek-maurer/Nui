import Foundation
@testable import NuiCore
import XCTest

final class DirectToolProviderTests: XCTestCase {
    override func tearDown() {
        ToolRoundMockURLProtocol.handler = nil
        super.tearDown()
    }

    func testOpenAIToolCallAccumulationAndContinuationMessages() async throws {
        let capture = ToolRoundCapture()
        ToolRoundMockURLProtocol.handler = { request in
            capture.body = toolRoundBody(request)
            return (
                toolRoundResponse(request),
                Data(
                    """
                    data: {"choices":[{"delta":{"content":"Hi"}}]}

                    data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","function":{"name":"get_weather","arguments":"{\\"city\\":"}}]}}]}

                    data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\\"Paris\\"}"}}]}}]}

                    data: {"choices":[{"finish_reason":"tool_calls","delta":{}}]}

                    data: [DONE]

                    """.utf8
                )
            )
        }
        let client = try OpenAICompatibleClient(
            baseURL: "https://api.test/v1",
            kind: .openAI,
            token: "k",
            session: toolRoundSession()
        )

        var events: [DirectToolRoundEvent] = []
        for try await event in client.streamToolRound(
            model: "gpt",
            messages: [
                .init(role: "user", content: "Weather?"),
                .assistant(
                    content: "",
                    toolCalls: [
                        DirectToolCall(
                            id: "call_1",
                            name: "get_weather",
                            arguments: .object([:])
                        ),
                    ]
                ),
                .tool(callID: "call_1", name: "get_weather", content: "{}"),
            ],
            tools: [
                DirectToolDefinition(
                    name: "get_weather",
                    description: "Weather",
                    parameters: .object(["type": .string("object")])
                ),
            ],
            reasoningEffort: nil
        ) {
            events.append(event)
        }

        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events.first, .text("Hi"))
        guard case .toolCalls(let calls)? = events.last else {
            return XCTFail("Expected tool calls, got \(events)")
        }
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].id, "call_1")
        XCTAssertEqual(calls[0].name, "get_weather")
        XCTAssertEqual(calls[0].arguments["city"]?.stringValue, "Paris")

        let body = try XCTUnwrap(
            capture.body.flatMap {
                try? JSONDecoder.nui.decode(JSONValue.self, from: $0)
            }
        )
        XCTAssertEqual(body["tools"]?.arrayValue?.first?["type"]?.stringValue, "function")
        let messages = try XCTUnwrap(body["messages"]?.arrayValue)
        XCTAssertEqual(messages[1]["tool_calls"]?.arrayValue?.first?["id"]?.stringValue, "call_1")
        XCTAssertEqual(messages[1]["tool_calls"]?.arrayValue?.first?["function"]?["arguments"]?.stringValue, "{}")
        XCTAssertEqual(messages[2]["role"]?.stringValue, "tool")
        XCTAssertEqual(messages[2]["tool_call_id"]?.stringValue, "call_1")
    }

    func testOpenAIStopCompletesWithoutToolCalls() async throws {
        ToolRoundMockURLProtocol.handler = { request in
            (
                toolRoundResponse(request),
                Data(
                    """
                    data: {"choices":[{"delta":{"content":"Hello"}}]}

                    data: {"choices":[{"delta":{},"finish_reason":"stop"}]}

                    """.utf8
                )
            )
        }
        let client = try OpenAICompatibleClient(
            baseURL: "https://api.test/v1",
            kind: .openAI,
            token: "k",
            session: toolRoundSession()
        )
        var events: [DirectToolRoundEvent] = []
        for try await event in client.streamToolRound(
            model: "gpt",
            messages: [.init(role: "user", content: "Hi")],
            tools: [],
            reasoningEffort: nil
        ) {
            events.append(event)
        }
        XCTAssertEqual(events, [.text("Hello"), .completed])
    }

    func testOllamaToolCallsObjectAndStringArguments() async throws {
        let capture = ToolRoundCapture()
        ToolRoundMockURLProtocol.handler = { request in
            capture.body = toolRoundBody(request)
            return (
                toolRoundResponse(request),
                Data(
                    """
                    {"message":{"content":"Hi","tool_calls":[{"function":{"name":"read","arguments":{"path":"/a"}}},{"function":{"name":"write","arguments":"{\\"path\\":\\"/b\\"}"}}]},"done":false}
                    {"message":{"content":""},"done":true}

                    """.utf8
                )
            )
        }
        let client = try OllamaClient(
            baseURL: "https://ollama.test",
            session: toolRoundSession()
        )
        var events: [DirectToolRoundEvent] = []
        for try await event in client.streamToolRound(
            model: "llama",
            messages: [
                .init(role: "user", content: "Files"),
                .tool(callID: "call_1", name: "read", content: "{}"),
            ],
            tools: [
                DirectToolDefinition(
                    name: "read",
                    description: "Read",
                    parameters: .object([:])
                ),
            ],
            reasoningEffort: nil
        ) {
            events.append(event)
        }

        XCTAssertEqual(events.first, .text("Hi"))
        guard case .toolCalls(let calls)? = events.dropLast().last else {
            return XCTFail("Expected tool calls, got \(events)")
        }
        XCTAssertEqual(calls.map(\.name), ["read", "write"])
        XCTAssertEqual(calls[0].arguments["path"]?.stringValue, "/a")
        XCTAssertEqual(calls[1].arguments["path"]?.stringValue, "/b")
        XCTAssertEqual(events.last, .completed)

        let body = try XCTUnwrap(
            capture.body.flatMap {
                try? JSONDecoder.nui.decode(JSONValue.self, from: $0)
            }
        )
        let messages = try XCTUnwrap(body["messages"]?.arrayValue)
        XCTAssertEqual(messages[1]["role"]?.stringValue, "tool")
        XCTAssertEqual(messages[1]["tool_name"]?.stringValue, "read")
        XCTAssertEqual(body["tools"]?.arrayValue?.first?["type"]?.stringValue, "function")
    }

    func testOllamaToolCallArgumentsRemainStringWhenInvalidJSON() async throws {
        ToolRoundMockURLProtocol.handler = { request in
            (
                toolRoundResponse(request),
                Data(
                    """
                    {"message":{"tool_calls":[{"function":{"name":"read","arguments":"not-json"}}]},"done":true}

                    """.utf8
                )
            )
        }
        let client = try OllamaClient(
            baseURL: "https://ollama.test",
            session: toolRoundSession()
        )
        var events: [DirectToolRoundEvent] = []
        for try await event in client.streamToolRound(
            model: "llama",
            messages: [],
            tools: [],
            reasoningEffort: nil
        ) {
            events.append(event)
        }
        guard case .toolCalls(let calls)? = events.first else {
            return XCTFail("Expected tool calls, got \(events)")
        }
        XCTAssertEqual(calls.first?.arguments.stringValue, "not-json")
    }
}

private func toolRoundSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [ToolRoundMockURLProtocol.self]
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    return URLSession(configuration: configuration)
}

private func toolRoundResponse(_ request: URLRequest) -> HTTPURLResponse {
    HTTPURLResponse(
        url: request.url!,
        statusCode: 200,
        httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": "text/event-stream"]
    )!
}

private func toolRoundBody(_ request: URLRequest) -> Data? {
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

private final class ToolRoundCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Data?

    var body: Data? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            stored = newValue
            lock.unlock()
        }
    }
}

private final class ToolRoundMockURLProtocol: URLProtocol, @unchecked Sendable {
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
