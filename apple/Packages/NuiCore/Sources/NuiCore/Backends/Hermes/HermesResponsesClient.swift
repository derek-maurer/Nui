import Foundation

public struct HermesProbe: Sendable, Equatable {
    public var reachable: Bool
    public var authenticated: Bool

    public init(reachable: Bool, authenticated: Bool) {
        self.reachable = reachable
        self.authenticated = authenticated
    }
}

public struct HermesCapabilities: Sendable, Equatable {
    public var streaming: Bool
    public var runs: Bool
    public var attachments: Bool
    public var sessions: Bool
    public var runApproval: Bool
    public var jobs: Bool
    public var jobsAdmin: Bool
    public var skills: Bool
    public var toolsets: Bool

    public init(
        streaming: Bool = true,
        runs: Bool = true,
        attachments: Bool = false,
        sessions: Bool = true,
        runApproval: Bool = false,
        jobs: Bool = false,
        jobsAdmin: Bool = false,
        skills: Bool = false,
        toolsets: Bool = false
    ) {
        self.streaming = streaming
        self.runs = runs
        self.attachments = attachments
        self.sessions = sessions
        self.runApproval = runApproval
        self.jobs = jobs
        self.jobsAdmin = jobsAdmin
        self.skills = skills
        self.toolsets = toolsets
    }

    /// Contract fallback when `/v1/capabilities` cannot be read.
    public static let fallback = HermesCapabilities(
        streaming: true,
        runs: true,
        attachments: false
    )

    public init(raw: JSONValue) {
        let features = raw["features"]
        let endpoints = raw["endpoints"]

        func flag(_ name: String) -> Bool? {
            for section in [raw, features, endpoints] {
                if let value = section?[name]?.boolValue {
                    return value
                }
            }
            return nil
        }

        let responses = flag("responses_streaming")
            ?? flag("responses_api")
            ?? flag("responses")
            ?? false
        self.streaming = flag("streaming") ?? true
        self.runs = !(
            raw["runs"]?.boolValue == false
                || endpoints?["runs"]?.boolValue == false
                || raw["run_api"]?.boolValue == false
        )
        self.attachments = responses
        self.sessions = flag("sessions") ?? true
        self.runApproval = flag("run_approval") ?? false
        self.jobs = flag("jobs") ?? false
        self.jobsAdmin = flag("jobs_admin") ?? false
        self.skills = flag("skills") ?? false
        self.toolsets = flag("toolsets") ?? false
    }
}

public struct HermesSession: Identifiable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var updatedAt: Int64
    public var raw: JSONObject

    public init(id: String, title: String, updatedAt: Int64 = 0, raw: JSONObject = [:]) {
        self.id = id
        self.title = title
        self.updatedAt = updatedAt
        self.raw = raw
    }

    public init?(raw value: JSONValue) {
        guard let object = value.objectValue else { return nil }
        guard let id = object["id"]?.stringValue
            ?? object["session_id"]?.stringValue
            ?? object["stored_id"]?.stringValue
        else { return nil }
        self.id = id
        self.title = object["title"]?.stringValue ?? "New Session"
        self.updatedAt = object["updated_at"]?.intValue
            ?? object["updatedAt"]?.intValue
            ?? 0
        self.raw = object
    }
}

public struct HermesJob: Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var prompt: String
    public var schedule: String
    public var disabled: Bool
    public var raw: JSONObject

    public init(
        id: String,
        name: String,
        prompt: String = "",
        schedule: String = "",
        disabled: Bool = false,
        raw: JSONObject = [:]
    ) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.schedule = schedule
        self.disabled = disabled
        self.raw = raw
    }

    public init?(raw value: JSONValue) {
        guard let object = value.objectValue,
              let id = object["id"]?.stringValue
                ?? object["job_id"]?.stringValue
        else { return nil }
        self.id = id
        self.name = object["name"]?.stringValue ?? id
        self.prompt = object["prompt"]?.stringValue ?? ""
        self.schedule = object["schedule"]?.stringValue ?? ""
        self.disabled = object["disabled"]?.boolValue
            ?? object["enabled"]?.boolValue.map { !$0 }
            ?? false
        self.raw = object
    }
}

public enum HermesRunEvent: Sendable, Equatable {
    case started
    case text(String)
    case reasoning(String)
    case tool(name: String)
    case approval(requestID: String)
    case completed
    case cancelled
    case failed(String)
}

public struct HermesRunRequest: Sendable, Equatable {
    public var input: String
    public var sessionID: String?
    public var instructions: String?
    public var previousResponseID: String?
    public var reasoningEffort: String?
    public var metadata: JSONObject

    public init(
        input: String,
        sessionID: String? = nil,
        instructions: String? = nil,
        previousResponseID: String? = nil,
        reasoningEffort: String? = nil,
        metadata: JSONObject = [:]
    ) {
        self.input = input
        self.sessionID = sessionID
        self.instructions = instructions
        self.previousResponseID = previousResponseID
        self.reasoningEffort = reasoningEffort
        self.metadata = metadata
    }
}

public final class HermesResponsesClient: Sendable {
    public let baseURL: String
    private let token: String?
    private let customHeaders: [String: String]
    private let session: URLSession
    private let recoveryPollCount: Int
    private let recoveryPollNanoseconds: UInt64

    public init(
        baseURL: String,
        token: String? = nil,
        customHeaders: [String: String] = [:],
        session: URLSession? = nil,
        recoveryPollCount: Int = 20,
        recoveryPollNanoseconds: UInt64 = 500_000_000
    ) throws {
        var normalized = try ConnectionValidator.normalizedBaseURL(baseURL)
        while normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        if normalized.hasSuffix("/v1") {
            normalized.removeLast(3)
        }
        self.baseURL = normalized
        self.token = token
        try ConnectionValidator.validateHeaders(customHeaders)
        self.customHeaders = customHeaders
        self.recoveryPollCount = max(1, recoveryPollCount)
        self.recoveryPollNanoseconds = recoveryPollNanoseconds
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

    // MARK: - Probe and discovery

    public func probe() async -> HermesProbe {
        do {
            let response = try await rawRequest(path: "/health", method: "GET", body: nil)
            let reachable = true
            if !(200..<300).contains(response.status) {
                return HermesProbe(
                    reachable: reachable,
                    authenticated: !(response.status == 401 || response.status == 403)
                )
            }
            if token?.isEmpty != false {
                // Anonymous accounts are only accepted when the read-only
                // model probe also succeeds.
                let models = try? await rawRequest(path: "/v1/models", method: "GET", body: nil)
                return HermesProbe(
                    reachable: reachable,
                    authenticated: models.map { (200..<300).contains($0.status) } ?? false
                )
            }
            return HermesProbe(reachable: true, authenticated: true)
        } catch {
            return HermesProbe(reachable: false, authenticated: false)
        }
    }

    public func listModels() async throws -> [ChatModel] {
        let data = try await requestData(path: "/v1/models", method: "GET", body: nil)
        do {
            let root = try JSONDecoder.nui.decode(JSONValue.self, from: data)
            let rows = root["data"]?.arrayValue
                ?? root["models"]?.arrayValue
                ?? root.arrayValue
                ?? []
            return rows.compactMap { value in
                guard let object = value.objectValue,
                      let id = object["id"]?.stringValue ?? object["name"]?.stringValue
                else { return nil }
                return ChatModel(
                    id: id,
                    name: object["name"]?.stringValue ?? id,
                    ownedBy: object["owned_by"]?.stringValue ?? "Hermes"
                )
            }
        } catch {
            throw NuiError.decoding("The Hermes model list could not be read.")
        }
    }

    public func capabilities() async -> HermesCapabilities {
        guard let data = try? await requestData(
            path: "/v1/capabilities",
            method: "GET",
            body: nil
        ),
        let raw = try? JSONDecoder.nui.decode(JSONValue.self, from: data)
        else {
            return .fallback
        }
        return HermesCapabilities(raw: raw)
    }

    // MARK: - Sessions

    public func createSession(title: String? = nil) async throws -> HermesSession {
        var body: JSONObject = [:]
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { body["title"] = .string(trimmed) }
        let data = try await requestData(
            path: "/api/sessions",
            method: "POST",
            body: body.isEmpty ? nil : try JSONEncoder.nui.encode(JSONValue.object(body))
        )
        let root = try decodeJSON(data, message: "The Hermes session could not be read.")
        guard let session = HermesSession(raw: root) else {
            throw NuiError.decoding("The Hermes session response is missing an identifier.")
        }
        return session
    }

    public func listSessions() async throws -> [HermesSession] {
        let data = try await requestData(path: "/api/sessions", method: "GET", body: nil)
        let root = try decodeJSON(data, message: "The Hermes session list could not be read.")
        let rows = root["sessions"]?.arrayValue
            ?? root["data"]?.arrayValue
            ?? root["items"]?.arrayValue
            ?? root.arrayValue
            ?? []
        return rows.compactMap(HermesSession.init(raw:))
    }

    public func history(sessionID: String) async throws -> [JSONValue] {
        let data = try await requestData(
            path: "/api/sessions/\(try pathID(sessionID))/messages",
            method: "GET",
            body: nil
        )
        let root = try decodeJSON(data, message: "The Hermes history could not be read.")
        return root["messages"]?.arrayValue
            ?? root["data"]?.arrayValue
            ?? root["items"]?.arrayValue
            ?? root.arrayValue
            ?? []
    }

    public func renameSession(id: String, title: String) async throws {
        let body = try JSONEncoder.nui.encode(
            JSONValue.object(["title": .string(title)])
        )
        _ = try await requestData(
            path: "/api/sessions/\(try pathID(id))",
            method: "PATCH",
            body: body
        )
    }

    public func deleteSession(id: String) async throws {
        _ = try await requestData(
            path: "/api/sessions/\(try pathID(id))",
            method: "DELETE",
            body: nil
        )
    }

    public func forkSession(id: String) async throws -> HermesSession {
        let data = try await requestData(
            path: "/api/sessions/\(try pathID(id))/fork",
            method: "POST",
            body: Data("{}".utf8)
        )
        let root = try decodeJSON(data, message: "The forked session could not be read.")
        guard let session = HermesSession(raw: root) else {
            throw NuiError.decoding("The forked session is missing an identifier.")
        }
        return session
    }

    // MARK: - Runs

    public func createRun(_ request: HermesRunRequest) async throws -> String {
        var body: JSONObject = [
            "input": .string(request.input),
        ]
        if let sessionID = request.sessionID, !sessionID.isEmpty {
            body["session_id"] = .string(sessionID)
        }
        if let instructions = request.instructions, !instructions.isEmpty {
            body["instructions"] = .string(instructions)
        }
        if let previous = request.previousResponseID, !previous.isEmpty {
            body["previous_response_id"] = .string(previous)
        }
        if let effort = request.reasoningEffort, !effort.isEmpty {
            body["reasoning_effort"] = .string(effort)
        }
        for (key, value) in request.metadata {
            body[key] = value
        }
        let data = try await requestData(
            path: "/v1/runs",
            method: "POST",
            body: try JSONEncoder.nui.encode(JSONValue.object(body))
        )
        let root = try decodeJSON(data, message: "The Hermes run could not be created.")
        guard let id = root["run_id"]?.stringValue ?? root["id"]?.stringValue else {
            throw NuiError.decoding("The Hermes run response is missing an identifier.")
        }
        return id
    }

    public func streamRun(id: String) -> AsyncThrowingStream<HermesRunEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var sawTerminal = false
                var approvalsSeen = Set<String>()
                do {
                    let request = try makeRequest(
                        path: "/v1/runs/\(try pathID(id))/events",
                        method: "GET",
                        body: nil,
                        accept: "text/event-stream"
                    )
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw NuiError.decoding("Hermes returned no HTTP response.")
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        throw NuiError.remote(
                            "Hermes returned HTTP \(http.statusCode).",
                            code: http.statusCode
                        )
                    }
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5)
                            .trimmingCharacters(in: .whitespaces)
                        if payload.isEmpty { continue }
                        if payload == "[DONE]" { continue }
                        guard let data = payload.data(using: .utf8),
                              let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data)
                        else { continue }
                        for event in Self.project(root) {
                            if case .approval(let requestID) = event {
                                guard approvalsSeen.insert(requestID).inserted else { continue }
                            }
                            if event.isTerminal { sawTerminal = true }
                            continuation.yield(event)
                        }
                    }
                } catch is CancellationError {
                    continuation.finish(throwing: NuiError.cancelled)
                    return
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish(throwing: NuiError.cancelled)
                    return
                } catch {
                    continuation.finish(
                        throwing: (error as? NuiError)
                            ?? NuiError.network("The Hermes run stream was interrupted.")
                    )
                    return
                }

                if !sawTerminal {
                    await self.recover(
                        runID: id,
                        continuation: continuation,
                        approvalsSeen: &approvalsSeen
                    )
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func stopRun(id: String) async throws {
        _ = try await requestData(
            path: "/v1/runs/\(try pathID(id))/stop",
            method: "POST",
            body: Data("{}".utf8)
        )
    }

    public func approveRun(
        runID: String,
        approvalID: String,
        approve: Bool
    ) async throws {
        let body = try JSONEncoder.nui.encode(
            JSONValue.object([
                "approval_id": .string(approvalID),
                "approved": .bool(approve),
                "choice": .string(approve ? "once" : "deny"),
                "decision": .string(approve ? "approve" : "deny"),
            ])
        )
        _ = try await requestData(
            path: "/v1/runs/\(try pathID(runID))/approval",
            method: "POST",
            body: body
        )
    }

    public func recoverRun(id: String) async throws -> JSONValue {
        let data = try await requestData(
            path: "/v1/runs/\(try pathID(id))",
            method: "GET",
            body: nil
        )
        return try decodeJSON(data, message: "The Hermes run could not be read.")
    }

    // MARK: - Jobs, skills, toolsets

    public func listJobs(includeDisabled: Bool = true) async throws -> [HermesJob] {
        let suffix = includeDisabled ? "?include_disabled=true" : ""
        let data = try await requestData(
            path: "/api/jobs\(suffix)",
            method: "GET",
            body: nil
        )
        let root = try decodeJSON(data, message: "The Hermes job list could not be read.")
        let rows = root["jobs"]?.arrayValue
            ?? root["data"]?.arrayValue
            ?? root["items"]?.arrayValue
            ?? root.arrayValue
            ?? []
        return rows.compactMap(HermesJob.init(raw:))
    }

    public func createJob(
        name: String,
        prompt: String,
        schedule: String
    ) async throws -> HermesJob {
        let body = try JSONEncoder.nui.encode(
            JSONValue.object([
                "name": .string(name),
                "prompt": .string(prompt),
                "schedule": .string(schedule),
            ])
        )
        let data = try await requestData(path: "/api/jobs", method: "POST", body: body)
        let root = try decodeJSON(data, message: "The Hermes job could not be created.")
        guard let job = HermesJob(raw: root["job"] ?? root) else {
            throw NuiError.decoding("The Hermes job response is missing an identifier.")
        }
        return job
    }

    public func updateJob(id: String, changes: JSONObject) async throws -> HermesJob {
        let data = try await requestData(
            path: "/api/jobs/\(try pathID(id))",
            method: "PATCH",
            body: try JSONEncoder.nui.encode(JSONValue.object(changes))
        )
        let root = try decodeJSON(data, message: "The Hermes job could not be updated.")
        guard let job = HermesJob(raw: root["job"] ?? root) else {
            throw NuiError.decoding("The Hermes job response is missing an identifier.")
        }
        return job
    }

    public func deleteJob(id: String) async throws {
        _ = try await requestData(
            path: "/api/jobs/\(try pathID(id))",
            method: "DELETE",
            body: nil
        )
    }

    public func jobAction(id: String, action: String) async throws {
        guard ["pause", "resume", "run"].contains(action) else {
            throw NuiError.invalidConfiguration("Unknown job action.")
        }
        _ = try await requestData(
            path: "/api/jobs/\(try pathID(id))/\(action)",
            method: "POST",
            body: Data("{}".utf8)
        )
    }

    public func listSkills() async throws -> [JSONValue] {
        try await listValues(path: "/v1/skills", message: "The Hermes skill list could not be read.")
    }

    public func listToolsets() async throws -> [JSONValue] {
        try await listValues(path: "/v1/toolsets", message: "The Hermes toolset list could not be read.")
    }

    // MARK: - Event projection

    static func project(_ root: JSONValue) -> [HermesRunEvent] {
        let type = (
            root["type"]?.stringValue
                ?? root["event"]?.stringValue
                ?? root["kind"]?.stringValue
                ?? ""
        ).lowercased()
        let data = root["data"] ?? root
        var events: [HermesRunEvent] = []

        let status = (
            data["status"]?.stringValue
                ?? root["status"]?.stringValue
                ?? ""
        ).lowercased()

        if type.contains("error") || type.contains("failed") || status == "failed"
            || status == "error" || status == "incomplete" {
            let message = data["error"]?.stringValue
                ?? data["message"]?.stringValue
                ?? root["error"]?.stringValue
                ?? "The Hermes run failed."
            events.append(.failed(message))
            return events
        }
        if type.contains("cancel") || status == "cancelled" || status == "canceled" {
            events.append(.cancelled)
            return events
        }
        if type.contains("approval") || status.contains("awaiting_approval")
            || status.contains("pending_approval") || status.contains("requires_action") {
            if let requestID = data["request_id"]?.stringValue
                ?? data["approval_id"]?.stringValue
                ?? root["request_id"]?.stringValue
                ?? root["approval_id"]?.stringValue {
                events.append(.approval(requestID: requestID))
            }
        }
        if type.contains("reasoning") {
            if let delta = textDelta(data) {
                events.append(.reasoning(delta))
            }
        } else if type.contains("output_text") || type.contains("text.delta") {
            if let delta = textDelta(data) {
                events.append(.text(delta))
            }
        } else if type.contains("tool") || type.contains("function_call") {
            if let name = data["name"]?.stringValue
                ?? data["tool"]?.stringValue
                ?? data["call"]?["name"]?.stringValue
                ?? root["name"]?.stringValue {
                events.append(.tool(name: name))
            }
        }
        if type.contains("completed") || type == "done" || status == "completed"
            || status == "succeeded" || status == "complete" {
            events.append(.completed)
        }
        if type == "started" || type.hasSuffix(".started") || type.contains("created") {
            events.append(.started)
        }
        return events
    }

    private static func textDelta(_ data: JSONValue) -> String? {
        if let delta = data["delta"]?.stringValue { return delta }
        if let text = data["text"]?.stringValue { return text }
        if let content = data["content"]?.stringValue { return content }
        if let content = data["content"]?.arrayValue?.first?["text"]?.stringValue {
            return content
        }
        return nil
    }

    // MARK: - Recovery

    private func recover(
        runID: String,
        continuation: AsyncThrowingStream<HermesRunEvent, Error>.Continuation,
        approvalsSeen: inout Set<String>
    ) async {
        for _ in 0..<recoveryPollCount {
            if Task.isCancelled {
                continuation.finish(throwing: NuiError.cancelled)
                return
            }
            if recoveryPollNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: recoveryPollNanoseconds)
            }
            guard let root = try? await recoverRun(id: runID) else { continue }
            let status = (root["status"]?.stringValue ?? "").lowercased()
            if status == "completed" || status == "succeeded"
                || status == "complete" || status == "done" {
                continuation.yield(.completed)
                return
            }
            if status == "failed" || status == "error" || status == "incomplete"
                || status == "cancelled" || status == "canceled" {
                continuation.yield(.failed("The Hermes run did not complete."))
                return
            }
            if status.contains("approval") || status == "requires_action" {
                if let requestID = root["request_id"]?.stringValue
                    ?? root["approval_id"]?.stringValue,
                   approvalsSeen.insert(requestID).inserted {
                    continuation.yield(.approval(requestID: requestID))
                }
            }
        }
        continuation.yield(.failed("The Hermes run did not report a terminal state."))
    }

    // MARK: - Transport

    private struct RawResponse {
        var status: Int
        var data: Data
    }

    private func rawRequest(path: String, method: String, body: Data?) async throws -> RawResponse {
        let request = try makeRequest(path: path, method: method, body: body)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NuiError.decoding("Hermes returned no HTTP response.")
        }
        return RawResponse(status: http.statusCode, data: data)
    }

    private func requestData(path: String, method: String, body: Data?) async throws -> Data {
        let response = try await rawRequest(path: path, method: method, body: body)
        guard (200..<300).contains(response.status) else {
            let detail = (try? JSONDecoder.nui.decode(JSONValue.self, from: response.data))
                .flatMap { $0["detail"]?.stringValue ?? $0["error"]?.stringValue }
            if response.status == 401 || response.status == 403 {
                throw NuiError.unauthenticated(detail ?? "Hermes rejected these credentials.")
            }
            throw NuiError.remote(
                detail ?? "Hermes returned HTTP \(response.status).",
                code: response.status
            )
        }
        return response.data
    }

    private func makeRequest(
        path: String,
        method: String,
        body: Data?,
        accept: String = "application/json"
    ) throws -> URLRequest {
        guard let url = URL(string: baseURL + path) else {
            throw NuiError.invalidConfiguration("The Hermes URL is invalid.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 120
        request.setValue(accept, forHTTPHeaderField: "Accept")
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

    private func decodeJSON(_ data: Data, message: String) throws -> JSONValue {
        guard let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data) else {
            throw NuiError.decoding(message)
        }
        return root
    }

    private func listValues(path: String, message: String) async throws -> [JSONValue] {
        let data = try await requestData(path: path, method: "GET", body: nil)
        let root = try decodeJSON(data, message: message)
        return root["data"]?.arrayValue
            ?? root["items"]?.arrayValue
            ?? root.arrayValue
            ?? []
    }

    private func pathID(_ id: String) throws -> String {
        guard !id.isEmpty,
              let encoded = id.addingPercentEncoding(
                  withAllowedCharacters: CharacterSet.alphanumerics.union(
                      CharacterSet(charactersIn: "-._~")
                  )
              )
        else {
            throw NuiError.invalidConfiguration("The Hermes identifier is invalid.")
        }
        return encoded
    }
}

private extension HermesRunEvent {
    var isTerminal: Bool {
        switch self {
        case .completed, .cancelled, .failed(_): true
        default: false
        }
    }
}
