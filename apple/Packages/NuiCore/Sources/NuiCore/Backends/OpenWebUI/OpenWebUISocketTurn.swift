import Foundation

public struct SocketAskUser: Sendable, Equatable {
    public var questions: [SocketAskUserQuestion]
    public var allowOther: Bool
    public var acknowledgementID: Int?
    public var messageID: String?
    public var callID: String?
}

public struct SocketAskUserQuestion: Sendable, Equatable, Identifiable {
    public var id: String
    public var header: String
    public var question: String
    public var options: [SocketAskUserOption]
}

public struct SocketAskUserOption: Sendable, Equatable {
    public var label: String
    public var description: String
}

public struct SocketToolApproval: Sendable, Equatable {
    public var callID: String
    public var name: String
    public var arguments: String
}

public struct SocketStatus: Sendable, Equatable {
    public var action: String?
    public var description: String
    public var done: Bool
    public var error: Bool
    public var hidden: Bool
    public var query: String?
    public var queries: [String]
    public var urls: [String]
    public var itemCount: Int?
    public var count: Int?

    public init(
        action: String? = nil,
        description: String,
        done: Bool = false,
        error: Bool = false,
        hidden: Bool = false,
        query: String? = nil,
        queries: [String] = [],
        urls: [String] = [],
        itemCount: Int? = nil,
        count: Int? = nil
    ) {
        self.action = action
        self.description = description
        self.done = done
        self.error = error
        self.hidden = hidden
        self.query = query
        self.queries = queries
        self.urls = urls
        self.itemCount = itemCount
        self.count = count
    }
}

public enum SocketTurnEvent: Sendable, Equatable {
    case replace(String)
    case text(String)
    case reasoningReplace(String)
    case sources(JSONValue)
    case status(SocketStatus)
    case askUser(SocketAskUser)
    case approval(SocketToolApproval)
    case completed
    case cancelled
    case error(String)
}

/// Reduces socket frames for one turn. Stateful because a provider
/// `finish_reason` is only terminal while no tool call has run: Open WebUI
/// pauses a tool turn after the provider finishes, runs the tool, and streams
/// the continuation on the same socket.
public struct SocketTurnReducer: Sendable {
    public private(set) var sawToolCall: Bool
    private var toolProgress = SocketToolProgress()

    public init(sawToolCall: Bool = false) {
        self.sawToolCall = sawToolCall
    }

    public mutating func reduce(
        object: JSONObject,
        ackID: Int?,
        messageID: String
    ) -> (events: [SocketTurnEvent], terminal: Bool) {
        let reduced = OpenWebUIClient.reduceSocketEventFrame(
            object: object,
            ackID: ackID,
            messageID: messageID,
            sawToolCall: sawToolCall
        )
        sawToolCall = reduced.sawToolCall
        // Native function-calling turns stream the call itself but no
        // `status` event. Derive a live row so the transcript says what the
        // model is doing while the tool runs.
        let progress = toolProgress.events(for: object)
        return (progress + reduced.events, reduced.terminal)
    }
}

/// Tracks native function calls across socket frames. A call starts when its
/// name appears (Responses output item, OpenAI `tool_calls` delta, or a
/// `chat:completion` output snapshot) and finishes when Open WebUI appends the
/// matching `function_call_output`.
struct SocketToolProgress: Sendable {
    private var names: [String: String] = [:]
    private var started: Set<String> = []
    private var finished: Set<String> = []
    private var activeCallID: String?
    private var providerSearchDone: Bool?

    mutating func events(for object: JSONObject) -> [SocketTurnEvent] {
        let data = object["data"]?.objectValue ?? object
        guard let type = data["type"]?.stringValue else { return [] }
        let inner = data["data"]?.objectValue ?? data
        var events: [SocketTurnEvent] = []

        if type == "response:completion" {
            let innerType = inner["type"]?.stringValue ?? ""
            if innerType == "response.output_item.added"
                || innerType == "response.output_item.done",
               let item = inner["item"]?.objectValue {
                handle(item: item, events: &events)
            }
            if innerType.hasPrefix("response.web_search_call") {
                let done = innerType.hasSuffix(".completed")
                if providerSearchDone != done {
                    providerSearchDone = done
                    events.append(
                        .status(
                            SocketStatus(
                                action: "web_search",
                                description: done
                                    ? "Searched the web"
                                    : "Searching the web",
                                done: done
                            )
                        )
                    )
                }
            }
        } else if type == "chat:completion" {
            if let output = inner["output"]?.arrayValue {
                for item in output {
                    if let object = item.objectValue {
                        handle(item: object, events: &events)
                    }
                }
            }
            if let choices = inner["choices"]?.arrayValue {
                for choice in choices {
                    if let calls = choice["delta"]?["tool_calls"]?.arrayValue {
                        for call in calls {
                            if let object = call.objectValue {
                                handleToolCallDelta(object, events: &events)
                            }
                        }
                    }
                }
            }
            if let calls = inner["tool_calls"]?.arrayValue {
                for call in calls {
                    if let object = call.objectValue {
                        handleToolCallDelta(object, events: &events)
                    }
                }
            }
        }
        return events
    }

    private mutating func handleToolCallDelta(
        _ object: JSONObject,
        events: inout [SocketTurnEvent]
    ) {
        let name = object["function"]?["name"]?.stringValue
            ?? object["name"]?.stringValue
            ?? ""
        guard !name.isEmpty else { return }
        let callID = object["id"]?.stringValue
            ?? object["call_id"]?.stringValue
            ?? ""
        guard !callID.isEmpty else { return }
        start(callID: callID, name: name, events: &events)
    }

    private mutating func handle(
        item: JSONObject,
        events: inout [SocketTurnEvent]
    ) {
        switch item["type"]?.stringValue ?? "" {
        case "function_call":
            let name = item["name"]?.stringValue
                ?? item["function"]?["name"]?.stringValue
                ?? ""
            let callID = item["call_id"]?.stringValue
                ?? item["id"]?.stringValue
                ?? ""
            guard !callID.isEmpty else { return }
            if !name.isEmpty { names[callID] = name }
            if item["status"]?.stringValue == "failed",
               !finished.contains(callID) {
                finish(
                    callID: callID,
                    name: name,
                    error: true,
                    events: &events
                )
                return
            }
            if !name.isEmpty {
                start(callID: callID, name: name, events: &events)
            }
        case "function_call_output":
            let callID = item["call_id"]?.stringValue
                ?? item["id"]?.stringValue
                ?? ""
            guard !callID.isEmpty, !finished.contains(callID) else { return }
            finish(
                callID: callID,
                name: names[callID] ?? "",
                error: item["status"]?.stringValue == "failed",
                events: &events
            )
        case "web_search_call":
            let done = item["status"]?.stringValue == "completed"
            guard providerSearchDone != done else { return }
            providerSearchDone = done
            events.append(
                .status(
                    SocketStatus(
                        action: "web_search",
                        description: done ? "Searched the web" : "Searching the web",
                        done: done
                    )
                )
            )
        default:
            break
        }
    }

    private mutating func start(
        callID: String,
        name: String,
        events: inout [SocketTurnEvent]
    ) {
        guard !started.contains(callID),
              !finished.contains(callID),
              name.caseInsensitiveCompare("ask_user") != .orderedSame
        else { return }
        started.insert(callID)
        names[callID] = name
        activeCallID = callID
        events.append(
            .status(
                SocketStatus(
                    action: NuiToolStatusText.action(for: name),
                    description: NuiToolStatusText.progressLabel(
                        for: name,
                        done: false
                    ),
                    done: false
                )
            )
        )
    }

    private mutating func finish(
        callID: String,
        name: String,
        error: Bool,
        events: inout [SocketTurnEvent]
    ) {
        finished.insert(callID)
        guard activeCallID == callID else { return }
        activeCallID = nil
        guard !name.isEmpty else { return }
        events.append(
            .status(
                SocketStatus(
                    action: NuiToolStatusText.action(for: name),
                    description: NuiToolStatusText.progressLabel(
                        for: name,
                        done: true
                    ),
                    done: true,
                    error: error
                )
            )
        )
    }
}

public struct OpenWebUISocketTurn: Sendable {
    public let events: AsyncThrowingStream<SocketTurnEvent, Error>
    public let socket: OpenWebUISocketClient
    public let chatID: String
    public let assistantID: String
}

public extension OpenWebUIClient {
    func startSocketTurn(
        chatID: String,
        assistantID: String,
        parentID: String?,
        userMessage: ChatMessage,
        model: String,
        messages: [ChatMessage],
        attachments: [ChatAttachment] = [],
        webSearch: Bool = false,
        toolIDs: [String] = [],
        params: JSONObject = [:]
    ) async throws -> OpenWebUISocketTurn {
        let socket = try makeSocketClient()
        try await socket.connect()
        guard let sessionID = await socket.sessionID else {
            throw NuiError.remote("Socket.IO did not provide a session identifier.", code: nil)
        }

        var wireMessages: [JSONValue] = messages.map { message in
            .object([
                "role": .string(message.role),
                "content": .string(message.content),
            ])
        }
        let images = attachments.filter(\.isImage)
        if !images.isEmpty, let last = wireMessages.indices.last {
            var parts: [JSONValue] = [
                .object([
                    "type": .string("text"),
                    "text": .string(messages[last].content),
                ]),
            ]
            for image in images {
                guard let url = image.dataURL ?? image.serverID else { continue }
                parts.append(
                    .object([
                        "type": .string("image_url"),
                        "image_url": .object(["url": .string(url)]),
                    ])
                )
            }
            wireMessages[last] = .object([
                "role": .string(messages[last].role),
                "content": .array(parts),
            ])
        }

        var userObject: JSONObject = userMessage.raw
        userObject["id"] = .string(userMessage.id)
        userObject["parentId"] = parentID.map(JSONValue.string) ?? .null
        userObject["childrenIds"] = .array([])
        userObject["role"] = .string("user")
        userObject["content"] = .string(userMessage.content)
        userObject["timestamp"] = .number(Decimal(Int64(Date().timeIntervalSince1970)))
        userObject["models"] = .array([.string(model)])
        if !attachments.isEmpty {
            userObject["files"] = .array(
                attachments.map { .object($0.persistedFileReference) }
            )
        }

        let documents = attachments.filter { !$0.isImage }.compactMap { attachment -> JSONValue? in
            guard let id = attachment.serverID else { return nil }
            return .object(["type": .string("file"), "id": .string(id)])
        }

        var body: JSONObject = [
            "model": .string(model),
            "messages": .array(wireMessages),
            "stream": .bool(true),
            "chat_id": .string(chatID),
            "id": .string(assistantID),
            "parent_id": parentID.map(JSONValue.string) ?? .null,
            "user_message": .object(userObject),
            "session_id": .string(sessionID),
            "features": .object(["web_search": .bool(webSearch)]),
        ]
        if !documents.isEmpty {
            body["files"] = .array(documents)
        }
        if !toolIDs.isEmpty {
            body["tool_ids"] = .array(toolIDs.map { .string($0) })
        }
        if !params.isEmpty {
            body["params"] = .object(params)
        }

        let response = try await request(
            path: "/api/chat/completions",
            method: "POST",
            body: try JSONEncoder.nui.encode(JSONValue.object(body)),
            bearerToken: token
        )
        if let ack = try? JSONDecoder.nui.decode(JSONValue.self, from: response.data),
           ack["status"]?.boolValue == false {
            throw NuiError.remote("The server rejected the socket turn.", code: nil)
        }

        let stream = AsyncThrowingStream<SocketTurnEvent, Error> { continuation in
            let task = Task {
                var reducer = SocketTurnReducer()
                do {
                    for try await event in socket.events {
                        guard case .event(let name, let payload, let ackID) = event,
                              name == "events" || name == "chat-events"
                        else { continue }
                        let object = payload.objectValue ?? [:]
                        if let chat = object["chat_id"]?.stringValue, chat != chatID {
                            continue
                        }
                        if let messageID = object["message_id"]?.stringValue,
                           !messageID.isEmpty,
                           messageID != assistantID {
                            continue
                        }
                        let reduced = reducer.reduce(
                            object: object,
                            ackID: ackID,
                            messageID: assistantID
                        )
                        for item in reduced.events {
                            continuation.yield(item)
                        }
                        if reduced.terminal {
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
        return OpenWebUISocketTurn(
            events: stream,
            socket: socket,
            chatID: chatID,
            assistantID: assistantID
        )
    }

    func answerSocketAskUser(
        socket: OpenWebUISocketClient,
        acknowledgementID: Int,
        answers: JSONValue
    ) async throws {
        try await socket.acknowledge(
            id: acknowledgementID,
            payload: .object([
                "status": .string("answered"),
                "answers": answers,
            ])
        )
    }

    func resolveToolCall(
        chatID: String,
        messageID: String,
        callID: String,
        approve: Bool
    ) async throws {
        let payload = JSONValue.object([
            "call_id": .string(callID),
            "action": .string(approve ? "approve" : "reject"),
        ])
        _ = try await request(
            path: "/api/v1/chats/\(try encodedPathID(chatID))/messages/\(try encodedPathID(messageID))/resolve",
            method: "POST",
            body: try JSONEncoder.nui.encode(payload),
            bearerToken: token
        )
    }

    func resolveAskUser(
        chatID: String,
        messageID: String,
        callID: String,
        answers: JSONValue,
        cancelled: Bool
    ) async throws {
        let payload = JSONValue.object([
            "call_id": .string(callID),
            "action": .string(cancelled ? "reject" : "answer"),
            "answers": answers,
        ])
        _ = try await request(
            path: "/api/v1/chats/\(try encodedPathID(chatID))/messages/\(try encodedPathID(messageID))/resolve",
            method: "POST",
            body: try JSONEncoder.nui.encode(payload),
            bearerToken: token
        )
    }

    func stopChatTask(chatID: String) async throws {
        let encoded = try encodedPathID(chatID)
        _ = try await request(
            path: "/api/tasks/chat/\(encoded)/stop",
            method: "POST",
            body: Data("{}".utf8),
            bearerToken: token
        )
    }

    static func reduceSocketEvent(
        object: JSONObject,
        ackID: Int?,
        messageID: String
    ) -> (events: [SocketTurnEvent], terminal: Bool) {
        let reduced = reduceSocketEventFrame(
            object: object,
            ackID: ackID,
            messageID: messageID,
            sawToolCall: false
        )
        return (reduced.events, reduced.terminal)
    }

    static func reduceSocketEventFrame(
        object: JSONObject,
        ackID: Int?,
        messageID: String,
        sawToolCall: Bool
    ) -> (events: [SocketTurnEvent], terminal: Bool, sawToolCall: Bool) {
        let data = object["data"]?.objectValue ?? object
        let type = data["type"]?.stringValue
        let inner = data["data"]?.objectValue ?? data
        let toolCallSeen = sawToolCall || detectsToolCall(type: type, inner: inner)

        if type == "request:user_input" {
            let parsed = parseQuestions(
                inner,
                acknowledgementID: ackID,
                messageID: messageID,
                callID: nil
            )
            if let parsed {
                return ([.askUser(parsed)], false, true)
            }
            return ([], false, true)
        }
        if type == "status" {
            let status = SocketStatus(
                action: inner["action"]?.stringValue,
                description: inner["description"]?.stringValue ?? "",
                done: inner["done"]?.boolValue ?? false,
                error: inner["error"]?.boolValue ?? false,
                hidden: inner["hidden"]?.boolValue ?? false,
                query: inner["query"]?.stringValue,
                queries: inner["queries"]?.arrayValue?
                    .compactMap(\.stringValue) ?? [],
                urls: inner["urls"]?.arrayValue?
                    .compactMap(\.stringValue) ?? [],
                itemCount: inner["items"]?.arrayValue?.count,
                count: inner["count"]?.intValue.map(Int.init)
            )
            return ([.status(status)], false, toolCallSeen)
        }
        if type == "chat:message:error" {
            let message = inner["error"]?.stringValue
                ?? inner["error"]?["content"]?.stringValue
                ?? "The server could not generate a response."
            return ([.error(message)], true, toolCallSeen)
        }
        if type == "chat:tasks:cancel" {
            return ([.cancelled], true, toolCallSeen)
        }
        if type == "response:completion" {
            if inner["type"]?.stringValue == "response.output_text.delta",
               let delta = inner["delta"]?.stringValue {
                return ([.text(delta)], false, toolCallSeen)
            }
            if inner["type"]?.stringValue == "response.reasoning_text.delta",
               let delta = inner["delta"]?.stringValue {
                return ([.reasoningReplace(delta)], false, toolCallSeen)
            }
        }
        if type == "chat:completion" {
            let done = inner["done"]?.boolValue == true
                || data["done"]?.boolValue == true
                || object["done"]?.boolValue == true

            if inner["type"]?.stringValue == "response.output_text.delta",
               let delta = inner["delta"]?.stringValue {
                return ([.text(delta)], false, toolCallSeen)
            }
            if let sources = inner["sources"] {
                return ([.sources(sources)], done, toolCallSeen)
            }
            if let output = inner["output"]?.arrayValue {
                let prompts = parseOutputPrompts(output, messageID: messageID)
                if !prompts.isEmpty {
                    return (prompts, done, toolCallSeen)
                }
                // A final frame that only carries `done` + `output` (no new
                // text, no prompts) is still the end of the turn.
            }
            if let content = inner["content"]?.stringValue {
                return ([.replace(content)], done, toolCallSeen)
            }
            if let choices = inner["choices"]?.arrayValue,
               let choice = choices.first?.objectValue {
                var events: [SocketTurnEvent] = []
                if let delta = choice["delta"]?.objectValue {
                    let reasoning = delta["reasoning_content"]?.stringValue
                        ?? delta["reasoning"]?.stringValue
                        ?? delta["thinking"]?.stringValue
                    if let reasoning, !reasoning.isEmpty {
                        events.append(.reasoningReplace(reasoning))
                    }
                    if let text = delta["content"]?.stringValue, !text.isEmpty {
                        events.append(.text(text))
                    }
                }
                let finish = choice["finish_reason"]?.stringValue
                // A raw provider `finish_reason` is only authoritative for a
                // turn that never ran a tool. Open WebUI pauses a tool turn
                // after the provider's finish chunk, executes the tool (web
                // search, MCP, …) and re-streams the continuation on this same
                // socket, ending it with its own `done: true` frame.
                let finishIsTerminal = finish.map(Self.isTerminalFinishReason) ?? false
                let terminal = !toolCallSeen && finishIsTerminal
                if terminal {
                    events.append(.completed)
                }
                if !events.isEmpty {
                    return (events, terminal, toolCallSeen)
                }
            }
            if done {
                return ([.completed], true, toolCallSeen)
            }
        }
        if data["done"]?.boolValue == true || object["done"]?.boolValue == true {
            return ([.completed], true, toolCallSeen)
        }
        return ([], false, toolCallSeen)
    }

    /// Tool calls reach the socket in several shapes: Open WebUI's rebuilt
    /// `output` items, Responses API item events, or raw provider deltas.
    private static func detectsToolCall(type: String?, inner: JSONObject) -> Bool {
        if type == "request:user_input" || type == "confirmation" || type == "input" {
            return true
        }
        if let innerType = inner["type"]?.stringValue {
            if innerType.hasPrefix("response.function_call") {
                return true
            }
            if innerType == "response.output_item.added" || innerType == "response.output_item.done",
               let itemType = inner["item"]?["type"]?.stringValue,
               itemType == "function_call" || itemType == "function_call_output" {
                return true
            }
        }
        if let toolCalls = inner["tool_calls"]?.arrayValue, !toolCalls.isEmpty {
            return true
        }
        if let output = inner["output"]?.arrayValue {
            for item in output {
                guard let itemType = item["type"]?.stringValue else { continue }
                if itemType == "function_call" || itemType == "function_call_output" {
                    return true
                }
            }
        }
        if let choices = inner["choices"]?.arrayValue {
            for choice in choices {
                if let deltaCalls = choice["delta"]?["tool_calls"]?.arrayValue,
                   !deltaCalls.isEmpty {
                    return true
                }
                if let messageCalls = choice["message"]?["tool_calls"]?.arrayValue,
                   !messageCalls.isEmpty {
                    return true
                }
            }
        }
        return false
    }

    private static func isTerminalFinishReason(_ reason: String) -> Bool {
        switch reason {
        case "stop", "length", "content_filter":
            return true
        default:
            return false
        }
    }

    private static func parseQuestions(
        _ inner: JSONObject,
        acknowledgementID: Int?,
        messageID: String?,
        callID: String?
    ) -> SocketAskUser? {
        guard let rawQuestions = inner["questions"]?.arrayValue else { return nil }
        let questions = rawQuestions.compactMap { value -> SocketAskUserQuestion? in
            guard let object = value.objectValue,
                  let id = object["id"]?.stringValue
            else { return nil }
            let options = object["options"]?.arrayValue?.compactMap { option -> SocketAskUserOption? in
                guard let option = option.objectValue,
                      let label = option["label"]?.stringValue
                else { return nil }
                return SocketAskUserOption(
                    label: label,
                    description: option["description"]?.stringValue ?? ""
                )
            } ?? []
            return SocketAskUserQuestion(
                id: id,
                header: object["header"]?.stringValue ?? "",
                question: object["question"]?.stringValue ?? "",
                options: options
            )
        }
        guard !questions.isEmpty else { return nil }
        return SocketAskUser(
            questions: questions,
            allowOther: inner["allow_other"]?.boolValue ?? true,
            acknowledgementID: acknowledgementID,
            messageID: messageID,
            callID: callID
        )
    }

    private static func parseOutputPrompts(
        _ output: [JSONValue],
        messageID: String
    ) -> [SocketTurnEvent] {
        var prompts: [SocketTurnEvent] = []
        for item in output {
            guard let object = item.objectValue,
                  object["type"]?.stringValue == "function_call",
                  object["status"]?.stringValue == "pending"
                    || object["status"]?.stringValue == "requires_action"
            else { continue }
            let name = object["name"]?.stringValue ?? ""
            let callID = object["call_id"]?.stringValue ?? object["id"]?.stringValue ?? ""
            let arguments = object["arguments"]?.stringValue ?? "{}"
            if name == "ask_user",
               let data = arguments.data(using: .utf8),
               let parsed = try? JSONDecoder.nui.decode(JSONValue.self, from: data),
               let object = parsed.objectValue,
               let prompt = parseQuestions(
                   object,
                   acknowledgementID: nil,
                   messageID: messageID,
                   callID: callID
               ) {
                prompts.append(.askUser(prompt))
            } else if !name.isEmpty {
                prompts.append(
                    .approval(
                        SocketToolApproval(
                            callID: callID,
                            name: name,
                            arguments: arguments
                        )
                    )
                )
            }
        }
        return prompts
    }
}
