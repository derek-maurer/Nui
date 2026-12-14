import Foundation

/// Adapts the Hermes Responses run API to the common direct-chat contract used
/// by the app. Conversation history is sent as input because native session
/// adoption is handled by a later slice.
public final class HermesDirectChatAdapter: DirectChatClient, @unchecked Sendable {
    private let client: HermesResponsesClient

    public init(client: HermesResponsesClient) {
        self.client = client
    }

    public func listModels() async throws -> [ChatModel] {
        try await client.listModels()
    }

    public func streamChat(
        model: String,
        messages: [ChatMessage],
        reasoningEffort: String? = nil
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let runBox = HermesRunBox()
            let task = Task {
                do {
                    let input = messages
                        .filter { $0.role != "system" }
                        .map { "\($0.role): \($0.content)" }
                        .joined(separator: "\n\n")
                    let runID = try await client.createRun(
                        HermesRunRequest(
                            input: input,
                            reasoningEffort: reasoningEffort
                        )
                    )
                    runBox.set(runID)
                    for try await event in client.streamRun(id: runID) {
                        switch event {
                        case .started:
                            continuation.yield(.status("Hermes is running"))
                        case .text(let text):
                            continuation.yield(.text(text))
                        case .reasoning(let text):
                            continuation.yield(.reasoning(text))
                        case .tool(let name):
                            continuation.yield(.status("Running tool \(name)"))
                        case .approval:
                            continuation.yield(.status("Waiting for tool approval"))
                        case .completed:
                            continuation.yield(.done)
                        case .cancelled:
                            throw NuiError.cancelled
                        case .failed(let message):
                            continuation.yield(.interrupted(message))
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: NuiError.cancelled)
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish(throwing: NuiError.cancelled)
                } catch {
                    continuation.finish(
                        throwing: (error as? NuiError)
                            ?? NuiError.network("The Hermes run was interrupted.")
                    )
                }
            }
            continuation.onTermination = { [client] _ in
                task.cancel()
                if let runID = runBox.value {
                    Task {
                        try? await client.stopRun(id: runID)
                    }
                }
            }
        }
    }
}

private final class HermesRunBox: @unchecked Sendable {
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
}
