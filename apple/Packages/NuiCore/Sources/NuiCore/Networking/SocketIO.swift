import Foundation

public enum SocketIOEvent: Sendable, Equatable {
    case connected
    case event(name: String, payload: JSONValue, acknowledgementID: Int?)
    case acknowledgement(id: Int, payload: JSONValue)
    case disconnected(String)
}

struct SocketIOCodec: Sendable {
    static func connect(auth: JSONObject) throws -> String {
        "40" + String(decoding: try JSONEncoder.nui.encode(JSONValue.object(auth)), as: UTF8.self)
    }

    static func encodeEvent(_ name: String, payload: JSONValue) throws -> String {
        let array = JSONValue.array([.string(name), payload])
        return "42" + String(decoding: try JSONEncoder.nui.encode(array), as: UTF8.self)
    }

    static func encodeAck(id: Int, payload: JSONValue) throws -> String {
        "43\(id)" + String(decoding: try JSONEncoder.nui.encode(payload), as: UTF8.self)
    }

    static func parse(_ packet: String) throws -> SocketIOEvent? {
        if packet == "2" { return nil }
        if packet == "40" { return .connected }
        if packet.hasPrefix("41") { return .disconnected("Socket disconnected") }
        if packet.hasPrefix("44") {
            return .disconnected(String(packet.dropFirst(2)))
        }
        if packet.hasPrefix("42") {
            return try parseEventBody(String(packet.dropFirst(2)))
        }
        if packet.hasPrefix("43") {
            let body = String(packet.dropFirst(2))
            let digits = body.prefix { $0.isNumber }
            guard !digits.isEmpty,
                  let id = Int(digits)
            else { return nil }
            let json = String(body.dropFirst(digits.count))
            let payload = try decode(json)
            return .acknowledgement(id: id, payload: payload)
        }
        return nil
    }

    private static func parseEventBody(_ body: String) throws -> SocketIOEvent? {
        let digits = body.prefix { $0.isNumber }
        let ackID = Int(digits)
        let json = digits.isEmpty ? body : String(body.dropFirst(digits.count))
        guard case .array(let values) = try decode(json),
              values.count >= 1,
              let name = values[0].stringValue
        else { return nil }
        let payload = values.count > 1 ? values[1] : .null
        return .event(name: name, payload: payload, acknowledgementID: ackID)
    }

    private static func decode(_ json: String) throws -> JSONValue {
        try JSONDecoder.nui.decode(JSONValue.self, from: Data(json.utf8))
    }
}

public actor OpenWebUISocketClient {
    private let socketURL: URL
    private let token: String
    private let headers: [String: String]
    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    public let events: AsyncThrowingStream<SocketIOEvent, Error>
    private let continuation: AsyncThrowingStream<SocketIOEvent, Error>.Continuation
    private var isClosing = false
    public private(set) var sessionID: String?

    public init(
        baseURL: String,
        token: String,
        customHeaders: [String: String] = [:]
    ) throws {
        let normalized = try ConnectionValidator.normalizedBaseURL(baseURL)
        guard let root = URL(string: normalized) else {
            throw NuiError.invalidConfiguration("The server URL is invalid.")
        }
        var components = URLComponents()
        components.scheme = root.scheme == "https" ? "wss" : "ws"
        components.host = root.host
        components.port = root.port
        let prefix = root.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.path = prefix.isEmpty
            ? "/ws/socket.io/"
            : "/\(prefix)/ws/socket.io/"
        components.queryItems = [
            URLQueryItem(name: "EIO", value: "4"),
            URLQueryItem(name: "transport", value: "websocket"),
        ]
        guard let url = components.url else {
            throw NuiError.invalidConfiguration("The Socket.IO URL is invalid.")
        }
        socketURL = url
        self.token = token
        headers = customHeaders
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
        (events, continuation) = AsyncThrowingStream.makeStream(of: SocketIOEvent.self)
    }

    public func connect() async throws {
        guard task == nil else { return }
        var request = URLRequest(url: socketURL)
        request.timeoutInterval = 15
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let socket = session.webSocketTask(with: request)
        task = socket
        socket.resume()

        let open = try await receiveText(socket)
        guard open.hasPrefix("0") else {
            throw NuiError.remote("The Socket.IO server did not open an Engine.IO session.", code: nil)
        }
        try await send(
            SocketIOCodec.connect(auth: ["token": .string(token)]),
            on: socket
        )

        while true {
            let packet = try await receiveText(socket)
            if packet == "2" {
                try await send("3", on: socket)
                continue
            }
            if packet.hasPrefix("40") {
                let body = String(packet.dropFirst(2))
                if let data = body.data(using: .utf8),
                   let value = try? JSONDecoder.nui.decode(JSONValue.self, from: data) {
                    sessionID = value["sid"]?.stringValue
                }
                continuation.yield(.connected)
                break
            }
            if packet.hasPrefix("44") {
                throw NuiError.unauthenticated("The Socket.IO connection was rejected.")
            }
        }
        Task { await receiveLoop(socket) }
    }

    /// Nonisolated accessor for callers outside the actor that need to
    /// iterate the event stream.
    public func eventStream() -> AsyncThrowingStream<SocketIOEvent, Error> {
        events
    }

    public func sendEvent(_ name: String, payload: JSONValue) async throws {
        guard let task else { throw NuiError.network("Socket.IO is not connected.") }
        try await send(SocketIOCodec.encodeEvent(name, payload: payload), on: task)
    }

    public func acknowledge(id: Int, payload: JSONValue) async throws {
        guard let task else { throw NuiError.network("Socket.IO is not connected.") }
        try await send(SocketIOCodec.encodeAck(id: id, payload: payload), on: task)
    }

    public func close() {
        isClosing = true
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        continuation.finish()
    }

    private func receiveLoop(_ socket: URLSessionWebSocketTask) async {
        do {
            while !isClosing {
                let packet = try await receiveText(socket)
                if packet == "2" {
                    try await send("3", on: socket)
                    continue
                }
                if let event = try SocketIOCodec.parse(packet) {
                    continuation.yield(event)
                }
            }
        } catch {
            if !isClosing {
                continuation.yield(.disconnected(error.localizedDescription))
                continuation.finish(throwing: error)
            }
            task = nil
        }
    }

    private func receiveText(_ socket: URLSessionWebSocketTask) async throws -> String {
        let message = try await socket.receive()
        switch message {
        case .string(let value): return value
        case .data(let data): return String(decoding: data, as: UTF8.self)
        @unknown default:
            throw NuiError.decoding("Unknown WebSocket frame.")
        }
    }

    private func send(_ text: String, on socket: URLSessionWebSocketTask) async throws {
        try await socket.send(.string(text))
    }
}
