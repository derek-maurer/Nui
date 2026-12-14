import Foundation

/// Bounded direct-MCP tool loop: refreshes a tool inventory, executes consented
/// calls, and continues the provider for at most eight tool rounds.
public actor DirectMCPToolLoop {
    private struct Binding: Sendable {
        var serverID: String
        var remoteName: String
    }

    private let servers: [MCPServerDefinition]
    private let mcpSession: URLSession?
    private let serversByID: [String: MCPServerDefinition]

    private var clients: [String: DirectMCPClient] = [:]
    private var definitions: [DirectToolDefinition] = []
    private var bindings: [String: Binding] = [:]
    private var fingerprint: String?
    private var version = 0

    public init(
        servers: [MCPServerDefinition],
        mcpSession: URLSession? = nil
    ) {
        self.servers = servers.filter(\.enabled)
        self.mcpSession = mcpSession
        self.serversByID = Dictionary(
            uniqueKeysWithValues: servers.filter(\.enabled).map { ($0.id, $0) }
        )
    }

    public var configurationVersion: Int { version }
    public var toolDefinitions: [DirectToolDefinition] { definitions }

    /// Invalidates the inventory when the user edits server configuration.
    public func invalidate() {
        version += 1
        clients = [:]
        definitions = []
        bindings = [:]
        fingerprint = nil
    }

    public func refreshInventory() async throws {
        guard servers.count <= 16 else {
            throw NuiError.invalidConfiguration(
                "At most 16 MCP servers can be enabled per connection."
            )
        }
        let nextFingerprint = fingerprintOf(servers)
        if nextFingerprint == fingerprint, !definitions.isEmpty {
            return
        }

        version += 1
        clients = [:]
        definitions = []
        bindings = [:]
        fingerprint = nil

        var newClients: [String: DirectMCPClient] = [:]
        var newDefinitions: [DirectToolDefinition] = []
        var newBindings: [String: Binding] = [:]
        var names = Set<String>()
        var totalTools = 0
        var totalBytes = 0

        do {
            for server in servers.sorted(by: { $0.id < $1.id }) {
                let client = try DirectMCPClient(server: server, session: mcpSession)
                _ = try await client.initialize()
                let tools = try await client.listTools()
                for tool in tools {
                    totalTools += 1
                    guard totalTools <= 128 else {
                        throw NuiError.remote(
                            "The MCP inventory exceeds 128 tools.",
                            code: nil
                        )
                    }
                    var name = MCPProviderToolName.base(
                        serverID: server.id,
                        remote: tool.name
                    )
                    var index = 0
                    while names.contains(name) {
                        index += 1
                        guard index <= 1_024 else {
                            throw NuiError.remote(
                                "The MCP tool names could not be made unique.",
                                code: nil
                            )
                        }
                        name = MCPProviderToolName.collisionName(
                            serverID: server.id,
                            remote: tool.name,
                            index: index
                        )
                    }
                    names.insert(name)

                    let definition = DirectToolDefinition(
                        name: name,
                        description: String(tool.description.prefix(4_096)),
                        parameters: tool.inputSchema
                    )
                    totalBytes += definitionSize(definition)
                    guard totalBytes <= 512 * 1_024 else {
                        throw NuiError.remote(
                            "The MCP tool definitions exceed 512 KiB.",
                            code: nil
                        )
                    }
                    newDefinitions.append(definition)
                    newBindings[name] = Binding(
                        serverID: server.id,
                        remoteName: tool.name
                    )
                }
                newClients[server.id] = client
            }
        } catch {
            clients = [:]
            definitions = []
            bindings = [:]
            fingerprint = nil
            throw error
        }

        clients = newClients
        definitions = newDefinitions
        bindings = newBindings
        fingerprint = nextFingerprint
    }

    public func run(
        provider: any DirectToolRoundProvider,
        model: String,
        messages: [DirectToolMessage],
        reasoningEffort: String? = nil,
        consent: @escaping @Sendable (DirectMCPConsentRequest) async -> Bool
    ) -> AsyncThrowingStream<DirectMCPLoopEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await self.execute(
                    provider: provider,
                    model: model,
                    messages: messages,
                    reasoningEffort: reasoningEffort,
                    consent: consent,
                    continuation: continuation
                )
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func execute(
        provider: any DirectToolRoundProvider,
        model: String,
        messages: [DirectToolMessage],
        reasoningEffort: String?,
        consent: @escaping @Sendable (DirectMCPConsentRequest) async -> Bool,
        continuation: AsyncThrowingStream<DirectMCPLoopEvent, Error>.Continuation
    ) async {
        do {
            try await refreshInventory()
            let snapshotVersion = version
            let tools = definitions
            var conversation = messages
            var executedToolRounds = 0

            while true {
                var roundText = ""
                var calls: [DirectToolCall] = []
                var completed = false

                for try await event in provider.streamToolRound(
                    model: model,
                    messages: conversation,
                    tools: tools,
                    reasoningEffort: reasoningEffort
                ) {
                    try Task.checkCancellation()
                    switch event {
                    case .text(let text):
                        roundText += text
                        continuation.yield(.text(text))
                    case .reasoning(let text):
                        continuation.yield(.reasoning(text))
                    case .toolCalls(let values):
                        calls = values
                    case .completed:
                        completed = true
                    case .interrupted(let message):
                        continuation.yield(.interrupted(message))
                        continuation.finish()
                        return
                    }
                }

                guard !calls.isEmpty else {
                    continuation.yield(
                        completed
                            ? .completed
                            : .interrupted("The provider ended before completion.")
                    )
                    continuation.finish()
                    return
                }

                guard executedToolRounds < 8 else {
                    continuation.yield(
                        .interrupted("The MCP tool continuation limit was reached.")
                    )
                    continuation.finish()
                    return
                }
                executedToolRounds += 1

                var toolMessages: [DirectToolMessage] = []
                for call in calls {
                    try Task.checkCancellation()
                    guard let binding = bindings[call.name],
                          let server = serversByID[binding.serverID]
                    else {
                        let output = errorJSON("The MCP tool is not available.")
                        continuation.yield(
                            .toolFailed(name: call.name, message: "Unknown tool")
                        )
                        toolMessages.append(
                            .tool(callID: call.id, name: call.name, content: output)
                        )
                        continue
                    }

                    guard version == snapshotVersion else {
                        continuation.yield(.interrupted(Self.configurationChangedMessage))
                        continuation.finish()
                        return
                    }

                    let request = DirectMCPConsentRequest(
                        call: call,
                        serverID: server.id,
                        serverName: server.name,
                        serverURL: server.url,
                        enabled: server.enabled,
                        headers: server.headers,
                        staticToken: server.bearerToken,
                        remoteName: binding.remoteName
                    )
                    continuation.yield(.awaitingApproval(request))
                    let approved = await consent(request)
                    try Task.checkCancellation()

                    guard version == snapshotVersion else {
                        continuation.yield(.interrupted(Self.configurationChangedMessage))
                        continuation.finish()
                        return
                    }

                    if !approved {
                        let output = errorJSON("The user declined this tool call.")
                        continuation.yield(
                            .toolFailed(name: call.name, message: "The user declined this tool call.")
                        )
                        toolMessages.append(
                            .tool(callID: call.id, name: call.name, content: output)
                        )
                        continue
                    }

                    continuation.yield(.toolStarted(name: call.name))
                    do {
                        guard let client = clients[binding.serverID] else {
                            throw NuiError.network("The MCP server is unavailable.")
                        }
                        let result = try await client.callTool(
                            name: binding.remoteName,
                            arguments: call.arguments
                        )
                        let output = try resultJSON(result)
                        continuation.yield(
                            .toolCompleted(name: call.name, output: output)
                        )
                        toolMessages.append(
                            .tool(callID: call.id, name: call.name, content: output)
                        )
                    } catch {
                        let message = (error as? NuiError)?.userMessage
                            ?? "The MCP tool failed."
                        let output = errorJSON(String(message.prefix(512)))
                        continuation.yield(
                            .toolFailed(name: call.name, message: message)
                        )
                        toolMessages.append(
                            .tool(callID: call.id, name: call.name, content: output)
                        )
                    }
                }

                conversation.append(
                    .assistant(content: roundText, toolCalls: calls)
                )
                conversation.append(contentsOf: toolMessages)
            }
        } catch is CancellationError {
            continuation.finish(throwing: NuiError.cancelled)
        } catch let error as NuiError where error == .cancelled {
            continuation.finish(throwing: error)
        } catch {
            continuation.finish(throwing: error)
        }
    }

    private static let configurationChangedMessage =
        "The MCP server changed. Retry the request to use its current configuration."

    private func resultJSON(_ result: MCPToolResult) throws -> String {
        let payload = JSONValue.array(result.content)
        let data = try JSONEncoder.nui.encode(payload)
        guard data.count <= 256 * 1_024 else {
            return errorJSON("The MCP tool result exceeded 256 KiB.")
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func errorJSON(_ message: String) -> String {
        let safe = String(message.prefix(512))
        guard let data = try? JSONEncoder.nui.encode(
            JSONValue.object(["error": .string(safe)])
        ) else {
            return #"{"error":"The MCP tool failed."}"#
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func definitionSize(_ definition: DirectToolDefinition) -> Int {
        (try? JSONEncoder.nui.encode(definition.openAIJSON))?.count ?? 0
    }

    private func fingerprintOf(_ servers: [MCPServerDefinition]) -> String {
        servers
            .sorted { $0.id < $1.id }
            .map { server in
                let headers = server.headers
                    .sorted { $0.key < $1.key }
                    .map { "\($0.key)=\($0.value)" }
                    .joined(separator: "&")
                return [
                    server.id,
                    server.name,
                    server.url,
                    server.enabled ? "1" : "0",
                    headers,
                    server.bearerToken ?? "",
                    server.resourceURL ?? "",
                ].joined(separator: "|")
            }
            .joined(separator: "\n")
    }
}
