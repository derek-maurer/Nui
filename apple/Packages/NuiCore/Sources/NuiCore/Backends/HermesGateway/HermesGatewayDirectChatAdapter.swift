import Foundation

/// Adapts the Hermes Desktop Gateway to the common direct-chat contract.
/// A stored session is created per turn; prompts are submitted only after the
/// event subscription is active.
public final class HermesGatewayDirectChatAdapter: DirectChatClient, @unchecked Sendable {
    private let client: HermesGatewayClient
    /// Called when the gateway requests a decision; the turn stays open until the
    /// host responds via the gateway client.
    public var onDecision: (@Sendable (HermesGatewayPendingDecision) -> Void)?

    public init(client: HermesGatewayClient) {
        self.client = client
    }

    public func listModels() async throws -> [ChatModel] {
        _ = try await client.ensureConnected()
        do {
            return try await client.modelsFallback()
        } catch {
            // Older gateways expose only RPC model options.
            let result = try await client.listModelsRPC()
            return HermesGatewayDirectChatAdapter.models(from: result)
        }
    }

    public func streamChat(
        model: String,
        messages: [ChatMessage],
        reasoningEffort: String? = nil
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let runBox = HermesGatewayRunBox()
            let task = Task {
                do {
                    _ = try await client.ensureConnected()
                    let history = messages
                        .filter { $0.role != "system" }
                        .map { "\($0.role): \($0.content)" }
                        .joined(separator: "\n\n")
                    let runtime = try await client.createSession(
                        model: model,
                        reasoningEffort: reasoningEffort
                    )
                    runBox.set(runtime)
                    let events = await client.events()
                    try await client.submitPrompt(runtimeID: runtime, text: history)

                    var terminal = false
                    for try await event in events {
                        if let sessionID = event.sessionID, sessionID != runtime {
                            continue
                        }
                        if let decision = HermesGatewayPendingDecision(event: event) {
                            onDecision?(decision)
                        }
                        for mapped in Self.map(event) {
                            if case .done = mapped { terminal = true }
                            if case .interrupted = mapped { terminal = true }
                            continuation.yield(mapped)
                        }
                        if terminal { break }
                    }
                    if !terminal {
                        continuation.yield(
                            .interrupted("The Hermes Gateway stream ended before completion.")
                        )
                    }
                    try? await client.closeSession(runtimeID: runtime)
                    runBox.clear()
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: NuiError.cancelled)
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish(throwing: NuiError.cancelled)
                } catch {
                    continuation.finish(
                        throwing: (error as? NuiError)
                            ?? NuiError.network("The Hermes Gateway turn was interrupted.")
                    )
                }
            }
            continuation.onTermination = { [client] _ in
                task.cancel()
                if let runtime = runBox.value {
                    Task {
                        try? await client.interrupt(runtimeID: runtime)
                        try? await client.closeSession(runtimeID: runtime)
                    }
                }
            }
        }
    }

    static func map(_ event: HermesGatewayEvent) -> [ChatStreamEvent] {
        let type = event.type.lowercased()
        let payload = event.payload

        if type == "message.delta" || type == "message.chunk" || type == "message.interim" {
            if payload["already_streamed"]?.boolValue == true { return [] }
            if let text = payload["delta"]?.stringValue
                ?? payload["content"]?.stringValue
                ?? payload["text"]?.stringValue,
               !text.isEmpty {
                return [.text(text)]
            }
            return []
        }
        if type == "reasoning.delta" {
            if let text = payload["delta"]?.stringValue ?? payload["text"]?.stringValue {
                return [.reasoning(text)]
            }
            return []
        }
        if type == "message.complete" {
            var events: [ChatStreamEvent] = []
            if let text = payload["content"]?.stringValue ?? payload["text"]?.stringValue,
               !text.isEmpty {
                events.append(.text(text))
            }
            events.append(.done)
            return events
        }
        if type == "error" {
            return [
                .interrupted(
                    payload["message"]?.stringValue
                        ?? payload["error"]?.stringValue
                        ?? "The Hermes Gateway run failed."
                ),
            ]
        }
        if type == "approval.request" || type == "clarify.request"
            || type == "sudo.request" || type == "secret.request"
            || type == "mcp.setup.request" {
            return [.status("Waiting for your decision")]
        }
        if type.hasPrefix("tool.") {
            let name = payload["name"]?.stringValue
                ?? payload["tool"]?.stringValue
                ?? "tool"
            return [.status("Running \(name)")]
        }
        if type == "session.info" {
            let running = payload["running"]?.boolValue ?? true
            if !running {
                return [.done]
            }
            return [.status("Running")]
        }
        return []
    }

    static func models(from value: JSONValue) -> [ChatModel] {
        let rows = value.arrayValue
            ?? value["models"]?.arrayValue
            ?? value["options"]?.arrayValue
            ?? value["data"]?.arrayValue
            ?? []
        return rows.compactMap { row in
            guard let object = row.objectValue,
                  let id = object["id"]?.stringValue ?? object["name"]?.stringValue
            else { return nil }
            return ChatModel(
                id: id,
                name: object["name"]?.stringValue ?? id,
                ownedBy: object["owned_by"]?.stringValue ?? "Hermes"
            )
        }
    }
}

private final class HermesGatewayRunBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?

    var value: String? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func set(_ id: String) {
        lock.lock()
        stored = id
        lock.unlock()
    }

    func clear() {
        lock.lock()
        stored = nil
        lock.unlock()
    }
}

public extension HermesGatewayClient {
    func listModelsRPC() async throws -> JSONValue {
        try await rpcRequest(
            method: "model.options",
            params: ["explicit_only": .bool(true)]
        )
    }
}
