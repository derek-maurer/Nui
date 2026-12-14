import Foundation
@testable import NuiCore
import XCTest

final class HermesResponsesClientTests: XCTestCase {
    override func tearDown() {
        HermesMockURLProtocol.handler = nil
        super.tearDown()
    }

    func testProbeModelsAndCapabilities() async throws {
        HermesMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/health":
                return (hermesResponse(request), Data(#"{"status":"ok"}"#.utf8))
            case "/v1/models":
                return (
                    hermesResponse(request),
                    Data(#"{"data":[{"id":"hermes-agent","name":"Hermes","owned_by":"hermes"}]}"#.utf8)
                )
            case "/v1/capabilities":
                return (
                    hermesResponse(request),
                    Data(
                        #"{"features":{"responses_streaming":true,"run_approval":true},"jobs":true}"#.utf8
                    )
                )
            default:
                return (hermesResponse(request, status: 404), Data())
            }
        }
        let client = try HermesResponsesClient(
            baseURL: "https://hermes.test/v1/",
            session: hermesSession()
        )

        let probe = await client.probe()
        XCTAssertEqual(probe, HermesProbe(reachable: true, authenticated: true))

        let models = try await client.listModels()
        XCTAssertEqual(models.map(\.id), ["hermes-agent"])

        let capabilities = await client.capabilities()
        XCTAssertTrue(capabilities.attachments)
        XCTAssertTrue(capabilities.runApproval)
        XCTAssertTrue(capabilities.jobs)
        XCTAssertTrue(capabilities.runs)
    }

    func testCapabilitiesFallbackWhenEndpointFails() async throws {
        HermesMockURLProtocol.handler = { request in
            (hermesResponse(request, status: 500), Data())
        }
        let client = try HermesResponsesClient(
            baseURL: "https://hermes.test",
            session: hermesSession()
        )
        let capabilities = await client.capabilities()
        XCTAssertEqual(capabilities, .fallback)
    }

    func testSessionsRunsAndSSEProjection() async throws {
        let paths = HermesPathBox()
        let bodies = HermesPathBox()
        HermesMockURLProtocol.handler = { request in
            paths.values.append("\(request.httpMethod ?? "") \(request.url?.path ?? "")")
            if let body = hermesBody(request) {
                bodies.values.append(String(decoding: body, as: UTF8.self))
            }
            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/v1/runs/run-1/events"):
                return (
                    hermesResponse(request),
                    Data(
                        """
                        data: {"type":"run.started"}

                        data: {"type":"response.output_text.delta","delta":"Hello"}

                        data: {"type":"response.reasoning_text.delta","delta":"Think"}

                        data: {"type":"run.completed"}

                        """.utf8
                    )
                )
            case ("POST", "/v1/runs"):
                return (hermesResponse(request), Data(#"{"run_id":"run-1"}"#.utf8))
            case ("GET", "/api/sessions"):
                return (
                    hermesResponse(request),
                    Data(#"{"sessions":[{"id":"s-1","title":"One","updated_at":5}]}"#.utf8)
                )
            case ("POST", "/api/sessions"):
                return (hermesResponse(request), Data(#"{"id":"s-2","title":"Two"}"#.utf8))
            case ("POST", "/v1/runs/run-1/stop"):
                return (hermesResponse(request), Data("{}".utf8))
            case ("POST", "/v1/runs/run-1/approval"):
                return (hermesResponse(request), Data("{}".utf8))
            default:
                return (hermesResponse(request, status: 404), Data())
            }
        }
        let client = try HermesResponsesClient(
            baseURL: "https://hermes.test",
            token: "hermes-token",
            session: hermesSession()
        )

        let sessions = try await client.listSessions()
        XCTAssertEqual(sessions.map(\.id), ["s-1"])
        let created = try await client.createSession(title: "Two")
        XCTAssertEqual(created.id, "s-2")

        let runID = try await client.createRun(
            HermesRunRequest(input: "Hello", sessionID: "s-1")
        )
        XCTAssertEqual(runID, "run-1")
        XCTAssertTrue(
            bodies.values.contains {
                $0.contains(#""input":"Hello""#) && $0.contains(#""session_id":"s-1""#)
            }
        )

        var events: [HermesRunEvent] = []
        for try await event in client.streamRun(id: runID) {
            events.append(event)
        }
        XCTAssertEqual(
            events,
            [
                .started,
                .text("Hello"),
                .reasoning("Think"),
                .completed,
            ]
        )

        try await client.stopRun(id: "run-1")
        try await client.approveRun(
            runID: "run-1",
            approvalID: "approval-1",
            approve: true
        )
        XCTAssertTrue(paths.values.contains("POST /v1/runs/run-1/stop"))
        XCTAssertTrue(
            bodies.values.contains {
                $0.contains(#""approval_id":"approval-1""#)
                    && $0.contains(#""choice":"once""#)
            }
        )
    }

    func testDirectChatAdapterCreatesRunAndMapsEvents() async throws {
        HermesMockURLProtocol.handler = { request in
            switch (request.httpMethod, request.url?.path) {
            case ("POST", "/v1/runs"):
                return (hermesResponse(request), Data(#"{"run_id":"run-9"}"#.utf8))
            case ("GET", "/v1/runs/run-9/events"):
                return (
                    hermesResponse(request),
                    Data(
                        """
                        data: {"type":"response.output_text.delta","delta":"Hi"}

                        data: {"type":"run.completed"}

                        """.utf8
                    )
                )
            default:
                return (hermesResponse(request, status: 404), Data())
            }
        }
        let client = try HermesResponsesClient(
            baseURL: "https://hermes.test",
            session: hermesSession()
        )
        let adapter = HermesDirectChatAdapter(client: client)

        var events: [ChatStreamEvent] = []
        for try await event in adapter.streamChat(
            model: "hermes-agent",
            messages: [
                ChatMessage(
                    id: "u1",
                    role: "user",
                    content: "Hello",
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
        XCTAssertEqual(events, [.text("Hi"), .done])
    }

    func testRecoveryPollsWhenSSEEndsWithoutTerminal() async throws {
        HermesMockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/v1/runs/run-2/events":
                return (
                    hermesResponse(request),
                    Data(#"data: {"type":"response.output_text.delta","delta":"Part"}"#.utf8)
                )
            case "/v1/runs/run-2":
                return (hermesResponse(request), Data(#"{"status":"completed"}"#.utf8))
            default:
                return (hermesResponse(request, status: 404), Data())
            }
        }
        let client = try HermesResponsesClient(
            baseURL: "https://hermes.test",
            session: hermesSession(),
            recoveryPollCount: 2,
            recoveryPollNanoseconds: 1
        )

        var events: [HermesRunEvent] = []
        for try await event in client.streamRun(id: "run-2") {
            events.append(event)
        }
        XCTAssertEqual(events, [.text("Part"), .completed])
    }

    func testJobsSkillsAndToolsets() async throws {
        let bodies = HermesPathBox()
        HermesMockURLProtocol.handler = { request in
            if let body = hermesBody(request) {
                bodies.values.append(String(decoding: body, as: UTF8.self))
            }
            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/api/jobs"):
                XCTAssertEqual(request.url?.query, "include_disabled=true")
                return (
                    hermesResponse(request),
                    Data(
                        #"{"jobs":[{"id":"j-1","name":"Daily","schedule":"0 9 * * *","disabled":false}]}"#
                            .utf8
                    )
                )
            case ("POST", "/api/jobs"):
                return (
                    hermesResponse(request),
                    Data(#"{"job":{"id":"j-2","name":"New"}}"#.utf8)
                )
            case ("POST", "/api/jobs/j-1/pause"):
                return (hermesResponse(request), Data("{}".utf8))
            case ("GET", "/v1/skills"):
                return (hermesResponse(request), Data(#"{"data":[{"id":"s"}]}"#.utf8))
            case ("GET", "/v1/toolsets"):
                return (hermesResponse(request), Data(#"[{"id":"t"}]"#.utf8))
            default:
                return (hermesResponse(request, status: 404), Data())
            }
        }
        let client = try HermesResponsesClient(
            baseURL: "https://hermes.test",
            token: "t",
            session: hermesSession()
        )

        let jobs = try await client.listJobs()
        XCTAssertEqual(jobs.map(\.id), ["j-1"])
        let created = try await client.createJob(
            name: "New",
            prompt: "Run it",
            schedule: "0 9 * * *"
        )
        XCTAssertEqual(created.id, "j-2")
        XCTAssertTrue(bodies.values.contains { $0.contains(#""prompt":"Run it""#) })

        try await client.jobAction(id: "j-1", action: "pause")
        let skills = try await client.listSkills()
        XCTAssertEqual(skills.count, 1)
        let toolsets = try await client.listToolsets()
        XCTAssertEqual(toolsets.count, 1)
    }

    func testProjectionMapsErrorAndApprovalEvents() {
        let error = HermesResponsesClient.project(
            .object(["type": .string("run.failed"), "message": .string("boom")])
        )
        XCTAssertEqual(error, [.failed("boom")])

        let approval = HermesResponsesClient.project(
            .object([
                "type": .string("run.awaiting_approval"),
                "request_id": .string("r-1"),
            ])
        )
        XCTAssertEqual(approval, [.approval(requestID: "r-1")])
    }
}

private func hermesSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [HermesMockURLProtocol.self]
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    return URLSession(configuration: configuration)
}

private func hermesResponse(_ request: URLRequest, status: Int = 200) -> HTTPURLResponse {
    HTTPURLResponse(
        url: request.url!,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": "application/json"]
    )!
}

private func hermesBody(_ request: URLRequest) -> Data? {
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

private final class HermesPathBox: @unchecked Sendable {
    var values: [String] = []
}

private final class HermesMockURLProtocol: URLProtocol, @unchecked Sendable {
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
