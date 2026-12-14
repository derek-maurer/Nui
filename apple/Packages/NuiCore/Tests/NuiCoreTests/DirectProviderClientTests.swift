import Foundation
@testable import NuiCore
import XCTest

final class DirectProviderClientTests: XCTestCase {
    override func tearDown() {
        DirectMockURLProtocol.handler = nil
        super.tearDown()
    }

    func testOpenAICompatibleModelsAndSSEStreaming() async throws {
        DirectMockURLProtocol.handler = { request in
            if request.url?.path == "/models" {
                XCTAssertEqual(request.value(forHTTPHeaderField: "api-key"), "secret")
                return (
                    response(request, status: 200),
                    Data(#"{"data":[{"id":"gpt-test","name":"GPT Test","owned_by":"openai"}]}"#.utf8)
                )
            }
            if request.url?.path == "/chat/completions" {
                XCTAssertNotNil(request.url?.query?.contains("api-version=2026-01-01"))
                return (
                    response(request, status: 200),
                    Data(
                        """
                        data: {"choices":[{"delta":{"reasoning_content":"Think "}}]}

                        data: {"choices":[{"delta":{"content":"Hello"}}]}

                        data: [DONE]

                        """.utf8
                    )
                )
            }
            return (response(request, status: 404), Data())
        }

        let client = try OpenAICompatibleClient(
            baseURL: "https://provider.test",
            kind: .openAI,
            token: "secret",
            authMode: "api-key-header",
            apiVersion: "2026-01-01",
            session: session()
        )
        let models = try await client.listModels()
        XCTAssertEqual(models.map(\.id), ["gpt-test"])

        var events: [ChatStreamEvent] = []
        for try await event in client.streamChat(
            model: "gpt-test",
            messages: [
                ChatMessage(
                    id: "u1",
                    role: "user",
                    content: "Hi",
                    parentID: nil,
                    timestamp: 0,
                    model: nil,
                    done: true,
                    raw: [:]
                ),
            ],
            reasoningEffort: nil
        ) {
            events.append(event)
        }
        XCTAssertEqual(events, [.reasoning("Think "), .text("Hello"), .done])
    }

    func testOllamaTagsAndNDJSONStreaming() async throws {
        DirectMockURLProtocol.handler = { request in
            if request.url?.path == "/api/tags" {
                return (
                    response(request, status: 200),
                    Data(#"{"models":[{"name":"llama-test:latest","model":"llama-test:latest"}]}"#.utf8)
                )
            }
            if request.url?.path == "/api/chat" {
                return (
                    response(request, status: 200),
                    Data(
                        """
                        {"message":{"thinking":"Plan"},"done":false}
                        {"message":{"content":"Hello"},"done":false}
                        {"message":{"content":" world"},"done":true}

                        """.utf8
                    )
                )
            }
            return (response(request, status: 404), Data())
        }

        let client = try OllamaClient(
            baseURL: "https://ollama.test/api",
            session: session()
        )
        let models = try await client.listModels()
        XCTAssertEqual(models.map(\.id), ["llama-test:latest"])

        var events: [ChatStreamEvent] = []
        for try await event in client.streamChat(
            model: "llama-test:latest",
            messages: [],
            reasoningEffort: nil
        ) {
            events.append(event)
        }
        XCTAssertEqual(
            events,
            [.reasoning("Plan"), .text("Hello"), .text(" world"), .done]
        )
    }
}

private func session() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [DirectMockURLProtocol.self]
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    return URLSession(configuration: configuration)
}

private func response(_ request: URLRequest, status: Int) -> HTTPURLResponse {
    HTTPURLResponse(
        url: request.url!,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": "application/json"]
    )!
}

private final class DirectMockURLProtocol: URLProtocol, @unchecked Sendable {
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
