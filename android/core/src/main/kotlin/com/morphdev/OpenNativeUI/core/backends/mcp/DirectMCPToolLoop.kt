package com.morphdev.OpenNativeUI.core.backends.mcp

import com.morphdev.OpenNativeUI.core.NuiError
import com.morphdev.OpenNativeUI.core.backends.DirectToolCall
import com.morphdev.OpenNativeUI.core.backends.DirectToolDefinition
import com.morphdev.OpenNativeUI.core.backends.DirectToolMessage
import com.morphdev.OpenNativeUI.core.backends.ToolRoundEvent
import com.morphdev.OpenNativeUI.core.backends.ToolRoundProvider
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.OkHttpClient

data class MCPConsentRequest(
    val call: DirectToolCall,
    val serverId: String,
    val serverName: String,
    val serverUrl: String,
    val headers: Map<String, String>,
    val staticToken: String?,
    val remoteName: String,
)

sealed interface MCPLoopEvent {
    data class Text(val delta: String) : MCPLoopEvent
    data class Reasoning(val delta: String) : MCPLoopEvent
    data class AwaitingApproval(val request: MCPConsentRequest) : MCPLoopEvent
    data class ToolStarted(val name: String) : MCPLoopEvent
    data class ToolCompleted(val name: String, val output: String) : MCPLoopEvent
    data class ToolFailed(val name: String, val message: String) : MCPLoopEvent
    data object Completed : MCPLoopEvent
    data class Interrupted(val message: String) : MCPLoopEvent
}

class DirectMCPToolLoop(
    private val servers: List<MCPServerDefinition>,
    private val mcpHttpClient: OkHttpClient = DirectMCPClient.defaultHttpClient(),
) {
    private data class Binding(val serverId: String, val remoteName: String)

    private var clients: MutableMap<String, DirectMCPClient> = mutableMapOf()
    private var definitions: List<DirectToolDefinition> = emptyList()
    private var bindings: MutableMap<String, Binding> = mutableMapOf()
    private var fingerprint: String? = null
    private var version = 0

    fun invalidate() {
        version += 1
        clients = mutableMapOf()
        definitions = emptyList()
        bindings = mutableMapOf()
        fingerprint = null
    }

    fun run(
        provider: ToolRoundProvider,
        model: String,
        messages: List<DirectToolMessage>,
        consent: suspend (MCPConsentRequest) -> Boolean,
    ): Flow<MCPLoopEvent> = flow {
        refresh()
        val snapshotVersion = version
        val tools = definitions
        var conversation = messages
        var executedRounds = 0

        while (true) {
            var roundText = ""
            var calls: List<DirectToolCall> = emptyList()
            var completed = false
            try {
                provider.streamToolRound(model, conversation, tools).collect { event ->
                    currentCoroutineContext().ensureActive()
                    when (event) {
                        is ToolRoundEvent.Text -> {
                            roundText += event.delta
                            emit(MCPLoopEvent.Text(event.delta))
                        }
                        is ToolRoundEvent.Reasoning -> emit(MCPLoopEvent.Reasoning(event.delta))
                        is ToolRoundEvent.ToolCalls -> calls = event.calls
                        ToolRoundEvent.Completed -> completed = true
                        is ToolRoundEvent.Interrupted -> {
                            emit(MCPLoopEvent.Interrupted(event.message))
                            throw TerminalLoop
                        }
                    }
                }
            } catch (_: TerminalLoop) {
                return@flow
            }

            if (calls.isEmpty()) {
                emit(
                    if (completed) MCPLoopEvent.Completed
                    else MCPLoopEvent.Interrupted("The provider ended before completion."),
                )
                return@flow
            }
            if (executedRounds >= 8) {
                emit(MCPLoopEvent.Interrupted("The MCP tool continuation limit was reached."))
                return@flow
            }
            executedRounds += 1

            val toolMessages = mutableListOf<DirectToolMessage>()
            for (call in calls) {
                currentCoroutineContext().ensureActive()
                val binding = bindings[call.name]
                if (binding == null) {
                    val output = errorJson("The MCP tool is not available.")
                    emit(MCPLoopEvent.ToolFailed(call.name, "Unknown tool"))
                    toolMessages.add(DirectToolMessage("tool", output, toolCallId = call.id, toolName = call.name))
                    continue
                }
                val server = servers.first { it.id == binding.serverId }
                if (version != snapshotVersion) {
                    emit(MCPLoopEvent.Interrupted(configurationChanged))
                    return@flow
                }
                val request = MCPConsentRequest(
                    call = call,
                    serverId = server.id,
                    serverName = server.name,
                    serverUrl = server.url,
                    headers = server.headers,
                    staticToken = server.bearerToken,
                    remoteName = binding.remoteName,
                )
                emit(MCPLoopEvent.AwaitingApproval(request))
                val approved = consent(request)
                currentCoroutineContext().ensureActive()
                if (version != snapshotVersion) {
                    emit(MCPLoopEvent.Interrupted(configurationChanged))
                    return@flow
                }
                if (!approved) {
                    val output = errorJson("The user declined this tool call.")
                    emit(MCPLoopEvent.ToolFailed(call.name, "The user declined this tool call."))
                    toolMessages.add(DirectToolMessage("tool", output, toolCallId = call.id, toolName = call.name))
                    continue
                }
                emit(MCPLoopEvent.ToolStarted(call.name))
                try {
                    val client = clients[binding.serverId]
                        ?: throw NuiError.Network("The MCP server is unavailable.")
                    val result = client.callTool(binding.remoteName, call.arguments)
                    val output = resultJson(result)
                    emit(MCPLoopEvent.ToolCompleted(call.name, output))
                    toolMessages.add(DirectToolMessage("tool", output, toolCallId = call.id, toolName = call.name))
                } catch (failure: Exception) {
                    val message = (failure as? NuiError)?.message ?: "The MCP tool failed."
                    val output = errorJson(message.take(512))
                    emit(MCPLoopEvent.ToolFailed(call.name, message))
                    toolMessages.add(DirectToolMessage("tool", output, toolCallId = call.id, toolName = call.name))
                }
            }
            conversation = conversation + DirectToolMessage(
                role = "assistant",
                content = roundText,
                toolCalls = calls,
            ) + toolMessages
        }
    }.flowOn(Dispatchers.IO)

    private suspend fun refresh() {
        val enabled = servers.filter { it.enabled }
        if (enabled.size > 16) {
            throw NuiError.InvalidConfiguration("At most 16 MCP servers can be enabled.")
        }
        val nextFingerprint = enabled.joinToString("\n") {
            "${it.id}|${it.name}|${it.url}|${it.headers.toSortedMap()}|${it.bearerToken.orEmpty()}"
        }
        if (nextFingerprint == fingerprint && definitions.isNotEmpty()) return
        version += 1
        clients = mutableMapOf()
        definitions = emptyList()
        bindings = mutableMapOf()
        fingerprint = null

        val newClients = mutableMapOf<String, DirectMCPClient>()
        val newDefinitions = mutableListOf<DirectToolDefinition>()
        val newBindings = mutableMapOf<String, Binding>()
        val names = mutableSetOf<String>()
        var count = 0
        var bytes = 0
        try {
            for (server in enabled.sortedBy { it.id }) {
                val client = DirectMCPClient(server, mcpHttpClient)
                client.initialize()
                val tools = client.listTools()
                for (tool in tools) {
                    count += 1
                    if (count > 128) throw NuiError.Remote("Too many MCP tools.", null)
                    var name = toolName(server.id, tool.name)
                    var index = 0
                    while (names.contains(name)) {
                        index += 1
                        if (index > 1_024) throw NuiError.Remote("MCP tool names are not unique.", null)
                        name = collisionName(server.id, tool.name, index)
                    }
                    names.add(name)
                    val definition = DirectToolDefinition(
                        name = name,
                        description = tool.description.take(4_096),
                        parameters = tool.inputSchema,
                    )
                    bytes += definition.openAIJson.toString().toByteArray().size
                    if (bytes > 512 * 1_024) throw NuiError.Remote("MCP definitions exceed 512 KiB.", null)
                    newDefinitions.add(definition)
                    newBindings[name] = Binding(server.id, tool.name)
                }
                newClients[server.id] = client
            }
        } catch (failure: Exception) {
            clients = mutableMapOf()
            definitions = emptyList()
            bindings = mutableMapOf()
            fingerprint = null
            throw failure
        }
        clients = newClients
        definitions = newDefinitions
        bindings = newBindings
        fingerprint = nextFingerprint
    }

    private fun toolName(serverId: String, remote: String): String =
        ("mcp_" + fnvHex(serverId) + "_" + sanitize(remote)).take(64)

    private fun collisionName(serverId: String, remote: String, index: Int): String {
        val base = toolName(serverId, remote).take(55)
        return base + "_" + fnvHex("$serverId\u0000$remote\u0000$index")
    }

    private fun sanitize(remote: String): String {
        val mapped = remote.map { ch ->
            if (ch.isLetterOrDigit() || ch == '_' || ch == '-') ch else '_'
        }.joinToString("")
        return mapped.take(51)
    }

    private fun fnvHex(value: String): String {
        var hash = 0x811c9dc5u
        for (ch in value) {
            hash = (hash xor ch.code.toUInt()) * 0x01000193u
        }
        return hash.toString(16).padStart(8, '0')
    }

    private fun resultJson(result: MCPToolResult): String {
        val data = JsonArray(result.content).toString()
        return if (data.toByteArray().size <= 256 * 1_024) {
            data
        } else {
            errorJson("The MCP tool result exceeded 256 KiB.")
        }
    }

    private fun errorJson(message: String): String =
        buildJsonObject { put("error", message.take(512)) }.toString()

    private companion object {
        const val configurationChanged =
            "The MCP server changed. Retry the request to use its current configuration."
    }
}

private object TerminalLoop : Throwable()
