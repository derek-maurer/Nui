package com.morphdev.OpenNativeUI.core.backends.direct

import com.morphdev.OpenNativeUI.core.NuiError
import com.morphdev.OpenNativeUI.core.backends.ChatBackend
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatModel
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatStreamEvent
import com.morphdev.OpenNativeUI.core.connections.ConnectionValidator
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.job
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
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
import java.util.concurrent.TimeUnit

enum class DirectProviderKind {
    OPEN_AI,
    OPEN_ROUTER,
}

class OpenAICompatibleClient(
    baseUrl: String,
    private val kind: DirectProviderKind,
    private val token: String?,
    private val authMode: String = "bearer",
    private val apiVersion: String? = null,
    private val headers: Map<String, String> = emptyMap(),
    internal val httpClient: OkHttpClient = directHttpClient(),
) : ChatBackend {
    val baseUrl: String = ConnectionValidator.normalizedBaseUrl(baseUrl)

    init {
        ConnectionValidator.validateHeaders(headers)
    }

    override suspend fun listModels(): List<ChatModel> {
        val path = if (kind == DirectProviderKind.OPEN_ROUTER) "/models/user" else "/models"
        val root = executeJson(request(path).get().build())
        val rows = root["data"] as? JsonArray
            ?: root["models"] as? JsonArray
            ?: JsonArray(emptyList())
        return rows.mapNotNull { element ->
            val objectValue = element as? JsonObject ?: return@mapNotNull null
            val id = objectValue["id"]?.jsonPrimitive?.contentOrNull
                ?: objectValue["name"]?.jsonPrimitive?.contentOrNull
                ?: return@mapNotNull null
            if (id.endsWith(":batch")) return@mapNotNull null
            ChatModel(
                id = id,
                name = objectValue["name"]?.jsonPrimitive?.contentOrNull ?: id,
                ownedBy = objectValue["owned_by"]?.jsonPrimitive?.contentOrNull ?: "unknown",
            )
        }
    }

    override fun streamChat(
        model: String,
        messages: List<ChatMessage>,
    ): Flow<ChatStreamEvent> = flow {
        val body = buildJsonObject {
            put("model", model)
            put("stream", true)
            putJsonArray("messages") {
                messages.forEach { message ->
                    add(
                        buildJsonObject {
                            put("role", message.role)
                            put(
                                "content",
                                com.morphdev.OpenNativeUI.core.backends.openAIContent(
                                    message.content,
                                    message.imageDataUrls,
                                ),
                            )
                        },
                    )
                }
            }
        }
        val request = request("/chat/completions")
            .post(body.toString().toRequestBody(JSON_MEDIA))
            .build()
        val call = httpClient.newCall(request)
        val job = currentCoroutineContext().job
        val cancellation = job.invokeOnCompletion { call.cancel() }
        try {
            val response = call.execute()
            response.use { streamResponse ->
                if (!streamResponse.isSuccessful) throw httpError(streamResponse)
                val source = streamResponse.body?.source()
                    ?: throw NuiError.Decoding("The provider returned no body.")
                var terminal = false
                while (!source.exhausted()) {
                    currentCoroutineContext().ensureActive()
                    val line = source.readUtf8Line() ?: break
                    if (!line.startsWith("data:")) continue
                    val payload = line.removePrefix("data:").trim()
                    if (payload == "[DONE]") {
                        terminal = true
                        emit(ChatStreamEvent.Done)
                        break
                    }
                    val root = runCatching {
                        Json.parseToJsonElement(payload).jsonObject
                    }.getOrNull() ?: continue
                    (root["error"] as? JsonObject)?.get("message")
                        ?.jsonPrimitive?.contentOrNull
                        ?.let { throw NuiError.Remote(it, null) }
                    val choice = root["choices"]?.jsonArray?.firstOrNull() as? JsonObject
                    val delta = choice?.get("delta") as? JsonObject
                    delta?.get("reasoning_content")?.jsonPrimitive?.contentOrNull
                        ?.takeIf { it.isNotEmpty() }
                        ?.let { emit(ChatStreamEvent.Reasoning(it)) }
                    delta?.get("reasoning")?.jsonPrimitive?.contentOrNull
                        ?.takeIf { it.isNotEmpty() }
                        ?.let { emit(ChatStreamEvent.Reasoning(it)) }
                    delta?.get("content")?.jsonPrimitive?.contentOrNull
                        ?.takeIf { it.isNotEmpty() }
                        ?.let { emit(ChatStreamEvent.Text(it)) }
                    when (choice?.get("finish_reason")?.jsonPrimitive?.contentOrNull) {
                        "stop", "length", "content_filter" -> {
                            terminal = true
                            emit(ChatStreamEvent.Done)
                        }
                        "tool_calls" -> {
                            terminal = true
                            emit(ChatStreamEvent.Interrupted("Direct tool calls are not configured."))
                        }
                    }
                    if (terminal) break
                }
                if (!terminal) {
                    emit(ChatStreamEvent.Interrupted("The provider stream ended before completion."))
                }
            }
        } catch (error: CancellationException) {
            throw error
        } catch (error: IOException) {
            if (job.isCancelled) throw CancellationException("The request was cancelled.")
            throw NuiError.Network("The provider could not be reached.")
        } finally {
            cancellation.dispose()
        }
    }.flowOn(Dispatchers.IO)

    private suspend fun executeJson(request: Request): JsonObject {
        val response = try {
            withContext(Dispatchers.IO) { httpClient.newCall(request).execute() }
        } catch (error: CancellationException) {
            throw error
        } catch (_: IOException) {
            throw NuiError.Network("The provider could not be reached.")
        }
        response.use {
            if (!it.isSuccessful) throw httpError(it)
            val text = it.body?.string()
                ?: throw NuiError.Decoding("The provider returned no body.")
            return runCatching { Json.parseToJsonElement(text).jsonObject }
                .getOrElse { throw NuiError.Decoding("The provider response could not be read.") }
        }
    }

    internal fun request(path: String): Request.Builder {
        var path = path
        if (!apiVersion.isNullOrBlank()) {
            path += if (path.contains("?")) "&api-version=$apiVersion" else "?api-version=$apiVersion"
        }
        val builder = Request.Builder()
            .url(baseUrl + path)
            .header("Accept", "application/json")
        headers.forEach { (name, value) -> builder.header(name, value) }
        token?.takeIf { it.isNotEmpty() }?.let { value ->
            if (authMode == "api-key-header") {
                builder.header("api-key", value)
            } else {
                builder.header("Authorization", "Bearer $value")
            }
        }
        return builder
    }

    internal fun httpError(response: Response): NuiError {
        val text = response.body?.string().orEmpty()
        val detail = runCatching {
            Json.parseToJsonElement(text).jsonObject.let { root ->
                root["error"]?.let { error ->
                    (error as? JsonObject)?.get("message")?.jsonPrimitive?.contentOrNull
                        ?: error.jsonPrimitive.contentOrNull
                } ?: root["detail"]?.jsonPrimitive?.contentOrNull
            }
        }.getOrNull()
        return if (response.code == 401 || response.code == 403) {
            NuiError.Unauthenticated(detail ?: "The API key was rejected.")
        } else {
            NuiError.Remote(detail ?: "The provider returned HTTP ${response.code}.", response.code)
        }
    }

    companion object {
        private val JSON_MEDIA = "application/json".toMediaType()

        fun directHttpClient(): OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(120, TimeUnit.SECONDS)
            .build()
    }
}

class OllamaClient(
    baseUrl: String,
    private val token: String? = null,
    private val headers: Map<String, String> = emptyMap(),
    internal val httpClient: OkHttpClient = OpenAICompatibleClient.directHttpClient(),
) : ChatBackend {
    val baseUrl: String = ConnectionValidator.normalizedBaseUrl(baseUrl)
        .removeSuffix("/api")

    init {
        ConnectionValidator.validateHeaders(headers)
    }

    override suspend fun listModels(): List<ChatModel> {
        val root = executeJson(request("/api/tags").get().build())
        val rows = root["models"] as? JsonArray ?: JsonArray(emptyList())
        return rows.mapNotNull { element ->
            val objectValue = element as? JsonObject ?: return@mapNotNull null
            val id = objectValue["model"]?.jsonPrimitive?.contentOrNull
                ?: objectValue["name"]?.jsonPrimitive?.contentOrNull
                ?: return@mapNotNull null
            ChatModel(
                id = id,
                name = objectValue["name"]?.jsonPrimitive?.contentOrNull ?: id,
                ownedBy = "Ollama",
            )
        }
    }

    override fun streamChat(
        model: String,
        messages: List<ChatMessage>,
    ): Flow<ChatStreamEvent> = flow {
        val body = buildJsonObject {
            put("model", model)
            put("stream", true)
            putJsonArray("messages") {
                messages.forEach { message ->
                    add(
                        buildJsonObject {
                            put("role", message.role)
                            put("content", message.content)
                            if (message.imageDataUrls.isNotEmpty()) {
                                putJsonArray("images") {
                                    message.imageDataUrls.forEach {
                                        add(JsonPrimitive(com.morphdev.OpenNativeUI.core.backends.dataUrlBase64(it)))
                                    }
                                }
                            }
                        },
                    )
                }
            }
        }
        val request = request("/api/chat")
            .post(body.toString().toRequestBody(JSON_MEDIA))
            .build()
        val call = httpClient.newCall(request)
        val job = currentCoroutineContext().job
        val cancellation = job.invokeOnCompletion { call.cancel() }
        try {
            val response = call.execute()
            response.use { streamResponse ->
                if (!streamResponse.isSuccessful) throw httpError(streamResponse)
                val source = streamResponse.body?.source()
                    ?: throw NuiError.Decoding("Ollama returned no body.")
                var done = false
                while (!source.exhausted()) {
                    currentCoroutineContext().ensureActive()
                    val line = source.readUtf8Line() ?: break
                    if (line.isBlank()) continue
                    val root = runCatching {
                        Json.parseToJsonElement(line).jsonObject
                    }.getOrNull() ?: continue
                    root["error"]?.jsonPrimitive?.contentOrNull
                        ?.let { throw NuiError.Remote(it, null) }
                    (root["message"] as? JsonObject)?.let { message ->
                        message["thinking"]?.jsonPrimitive?.contentOrNull
                            ?.takeIf { it.isNotEmpty() }
                            ?.let { emit(ChatStreamEvent.Reasoning(it)) }
                        message["content"]?.jsonPrimitive?.contentOrNull
                            ?.takeIf { it.isNotEmpty() }
                            ?.let { emit(ChatStreamEvent.Text(it)) }
                    }
                    if (root["done"]?.jsonPrimitive?.contentOrNull?.toBoolean() == true) {
                        done = true
                        emit(ChatStreamEvent.Done)
                        break
                    }
                }
                if (!done) {
                    emit(ChatStreamEvent.Interrupted("Ollama ended before the final done frame."))
                }
            }
        } catch (error: CancellationException) {
            throw error
        } catch (error: IOException) {
            if (job.isCancelled) throw CancellationException("The request was cancelled.")
            throw NuiError.Network("Ollama could not be reached.")
        } finally {
            cancellation.dispose()
        }
    }.flowOn(Dispatchers.IO)

    private suspend fun executeJson(request: Request): JsonObject {
        val response = try {
            withContext(Dispatchers.IO) { httpClient.newCall(request).execute() }
        } catch (error: CancellationException) {
            throw error
        } catch (_: IOException) {
            throw NuiError.Network("Ollama could not be reached.")
        }
        response.use {
            if (!it.isSuccessful) throw httpError(it)
            val text = it.body?.string() ?: throw NuiError.Decoding("Ollama returned no body.")
            return runCatching { Json.parseToJsonElement(text).jsonObject }
                .getOrElse { throw NuiError.Decoding("Ollama's response could not be read.") }
        }
    }

    internal fun request(path: String): Request.Builder {
        val builder = Request.Builder()
            .url(baseUrl + path)
            .header("Accept", "application/json")
        headers.forEach { (name, value) -> builder.header(name, value) }
        token?.takeIf { it.isNotEmpty() }?.let { value ->
            builder.header("Authorization", "Bearer $value")
        }
        return builder
    }

    internal fun httpError(response: Response): NuiError {
        val text = response.body?.string().orEmpty()
        val detail = runCatching {
            Json.parseToJsonElement(text).jsonObject["error"]?.jsonPrimitive?.contentOrNull
        }.getOrNull()
        return if (response.code == 401 || response.code == 403) {
            NuiError.Unauthenticated(detail ?: "Ollama rejected the request.")
        } else {
            NuiError.Remote(detail ?: "Ollama returned HTTP ${response.code}.", response.code)
        }
    }

    private companion object {
        val JSON_MEDIA = "application/json".toMediaType()
    }
}
