import Foundation

public struct RealtimeReady: Sendable, Equatable {
    public var sampleRate: Int
    public var model: String?
    public var voice: String?
}

public enum RealtimeEvent: Sendable {
    case ready(RealtimeReady)
    case transcriptDelta(itemID: String, delta: String)
    case transcriptDone(itemID: String, text: String)
    case userTranscriptDelta(itemID: String, delta: String)
    case userTranscriptDone(itemID: String, text: String, failed: Bool)
    case responseStarted(id: String)
    case responseDone(id: String)
    case audio(itemID: String?, responseID: String?, pcm: Data)
    case approval(id: String)
    case delegatedResult(
        callID: String,
        inputItemID: String?,
        status: String,
        answer: String
    )
    case chatCompletion(callID: String, itemID: String, request: String, inputItemID: String?)
    case error(String)
    case closed
}

/// Open WebUI Realtime bridge client. Mirrors the Android protocol: authenticate
/// over a WebSocket, append 24 kHz PCM16 input frames, stream response audio and
/// transcripts, and acknowledge delegated chat turns with `bridge.respond`.
public final class RealtimeClient: @unchecked Sendable {
    private let socket: URLSessionWebSocketTask
    private let token: String
    private let chatID: String?
    private let modelID: String?
    private let session: URLSession
    private let continuation: AsyncStream<RealtimeEvent>.Continuation
    private let lock = NSLock()
    private var receiveTask: Task<Void, Never>?
    private var keepaliveTask: Task<Void, Never>?
    private var sendChain: Task<Void, Never>?
    private var closed = false
    private var lastPong = Date()
    private var seenApprovals = Set<String>()
    private var seenCompletions = Set<String>()
    private var responseInputItemIDs: [String: String] = [:]
    private var latestInputItemID: String?
    #if DEBUG
    private var seenDebugEventTypes = Set<String>()
    #endif

    public let events: AsyncStream<RealtimeEvent>

    public init(
        baseURL: String,
        token: String,
        chatID: String? = nil,
        modelID: String? = nil
    ) throws {
        guard !token.isEmpty else {
            throw NuiError.unauthenticated("Realtime requires a bearer token.")
        }
        let normalized = try ConnectionValidator.normalizedBaseURL(baseURL)
        guard let root = URL(string: normalized), var components = URLComponents(url: root, resolvingAgainstBaseURL: false) else {
            throw NuiError.invalidConfiguration("The server URL is invalid.")
        }
        let scheme = root.scheme == "https" ? "wss" : "ws"
        if scheme == "ws", root.host != "127.0.0.1", root.host != "localhost", root.host != "::1" {
            throw NuiError.invalidConfiguration("Realtime requires wss outside loopback.")
        }
        let prefix = root.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.scheme = scheme
        components.path = prefix.isEmpty
            ? "/api/v1/audio/realtime"
            : "/\(prefix)/api/v1/audio/realtime"
        guard let url = components.url else {
            throw NuiError.invalidConfiguration("The Realtime URL is invalid.")
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
        socket = session.webSocketTask(with: url)
        self.token = token
        self.chatID = chatID
        self.modelID = modelID
        (events, continuation) = AsyncStream.makeStream(of: RealtimeEvent.self)
    }

    public func connect() async throws -> RealtimeReady {
        socket.resume()
        do {
            try await sendAuth()
            while true {
                let message = try await socket.receive()
                switch message {
                case .string(let text):
                    if let ready = try parseReady(text) {
                        startReceiveLoop()
                        startKeepalive()
                        return ready
                    }
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8),
                       let ready = try parseReady(text) {
                        startReceiveLoop()
                        startKeepalive()
                        return ready
                    }
                @unknown default:
                    break
                }
            }
        } catch let error as URLError where error.code == .cancelled {
            close()
            throw NuiError.cancelled
        } catch {
            close()
            throw error
        }
    }

    public func appendPcm(_ data: Data) {
        guard !data.isEmpty, data.count.isMultiple(of: 2) else { return }
        var offset = data.startIndex
        while offset < data.endIndex {
            let end = min(offset + 1_920, data.endIndex)
            let frame = data[offset..<end]
            sendFrame([
                "type": .string("input_audio_buffer.append"),
                "audio": .string(frame.base64EncodedString()),
            ])
            offset = end
        }
    }

    public func sendContext(messages: [(role: String, content: String)]) {
        sendFrame([
            "type": .string("bridge.context"),
            "messages": .array(
                messages.map { .object(["role": .string($0.role), "content": .string($0.content)]) }
            ),
        ])
    }

    public func respond(itemID: String) {
        sendFrame(["type": .string("bridge.respond"), "item_id": .string(itemID)])
    }

    /// Delivers the chat model's answer to the provider function call. The
    /// Open WebUI bridge requires this `bridge.result` frame before the spoken
    /// acknowledgment (`bridge.respond` with only `call_id`).
    public func sendResult(callID: String, status: String, answer: String) {
        let bounded = answer.count <= 100_000
            ? answer
            : "The complete answer is ready in chat. It is too long to read in this call."
        sendFrame([
            "type": .string("bridge.result"),
            "call_id": .string(callID),
            "status": .string(status),
            "answer": .string(bounded),
        ])
    }

    public func respond(callID: String) {
        sendFrame([
            "type": .string("bridge.respond"),
            "call_id": .string(callID),
        ])
    }

    public func cancel(responseID: String) {
        sendFrame([
            "type": .string("response.cancel"),
            "response_id": .string(responseID),
        ])
    }

    public func truncate(itemID: String, renderedSamples: Int64, latencyMillis: Int64) {
        let audioEnd = max(0, renderedSamples / 24 - min(max(latencyMillis, 0), 2_000))
        sendFrame([
            "type": .string("conversation.item.truncate"),
            "item_id": .string(itemID),
            "content_index": .number(Decimal(0)),
            "audio_end_ms": .number(Decimal(audioEnd)),
        ])
    }

    public func close() {
        lock.lock()
        if closed {
            lock.unlock()
            return
        }
        closed = true
        lock.unlock()
        keepaliveTask?.cancel()
        keepaliveTask = nil
        sendChain?.cancel()
        sendChain = nil
        receiveTask?.cancel()
        receiveTask = nil
        socket.cancel(with: .normalClosure, reason: nil)
        continuation.yield(.closed)
        continuation.finish()
    }

    // MARK: - Frames

    private func sendAuth() async throws {
        var object: JSONObject = [
            "type": .string("auth"),
            "token": .string(token),
        ]
        if let chatID { object["chat_id"] = .string(chatID) }
        if let modelID { object["model_id"] = .string(modelID) }
        try await sendAsync(object)
    }

    private func sendFrame(_ fields: [String: JSONValue]) {
        lock.lock()
        let previous = sendChain
        let task = Task { [weak self] in
            _ = await previous?.value
            guard let self else { return }
            do {
                try await sendAsync(fields)
            } catch {
                yieldError(error.localizedDescription)
            }
        }
        sendChain = task
        lock.unlock()
    }

    private func sendAsync(_ object: JSONObject) async throws {
        let data = try JSONEncoder.nui.encode(JSONValue.object(object))
        guard let text = String(data: data, encoding: .utf8) else {
            throw NuiError.decoding("The Realtime frame could not be encoded.")
        }
        try await socket.send(.string(text))
    }

    private func parseReady(_ text: String) throws -> RealtimeReady? {
        let root = try? JSONDecoder.nui.decode(JSONValue.self, from: Data(text.utf8))
        guard let object = root?.objectValue else { return nil }
        if object["type"]?.stringValue == "bridge.ready" {
            let rate = Int(object["sample_rate"]?.intValue ?? 0)
            guard rate == 24_000 else {
                throw NuiError.network("Realtime requires 24 kHz audio.")
            }
            let ready = RealtimeReady(
                sampleRate: rate,
                model: object["model"]?.stringValue,
                voice: object["voice"]?.stringValue
            )
            continuation.yield(.ready(ready))
            return ready
        }
        if object["type"]?.stringValue == "bridge.error" {
            let message = object["message"]?.stringValue
                ?? object["error"]?.stringValue
                ?? "Realtime failed."
            throw NuiError.network(message)
        }
        return nil
    }

    private func startReceiveLoop() {
        receiveTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                do {
                    let message = try await socket.receive()
                    switch message {
                    case .string(let text): handle(text)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) { handle(text) }
                    @unknown default: break
                    }
                } catch {
                    if !closed {
                        yieldError(error.localizedDescription)
                    }
                    return
                }
            }
        }
    }

    private func handle(_ text: String) {
        guard let root = try? JSONDecoder.nui.decode(JSONValue.self, from: Data(text.utf8)),
              let object = root.objectValue,
              let type = object["type"]?.stringValue
        else { return }
        #if DEBUG
        if seenDebugEventTypes.insert(type).inserted {
            print("[NuiVoice] ws event type=\(type)")
        }
        #endif
        switch type {
        case "response.created":
            if let response = object["response"]?.objectValue,
               let responseID = response["id"]?.stringValue {
                if let inputID = response["metadata"]?["input_item_id"]?.stringValue {
                    responseInputItemIDs[responseID] = inputID
                    latestInputItemID = inputID
                }
                continuation.yield(.responseStarted(id: responseID))
            }
        case "response.done":
            if let responseID = object["response"]?["id"]?.stringValue {
                responseInputItemIDs.removeValue(forKey: responseID)
                continuation.yield(.responseDone(id: responseID))
            }
        case "response.output_item.done":
            guard let item = object["item"]?.objectValue,
                  item["type"]?.stringValue == "function_call",
                  item["name"]?.stringValue == "generate_chat_completion",
                  item["status"]?.stringValue == "completed"
                    || item["status"] == nil
            else { return }
            guard let callID = item["call_id"]?.stringValue ?? item["id"]?.stringValue,
                  !callID.isEmpty
            else { return }
            let itemID = item["id"]?.stringValue ?? callID
            let payload: JSONObject = [
                "arguments": item["arguments"] ?? .string("{}"),
                "response": object["response"] ?? .null,
                "input_item_id": object["input_item_id"] ?? .null,
            ]
            let responseID = object["response_id"]?.stringValue
            let inputID = responseID.flatMap { responseInputItemIDs[$0] }
                ?? latestInputItemID
                ?? delegatedInputItemID(payload)
            let request = delegatedRequest(payload)
            guard !request.isEmpty else {
                yieldError("Realtime delegated a chat turn without a request.")
                return
            }
            lock.lock()
            let inserted = seenCompletions.insert(callID).inserted
            lock.unlock()
            guard inserted else { return }
            continuation.yield(
                .chatCompletion(
                    callID: callID,
                    itemID: itemID,
                    request: request,
                    inputItemID: inputID
                )
            )
        case "bridge.ready":
            break
        case "bridge.pong":
            lastPong = Date()
        case "bridge.error":
            yieldError(object["message"]?.stringValue ?? "Realtime failed.")
        case "input_audio_buffer.speech_started":
            break
        case "input_audio_buffer.speech_stopped":
            break
        case "conversation.item.input_audio_transcription.delta":
            guard let itemID = object["item_id"]?.stringValue,
                  let delta = object["delta"]?.stringValue
            else { return }
            continuation.yield(.userTranscriptDelta(itemID: itemID, delta: delta))
        case "conversation.item.input_audio_transcription.completed":
            guard let itemID = object["item_id"]?.stringValue else { return }
            let text = object["transcript"]?.stringValue
                ?? object["text"]?.stringValue
                ?? ""
            continuation.yield(.userTranscriptDone(itemID: itemID, text: text, failed: false))
        case "conversation.item.input_audio_transcription.failed":
            guard let itemID = object["item_id"]?.stringValue else { return }
            continuation.yield(.userTranscriptDone(itemID: itemID, text: "", failed: true))
        case "response.output_audio_transcript.delta", "response.audio_transcript.delta":
            guard let itemID = object["item_id"]?.stringValue,
                  let delta = object["delta"]?.stringValue
            else { return }
            continuation.yield(.transcriptDelta(itemID: itemID, delta: delta))
        case "response.output_audio_transcript.done", "response.audio_transcript.done":
            guard let itemID = object["item_id"]?.stringValue,
                  let value = object["transcript"]?.stringValue ?? object["text"]?.stringValue
            else { return }
            continuation.yield(.transcriptDone(itemID: itemID, text: value))
        case "response.audio.delta", "response.output_audio.delta":
            guard let encoded = object["delta"]?.stringValue ?? object["audio"]?.stringValue,
                  let pcm = Data(base64Encoded: encoded),
                  pcm.count.isMultiple(of: 2)
            else { return }
            continuation.yield(
                .audio(
                    itemID: object["item_id"]?.stringValue,
                    responseID: object["response_id"]?.stringValue,
                    pcm: pcm
                )
            )
        case "bridge.status":
            guard object["status"]?.stringValue == "approval",
                  let id = object["approval_id"]?.stringValue ?? object["id"]?.stringValue
            else { return }
            lock.lock()
            let inserted = seenApprovals.insert(id).inserted
            lock.unlock()
            if inserted { continuation.yield(.approval(id: id)) }
        case "bridge.result":
            guard let callID = object["call_id"]?.stringValue,
                  let status = object["status"]?.stringValue
            else { return }
            let rawAnswer = object["answer"]?.stringValue ?? ""
            let answer = rawAnswer.count > 100_000
                ? "The complete answer is ready in chat. It is too long to read in this call."
                : rawAnswer
            continuation.yield(
                .delegatedResult(
                    callID: callID,
                    inputItemID: object["input_item_id"]?.stringValue
                        ?? object["item_id"]?.stringValue,
                    status: status,
                    answer: answer
                )
            )
        case "generate_chat_completion":
            guard let callID = object["call_id"]?.stringValue,
                  let itemID = object["item_id"]?.stringValue
            else { return }
            lock.lock()
            let inserted = seenCompletions.insert(callID).inserted
            lock.unlock()
            guard inserted else { return }
            let request = delegatedRequest(object)
            guard !request.isEmpty else {
                yieldError("Realtime delegated a chat turn without a request.")
                return
            }
            continuation.yield(
                .chatCompletion(
                    callID: callID,
                    itemID: itemID,
                    request: request,
                    inputItemID: delegatedInputItemID(object) ?? latestInputItemID
                )
            )
        default:
            break
        }
    }

    private func startKeepalive() {
        lastPong = Date()
        keepaliveTask?.cancel()
        keepaliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard let self, !closed else { return }
                if Date().timeIntervalSince(lastPong) > 45 {
                    yieldError("Realtime keepalive timed out.")
                    close()
                    return
                }
                sendFrame(["type": .string("bridge.ping")])
            }
        }
    }

    private func yieldError(_ message: String) {
        continuation.yield(.error(message))
        close()
    }

    private func delegatedRequest(_ object: JSONObject) -> String {
        let arguments = delegatedArguments(object)
        return arguments?["request"]?.stringValue
            ?? object["request"]?.stringValue
            ?? ""
    }

    private func delegatedInputItemID(_ object: JSONObject) -> String? {
        let arguments = delegatedArguments(object)
        return arguments?["input_item_id"]?.stringValue
            ?? object["response"]?["metadata"]?["input_item_id"]?.stringValue
            ?? object["input_item_id"]?.stringValue
            ?? object["item_id"]?.stringValue
    }

    private func delegatedArguments(_ object: JSONObject) -> JSONObject? {
        guard let raw = object["arguments"] ?? object["args"] else { return nil }
        if let direct = raw.objectValue { return direct }
        guard let text = raw.stringValue else { return nil }
        return (try? JSONDecoder.nui.decode(JSONValue.self, from: Data(text.utf8)))?.objectValue
    }
}
