package com.morphdev.OpenNativeUI.core.backends.hermesgateway

import com.morphdev.OpenNativeUI.core.NuiError
import com.morphdev.OpenNativeUI.core.backends.ChatBackend
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatModel
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatStreamEvent
import com.morphdev.OpenNativeUI.core.connections.ConnectionValidator
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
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
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import java.io.IOException
import java.net.URLEncoder
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

data class HermesGatewayStatus(
    val desktopContract: Int = 1,
    val authRequired: Boolean = false,
    val botModeProtocol: Boolean = false,
) {
    val supportsAttachments: Boolean get() = desktopContract >= 2

    companion object {
        fun from(root: JsonObject): HermesGatewayStatus = HermesGatewayStatus(
            desktopContract = root["desktop_contract"]?.jsonPrimitive?.contentOrNull
                ?.toIntOrNull() ?: 1,
            authRequired = root["auth_required"]?.jsonPrimitive?.contentOrNull
                ?.toBooleanStrictOrNull() ?: false,
            botModeProtocol = root["bot_mode_protocol"]?.jsonPrimitive?.contentOrNull
                ?.toBooleanStrictOrNull() ?: false,
        )
    }
}

data class GatewayJob(
    val id: String,
    val name: String,
    val prompt: String = "",
    val schedule: String = "",
    val disabled: Boolean = false,
)

interface HermesGatewayTransport {
    suspend fun connect(url: String, headers: Map<String, String>)
    suspend fun send(text: String)
    fun events(): Flow<String>
    fun close()
}

class OkHttpGatewayTransport(
    private val httpClient: OkHttpClient = defaultGatewayClient(),
) : HermesGatewayTransport {
    private val channel = Channel<String>(Channel.UNLIMITED)
    private var socket: WebSocket? = null

    override suspend fun connect(url: String, headers: Map<String, String>) {
        val request = Request.Builder()
            .url(url)
            .apply { headers.forEach { (name, value) -> header(name, value) } }
            .build()
        socket = httpClient.newWebSocket(
            request,
            object : WebSocketListener() {
                override fun onMessage(webSocket: WebSocket, text: String) {
                    channel.trySend(text)
                }

                override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                    channel.close(NuiError.Network(t.message ?: "Gateway socket failed."))
                }

                override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                    channel.close()
                }
            },
        )
    }

    override suspend fun send(text: String) {
        val socket = socket ?: throw NuiError.Network("The Gateway socket is not connected.")
        if (!socket.send(text)) throw NuiError.Network("The Gateway frame could not be sent.")
    }

    override fun events(): Flow<String> = channel.receiveAsFlow()

    override fun close() {
        socket?.close(1000, null)
        socket = null
        channel.close()
    }

    companion object {
        fun defaultGatewayClient(): OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(0, TimeUnit.MILLISECONDS)
            .build()
    }
}

data class HermesGatewayBot(
    val name: String,
    val displayName: String,
    val avatarDataUrl: String? = null,
) {
    val id: String get() = name
}

data class HermesGatewayPendingDecision(
    val sessionId: String,
    val requestId: String,
    val kind: String,
    val prompt: String,
    val choices: List<String> = emptyList(),
) {
    val id: String get() = "$sessionId|$requestId"
    val displayName: String
        get() = when (kind) {
            "approval" -> "Approval"
            "clarify" -> "Clarification"
            "sudo" -> "Sudo password"
            "secret" -> "Secret"
            "mcp-setup" -> "MCP setup"
            else -> kind
        }
}

fun parseHermesGatewayDecision(payload: JsonObject): HermesGatewayPendingDecision? {
    val type = payload["type"]?.jsonPrimitive?.contentOrNull?.lowercase() ?: return null
    val kind = when (type) {
        "approval.request" -> "approval"
        "clarify.request" -> "clarify"
        "sudo.request" -> "sudo"
        "secret.request" -> "secret"
        "mcp.setup.request" -> "mcp-setup"
        else -> return null
    }
    val data = payload["payload"] as? JsonObject ?: payload
    val sessionId = data["session_id"]?.jsonPrimitive?.contentOrNull
        ?: data["sessionId"]?.jsonPrimitive?.contentOrNull
        ?: payload["session_id"]?.jsonPrimitive?.contentOrNull
        ?: return null
    val requestId = data["request_id"]?.jsonPrimitive?.contentOrNull
        ?: data["requestId"]?.jsonPrimitive?.contentOrNull
        ?: data["id"]?.jsonPrimitive?.contentOrNull
        ?: return null
    val prompt = data["prompt"]?.jsonPrimitive?.contentOrNull
        ?: data["message"]?.jsonPrimitive?.contentOrNull
        ?: data["question"]?.jsonPrimitive?.contentOrNull
        ?: data["description"]?.jsonPrimitive?.contentOrNull
        ?: kind.replaceFirstChar { it.uppercase() }
    val choices = (data["choices"] as? kotlinx.serialization.json.JsonArray)
        ?.mapNotNull { it.jsonPrimitive.contentOrNull }
        ?: emptyList()
    return HermesGatewayPendingDecision(sessionId, requestId, kind, prompt, choices)
}

class HermesGatewayClient(
    baseUrl: String,
    private val token: String? = null,
    private val headers: Map<String, String> = emptyMap(),
    private val profile: String? = null,
    private val httpClient: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .build(),
    private val transportFactory: () -> HermesGatewayTransport = { OkHttpGatewayTransport() },
    private var transport: HermesGatewayTransport = transportFactory(),
) {
    val baseUrl: String = ConnectionValidator.normalizedBaseUrl(baseUrl)
    private val nextId = AtomicInteger(0)
    private val pending = mutableMapOf<String, CompletableDeferred<JsonElement>>()
    private val eventChannel = Channel<JsonObject>(Channel.UNLIMITED)
    private var ready = CompletableDeferred<Unit>()
    private var connected = false
    private var statusCache: HermesGatewayStatus? = null
    private val runtimeByStored = mutableMapOf<String, String>()
    var pendingMetadata: GatewayPendingMetadata = GatewayPendingMetadata()
        private set

    fun metadataJson(): String = pendingMetadata.toJson()

    fun restoreMetadata(text: String) {
        pendingMetadata = GatewayPendingMetadata.fromJson(text)
    }

    init {
        ConnectionValidator.validateHeaders(headers)
    }

    suspend fun status(forceRefresh: Boolean = false): HermesGatewayStatus {
        if (!forceRefresh) statusCache?.let { return it }
        val root = executeJson(request("/api/status").get().build())
        return HermesGatewayStatus.from(root).also { statusCache = it }
    }

    suspend fun connect(): HermesGatewayStatus {
        ready = CompletableDeferred()
        val status = status(forceRefresh = true)
        val url = webSocketUrl(status)
        runCatching { transport.close() }
        transport = transportFactory()
        transport.connect(url, headers)
        launchReceiveLoop()
        try {
            withTimeout(5_000) { ready.await() }
        } catch (error: Exception) {
            transport.close()
            throw NuiError.Timeout("The Hermes Gateway did not become ready.")
        }
        connected = true
        return status
    }

    suspend fun reconnectAndResume(attempts: Int = 3) {
        val delays = listOf(250L, 500L, 750L)
        var last: Throwable? = null
        repeat(attempts) { attempt ->
            try {
                disconnect()
                connect()
                for (stored in runtimeByStored.keys.toList()) {
                    runtimeByStored[stored] = resumeSession(stored)
                }
                return
            } catch (error: Throwable) {
                last = error
                if (attempt < attempts - 1) delay(delays[minOf(attempt, delays.lastIndex)])
            }
        }
        throw last ?: NuiError.Network("The Hermes Gateway could not reconnect.")
    }

    fun disconnect() {
        transport.close()
        connected = false
        ready.cancel()
    }

    fun events(): Flow<JsonObject> = eventChannel.receiveAsFlow()

    fun runtimeId(storedId: String): String? =
        runtimeByStored[storedId] ?: pendingMetadata.runtimeIdForStored(storedId)

    suspend fun createSession(
        title: String? = null,
        model: String? = null,
        reasoningEffort: String? = null,
        hidden: Boolean = false,
    ): String {
        val params = buildJsonObject {
            put("source", "opennative")
            put("close_on_disconnect", false)
            if (!title.isNullOrBlank()) put("title", title)
            if (!model.isNullOrBlank()) put("model", model)
            if (!reasoningEffort.isNullOrBlank()) put("reasoning_effort", reasoningEffort)
            if (hidden) put("hidden", true)
            profile?.let { put("profile", it) }
        }
        val result = call("session.create", params)
        return requireId(result, listOf("session_id", "id"))
    }

    suspend fun resumeSession(storedId: String): String {
        val params = buildJsonObject {
            put("session_id", storedId)
            put("omit_messages", true)
            profile?.let { put("profile", it) }
        }
        val result = call("session.resume", params)
        val runtime = requireId(result, listOf("session_id", "runtime_id", "id"))
        runtimeByStored[storedId] = runtime
        val now = System.currentTimeMillis()
        pendingMetadata.upsertRoute(storedId, runtime, profile, now)
        (result as? JsonObject)?.let {
            pendingMetadata.applyResume(it, profile, nowMs = now, sessionId = runtime)
        }
        return runtime
    }

    suspend fun closeSession(runtimeId: String) {
        call("session.close", buildJsonObject { put("session_id", runtimeId) })
    }

    suspend fun submitPrompt(runtimeId: String, text: String, queued: Boolean = false) {
        val params = buildJsonObject {
            put("session_id", runtimeId)
            put("text", text)
            if (queued) put("queued", true)
            profile?.let { put("profile", it) }
        }
        call("prompt.submit", params)
    }

    suspend fun interrupt(runtimeId: String) {
        call("session.interrupt", buildJsonObject { put("session_id", runtimeId) })
    }

    suspend fun respondApproval(runtimeId: String, requestId: String, approve: Boolean) {
        call(
            "approval.respond",
            buildJsonObject {
                put("session_id", runtimeId)
                put("request_id", requestId)
                put("choice", if (approve) "once" else "deny")
            },
        )
        pendingMetadata.resolve(requestId, runtimeId)
    }

    suspend fun respondClarify(runtimeId: String, requestId: String, answer: String) {
        call(
            "clarify.respond",
            buildJsonObject {
                put("session_id", runtimeId)
                put("request_id", requestId)
                put("answer", answer)
            },
        )
        pendingMetadata.resolve(requestId, runtimeId)
    }

    suspend fun respondSudo(runtimeId: String, requestId: String, password: String) {
        call(
            "sudo.respond",
            buildJsonObject {
                put("session_id", runtimeId)
                put("request_id", requestId)
                put("password", password)
            },
        )
    }

    suspend fun respondSecret(runtimeId: String, requestId: String, value: String) {
        call(
            "secret.respond",
            buildJsonObject {
                put("session_id", runtimeId)
                put("request_id", requestId)
                put("value", value)
            },
        )
    }

    suspend fun listBots(): List<HermesGatewayBot> {
        val result = call(
            "profiles.list",
            buildJsonObject { put("include_sessions", true) },
        )
        val rows = (result as? JsonArray)
            ?: (result as? JsonObject)?.get("profiles") as? JsonArray
            ?: (result as? JsonObject)?.get("data") as? JsonArray
            ?: JsonArray(emptyList())
        return rows.take(256).mapNotNull { row ->
            val objectValue = row as? JsonObject ?: return@mapNotNull null
            val name = objectValue["name"]?.jsonPrimitive?.contentOrNull
                ?: objectValue["id"]?.jsonPrimitive?.contentOrNull
                ?: objectValue["profile"]?.jsonPrimitive?.contentOrNull
                ?: return@mapNotNull null
            HermesGatewayBot(
                name = name,
                displayName = objectValue["display_name"]?.jsonPrimitive?.contentOrNull
                    ?: objectValue["title"]?.jsonPrimitive?.contentOrNull
                    ?: name,
                avatarDataUrl = objectValue["avatar"]?.jsonPrimitive?.contentOrNull,
            )
        }
    }

    suspend fun branchSession(runtimeId: String): String =
        requireId(call("session.branch", buildJsonObject { put("session_id", runtimeId) }), listOf("session_id", "id"))

    suspend fun setSessionTitle(runtimeId: String, title: String) {
        call(
            "session.title",
            buildJsonObject {
                put("session_id", runtimeId)
                put("title", title)
            },
        )
    }

    suspend fun sessionHistory(runtimeId: String): JsonElement {
        val params = buildJsonObject {
            put("session_id", runtimeId)
            profile?.let { put("profile", it) }
        }
        return call("session.history", params)
    }

    suspend fun listSessions(): List<com.morphdev.OpenNativeUI.core.backends.hermes.HermesSession> {
        val root = executeJsonElement(request("/api/sessions").get().build())
        val rows = (root as? JsonObject)?.get("sessions")?.jsonArray
            ?: (root as? JsonObject)?.get("data")?.jsonArray
            ?: root as? JsonArray
            ?: JsonArray(emptyList())
        return rows.mapNotNull { item ->
            val objectValue = item as? JsonObject ?: return@mapNotNull null
            val id = objectValue["id"]?.jsonPrimitive?.contentOrNull
                ?: objectValue["stored_id"]?.jsonPrimitive?.contentOrNull
                ?: return@mapNotNull null
            com.morphdev.OpenNativeUI.core.backends.hermes.HermesSession(
                id = id,
                title = objectValue["title"]?.jsonPrimitive?.contentOrNull ?: "New Session",
                updatedAt = objectValue["updated_at"]?.jsonPrimitive?.contentOrNull
                    ?.toLongOrNull() ?: 0,
            )
        }
    }

    suspend fun modelsFallback(): List<ChatModel> {
        val root = executeJson(request("/api/models").get().build())
        val rows = root["data"]?.jsonArray
            ?: root["models"]?.jsonArray
            ?: JsonArray(emptyList())
        return rows.mapNotNull { item ->
            val objectValue = item as? JsonObject ?: return@mapNotNull null
            val id = objectValue["id"]?.jsonPrimitive?.contentOrNull
                ?: objectValue["name"]?.jsonPrimitive?.contentOrNull
                ?: return@mapNotNull null
            ChatModel(
                id = id,
                name = objectValue["name"]?.jsonPrimitive?.contentOrNull ?: id,
                ownedBy = objectValue["owned_by"]?.jsonPrimitive?.contentOrNull ?: "Hermes",
            )
        }
    }

    suspend fun listJobs(): List<GatewayJob> {
        val root = executeJsonElement(request("/api/cron/jobs").get().build())
        val rows = (root as? JsonObject)?.get("jobs")?.jsonArray
            ?: (root as? JsonObject)?.get("data")?.jsonArray
            ?: root as? JsonArray
            ?: JsonArray(emptyList())
        return rows.mapNotNull { item ->
            val objectValue = item as? JsonObject ?: return@mapNotNull null
            val id = objectValue["id"]?.jsonPrimitive?.contentOrNull
                ?: objectValue["job_id"]?.jsonPrimitive?.contentOrNull
                ?: return@mapNotNull null
            GatewayJob(
                id = id,
                name = objectValue["name"]?.jsonPrimitive?.contentOrNull ?: id,
                prompt = objectValue["prompt"]?.jsonPrimitive?.contentOrNull.orEmpty(),
                schedule = objectValue["schedule"]?.jsonPrimitive?.contentOrNull.orEmpty(),
                disabled = objectValue["disabled"]?.jsonPrimitive?.contentOrNull
                    ?.toBooleanStrictOrNull() ?: false,
            )
        }
    }

    suspend fun createJob(name: String, prompt: String, schedule: String): GatewayJob {
        val body = buildJsonObject {
            put("name", name)
            put("prompt", prompt)
            put("schedule", schedule)
            put("deliver", "local")
        }
        val root = executeJson(request("/api/cron/jobs").post(body.toString().toRequestBody(JSON_MEDIA)).build())
        return GatewayJob(
            id = root["id"]?.jsonPrimitive?.contentOrNull
                ?: (root["job"] as? JsonObject)?.get("id")?.jsonPrimitive?.contentOrNull
                ?: throw NuiError.Decoding("The Gateway job is missing an identifier."),
            name = root["name"]?.jsonPrimitive?.contentOrNull ?: name,
            prompt = prompt,
            schedule = schedule,
        )
    }

    suspend fun deleteJob(id: String) {
        executeJson(request("/api/cron/jobs/${encode(id)}").delete().build())
    }

    suspend fun jobAction(id: String, action: String) {
        require(action in setOf("pause", "resume", "run"))
        executeJson(request("/api/cron/jobs/${encode(id)}/$action").post("{}".toRequestBody(JSON_MEDIA)).build())
    }

    suspend fun jobRuns(id: String): List<JsonElement> {
        val root = executeJsonElement(request("/api/cron/jobs/${encode(id)}/runs").get().build())
        return (root as? JsonObject)?.get("runs")?.jsonArray
            ?: (root as? JsonObject)?.get("data")?.jsonArray
            ?: root as? JsonArray
            ?: JsonArray(emptyList())
    }

    suspend fun listMcp(): JsonElement = rpcOrFallback(
        "mcp.servers.list",
        buildJsonObject {},
    ) { executeJsonElement(request("/api/mcp/servers").get().build()) }

    suspend fun catalogMcp(): JsonElement = rpcOrFallback(
        "mcp.servers.catalog",
        buildJsonObject {},
    ) { executeJsonElement(request("/api/mcp/catalog").get().build()) }

    suspend fun removeMcp(name: String) {
        rpcOrFallback(
            "mcp.servers.remove",
            buildJsonObject { put("name", name) },
        ) { executeJson(request("/api/mcp/servers/${encode(name)}").delete().build()) }
    }

    suspend fun testMcp(name: String): JsonElement = rpcOrFallback(
        "mcp.servers.test",
        buildJsonObject { put("name", name) },
    ) {
        executeJsonElement(
            request("/api/mcp/servers/${encode(name)}/test")
                .post("{}".toRequestBody(JSON_MEDIA))
                .build(),
        )
    }

    suspend fun enableMcp(name: String, enabled: Boolean) {
        executeJson(
            request("/api/mcp/servers/${encode(name)}/enabled")
                .put(
                    buildJsonObject { put("enabled", enabled) }
                        .toString()
                        .toRequestBody(JSON_MEDIA),
                )
                .build(),
        )
    }

    private suspend fun rpcOrFallback(
        method: String,
        params: JsonObject,
        fallback: suspend () -> JsonElement,
    ): JsonElement {
        try {
            return call(method, params)
        } catch (error: NuiError) {
            if (error is NuiError.Remote && error.code == -32601) return fallback()
            throw error
        }
    }

    private suspend fun call(method: String, params: JsonObject): JsonElement {
        if (!connected) throw NuiError.Network("The Hermes Gateway is not connected.")
        val id = "opennative-${nextId.incrementAndGet()}"
        val frame = buildJsonObject {
            put("jsonrpc", "2.0")
            put("id", id)
            put("method", method)
            put("params", params)
        }
        val deferred = CompletableDeferred<JsonElement>()
        pending[id] = deferred
        transport.send(frame.toString())
        return try {
            withTimeout(15_000) { deferred.await() }
        } finally {
            pending.remove(id)
        }
    }

    private fun launchReceiveLoop() {
        CoroutineScope(Dispatchers.IO).launch {
            transport.events().collect { text -> handle(text) }
        }
    }

    private fun handle(text: String) {
        val root = runCatching { Json.parseToJsonElement(text).jsonObject }.getOrNull() ?: return
        val id = root["id"]?.jsonPrimitive?.contentOrNull
        if (id != null) {
            val deferred = pending[id] ?: return
            val error = root["error"] as? JsonObject
            if (error != null) {
                deferred.completeExceptionally(
                    NuiError.Remote(
                        error["message"]?.jsonPrimitive?.contentOrNull ?: "Gateway error",
                        error["code"]?.jsonPrimitive?.contentOrNull?.toIntOrNull(),
                    ),
                )
            } else {
                deferred.complete(root["result"] ?: JsonNull)
            }
            return
        }
        val method = root["method"]?.jsonPrimitive?.contentOrNull ?: ""
        val params = root["params"] as? JsonObject ?: root
        if (method == "gateway.ready" || params["type"]?.jsonPrimitive?.contentOrNull == "gateway.ready") {
            ready.complete(Unit)
            if (method == "gateway.ready") return
        }
        if (method == "event" || params["type"] != null) {
            eventChannel.trySend(params)
        }
    }

    private suspend fun webSocketUrl(status: HermesGatewayStatus): String {
        val uri = java.net.URI(baseUrl)
        val scheme = if (uri.scheme == "https") "wss" else "ws"
        val prefix = uri.rawPath.orEmpty().trim('/')
        val path = if (prefix.isEmpty()) "/api/ws" else "/$prefix/api/ws"
        val port = if (uri.port == -1) "" else ":${uri.port}"
        val query = if (status.authRequired) {
            "ticket=${encode(requireNotNull(ticket()))}"
        } else {
            "token=${encode(token ?: throw NuiError.InvalidConfiguration("A Gateway token is required."))}"
        }
        return "$scheme://${uri.host}$port$path?$query"
    }

    private suspend fun ticket(): String {
        val root = executeJson(
            request("/api/auth/ws-ticket")
                .post("{}".toRequestBody(JSON_MEDIA))
                .build(),
        )
        return root["ticket"]?.jsonPrimitive?.contentOrNull
            ?: throw NuiError.Decoding("The Gateway ticket is missing.")
    }

    private suspend fun executeJson(request: Request): JsonObject {
        val element = executeJsonElement(request)
        return element as? JsonObject
            ?: throw NuiError.Decoding("The Gateway response could not be read.")
    }

    private suspend fun executeJsonElement(request: Request): JsonElement {
        val response = try {
            withContext(Dispatchers.IO) { httpClient.newCall(request).execute() }
        } catch (error: CancellationException) {
            throw error
        } catch (_: IOException) {
            throw NuiError.Network("The Hermes Gateway could not be reached.")
        }
        response.use {
            if (!it.isSuccessful) throw httpError(it)
            val text = it.body?.string() ?: throw NuiError.Decoding("The Gateway returned no body.")
            return runCatching { Json.parseToJsonElement(text) }
                .getOrElse { throw NuiError.Decoding("The Gateway response could not be read.") }
        }
    }

    private fun request(path: String): Request.Builder {
        var path = path
        profile?.takeIf { it.isNotBlank() }?.let { profileValue ->
            if (path.startsWith("/api/sessions") || path.startsWith("/api/cron") || path.startsWith("/api/mcp")) {
                path += if (path.contains("?")) "&profile=${encode(profileValue)}" else "?profile=${encode(profileValue)}"
            }
        }
        val builder = Request.Builder()
            .url(baseUrl + path)
            .header("Accept", "application/json")
        headers.forEach { (name, value) -> builder.header(name, value) }
        token?.takeIf { it.isNotEmpty() }?.let { value ->
            builder.header(if (statusCache?.authRequired == true) "Authorization" else "X-Hermes-Session-Token", value)
            if (statusCache?.authRequired == true) builder.header("Authorization", "Bearer $value")
        }
        return builder
    }

    private fun httpError(response: Response): NuiError {
        val text = response.body?.string().orEmpty()
        val detail = runCatching {
            val root = Json.parseToJsonElement(text).jsonObject
            root["detail"]?.jsonPrimitive?.contentOrNull
                ?: root["error"]?.jsonPrimitive?.contentOrNull
        }.getOrNull()
        return if (response.code == 401 || response.code == 403) {
            NuiError.Unauthenticated(detail ?: "The Gateway rejected these credentials.")
        } else {
            NuiError.Remote(detail ?: "The Gateway returned HTTP ${response.code}.", response.code)
        }
    }

    private fun requireId(value: JsonElement, keys: List<String>): String {
        val objectValue = value as? JsonObject
            ?: throw NuiError.Decoding("The Gateway response is missing an identifier.")
        for (key in keys) {
            objectValue[key]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotEmpty() }?.let { return it }
        }
        throw NuiError.Decoding("The Gateway response is missing an identifier.")
    }

    private fun encode(value: String): String =
        URLEncoder.encode(value, "UTF-8").replace("+", "%20")

    companion object {
        val JSON_MEDIA = "application/json".toMediaType()
    }
}

class HermesGatewayChatBackend(
    private val client: HermesGatewayClient,
) : ChatBackend {
    private var connected = false

    /** Host callback for pending decisions; null keeps the legacy interrupt. */
    var onDecision: ((HermesGatewayPendingDecision) -> Unit)? = null

    fun metadataJson(): String = client.metadataJson()

    fun restoreMetadata(text: String) = client.restoreMetadata(text)

    suspend fun listBots(): List<HermesGatewayBot> = client.listBots()

    suspend fun resolveDecision(
        decision: HermesGatewayPendingDecision,
        approve: Boolean,
        answer: String,
    ) {
        when (decision.kind) {
            "approval" -> client.respondApproval(decision.sessionId, decision.requestId, approve)
            "clarify" -> client.respondClarify(decision.sessionId, decision.requestId, answer)
            "sudo" -> client.respondSudo(decision.sessionId, decision.requestId, answer)
            "secret" -> client.respondSecret(decision.sessionId, decision.requestId, answer)
        }
    }

    override suspend fun listModels(): List<ChatModel> {
        ensureConnected()
        return client.modelsFallback()
    }

    override fun streamChat(
        model: String,
        messages: List<ChatMessage>,
    ): Flow<ChatStreamEvent> = flow {
        ensureConnected()
        terminalSeen = false
        val history = messages
            .filter { it.role != "system" }
            .joinToString("\n\n") { "${it.role}: ${it.content}" }
        val runtime = client.createSession(model = model)
        val events = client.events()
        try {
            client.submitPrompt(runtime, history)
            var terminal = false
            events.collect { payload ->
                val sessionId = payload["session_id"]?.jsonPrimitive?.contentOrNull
                if (sessionId != null && sessionId != runtime) return@collect
                for (event in project(payload)) {
                    if (event == ChatStreamEvent.Done || event is ChatStreamEvent.Interrupted) {
                        terminal = true
                    }
                    emit(event)
                    if (terminal) break
                }
                if (terminal) throw TerminalSignal
            }
        } catch (_: TerminalSignal) {
            // normal terminal event
        } catch (error: CancellationException) {
            kotlinx.coroutines.withContext(kotlinx.coroutines.NonCancellable) {
                runCatching { client.interrupt(runtime) }
            }
            throw error
        } finally {
            runCatching { client.closeSession(runtime) }
        }
    }.flowOn(Dispatchers.IO)

    private suspend fun ensureConnected() {
        if (!connected) {
            client.connect()
            connected = true
        }
    }

    private var terminalSeen = false

    private fun project(payload: JsonObject): List<ChatStreamEvent> {
        val type = payload["type"]?.jsonPrimitive?.contentOrNull?.lowercase().orEmpty()
        val data = payload["payload"] as? JsonObject ?: payload
        val events = mutableListOf<ChatStreamEvent>()
        when {
            type == "message.delta" || type == "message.chunk" || type == "message.interim" -> {
                if (data["already_streamed"]?.jsonPrimitive?.contentOrNull == "true") return emptyList()
                val text = data["delta"]?.jsonPrimitive?.contentOrNull
                    ?: data["content"]?.jsonPrimitive?.contentOrNull
                    ?: data["text"]?.jsonPrimitive?.contentOrNull
                if (!text.isNullOrEmpty()) events.add(ChatStreamEvent.Text(text))
            }
            type == "reasoning.delta" -> {
                data["delta"]?.jsonPrimitive?.contentOrNull
                    ?.takeIf { it.isNotEmpty() }
                    ?.let { events.add(ChatStreamEvent.Reasoning(it)) }
            }
            type == "message.complete" -> {
                data["content"]?.jsonPrimitive?.contentOrNull
                    ?.takeIf { it.isNotEmpty() }
                    ?.let { events.add(ChatStreamEvent.Text(it)) }
                events.add(ChatStreamEvent.Done)
                terminalSeen = true
            }
            type == "error" -> {
                events.add(
                    ChatStreamEvent.Interrupted(
                        data["message"]?.jsonPrimitive?.contentOrNull
                            ?: "The Gateway run failed.",
                    ),
                )
                terminalSeen = true
            }
            type == "approval.request" || type == "clarify.request"
                || type == "sudo.request" || type == "secret.request"
                || type == "mcp.setup.request" -> {
                val decision = parseHermesGatewayDecision(payload)
                if (decision != null && onDecision != null) {
                    onDecision?.invoke(decision)
                } else {
                    events.add(ChatStreamEvent.Interrupted("Waiting for your decision."))
                    terminalSeen = true
                }
            }
            type.startsWith("tool.") -> Unit
        }
        return events
    }
}

private object TerminalSignal : Throwable()
