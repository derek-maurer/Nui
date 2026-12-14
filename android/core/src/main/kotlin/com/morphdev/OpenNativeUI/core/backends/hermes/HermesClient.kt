package com.morphdev.OpenNativeUI.core.backends.hermes

import com.morphdev.OpenNativeUI.core.NuiError
import com.morphdev.OpenNativeUI.core.backends.ChatBackend
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatModel
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatStreamEvent
import com.morphdev.OpenNativeUI.core.connections.ConnectionValidator
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.job
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.IOException
import java.net.URLEncoder
import java.util.concurrent.TimeUnit

data class HermesJob(
    val id: String,
    val name: String,
    val prompt: String = "",
    val schedule: String = "",
    val disabled: Boolean = false,
)

data class HermesNamedResource(
    val id: String,
    val name: String,
)

data class HermesProbe(
    val reachable: Boolean,
    val authenticated: Boolean,
)

data class HermesCapabilities(
    val streaming: Boolean = true,
    val runs: Boolean = true,
    val attachments: Boolean = false,
    val sessions: Boolean = true,
    val runApproval: Boolean = false,
    val jobs: Boolean = false,
    val skills: Boolean = false,
    val toolsets: Boolean = false,
) {
    companion object {
        val fallback = HermesCapabilities(
            streaming = true,
            runs = true,
            attachments = false,
        )

        fun from(raw: JsonObject): HermesCapabilities {
            val features = raw["features"] as? JsonObject
            val endpoints = raw["endpoints"] as? JsonObject
            fun flag(name: String): Boolean? {
                for (section in listOf(raw, features, endpoints)) {
                    section?.get(name)?.jsonPrimitive?.contentOrNull
                        ?.toBooleanStrictOrNull()
                        ?.let { return it }
                }
                return null
            }

            val responses = flag("responses_streaming")
                ?: flag("responses_api")
                ?: flag("responses")
                ?: false
            return HermesCapabilities(
                streaming = flag("streaming") ?: true,
                runs = !(
                    raw["runs"]?.jsonPrimitive?.contentOrNull == "false"
                        || endpoints?.get("runs")?.jsonPrimitive?.contentOrNull == "false"
                        || raw["run_api"]?.jsonPrimitive?.contentOrNull == "false"
                    ),
                attachments = responses,
                sessions = flag("sessions") ?: true,
                runApproval = flag("run_approval") ?: false,
                jobs = flag("jobs") ?: false,
                skills = flag("skills") ?: false,
                toolsets = flag("toolsets") ?: false,
            )
        }
    }
}

data class HermesSession(
    val id: String,
    val title: String,
    val updatedAt: Long = 0,
)

sealed interface HermesRunEvent {
    data object Started : HermesRunEvent
    data class Text(val delta: String) : HermesRunEvent
    data class Reasoning(val delta: String) : HermesRunEvent
    data class Tool(val name: String) : HermesRunEvent
    data class Approval(val requestId: String) : HermesRunEvent
    data object Completed : HermesRunEvent
    data object Cancelled : HermesRunEvent
    data class Failed(val message: String) : HermesRunEvent
}

class HermesClient(
    baseUrl: String,
    private val token: String? = null,
    private val headers: Map<String, String> = emptyMap(),
    private val httpClient: OkHttpClient = defaultHttpClient(),
    private val recoveryAttempts: Int = 20,
    private val recoveryDelayMillis: Long = 500,
) {
    val baseUrl: String = ConnectionValidator.normalizedBaseUrl(baseUrl)
        .removeSuffix("/v1")

    init {
        ConnectionValidator.validateHeaders(headers)
    }

    suspend fun probe(): HermesProbe {
        val health = try {
            raw("/health")
        } catch (_: Exception) {
            return HermesProbe(false, false)
        }
        if (health.first !in 200..299) {
            return HermesProbe(
                reachable = true,
                authenticated = health.first != 401 && health.first != 403,
            )
        }
        if (token.isNullOrEmpty()) {
            val models = try {
                raw("/v1/models")
            } catch (_: Exception) {
                return HermesProbe(true, false)
            }
            return HermesProbe(true, models.first in 200..299)
        }
        return HermesProbe(true, true)
    }

    suspend fun listModels(): List<ChatModel> {
        val root = executeJson(request("/v1/models").get().build())
        val rows = root["data"] as? JsonArray
            ?: root["models"] as? JsonArray
            ?: JsonArray(emptyList())
        return rows.mapNotNull { element ->
            val objectValue = element as? JsonObject ?: return@mapNotNull null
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

    suspend fun capabilities(): HermesCapabilities {
        val root = try {
            executeJson(request("/v1/capabilities").get().build())
        } catch (_: NuiError) {
            return HermesCapabilities.fallback
        }
        return HermesCapabilities.from(root)
    }

    suspend fun createSession(title: String? = null): HermesSession {
        val body = buildJsonObject {
            if (!title.isNullOrBlank()) put("title", title)
        }
        val root = executeJson(
            request("/api/sessions")
                .post(body.toString().toRequestBody(JSON_MEDIA))
                .build(),
        )
        return decodeSession(root)
    }

    suspend fun listSessions(): List<HermesSession> {
        val root = executeJsonElement(request("/api/sessions").get().build())
        val rootObject = root as? JsonObject
        val rows = rootObject?.get("sessions")?.jsonArray
            ?: rootObject?.get("data")?.jsonArray
            ?: rootObject?.get("items")?.jsonArray
            ?: root as? JsonArray
            ?: JsonArray(emptyList())
        return rows.mapNotNull { item ->
            val objectValue = item as? JsonObject ?: return@mapNotNull null
            val id = objectValue["id"]?.jsonPrimitive?.contentOrNull
                ?: objectValue["session_id"]?.jsonPrimitive?.contentOrNull
                ?: return@mapNotNull null
            HermesSession(
                id = id,
                title = objectValue["title"]?.jsonPrimitive?.contentOrNull ?: "New Session",
                updatedAt = objectValue["updated_at"]?.jsonPrimitive?.contentOrNull
                    ?.toLongOrNull() ?: 0,
            )
        }
    }

    suspend fun history(sessionId: String): JsonElement =
        executeJsonElement(
            request("/api/sessions/${encode(sessionId)}/messages").get().build(),
        )

    suspend fun renameSession(id: String, title: String) {
        executeJson(
            request("/api/sessions/${encode(id)}")
                .patch(
                    buildJsonObject { put("title", title) }
                        .toString()
                        .toRequestBody(JSON_MEDIA),
                )
                .build(),
        )
    }

    suspend fun deleteSession(id: String) {
        executeJson(request("/api/sessions/${encode(id)}").delete().build())
    }

    suspend fun forkSession(id: String): HermesSession {
        val root = executeJson(
            request("/api/sessions/${encode(id)}/fork")
                .post("{}".toRequestBody(JSON_MEDIA))
                .build(),
        )
        return decodeSession(root)
    }

    suspend fun createRun(request: HermesRunRequest): String {
        val body = buildJsonObject {
            put("input", request.input)
            request.sessionId?.takeIf { it.isNotBlank() }?.let { put("session_id", it) }
            request.instructions?.takeIf { it.isNotBlank() }?.let { put("instructions", it) }
            request.previousResponseId?.takeIf { it.isNotBlank() }
                ?.let { put("previous_response_id", it) }
            request.reasoningEffort?.takeIf { it.isNotBlank() }
                ?.let { put("reasoning_effort", it) }
        }
        val root = executeJson(
            this.request("/v1/runs")
                .post(body.toString().toRequestBody(JSON_MEDIA))
                .build(),
        )
        return root["run_id"]?.jsonPrimitive?.contentOrNull
            ?: root["id"]?.jsonPrimitive?.contentOrNull
            ?: throw NuiError.Decoding("The Hermes run is missing an identifier.")
    }

    fun streamRun(id: String): Flow<HermesRunEvent> = flow {
        var sawTerminal = false
        val request = request("/v1/runs/${encode(id)}/events")
            .header("Accept", "text/event-stream")
            .get()
            .build()
        val call = httpClient.newCall(request)
        val job = currentCoroutineContext().job
        val cancellation = job.invokeOnCompletion { call.cancel() }
        try {
            val response = call.execute()
            response.use { streamResponse ->
                if (!streamResponse.isSuccessful) throw httpError(streamResponse)
                val source = streamResponse.body?.source()
                    ?: throw NuiError.Decoding("Hermes returned no body.")
                var dataLines = mutableListOf<String>()
                while (!source.exhausted()) {
                    currentCoroutineContext().ensureActive()
                    val line = source.readUtf8Line() ?: break
                    if (line.isEmpty() || line.startsWith("event:")) {
                        if (dataLines.isNotEmpty()) {
                            val payload = dataLines.joinToString("\n")
                            dataLines = mutableListOf()
                            val events = project(payload)
                            for (event in events) {
                                if (event.isTerminal) sawTerminal = true
                                emit(event)
                            }
                            if (sawTerminal) break
                        }
                        continue
                    }
                    if (line.startsWith("data:")) {
                        dataLines.add(line.removePrefix("data:").trim())
                    }
                }
                if (!sawTerminal && dataLines.isNotEmpty()) {
                    val events = project(dataLines.joinToString("\n"))
                    dataLines = mutableListOf()
                    for (event in events) {
                        if (event.isTerminal) sawTerminal = true
                        emit(event)
                        if (sawTerminal) break
                    }
                }
                if (!sawTerminal) {
                    for (event in recover(id)) {
                        if (event.isTerminal) sawTerminal = true
                        emit(event)
                        if (sawTerminal) break
                    }
                }
                if (!sawTerminal) {
                    emit(HermesRunEvent.Failed("The Hermes run did not report a terminal state."))
                }
            }
        } catch (error: CancellationException) {
            throw error
        } catch (error: IOException) {
            if (job.isCancelled) throw CancellationException("The request was cancelled.")
            throw NuiError.Network("The Hermes run stream was interrupted.")
        } finally {
            cancellation.dispose()
        }
    }.flowOn(Dispatchers.IO)

    suspend fun stopRun(id: String) {
        executeJson(
            request("/v1/runs/${encode(id)}/stop")
                .post("{}".toRequestBody(JSON_MEDIA))
                .build(),
        )
    }

    suspend fun recoverRun(id: String): JsonObject =
        executeJson(request("/v1/runs/${encode(id)}").get().build())

    private suspend fun recover(id: String): List<HermesRunEvent> {
        for (attempt in 0 until recoveryAttempts) {
            delay(recoveryDelayMillis)
            val root = try {
                recoverRun(id)
            } catch (_: NuiError) {
                continue
            }
            val status = root["status"]?.jsonPrimitive?.contentOrNull?.lowercase().orEmpty()
            when (status) {
                "completed", "succeeded", "complete", "done" -> return listOf(HermesRunEvent.Completed)
                "failed", "error", "incomplete", "cancelled", "canceled" ->
                    return listOf(HermesRunEvent.Failed("The Hermes run did not complete."))
                "awaiting_approval", "pending_approval", "requires_action" -> {
                    val requestId = root["request_id"]?.jsonPrimitive?.contentOrNull
                        ?: root["approval_id"]?.jsonPrimitive?.contentOrNull
                    if (requestId != null) {
                        return listOf(HermesRunEvent.Approval(requestId))
                    }
                }
            }
        }
        return emptyList()
    }

    private fun project(payload: String): List<HermesRunEvent> {
        val root = runCatching { Json.parseToJsonElement(payload).jsonObject }
            .getOrNull() ?: return emptyList()
        val type = root["type"]?.jsonPrimitive?.contentOrNull
            ?: root["event"]?.jsonPrimitive?.contentOrNull
            ?: root["kind"]?.jsonPrimitive?.contentOrNull
            ?: ""
        val data = root["data"] as? JsonObject ?: root
        val status = data["status"]?.jsonPrimitive?.contentOrNull
            ?: root["status"]?.jsonPrimitive?.contentOrNull
            ?: ""
        val events = mutableListOf<HermesRunEvent>()

        val typeLower = type.lowercase()
        val statusLower = status.lowercase()
        if (typeLower.contains("error") || typeLower.contains("failed")
            || statusLower == "failed" || statusLower == "error" || statusLower == "incomplete"
        ) {
            val message = data["error"]?.jsonPrimitive?.contentOrNull
                ?: data["message"]?.jsonPrimitive?.contentOrNull
                ?: root["error"]?.jsonPrimitive?.contentOrNull
                ?: "The Hermes run failed."
            return listOf(HermesRunEvent.Failed(message))
        }
        if (typeLower.contains("cancel") || statusLower == "cancelled" || statusLower == "canceled") {
            return listOf(HermesRunEvent.Cancelled)
        }
        if (typeLower.contains("approval") || statusLower.contains("awaiting_approval")
            || statusLower.contains("pending_approval") || statusLower.contains("requires_action")
        ) {
            val requestId = data["request_id"]?.jsonPrimitive?.contentOrNull
                ?: data["approval_id"]?.jsonPrimitive?.contentOrNull
                ?: root["request_id"]?.jsonPrimitive?.contentOrNull
                ?: root["approval_id"]?.jsonPrimitive?.contentOrNull
            if (requestId != null) events.add(HermesRunEvent.Approval(requestId))
        }
        if (typeLower.contains("reasoning")) {
            textDelta(data)?.let { events.add(HermesRunEvent.Reasoning(it)) }
        } else if (typeLower.contains("output_text") || typeLower.contains("text.delta")) {
            textDelta(data)?.let { events.add(HermesRunEvent.Text(it)) }
        } else if (typeLower.contains("tool") || typeLower.contains("function_call")) {
            val name = data["name"]?.jsonPrimitive?.contentOrNull
                ?: data["tool"]?.jsonPrimitive?.contentOrNull
                ?: (data["call"] as? JsonObject)?.get("name")?.jsonPrimitive?.contentOrNull
                ?: root["name"]?.jsonPrimitive?.contentOrNull
            if (name != null) events.add(HermesRunEvent.Tool(name))
        }
        if (typeLower.contains("completed") || typeLower == "done"
            || statusLower == "completed" || statusLower == "succeeded"
            || statusLower == "complete"
        ) {
            events.add(HermesRunEvent.Completed)
        }
        if (typeLower == "started" || typeLower.endsWith(".started")
            || typeLower.contains("created")
        ) {
            events.add(HermesRunEvent.Started)
        }
        return events
    }

    private fun textDelta(data: JsonObject): String? =
        data["delta"]?.jsonPrimitive?.contentOrNull
            ?: data["text"]?.jsonPrimitive?.contentOrNull
            ?: data["content"]?.jsonPrimitive?.contentOrNull

    suspend fun listJobs(includeDisabled: Boolean = true): List<HermesJob> {
        val suffix = if (includeDisabled) "?include_disabled=true" else ""
        val root = executeJsonElement(request("/api/jobs$suffix").get().build())
        return hermesRows(root, "jobs").mapNotNull(::parseHermesJob)
    }

    suspend fun listSkills(): List<HermesNamedResource> =
        listNamed("/v1/skills", "skills")

    suspend fun listToolsets(): List<HermesNamedResource> =
        listNamed("/v1/toolsets", "toolsets")

    private suspend fun listNamed(
        path: String,
        key: String,
    ): List<HermesNamedResource> {
        val root = executeJsonElement(request(path).get().build())
        return hermesRows(root, key).mapNotNull(::parseNamedResource)
    }

    private suspend fun raw(path: String): Pair<Int, String> {
        val response = withContext(Dispatchers.IO) {
            httpClient.newCall(request(path).get().build()).execute()
        }
        response.use { return it.code to it.body?.string().orEmpty() }
    }

    private suspend fun executeJson(request: Request): JsonObject {
        val element = executeJsonElement(request)
        return element as? JsonObject
            ?: throw NuiError.Decoding("The Hermes response could not be read.")
    }

    private suspend fun executeJsonElement(request: Request): JsonElement {
        val response = try {
            withContext(Dispatchers.IO) { httpClient.newCall(request).execute() }
        } catch (error: CancellationException) {
            throw error
        } catch (_: IOException) {
            throw NuiError.Network("Hermes could not be reached.")
        }
        response.use {
            if (!it.isSuccessful) throw httpError(it)
            val text = it.body?.string()
                ?: throw NuiError.Decoding("Hermes returned no body.")
            return runCatching { Json.parseToJsonElement(text) }
                .getOrElse { throw NuiError.Decoding("The Hermes response could not be read.") }
        }
    }

    private fun request(path: String): Request.Builder {
        val builder = Request.Builder()
            .url(baseUrl + path)
            .header("Accept", "application/json")
        headers.forEach { (name, value) -> builder.header(name, value) }
        token?.takeIf { it.isNotEmpty() }?.let {
            builder.header("Authorization", "Bearer $it")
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
            NuiError.Unauthenticated(detail ?: "Hermes rejected these credentials.")
        } else {
            NuiError.Remote(detail ?: "Hermes returned HTTP ${response.code}.", response.code)
        }
    }

    private fun decodeSession(root: Any): HermesSession {
        val objectValue = (root as? JsonObject)?.let { value ->
            (value["session"] as? JsonObject) ?: value
        } ?: throw NuiError.Decoding("The Hermes session could not be read.")
        val id = objectValue["id"]?.jsonPrimitive?.contentOrNull
            ?: objectValue["session_id"]?.jsonPrimitive?.contentOrNull
            ?: throw NuiError.Decoding("The Hermes session is missing an identifier.")
        return HermesSession(
            id = id,
            title = objectValue["title"]?.jsonPrimitive?.contentOrNull ?: "New Session",
            updatedAt = objectValue["updated_at"]?.jsonPrimitive?.contentOrNull
                ?.toLongOrNull() ?: 0,
        )
    }

    private fun encode(id: String): String =
        URLEncoder.encode(id, "UTF-8").replace("+", "%20")

    companion object {
        private val JSON_MEDIA = "application/json".toMediaType()

        fun defaultHttpClient(): OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(120, TimeUnit.SECONDS)
            .build()
    }
}

data class HermesRunRequest(
    val input: String,
    val sessionId: String? = null,
    val instructions: String? = null,
    val previousResponseId: String? = null,
    val reasoningEffort: String? = null,
)

class HermesChatBackend(
    private val client: HermesClient,
) : ChatBackend {
    override suspend fun listModels(): List<ChatModel> = client.listModels()

    override fun streamChat(
        model: String,
        messages: List<ChatMessage>,
    ): Flow<ChatStreamEvent> = flow {
        val input = messages
            .filter { it.role != "system" }
            .joinToString("\n\n") { "${it.role}: ${it.content}" }
        val runId = client.createRun(HermesRunRequest(input = input))
        var terminal = false
        try {
            client.streamRun(runId).collect { event ->
                when (event) {
                    HermesRunEvent.Started -> Unit
                    is HermesRunEvent.Text -> emit(ChatStreamEvent.Text(event.delta))
                    is HermesRunEvent.Reasoning -> emit(ChatStreamEvent.Reasoning(event.delta))
                    is HermesRunEvent.Tool -> emit(ChatStreamEvent.Text("\n\n[${event.name}]"))
                    is HermesRunEvent.Approval -> emit(
                        ChatStreamEvent.Interrupted("Waiting for tool approval."),
                    )
                    HermesRunEvent.Completed -> {
                        terminal = true
                        emit(ChatStreamEvent.Done)
                    }
                    HermesRunEvent.Cancelled -> {
                        terminal = true
                        emit(ChatStreamEvent.Interrupted("The Hermes run was cancelled."))
                    }
                    is HermesRunEvent.Failed -> {
                        terminal = true
                        emit(ChatStreamEvent.Interrupted(event.message))
                    }
                }
            }
        } catch (error: CancellationException) {
            kotlinx.coroutines.withContext(kotlinx.coroutines.NonCancellable) {
                runCatching { client.stopRun(runId) }
            }
            throw error
        }
        if (!terminal) {
            emit(ChatStreamEvent.Interrupted("The Hermes run ended before completion."))
        }
    }.flowOn(Dispatchers.IO)
}

private val HermesRunEvent.isTerminal: Boolean
    get() = when (this) {
        HermesRunEvent.Completed, HermesRunEvent.Cancelled, is HermesRunEvent.Failed -> true
        else -> false
    }

internal fun hermesRows(root: JsonElement, key: String): List<JsonElement> = when (root) {
    is JsonArray -> root
    is JsonObject -> (root[key] as? JsonArray)
        ?: (root["data"] as? JsonArray)
        ?: (root["items"] as? JsonArray)
        ?: JsonArray(emptyList())
    else -> JsonArray(emptyList())
}

internal fun parseHermesJob(element: JsonElement): HermesJob? {
    val objectValue = element as? JsonObject ?: return null
    val id = objectValue["id"]?.jsonPrimitive?.contentOrNull
        ?: objectValue["job_id"]?.jsonPrimitive?.contentOrNull
        ?: return null
    val disabled = objectValue["disabled"]?.jsonPrimitive?.contentOrNull?.toBoolean()
        ?: objectValue["enabled"]?.jsonPrimitive?.contentOrNull?.toBoolean()?.not()
        ?: false
    return HermesJob(
        id = id,
        name = objectValue["name"]?.jsonPrimitive?.contentOrNull ?: id,
        prompt = objectValue["prompt"]?.jsonPrimitive?.contentOrNull.orEmpty(),
        schedule = objectValue["schedule"]?.jsonPrimitive?.contentOrNull.orEmpty(),
        disabled = disabled,
    )
}

internal fun parseNamedResource(element: JsonElement): HermesNamedResource? = when (element) {
    is kotlinx.serialization.json.JsonPrimitive -> element.contentOrNull
        ?.trim()
        ?.takeIf { it.isNotEmpty() }
        ?.let { HermesNamedResource(it, it) }
    is JsonObject -> {
        val id = element["id"]?.jsonPrimitive?.contentOrNull
            ?: element["name"]?.jsonPrimitive?.contentOrNull
            ?: element["slug"]?.jsonPrimitive?.contentOrNull
        id?.takeIf { it.isNotEmpty() }?.let {
            HermesNamedResource(
                id = it,
                name = element["name"]?.jsonPrimitive?.contentOrNull
                    ?: element["title"]?.jsonPrimitive?.contentOrNull
                    ?: it,
            )
        }
    }
    else -> null
}
