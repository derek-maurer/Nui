import Foundation
@testable import NuiCore
import XCTest

final class BackendAdministrationTests: XCTestCase {
    override func tearDown() {
        AdminMockURLProtocol.handler = nil
        super.tearDown()
    }

    func testAdministrationCapabilitiesFollowRoleAndBackend() {
        let admin = UserInfo(id: "1", email: "a@b.c", name: "Admin", role: "admin")
        let user = UserInfo(id: "2", email: "u@b.c", name: "User", role: "user")

        XCTAssertTrue(
            AdministrationCapabilities.resolve(kind: .openWebUI, user: admin).tools
        )
        XCTAssertTrue(
            AdministrationCapabilities.resolve(kind: .openWebUI, user: admin).mcpOAuth
        )
        XCTAssertFalse(
            AdministrationCapabilities.resolve(kind: .openWebUI, user: user).hasAny
        )
        XCTAssertFalse(
            AdministrationCapabilities.resolve(kind: .openAI).hasAny
        )
        XCTAssertTrue(
            AdministrationCapabilities.resolve(kind: .ollama).ollamaModels
        )
        XCTAssertTrue(
            AdministrationCapabilities.resolve(kind: .hermes).jobs
        )
        XCTAssertTrue(
            AdministrationCapabilities.resolve(kind: .hermesDesktop).bots
        )
        XCTAssertTrue(
            AdministrationCapabilities.resolve(kind: .hermesDesktop).mcpServers
        )
    }

    func testServerConfigurationReadsFeatureAndRealtimeFlags() {
        let raw: JSONValue = .object([
            "features": .object([
                "enable_web_search": .bool(false),
                "enable_notes": .bool(true),
                "enable_automations": .bool(true),
                "enable_tool_permissions": .bool(true),
            ]),
            "audio": .object(["realtime": .object(["enabled": .bool(true)])]),
            "unknown": .string("preserved"),
        ])
        let configuration = ServerConfiguration(raw: raw)
        XCTAssertEqual(configuration.features.enableWebSearch, false)
        XCTAssertEqual(configuration.features.enableNotes, true)
        XCTAssertEqual(configuration.features.enableAutomations, true)
        XCTAssertEqual(configuration.features.enableToolPermissions, true)
        XCTAssertTrue(configuration.audio.realtimeEnabled)
        XCTAssertEqual(configuration.raw["unknown"]?.stringValue, "preserved")
    }

    func testOpenWebUIConfigurationToolsAndHostedOAuthRemoval() async throws {
        let paths = AdminPathBox()
        AdminMockURLProtocol.handler = { request in
            paths.values.append(request.url?.absoluteString ?? "")
            let path = request.url?.path ?? ""
            if path.hasSuffix("/api/config") {
                return (response(request), Data(#"{"features":{"enable_notes":true}}"#.utf8))
            }
            if path.contains("/api/v1/tools") {
                return (
                    response(request),
                    Data(#"{"data":[{"id":"mcp:server-1","name":"Files","authenticated":false,"meta":{"description":"Browse files"}}]}"#.utf8)
                )
            }
            if path.contains("/api/v1/auths/oauth/sessions/") {
                return (response(request, status: 204), Data())
            }
            return (response(request, status: 404), Data())
        }
        let client = try OpenWebUIClient(
            baseURL: "https://webui.test",
            token: "token-1",
            session: adminSession()
        )

        let configuration = try await client.configuration()
        XCTAssertEqual(configuration.features.enableNotes, true)

        let tools = try await client.listTools()
        XCTAssertEqual(tools.map(\.id), ["mcp:server-1"])
        XCTAssertFalse(tools[0].authenticated)
        XCTAssertEqual(tools[0].toolDescription, "Browse files")

        try await client.removeHostedMCPOAuth(serverID: "server-1")
        XCTAssertTrue(
            paths.values.contains { $0.contains("oauth/sessions/mcp%3Aserver-1") },
            paths.values.joined(separator: "\n")
        )
    }

    func testCompletionCarriesToolIDs() async throws {
        let bodies = AdminPathBox()
        AdminMockURLProtocol.handler = { request in
            if let body = bodyData(request) {
                bodies.values.append(String(decoding: body, as: UTF8.self))
            }
            return (response(request), Data("data: [DONE]\n\n".utf8))
        }
        let client = try OpenWebUIClient(
            baseURL: "https://webui.test",
            token: "token-1",
            session: adminSession()
        )
        let message = ChatMessage(
            id: "user-1",
            role: "user",
            content: "Hello",
            parentID: nil,
            timestamp: 0,
            model: nil,
            done: true,
            raw: [:]
        )

        var sawDone = false
        for try await event in client.streamChat(
            model: "mock-model",
            messages: [message],
            webSearch: true,
            toolIDs: ["web_search", "server:mcp:files"]
        ) {
            if case .done = event { sawDone = true }
        }

        XCTAssertTrue(sawDone)
        XCTAssertTrue(
            bodies.values.contains {
                $0.contains(#""tool_ids":["web_search","server:mcp:files"]"#)
            },
            bodies.values.joined(separator: "\n")
        )
        XCTAssertTrue(bodies.values.contains { $0.contains(#""web_search":true"#) })
    }

    func testOllamaLifecyclePsDeleteAndPullProgress() async throws {
        let paths = AdminPathBox()
        let bodies = AdminPathBox()
        AdminMockURLProtocol.handler = { request in
            paths.values.append(request.url?.path ?? "")
            if let body = bodyData(request) {
                bodies.values.append(String(decoding: body, as: UTF8.self))
            }
            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/api/ps"):
                return (
                    response(request),
                    Data(#"{"models":[{"name":"llama:latest","size":100,"size_vram":50}]}"#.utf8)
                )
            case ("DELETE", "/api/delete"):
                return (response(request, status: 200), Data("{}".utf8))
            case ("POST", "/api/pull"):
                return (
                    response(request),
                    Data(
                        """
                        {"status":"pulling","completed":1,"total":10}
                        {"status":"success","completed":10,"total":10}

                        """.utf8
                    )
                )
            default:
                return (response(request, status: 404), Data())
            }
        }
        let client = try OllamaClient(
            baseURL: "http://127.0.0.1:11434",
            session: adminSession()
        )

        let running = try await client.listRunningModels()
        XCTAssertEqual(running.map(\.id), ["llama:latest"])
        XCTAssertEqual(running[0].vramSize, 50)

        try await client.deleteModel("llama:latest")
        XCTAssertTrue(
            bodies.values.contains { $0.contains(#""model":"llama:latest""#) }
        )

        var progress: [OllamaPullProgress] = []
        for try await update in client.pullModel("llama:latest") {
            progress.append(update)
        }
        XCTAssertEqual(progress.map(\.status), ["pulling", "success"])
        XCTAssertEqual(progress.last?.fraction, 1)
        XCTAssertEqual(paths.values.contains("/api/ps"), true)
    }
}

private func adminSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [AdminMockURLProtocol.self]
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    return URLSession(configuration: configuration)
}

private func response(_ request: URLRequest, status: Int = 200) -> HTTPURLResponse {
    HTTPURLResponse(
        url: request.url!,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": "application/json"]
    )!
}

private func bodyData(_ request: URLRequest) -> Data? {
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

private final class AdminPathBox: @unchecked Sendable {
    var values: [String] = []
}

private final class AdminMockURLProtocol: URLProtocol, @unchecked Sendable {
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
