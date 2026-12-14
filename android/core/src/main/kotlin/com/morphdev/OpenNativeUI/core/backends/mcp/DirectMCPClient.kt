package com.morphdev.OpenNativeUI.core.backends.mcp

import com.morphdev.OpenNativeUI.core.NuiError
import com.morphdev.OpenNativeUI.core.connections.ConnectionValidator
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.net.URI
import java.util.concurrent.TimeUnit

data class MCPServerDefinition(
    val id: String,
    val name: String,
    val url: String,
    val headers: Map<String, String> = emptyMap(),
    val bearerToken: String? = null,
    val enabled: Boolean = true,
)

data class MCPTool(
    val name: String,
    val description: String = "",
    val inputSchema: JsonElement = JsonObject(emptyMap()),
)

data class MCPToolResult(
    val content: List<JsonElement>,
    val isError: Boolean = false,
)

class DirectMCPClient(
    private val server: MCPServerDefinition,
    private val httpClient: OkHttpClient = defaultHttpClient(),
) {
    private val endpoint: String = run {
        val normalized = ConnectionValidator.normalizedBaseUrl(server.url)
        val uri = URI(normalized)
        if (uri.scheme == "http" && !isLoopback(uri.host)) {
            throw NuiError.InvalidConfiguration(
                "Credentialed MCP endpoints must use HTTPS outside loopback.",
            )
        }
        normalized
    }
    private var sessionId: String? = null
    private var initialized = false
    private var nextId = 0

    init {
        ConnectionValidator.validateHeaders(server.headers)
    }

    suspend fun initialize(): String {
        if (initialized) return PROTOCOL_VERSION
        val id = nextId++
        val response = rpc(
            id = id,
            method = "initialize",
            params = buildJsonObject {
                put("protocolVersion", PROTOCOL_VERSION)
                put("capabilities", buildJsonObject {})
                put(
                    "clientInfo",
                    buildJsonObject {
                        put("name", "OpenNativeUI")
                        put("version", "1.0")
                    },
                )
            },
        )
        val version = (response.value as? JsonObject)
            ?.get("protocolVersion")?.jsonPrimitive?.contentOrNull
            ?.takeIf { it.isNotEmpty() }
            ?: throw NuiError.Decoding("The MCP initialize result is missing a protocol version.")
        response.sessionId?.let { value ->
            if (!visibleAscii(value)) {
                throw NuiError.Decoding("The MCP session identifier is invalid.")
            }
            sessionId = value
        }
        notify("notifications/initialized")
        initialized = true
        return version
    }

    suspend fun listTools(): List<MCPTool> {
        ensureInitialized()
        val tools = mutableListOf<MCPTool>()
        val seen = mutableSetOf<String>()
        var cursor: String? = null
        var pages = 0
        var inventoryBytes = 0
        do {
            pages += 1
            if (pages > 32) throw NuiError.Remote("Too many MCP tool pages.", null)
            val params = buildJsonObject {
                cursor?.let { put("cursor", it) }
            }
            val response = rpc(nextId++, "tools/list", params)
            val rows = (response.value as? JsonObject)?.get("tools") as? JsonArray
                ?: throw NuiError.Decoding("The MCP tool list is missing its tools array.")
            for (row in rows) {
                val objectValue = row as? JsonObject ?: continue
                val name = objectValue["name"]?.jsonPrimitive?.contentOrNull
                    ?.trim()
                    ?.takeIf { it.isNotEmpty() && it.length <= 256 }
                    ?: throw NuiError.Decoding("An MCP tool has an invalid name.")
                val description = (objectValue["description"]
                    ?.jsonPrimitive?.contentOrNull ?: "").take(4_096)
                val schema = objectValue["inputSchema"]
                    ?: objectValue["input_schema"]
                    ?: JsonObject(emptyMap())
                if (schema.toString().toByteArray().size > 64 * 1_024) {
                    throw NuiError.Remote("An MCP tool schema exceeds 64 KiB.", null)
                }
                inventoryBytes += objectValue.toString().toByteArray().size
                if (inventoryBytes > 512 * 1_024) {
                    throw NuiError.Remote("The MCP inventory exceeds 512 KiB.", null)
                }
                tools.add(MCPTool(name, description, schema))
            }
            val next = (response.value as? JsonObject)
                ?.get("nextCursor")?.jsonPrimitive?.contentOrNull
            if (next != null) {
                if (next.length > 4_096) throw NuiError.Remote("The MCP cursor is too long.", null)
                if (!seen.add(next)) throw NuiError.Remote("The MCP cursor repeated.", null)
            }
            cursor = next
        } while (cursor != null)
        return tools
    }

    suspend fun callTool(name: String, arguments: JsonElement): MCPToolResult {
        ensureInitialized()
        val trimmed = name.trim()
        if (trimmed.isEmpty() || trimmed.length > 256) {
            throw NuiError.InvalidConfiguration("The MCP tool name is invalid.")
        }
        if (arguments !is JsonObject) {
            throw NuiError.InvalidConfiguration("MCP tool arguments must be an object.")
        }
        if (arguments.toString().toByteArray().size > 64 * 1_024) {
            throw NuiError.InvalidConfiguration("MCP arguments exceed 64 KiB.")
        }
        val response = rpc(
            nextId++,
            "tools/call",
            buildJsonObject {
                put("name", trimmed)
                put("arguments", arguments)
            },
        )
        val objectValue = response.value as? JsonObject ?: JsonObject(emptyMap())
        val content = (objectValue["content"] as? JsonArray)
            ?: (response.value as? JsonArray)
            ?: JsonArray(emptyList())
        val isError = objectValue["isError"]?.jsonPrimitive?.contentOrNull
            ?.toBooleanStrictOrNull()
            ?: objectValue["is_error"]?.jsonPrimitive?.contentOrNull
                ?.toBooleanStrictOrNull()
            ?: false
        return MCPToolResult(content, isError)
    }

    val sessionIdentifier: String? get() = sessionId

    private suspend fun ensureInitialized() {
        if (!initialized) initialize()
    }

    private suspend fun notify(method: String) {
        val frame = buildJsonObject {
            put("jsonrpc", "2.0")
            put("method", method)
            put("params", buildJsonObject {})
        }
        val response = execute(frame.toString(), null)
        if (response.status !in 200..204) {
            throw NuiError.Remote("The MCP notification failed.", response.status)
        }
    }

    private data class RPCResponse(val value: JsonElement, val sessionId: String?)

    private suspend fun rpc(id: Int, method: String, params: JsonObject): RPCResponse {
        val frame = buildJsonObject {
            put("jsonrpc", "2.0")
            put("id", id)
            put("method", method)
            put("params", params)
        }
        val response = execute(frame.toString(), id)
        return RPCResponse(response.value, response.sessionId)
    }

    private data class HTTPResult(
        val status: Int,
        val value: JsonElement,
        val sessionId: String?,
    )

    private suspend fun execute(body: String, requestId: Int?): HTTPResult {
        val builder = Request.Builder()
            .url(endpoint)
            .post(body.toRequestBody(JSON_MEDIA))
            .header("Accept", "application/json, text/event-stream")
            .header("Content-Type", "application/json")
        server.headers.forEach { (name, value) -> builder.header(name, value) }
        server.bearerToken?.takeIf { it.isNotEmpty() }?.let {
            builder.header("Authorization", "Bearer $it")
        }
        sessionId?.let { builder.header("Mcp-Session-Id", it) }
        val response = try {
            withContext(Dispatchers.IO) { httpClient.newCall(builder.build()).execute() }
        } catch (error: java.io.IOException) {
            throw NuiError.Network("The MCP server could not be reached.")
        }
        response.use {
            val session = it.header("Mcp-Session-Id")
            if (it.code == 401 || it.code == 403) {
                throw NuiError.Unauthenticated("The MCP server rejected these credentials.")
            }
            if (!it.isSuccessful) {
                val text = it.body?.string().orEmpty()
                val message = runCatching {
                    Json.parseToJsonElement(text).jsonObject["error"]
                        ?.let { error ->
                            (error as? JsonObject)?.get("message")?.jsonPrimitive?.contentOrNull
                                ?: error.jsonPrimitive.contentOrNull
                        }
                }.getOrNull()
                throw NuiError.Remote(message ?: "The MCP server returned HTTP ${it.code}.", it.code)
            }
            val contentType = it.header("Content-Type")?.lowercase().orEmpty()
            val value = if (contentType.contains("text/event-stream")) {
                readSSE(it.body!!.source(), requestId)
            } else {
                val text = it.body?.string().orEmpty()
                if (text.isBlank()) {
                    JsonNull
                } else {
                    val parsed = Json.parseToJsonElement(text)
                    val root = parsed as? JsonObject
                    if (root?.get("jsonrpc") != null) {
                        root["error"]?.let { throw rpcError(it) }
                        root["result"] ?: JsonNull
                    } else {
                        parsed
                    }
                }
            }
            return HTTPResult(it.code, value, session)
        }
    }

    private fun readSSE(
        source: okio.BufferedSource,
        requestId: Int?,
    ): JsonElement {
        var data = StringBuilder()
        while (!source.exhausted()) {
            val line = source.readUtf8Line() ?: break
            if (line.isEmpty()) {
                if (data.isNotEmpty()) {
                    val root = runCatching {
                        Json.parseToJsonElement(data.toString()).jsonObject
                    }.getOrNull()
                    data = StringBuilder()
                    if (root != null) {
                        val id = root["id"]?.jsonPrimitive?.contentOrNull?.toIntOrNull()
                        if (requestId == null || id == requestId) {
                            root["error"]?.let { throw rpcError(it) }
                            root["result"]?.let { return it }
                        }
                    }
                }
                continue
            }
            if (line.startsWith("data:")) {
                if (data.isNotEmpty()) data.append('\n')
                data.append(line.removePrefix("data:").trim())
            }
        }
        throw NuiError.Remote("The MCP event stream ended without a result.", null)
    }

    private fun rpcError(error: JsonElement): NuiError {
        val message = (error as? JsonObject)?.get("message")?.jsonPrimitive?.contentOrNull
            ?: "The MCP server returned an error."
        val code = (error as? JsonObject)?.get("code")?.jsonPrimitive?.contentOrNull
            ?.toIntOrNull()
        return NuiError.Remote(message.take(1_024), code)
    }

    companion object {
        const val PROTOCOL_VERSION = "2025-03-26"
        private val JSON_MEDIA = "application/json".toMediaType()

        fun defaultHttpClient(): OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(30, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .build()

        fun visibleAscii(value: String): Boolean =
            value.isNotEmpty() && value.length <= 512 &&
                value.all { it.code in 0x21..0x7e }

        fun isLoopback(host: String?): Boolean {
            val value = host?.lowercase() ?: return false
            if (value == "localhost" || value == "::1" || value == "[::1]") return true
            val parts = value.split(".")
            return parts.size == 4 && parts[0] == "127" &&
                parts.all { part -> part.toIntOrNull()?.let { it in 0..255 } == true }
        }
    }
}
