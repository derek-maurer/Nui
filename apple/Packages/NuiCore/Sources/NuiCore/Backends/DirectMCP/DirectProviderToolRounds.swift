import Foundation

public extension OpenAICompatibleClient {
    func streamToolRound(
        model: String,
        messages: [DirectToolMessage],
        tools: [DirectToolDefinition],
        reasoningEffort: String?
    ) -> AsyncThrowingStream<DirectToolRoundEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var body: JSONObject = [
                        "model": .string(model),
                        "stream": .bool(true),
                        "messages": .array(Self.openAIMessages(messages)),
                    ]
                    if !tools.isEmpty {
                        body["tools"] = .array(tools.map(\.openAIJSON))
                    }
                    if let reasoningEffort {
                        body["reasoning_effort"] = .string(reasoningEffort)
                    }
                    let request = try makeRequest(
                        path: "/chat/completions",
                        method: "POST",
                        body: try JSONEncoder.nui.encode(JSONValue.object(body))
                    )
                    let (bytes, response) = try await session.bytes(for: request)
                    try validate(response, data: nil)

                    var accumulators: [Int: ToolAccumulator] = [:]
                    var terminal = false
                    var sawDone = false

                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" {
                            sawDone = true
                            break
                        }
                        guard let data = payload.data(using: .utf8),
                              let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data)
                        else { continue }
                        if let error = root["error"]?["message"]?.stringValue {
                            continuation.finish(throwing: NuiError.remote(error, code: nil))
                            return
                        }
                        guard let choice = root["choices"]?.arrayValue?.first else { continue }
                        if let delta = choice["delta"]?.objectValue {
                            if let reasoning = delta["reasoning_content"]?.stringValue
                                ?? delta["reasoning"]?.stringValue,
                               !reasoning.isEmpty {
                                continuation.yield(.reasoning(reasoning))
                            }
                            if let content = delta["content"]?.stringValue,
                               !content.isEmpty {
                                continuation.yield(.text(content))
                            }
                            for value in delta["tool_calls"]?.arrayValue ?? [] {
                                guard let object = value.objectValue else { continue }
                                let index = Int(object["index"]?.intValue ?? 0)
                                var accumulator = accumulators[index] ?? ToolAccumulator()
                                if let id = object["id"]?.stringValue, !id.isEmpty {
                                    accumulator.id = id
                                }
                                if let function = object["function"]?.objectValue {
                                    if let name = function["name"]?.stringValue,
                                       !name.isEmpty {
                                        accumulator.name = name
                                    }
                                    if let arguments = function["arguments"]?.stringValue {
                                        accumulator.arguments += arguments
                                    }
                                }
                                accumulators[index] = accumulator
                            }
                        }
                        let finish = choice["finish_reason"]?.stringValue
                        if finish == "tool_calls" {
                            terminal = true
                            break
                        }
                        if finish == "stop" || finish == "length" || finish == "content_filter" {
                            terminal = true
                            break
                        }
                    }

                    if !accumulators.isEmpty {
                        let calls = try Self.toolCalls(from: accumulators)
                        continuation.yield(.toolCalls(calls))
                    } else if terminal || sawDone {
                        continuation.yield(.completed)
                    } else {
                        continuation.yield(
                            .interrupted("The provider stream ended before completion.")
                        )
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: NuiError.cancelled)
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish(throwing: NuiError.cancelled)
                } catch {
                    continuation.finish(
                        throwing: (error as? NuiError)
                            ?? NuiError.network("The provider stream was interrupted.")
                    )
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func openAIMessages(_ messages: [DirectToolMessage]) -> [JSONValue] {
        messages.map { message in
            if message.role == "assistant", !message.toolCalls.isEmpty {
                return .object([
                    "role": .string("assistant"),
                    "content": .string(message.content),
                    "tool_calls": .array(
                        message.toolCalls.map { call in
                            .object([
                                "id": .string(call.id),
                                "type": .string("function"),
                                "function": .object([
                                    "name": .string(call.name),
                                    "arguments": .string(argumentsString(call.arguments)),
                                ]),
                            ])
                        }
                    ),
                ])
            }
            if message.role == "tool" {
                return .object([
                    "role": .string("tool"),
                    "tool_call_id": .string(message.toolCallID ?? ""),
                    "content": .string(message.content),
                ])
            }
            return .object([
                "role": .string(message.role),
                "content": .string(message.content),
            ])
        }
    }

    private static func argumentsString(_ value: JSONValue) -> String {
        guard let data = try? JSONEncoder.nui.encode(value) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }

    fileprivate struct ToolAccumulator {
        var id = ""
        var name = ""
        var arguments = ""
    }

    fileprivate static func toolCalls(
        from accumulators: [Int: ToolAccumulator]
    ) throws -> [DirectToolCall] {
        try accumulators.sorted { $0.key < $1.key }.map { index, accumulator in
            let id = accumulator.id.isEmpty ? "call_\(index)" : accumulator.id
            let name = accumulator.name
            guard !name.isEmpty else {
                throw NuiError.decoding("The provider returned a tool call without a name.")
            }
            let arguments: JSONValue
            if accumulator.arguments.isEmpty {
                arguments = .object([:])
            } else if let data = accumulator.arguments.data(using: .utf8),
                      let decoded = try? JSONDecoder.nui.decode(JSONValue.self, from: data),
                      decoded.objectValue != nil {
                arguments = decoded
            } else {
                throw NuiError.decoding("The provider returned invalid tool arguments.")
            }
            return DirectToolCall(id: id, name: name, arguments: arguments)
        }
    }
}

public extension OllamaClient {
    func streamToolRound(
        model: String,
        messages: [DirectToolMessage],
        tools: [DirectToolDefinition],
        reasoningEffort: String?
    ) -> AsyncThrowingStream<DirectToolRoundEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var body: JSONObject = [
                        "model": .string(model),
                        "stream": .bool(true),
                        "messages": .array(Self.ollamaMessages(messages)),
                    ]
                    if !tools.isEmpty {
                        body["tools"] = .array(tools.map(\.ollamaJSON))
                    }
                    let request = try makeRequest(
                        path: "/api/chat",
                        method: "POST",
                        body: try JSONEncoder.nui.encode(JSONValue.object(body))
                    )
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw NuiError.decoding("Ollama returned no HTTP response.")
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        throw NuiError.remote(
                            "Ollama returned HTTP \(http.statusCode).",
                            code: http.statusCode
                        )
                    }

                    var calls: [DirectToolCall] = []
                    var done = false
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard !line.isEmpty,
                              let data = line.data(using: .utf8),
                              let root = try? JSONDecoder.nui.decode(JSONValue.self, from: data)
                        else { continue }
                        if let message = root["message"]?.objectValue {
                            if let thinking = message["thinking"]?.stringValue,
                               !thinking.isEmpty {
                                continuation.yield(.reasoning(thinking))
                            }
                            if let content = message["content"]?.stringValue,
                               !content.isEmpty {
                                continuation.yield(.text(content))
                            }
                            for value in message["tool_calls"]?.arrayValue ?? [] {
                                guard let object = value.objectValue,
                                      let function = object["function"]?.objectValue,
                                      let name = function["name"]?.stringValue,
                                      !name.isEmpty
                                else { continue }
                                let id = object["id"]?.stringValue
                                    ?? "ollama_\(calls.count)"
                                let arguments = Self.ollamaArguments(
                                    function["arguments"]
                                )
                                calls.append(
                                    DirectToolCall(
                                        id: id,
                                        name: name,
                                        arguments: arguments
                                    )
                                )
                            }
                        }
                        if root["done"]?.boolValue == true {
                            done = true
                            break
                        }
                    }
                    if !done {
                        continuation.yield(
                            .interrupted("Ollama ended before the final done frame.")
                        )
                    } else {
                        if !calls.isEmpty {
                            continuation.yield(.toolCalls(calls))
                        }
                        continuation.yield(.completed)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: NuiError.cancelled)
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish(throwing: NuiError.cancelled)
                } catch {
                    continuation.finish(
                        throwing: (error as? NuiError)
                            ?? NuiError.network("The Ollama stream was interrupted.")
                    )
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func ollamaMessages(_ messages: [DirectToolMessage]) -> [JSONValue] {
        messages.map { message in
            if message.role == "assistant", !message.toolCalls.isEmpty {
                return .object([
                    "role": .string("assistant"),
                    "content": .string(message.content),
                    "tool_calls": .array(
                        message.toolCalls.map { call in
                            .object([
                                "id": .string(call.id),
                                "function": .object([
                                    "name": .string(call.name),
                                    "arguments": call.arguments,
                                ]),
                            ])
                        }
                    ),
                ])
            }
            if message.role == "tool" {
                return .object([
                    "role": .string("tool"),
                    "tool_name": .string(message.toolName ?? message.toolCallID ?? ""),
                    "content": .string(message.content),
                ])
            }
            return .object([
                "role": .string(message.role),
                "content": .string(message.content),
            ])
        }
    }

    private static func ollamaArguments(_ value: JSONValue?) -> JSONValue {
        guard let value else { return .object([:]) }
        if value.objectValue != nil { return value }
        if let text = value.stringValue,
           let data = text.data(using: .utf8),
           let decoded = try? JSONDecoder.nui.decode(JSONValue.self, from: data),
           decoded.objectValue != nil {
            return decoded
        }
        return .string(value.stringValue ?? "")
    }
}

extension OpenAICompatibleClient: DirectToolRoundProvider {}
extension OllamaClient: DirectToolRoundProvider {}

