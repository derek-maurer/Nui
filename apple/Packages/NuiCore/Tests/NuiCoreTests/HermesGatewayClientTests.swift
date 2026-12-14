import Foundation
@testable import NuiCore
import XCTest

final class HermesGatewayClientTests: XCTestCase {
    override func tearDown() {
        GatewayMockURLProtocol.handler = nil
        super.tearDown()
    }

    func testStatusContractAndTicketConnection() async throws {
        let requests = GatewayRequestBox()
        GatewayMockURLProtocol.handler = { request in
            requests.record(request)
            switch request.url?.path {
            case "/api/status":
                return (
                    gatewayResponse(request),
                    Data(#"{"desktop_contract":2,"auth_required":true,"bot_mode_protocol":true}"#.utf8)
                )
            case "/api/auth/ws-ticket":
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
                return (gatewayResponse(request), Data(#"{"ticket":"ticket-1"}"#.utf8))
            default:
                return (gatewayResponse(request, status: 404), Data())
            }
        }
        let box = GatewayTransportBox()
        let client = try HermesGatewayClient(
            baseURL: "https://gateway.test",
            token: "tok",
            session: gatewaySession(),
            transportFactory: { box.make() }
        )

        let status = try await client.connect()
        XCTAssertEqual(status.desktopContract, 2)
        XCTAssertTrue(status.authRequired)
        XCTAssertTrue(status.botModeProtocol)
        let supportsAttachments = await client.supportsAttachments
        XCTAssertTrue(supportsAttachments)

        let transport = box.transports[0]
        let url = try XCTUnwrap(transport.connectURLs.first)
        XCTAssertEqual(url.scheme, "wss")
        XCTAssertEqual(url.path, "/api/ws")
        XCTAssertTrue(url.absoluteString.contains("ticket=ticket-1"))

        let runtime = try await client.createSession(title: "One", model: "hermes")
        XCTAssertEqual(runtime, "runtime-1")
        try await client.submitPrompt(runtimeID: runtime, text: "Hello")
        try await client.interrupt(runtimeID: runtime)

        let methods = transport.methods
        XCTAssertEqual(
            methods,
            ["session.create", "prompt.submit", "session.interrupt"]
        )
        XCTAssertEqual(
            transport.params(for: "session.create")?["source"]?.stringValue,
            "opennative"
        )
        XCTAssertEqual(
            transport.params(for: "session.create")?["close_on_disconnect"]?.boolValue,
            false
        )
        XCTAssertEqual(
            transport.params(for: "prompt.submit")?["text"]?.stringValue,
            "Hello"
        )
    }

    func testLegacyTokenModeUsesQueryAndRESTHeader() async throws {
        let requests = GatewayRequestBox()
        GatewayMockURLProtocol.handler = { request in
            requests.record(request)
            switch request.url?.path {
            case "/api/status":
                return (gatewayResponse(request), Data(#"{"desktop_contract":1}"#.utf8))
            case "/api/cron/jobs":
                return (
                    gatewayResponse(request),
                    Data(#"{"jobs":[{"id":"j-1","name":"Daily","schedule":"0 9 * * *"}]}"#.utf8)
                )
            default:
                return (gatewayResponse(request, status: 404), Data())
            }
        }
        let box = GatewayTransportBox()
        let client = try HermesGatewayClient(
            baseURL: "https://gateway.test",
            token: "legacy-token",
            session: gatewaySession(),
            transportFactory: { box.make() }
        )

        _ = try await client.connect()
        let url = try XCTUnwrap(box.transports[0].connectURLs.first)
        XCTAssertTrue(url.absoluteString.contains("token=legacy-token"))
        XCTAssertFalse(url.absoluteString.contains("ticket="))

        let jobs = try await client.listJobs()
        XCTAssertEqual(jobs.map(\.id), ["j-1"])
        XCTAssertEqual(
            requests.header("X-Hermes-Session-Token", for: "/api/cron/jobs"),
            "legacy-token"
        )
        XCTAssertNil(
            requests.header("Authorization", for: "/api/cron/jobs"),
            "Legacy mode must not send a bearer token."
        )

        do {
            _ = try await client.attachImage(runtimeID: "runtime-1", base64: "AA==")
            XCTFail("Contract 1 must reject attachments.")
        } catch let error as NuiError {
            guard case .unsupported = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testMCPFallbackOnMethodNotFoundAndJobRESTShapes() async throws {
        let requests = GatewayRequestBox()
        GatewayMockURLProtocol.handler = { request in
            requests.record(request)
            switch request.url?.path {
            case "/api/status":
                return (gatewayResponse(request), Data(#"{"desktop_contract":2}"#.utf8))
            case "/api/mcp/servers":
                return (
                    gatewayResponse(request),
                    Data(#"{"servers":[{"name":"files"}]}"#.utf8)
                )
            case "/api/cron/jobs":
                return (
                    gatewayResponse(request),
                    Data(#"{"job":{"id":"j-2","name":"New"}}"#.utf8)
                )
            case "/api/cron/jobs/j-2":
                return (
                    gatewayResponse(request),
                    Data(#"{"job":{"id":"j-2","name":"Updated"}}"#.utf8)
                )
            default:
                return (gatewayResponse(request, status: 404), Data())
            }
        }
        let box = GatewayTransportBox(
            responder: { method, id in
                if method.hasPrefix("mcp.servers.") {
                    return [
                        #"{"jsonrpc":"2.0","id":"\#(id)","error":{"code":-32601,"message":"method not found"}}"#,
                    ]
                }
                return [#"{"jsonrpc":"2.0","id":"\#(id)","result":{}}"#]
            }
        )
        let client = try HermesGatewayClient(
            baseURL: "https://gateway.test",
            token: "t",
            profile: "desk",
            session: gatewaySession(),
            transportFactory: { box.make() }
        )
        _ = try await client.connect()

        let servers = try await client.listMCP()
        XCTAssertEqual(servers["servers"]?.arrayValue?.first?["name"]?.stringValue, "files")
        XCTAssertTrue(
            requests.paths.contains { $0 == "/api/mcp/servers" },
            requests.paths.joined(separator: "\n")
        )
        XCTAssertEqual(
            requests.query("profile", for: "/api/mcp/servers"),
            "desk"
        )

        let created = try await client.createJob(
            name: "New",
            prompt: "Run",
            schedule: "0 9 * * *"
        )
        XCTAssertEqual(created.id, "j-2")
        XCTAssertTrue(
            requests.body(for: "/api/cron/jobs")?.contains(#""deliver":"local""#) == true
        )

        _ = try await client.updateJob(id: "j-2", changes: ["name": .string("Updated")])
        XCTAssertTrue(
            requests.body(for: "/api/cron/jobs/j-2")?
                .contains(#""updates":{"name":"Updated"}"#) == true
        )
        XCTAssertTrue(
            requests.paths.contains { $0.hasSuffix("/api/cron/jobs/j-2") }
        )
    }

    func testReconnectResumesWithoutResubmittingPrompt() async throws {
        let ticketCounter = GatewayCounter()
        GatewayMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/status":
                return (
                    gatewayResponse(request),
                    Data(#"{"desktop_contract":2,"auth_required":true}"#.utf8)
                )
            case "/api/auth/ws-ticket":
                let ticket = ticketCounter.next()
                return (
                    gatewayResponse(request),
                    Data(#"{"ticket":"ticket-\#(ticket)"}"#.utf8)
                )
            default:
                return (gatewayResponse(request, status: 404), Data())
            }
        }
        let box = GatewayTransportBox()
        let client = try HermesGatewayClient(
            baseURL: "https://gateway.test",
            token: "tok",
            session: gatewaySession(),
            transportFactory: { box.make() }
        )

        _ = try await client.connect()
        let runtime = try await client.createSession()
        XCTAssertEqual(runtime, "runtime-1")
        let resumed = try await client.resumeSession(storedID: "stored-1")
        XCTAssertEqual(resumed, "runtime-1")
        try await client.submitPrompt(runtimeID: runtime, text: "Only once")

        try await client.reconnectAndResume()

        XCTAssertEqual(box.transports.count, 2)
        XCTAssertEqual(
            box.transports[0].methods.filter { $0 == "prompt.submit" }.count,
            1
        )
        XCTAssertEqual(
            box.transports[1].methods.filter { $0 == "prompt.submit" }.count,
            0
        )
        XCTAssertTrue(box.transports[1].methods.contains("session.resume"))
        let resumedRuntime = await client.runtimeID(forStored: "stored-1")
        XCTAssertEqual(resumedRuntime, "runtime-1")
        XCTAssertTrue(
            box.transports[1].connectURLs[0].absoluteString.contains("ticket=ticket-2")
        )
    }

    func testBotsParseProfiles() async throws {
        GatewayMockURLProtocol.handler = { request in
            (gatewayResponse(request), Data(#"{"desktop_contract":2}"#.utf8))
        }
        let box = GatewayTransportBox(responder: { method, id in
            guard method == "profiles.list" else { return [] }
            return [
                #"{"jsonrpc":"2.0","id":"\#(id)","result":{"profiles":[{"name":"bot-1","display_name":"Bot One"},{"id":"bot-2"}]}}"#,
            ]
        })
        let client = try HermesGatewayClient(
            baseURL: "https://gateway.test",
            token: "tok",
            session: gatewaySession(),
            transportFactory: { box.make() }
        )
        _ = try await client.connect()
        let bots = try await client.listBots()
        XCTAssertEqual(bots.count, 2)
        XCTAssertEqual(bots[0].name, "bot-1")
        XCTAssertEqual(bots[0].displayName, "Bot One")
        XCTAssertEqual(bots[1].name, "bot-2")
        XCTAssertEqual(bots[1].displayName, "bot-2")
    }

    func testResumeStoresRouteAndPendingMetadata() async throws {
        GatewayMockURLProtocol.handler = { request in
            (gatewayResponse(request), Data(#"{"desktop_contract":2}"#.utf8))
        }
        let box = GatewayTransportBox(responder: { method, id in
            switch method {
            case "session.resume":
                return [
                    #"{"jsonrpc":"2.0","id":"\#(id)","result":{"session_id":"runtime-9","pending_approval":{"id":"req-1","prompt":"Run?","choices":["once","deny"]}}}"#,
                ]
            case "approval.respond":
                return [#"{"jsonrpc":"2.0","id":"\#(id)","result":{}}"#]
            default:
                return []
            }
        })
        let client = try HermesGatewayClient(
            baseURL: "https://gateway.test",
            token: "tok",
            session: gatewaySession(),
            transportFactory: { box.make() }
        )
        _ = try await client.connect()
        let runtime = try await client.resumeSession(storedID: "stored-1")
        XCTAssertEqual(runtime, "runtime-9")
        let metadata = await client.pendingMetadata
        XCTAssertEqual(metadata.runtimeID(forStored: "stored-1"), "runtime-9")
        XCTAssertEqual(metadata.pending.count, 1)
        XCTAssertEqual(metadata.pending.first?.id, "req-1")
        XCTAssertEqual(metadata.pending.first?.kind, .approval)

        try await client.respondApproval(
            runtimeID: "runtime-9",
            requestID: "req-1",
            approve: true
        )
        let after = await client.pendingMetadata
        XCTAssertTrue(after.pending.isEmpty)

        let data = try await client.metadataData()
        let restored = GatewayPendingMetadata.decode(data)
        XCTAssertEqual(restored.runtimeID(forStored: "stored-1"), "runtime-9")
    }

    func testJSONRPCErrorPropagatesForNonFallbackMethods() async throws {
        GatewayMockURLProtocol.handler = { request in
            if request.url?.path == "/api/status" {
                return (gatewayResponse(request), Data(#"{"desktop_contract":2}"#.utf8))
            }
            return (gatewayResponse(request, status: 404), Data())
        }
        let box = GatewayTransportBox(
            responder: { _, id in
                [
                    #"{"jsonrpc":"2.0","id":"\#(id)","error":{"code":-32000,"message":"boom"}}"#,
                ]
            }
        )
        let client = try HermesGatewayClient(
            baseURL: "https://gateway.test",
            token: "t",
            session: gatewaySession(),
            transportFactory: { box.make() }
        )
        _ = try await client.connect()

        do {
            _ = try await client.listSkills()
            XCTFail("Expected the RPC error.")
        } catch let error as NuiError {
            guard case .remote(let message, let code) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(message, "boom")
            XCTAssertEqual(code, -32000)
        }
    }

    func testDirectChatAdapterStreamsGatewayEvents() async throws {
        GatewayMockURLProtocol.handler = { request in
            if request.url?.path == "/api/status" {
                return (
                    gatewayResponse(request),
                    Data(#"{"desktop_contract":2}"#.utf8)
                )
            }
            return (gatewayResponse(request, status: 404), Data())
        }
        let box = GatewayTransportBox(responder: { method, id in
            if method == "session.create" {
                return [
                    #"{"jsonrpc":"2.0","id":"\#(id)","result":{"session_id":"runtime-1"}}"#,
                ]
            }
            if method == "prompt.submit" {
                return [
                    #"{"jsonrpc":"2.0","id":"\#(id)","result":{}}"#,
                    #"{"jsonrpc":"2.0","method":"event","params":{"type":"message.delta","session_id":"runtime-1","payload":{"delta":"Hello "}}}"#,
                    #"{"jsonrpc":"2.0","method":"event","params":{"type":"reasoning.delta","session_id":"runtime-1","payload":{"delta":"Think"}}}"#,
                    #"{"jsonrpc":"2.0","method":"event","params":{"type":"message.complete","session_id":"runtime-1","payload":{"content":"world"}}}"#,
                ]
            }
            return [#"{"jsonrpc":"2.0","id":"\#(id)","result":{}}"#]
        })
        let gateway = try HermesGatewayClient(
            baseURL: "https://gateway.test",
            token: "t",
            session: gatewaySession(),
            transportFactory: { box.make() }
        )
        let adapter = HermesGatewayDirectChatAdapter(client: gateway)

        var events: [ChatStreamEvent] = []
        for try await event in adapter.streamChat(
            model: "hermes",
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
        XCTAssertEqual(events, [.text("Hello "), .reasoning("Think"), .text("world"), .done])
        XCTAssertEqual(
            box.transports[0].methods,
            ["session.create", "prompt.submit", "session.close"]
        )
    }

    func testStatusParsingDefaultsAndContractVersion() {
        XCTAssertEqual(HermesGatewayStatus(raw: .object([:])).desktopContract, 1)
        XCTAssertFalse(HermesGatewayStatus(raw: .object([:])).supportsAttachments)
        let v2 = HermesGatewayStatus(
            raw: .object(["desktop_contract": .number(2), "auth_required": .bool(true)])
        )
        XCTAssertEqual(v2.desktopContract, 2)
        XCTAssertTrue(v2.supportsAttachments)
        XCTAssertTrue(v2.authRequired)
    }
}

// MARK: - Fake transport

private final class HermesFakeTransport: HermesGatewayTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncThrowingStream<String, Error>.Continuation?
    private var buffer: [String] = []
    private var _connectURLs: [URL] = []
    private var _sent: [String] = []
    private let responder: (@Sendable (String, String) -> [String])?

    init(responder: (@Sendable (String, String) -> [String])? = nil) {
        self.responder = responder
    }

    var connectURLs: [URL] { withLock { _connectURLs } }
    var sent: [String] { withLock { _sent } }

    var methods: [String] {
        sent.compactMap { text in
            guard let data = text.data(using: .utf8),
                  let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data)
            else { return nil }
            return root["method"]?.stringValue
        }
    }

    func params(for method: String) -> JSONValue? {
        for text in sent {
            guard let data = text.data(using: .utf8),
                  let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data),
                  root["method"]?.stringValue == method
            else { continue }
            return root["params"]
        }
        return nil
    }

    func connect(url: URL, headers: [String: String]) async throws {
        withLock { _connectURLs.append(url) }
        emit(#"{"jsonrpc":"2.0","method":"gateway.ready","params":{}}"#)
        _ = headers
    }

    func send(_ text: String) async throws {
        withLock { _sent.append(text) }
        guard let data = text.data(using: .utf8),
              let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data),
              let method = root["method"]?.stringValue,
              let id = root["id"]?.stringValue
        else { return }
        let frames = responder?(method, id) ?? defaultFrames(method: method, id: id)
        for frame in frames {
            emit(frame)
        }
    }

    func receive() -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let buffered: [String] = withLock {
                self.continuation = continuation
                let values = buffer
                buffer.removeAll()
                return values
            }
            for value in buffered {
                continuation.yield(value)
            }
            continuation.onTermination = { [weak self] _ in
                self?.clearContinuation()
            }
        }
    }

    func close() async {}

    private func defaultFrames(method: String, id: String) -> [String] {
        if method == "session.create" || method == "session.resume"
            || method == "session.branch" {
            return [
                #"{"jsonrpc":"2.0","id":"\#(id)","result":{"session_id":"runtime-1"}}"#,
            ]
        }
        return [
            #"{"jsonrpc":"2.0","id":"\#(id)","result":{}}"#,
        ]
    }

    private func clearContinuation() {
        withLock { continuation = nil }
    }

    private func emit(_ text: String) {
        let target = withLock { () -> AsyncThrowingStream<String, Error>.Continuation? in
            if let active = continuation {
                return active
            }
            buffer.append(text)
            return nil
        }
        target?.yield(text)
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

private final class GatewayTransportBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [HermesFakeTransport] = []
    private let responder: (@Sendable (String, String) -> [String])?

    init(responder: (@Sendable (String, String) -> [String])? = nil) {
        self.responder = responder
    }

    var transports: [HermesFakeTransport] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func make() -> HermesGatewayTransport {
        let transport = HermesFakeTransport(responder: responder)
        lock.lock()
        storage.append(transport)
        lock.unlock()
        return transport
    }
}

// MARK: - REST mock

private func gatewaySession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [GatewayMockURLProtocol.self]
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    return URLSession(configuration: configuration)
}

private func gatewayResponse(_ request: URLRequest, status: Int = 200) -> HTTPURLResponse {
    HTTPURLResponse(
        url: request.url!,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": "application/json"]
    )!
}

private final class GatewayCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}

private final class GatewayRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var records: [(path: String, query: String?, headers: [String: String], body: String?)] = []

    var paths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return records.map(\.path)
    }

    func record(_ request: URLRequest) {
        let path = request.url?.path ?? ""
        let query = request.url?.query
        let headers = request.allHTTPHeaderFields ?? [:]
        let body = gatewayBody(request).map { String(decoding: $0, as: UTF8.self) }
        lock.lock()
        records.append((path, query, headers, body))
        lock.unlock()
    }

    func header(_ name: String, for path: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return records.first { $0.path == path }?.headers[name]
    }

    func body(for path: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return records.first { $0.path == path }?.body
    }

    func query(_ name: String, for path: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let query = records.first(where: { $0.path == path })?.query else {
            return nil
        }
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.first == Substring(name) {
                return parts.count > 1 ? String(parts[1]) : ""
            }
        }
        return nil
    }
}

private func gatewayBody(_ request: URLRequest) -> Data? {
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

private final class GatewayMockURLProtocol: URLProtocol, @unchecked Sendable {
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
