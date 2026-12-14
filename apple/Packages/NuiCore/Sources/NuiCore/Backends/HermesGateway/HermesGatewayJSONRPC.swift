import Foundation

/// JSON-RPC 2.0 client for the Hermes Desktop Gateway WebSocket.
public actor HermesGatewayJSONRPC {
    private let transport: HermesGatewayTransport
    private let requestTimeoutNanoseconds: UInt64
    private let readyTimeoutNanoseconds: UInt64

    private var nextID = 0
    private var pending: [String: CheckedContinuation<JSONValue, Error>] = [:]
    private var eventContinuations: [
        UUID: AsyncThrowingStream<HermesGatewayEvent, Error>.Continuation
    ] = [:]
    private var readyContinuation: CheckedContinuation<Void, Error>?
    private var readyReceived = false
    private var connected = false
    private var receiveTask: Task<Void, Never>?

    public init(
        transport: HermesGatewayTransport,
        requestTimeoutNanoseconds: UInt64 = 15_000_000_000,
        readyTimeoutNanoseconds: UInt64 = 5_000_000_000
    ) {
        self.transport = transport
        self.requestTimeoutNanoseconds = requestTimeoutNanoseconds
        self.readyTimeoutNanoseconds = readyTimeoutNanoseconds
    }

    public var isConnected: Bool { connected }

    public func connect(url: URL, headers: [String: String]) async throws {
        guard !connected else { return }
        readyReceived = false
        try await transport.connect(url: url, headers: headers)
        startReceiveLoop()
        try await waitForReady()
        connected = true
    }

    public func disconnect() async {
        connected = false
        readyReceived = false
        receiveTask?.cancel()
        receiveTask = nil
        await transport.close()
        failAllPending(NuiError.interrupted("The Hermes Gateway disconnected."))
        if let continuation = readyContinuation {
            readyContinuation = nil
            continuation.resume(throwing: NuiError.interrupted("The Hermes Gateway disconnected."))
        }
    }

    public func request(
        method: String,
        params: JSONObject = [:]
    ) async throws -> JSONValue {
        guard connected else {
            throw NuiError.network("The Hermes Gateway is not connected.")
        }
        nextID += 1
        let id = "opennative-\(nextID)"
        let frame = JSONValue.object([
            "jsonrpc": .string("2.0"),
            "id": .string(id),
            "method": .string(method),
            "params": .object(params),
        ])
        let text = String(
            decoding: try JSONEncoder.nui.encode(frame),
            as: UTF8.self
        )
        let requestTimeout = requestTimeoutNanoseconds

        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            Task {
                do {
                    try await transport.send(text)
                } catch {
                    self.failPending(id, error: error)
                }
            }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: requestTimeout)
                await self?.timeout(id)
            }
        }
    }

    public func events() -> AsyncThrowingStream<HermesGatewayEvent, Error> {
        let id = UUID()
        return AsyncThrowingStream { continuation in
            eventContinuations[id] = continuation
            continuation.onTermination = { _ in
                Task { await self.removeEventContinuation(id) }
            }
        }
    }

    // MARK: - Receive loop

    private func startReceiveLoop() {
        let stream = transport.receive()
        receiveTask = Task { [weak self] in
            do {
                for try await text in stream {
                    await self?.handle(text)
                }
                await self?.handleDisconnect(
                    NuiError.interrupted("The Hermes Gateway socket closed.")
                )
            } catch {
                await self?.handleDisconnect(error)
            }
        }
    }

    private func handle(_ text: String) {
        guard let data = text.data(using: .utf8),
              let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data)
        else { return }

        let id = root["id"]?.stringValue
            ?? root["id"]?.intValue.map(String.init)
        if let id, let continuation = pending.removeValue(forKey: id) {
            if let error = root["error"] {
                continuation.resume(
                    throwing: NuiError.remote(
                        error["message"]?.stringValue ?? "The Hermes Gateway rejected the request.",
                        code: error["code"]?.intValue.map(Int.init)
                    )
                )
            } else if let result = root["result"] {
                continuation.resume(returning: result)
            } else {
                continuation.resume(
                    throwing: NuiError.decoding("The Hermes Gateway response had no result.")
                )
            }
            return
        }

        let method = root["method"]?.stringValue ?? ""
        let params = root["params"] ?? root
        let type = params["type"]?.stringValue ?? root["type"]?.stringValue ?? ""

        if method == "gateway.ready" || method.hasPrefix("gateway.")
            || type == "gateway.ready" {
            readyReceived = true
            if let continuation = readyContinuation {
                readyContinuation = nil
                continuation.resume()
            }
            if method == "gateway.ready" || type == "gateway.ready" {
                return
            }
        }

        guard method == "event" || !type.isEmpty else { return }
        let payload = params["payload"] ?? params
        emit(
            HermesGatewayEvent(
                type: type,
                payload: payload,
                sessionID: params["session_id"]?.stringValue
            )
        )
    }

    private func handleDisconnect(_ error: Error) {
        connected = false
        failAllPending(error)
        if let continuation = readyContinuation {
            readyContinuation = nil
            continuation.resume(throwing: error)
        }
        for continuation in eventContinuations.values {
            continuation.finish(throwing: error)
        }
        eventContinuations.removeAll()
    }

    private func waitForReady() async throws {
        if readyReceived { return }
        let readyTimeout = readyTimeoutNanoseconds
        try await withCheckedThrowingContinuation { continuation in
            readyContinuation = continuation
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: readyTimeout)
                await self?.timeoutReady()
            }
        }
    }

    private func timeoutReady() {
        guard !readyReceived, let continuation = readyContinuation else { return }
        readyContinuation = nil
        continuation.resume(
            throwing: NuiError.timeout("The Hermes Gateway did not become ready.")
        )
        Task { await disconnect() }
    }

    private func timeout(_ id: String) {
        guard let continuation = pending.removeValue(forKey: id) else { return }
        continuation.resume(
            throwing: NuiError.timeout("The Hermes Gateway request timed out.")
        )
    }

    private func failPending(_ id: String, error: Error) {
        guard let continuation = pending.removeValue(forKey: id) else { return }
        continuation.resume(throwing: error)
    }

    private func failAllPending(_ error: Error) {
        let waiters = pending
        pending.removeAll()
        for continuation in waiters.values {
            continuation.resume(throwing: error)
        }
    }

    private func emit(_ event: HermesGatewayEvent) {
        for continuation in eventContinuations.values {
            continuation.yield(event)
        }
    }

    private func removeEventContinuation(_ id: UUID) {
        eventContinuations.removeValue(forKey: id)
    }
}
