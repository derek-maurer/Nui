import Foundation

public struct HermesGatewayStatus: Sendable, Equatable {
    public var desktopContract: Int
    public var authRequired: Bool
    public var botModeProtocol: Bool
    public var raw: JSONObject

    public init(
        desktopContract: Int = 1,
        authRequired: Bool = false,
        botModeProtocol: Bool = false,
        raw: JSONObject = [:]
    ) {
        self.desktopContract = desktopContract
        self.authRequired = authRequired
        self.botModeProtocol = botModeProtocol
        self.raw = raw
    }

    public var supportsAttachments: Bool {
        desktopContract >= 2
    }

    public init(raw value: JSONValue) {
        guard let object = value.objectValue else {
            self = HermesGatewayStatus()
            return
        }
        let contract = object["desktop_contract"]?.intValue
            ?? object["desktopContract"]?.intValue
            ?? object["contract"]?.intValue
            ?? 1
        self.desktopContract = Int(contract)
        self.authRequired = object["auth_required"]?.boolValue
            ?? object["authRequired"]?.boolValue
            ?? false
        self.botModeProtocol = object["bot_mode_protocol"]?.boolValue
            ?? object["botModeProtocol"]?.boolValue
            ?? false
        self.raw = object
    }
}

public struct HermesGatewayEvent: Sendable, Equatable {
    public var type: String
    public var payload: JSONValue
    public var sessionID: String?

    public init(type: String, payload: JSONValue = .null, sessionID: String? = nil) {
        self.type = type
        self.payload = payload
        self.sessionID = sessionID
    }
}

public struct HermesGatewaySessionMap: Sendable, Equatable {
    public var storedID: String
    public var runtimeID: String

    public init(storedID: String, runtimeID: String) {
        self.storedID = storedID
        self.runtimeID = runtimeID
    }
}

public protocol HermesGatewayTransport: Sendable {
    func connect(url: URL, headers: [String: String]) async throws
    func send(_ text: String) async throws
    func receive() -> AsyncThrowingStream<String, Error>
    func close() async
}

/// Raw text-frame WebSocket transport for the Gateway JSON-RPC protocol.
public final class URLSessionHermesGatewayTransport: HermesGatewayTransport, @unchecked Sendable {
    private let session: URLSession
    private let state = HermesGatewaySocketState()

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 15
            configuration.httpCookieStorage = nil
            configuration.urlCache = nil
            self.session = URLSession(configuration: configuration)
        }
    }

    public func connect(url: URL, headers: [String: String]) async throws {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let task = session.webSocketTask(with: request)
        state.set(task)
        task.resume()
    }

    public func send(_ text: String) async throws {
        guard let task = state.get() else {
            throw NuiError.network("The Hermes Gateway socket is not connected.")
        }
        try await task.send(.string(text))
    }

    public func receive() -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { [weak self] in
                guard let socket = self?.state.get() else {
                    continuation.finish(
                        throwing: NuiError.network(
                            "The Hermes Gateway socket is not connected."
                        )
                    )
                    return
                }
                do {
                    while !Task.isCancelled {
                        let message = try await socket.receive()
                        switch message {
                        case .string(let text):
                            continuation.yield(text)
                        case .data(let data):
                            if let text = String(data: data, encoding: .utf8) {
                                continuation.yield(text)
                            }
                        @unknown default:
                            break
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func close() async {
        state.take()?.cancel(with: .normalClosure, reason: nil)
    }
}

private final class HermesGatewaySocketState: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionWebSocketTask?

    func set(_ task: URLSessionWebSocketTask) {
        lock.lock()
        self.task = task
        lock.unlock()
    }

    func get() -> URLSessionWebSocketTask? {
        lock.lock()
        defer { lock.unlock() }
        return task
    }

    func take() -> URLSessionWebSocketTask? {
        lock.lock()
        defer { lock.unlock() }
        let task = task
        self.task = nil
        return task
    }
}


public struct HermesGatewayBot: Sendable, Equatable, Identifiable {
    public var name: String
    public var displayName: String
    public var avatarDataURL: String?

    public var id: String { name }

    public init(name: String, displayName: String, avatarDataURL: String? = nil) {
        self.name = name
        self.displayName = displayName
        self.avatarDataURL = avatarDataURL
    }
}
