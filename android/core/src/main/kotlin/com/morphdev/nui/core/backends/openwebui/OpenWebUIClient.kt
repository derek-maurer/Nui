package com.morphdev.nui.core.backends.openwebui

import com.morphdev.nui.core.NuiError
import com.morphdev.nui.core.NuiJson
import com.morphdev.nui.core.connections.ConnectionValidator
import com.morphdev.nui.core.backends.ChatBackend
import com.morphdev.nui.core.connections.UserInfo
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.job
import kotlinx.serialization.json.JsonElement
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

data class ChatModel(
    val id: String,
    val name: String,
    val ownedBy: String,
)

data class MessageAttachment(
    val id: String,
    val name: String,
    val mimeType: String = "application/octet-stream",
    val url: String? = null,
    val type: String? = null,
) {
    val isImage: Boolean
        get() = type == "image" || mimeType.startsWith("image/")
}

data class ChatMessage(
    val id: String = java.util.UUID.randomUUID().toString().lowercase(),
    val role: String,
    val content: String,
    val parentId: String? = null,
    val timestamp: Long = 0,
    val model: String? = null,
    val done: Boolean = true,
    val reasoning: String? = null,
    val files: List<String> = emptyList(),
    val imageDataUrls: List<String> = emptyList(),
    /** Display names of attachments stored locally/server-side. */
    val attachmentNames: List<String> = emptyList(),
    /** Server file metadata, including enough type information to render images. */
    val attachments: List<MessageAttachment> = emptyList(),
    /** Unknown/extended message metadata, including `voice`. */
    val meta: JsonObject? = null,
    /** Open WebUI source bundles backing the `[N]` citations. */
    val sources: JsonElement? = null,
    /** Live web-search/tool progress for this assistant turn. */
    val statusHistory: List<SocketStatus> = emptyList(),
)

data class ConversationSummary(
    val id: String,
    val title: String,
    val updatedAt: Long = 0,
    val createdAt: Long = 0,
    val pinned: Boolean = false,
    val archived: Boolean = false,
    val folderId: String? = null,
    /** Epoch seconds of the last time the user viewed this chat (`last_read_at`). */
    val lastReadAt: Long? = null,
    /** True while the server has an active generation task for this chat. */
    val active: Boolean = false,
) {
    val isUnread: Boolean
        get() = !active && (lastReadAt == null || updatedAt > lastReadAt)
}

data class ChatSnapshot(
    val conversationId: String,
    val title: String,
    val models: List<String>,
    val messages: List<ChatMessage>,
)

data class SignInResult(
    val user: UserInfo,
    val token: String,
)

sealed interface ChatStreamEvent {
    data class Text(val text: String) : ChatStreamEvent
    data class Reasoning(val text: String) : ChatStreamEvent
    data class Sources(val payload: JsonElement) : ChatStreamEvent
    data class Status(val status: SocketStatus) : ChatStreamEvent
    data object Done : ChatStreamEvent
    data class Interrupted(val message: String) : ChatStreamEvent
}

class OpenWebUIClient(
    baseUrl: String,
    token: String? = null,
    internal val headers: Map<String, String> = emptyMap(),
    private val httpClient: OkHttpClient = defaultHttpClient(),
    internal val socketFactory: (String, String, Map<String, String>) -> SocketIOClient =
        { base, token, customHeaders -> OkHttpSocketIOClient(base, token, customHeaders) },
    refreshToken: String? = null,
    expiresAt: Long? = null,
    refreshExpiresAt: Long? = null,
    sessionId: String? = null,
    private val onSessionRefreshed: (suspend (OpenWebUISessionCredentials) -> Unit)? = null,
) : ChatBackend {
    val baseUrl: String = ConnectionValidator.normalizedBaseUrl(baseUrl)
    private val sessionState = OpenWebUISessionState(
        initialToken = token,
        refreshToken = refreshToken,
        expiresAt = expiresAt,
        refreshExpiresAt = refreshExpiresAt,
        sessionId = sessionId,
    )
    val token: String? get() = sessionState.token

    init {
        ConnectionValidator.validateHeaders(headers)
    }

    suspend fun signIn(email: String, password: String): SignInResult =
        companionSignIn(baseUrl, email, password, headers, httpClient)

    suspend fun serverConfiguration(): JsonObject =
        executeJson(request("/api/config").get().build())

    suspend fun createNativeSession(name: String = "Nui on Android"): OpenWebUISessionCredentials {
        val body = buildJsonObject { put("name", name) }
        val root = executeJson(
            request("/api/v1/auths/sessions")
                .post(body.toString().toRequestBody(JSON_MEDIA_TYPE))
                .build(),
        )
        val credentials = parseSessionCredentials(root)
        sessionState.apply(credentials)
        return credentials
    }

    suspend fun ensureFreshToken(): String {
        val current = sessionState.token?.takeIf { it.isNotEmpty() }
            ?: throw NuiError.Unauthenticated("Sign in before continuing.")
        val now = System.currentTimeMillis() / 1_000
        if (sessionState.needsRefresh(now)) {
            val refreshed = refreshSession(failedToken = current)
            if (refreshed != null) return refreshed.token
        }
        return current
    }

    suspend fun refreshSession(failedToken: String? = null): OpenWebUISessionCredentials? =
        sessionState.refresh(failedToken = failedToken, perform = { refreshToken, requestId ->
            performSessionRefresh(refreshToken, requestId)
        })

    private suspend fun performSessionRefresh(
        refreshToken: String,
        requestId: String,
    ): OpenWebUISessionCredentials {
        val body = buildJsonObject {
            put("refresh_token", refreshToken)
            put("request_id", requestId)
        }
        val root = executeJsonRaw(
            Request.Builder()
                .url("$baseUrl/api/v1/auths/sessions/refresh")
                .post(body.toString().toRequestBody(JSON_MEDIA_TYPE))
                .header("Accept", "application/json")
                .apply { headers.forEach { (name, value) -> header(name, value) } }
                .build(),
        )
        val refreshed = parseSessionCredentials(root)
        val credentials = refreshed.copy(
            refreshToken = refreshed.refreshToken ?: refreshToken,
            sessionId = refreshed.sessionId ?: sessionState.snapshot().sessionId,
        )
        sessionState.apply(credentials)
        onSessionRefreshed?.invoke(credentials)
        return credentials
    }

    private fun parseSessionCredentials(root: JsonObject): OpenWebUISessionCredentials {
        val accessToken = root["token"]?.jsonPrimitive?.contentOrNull
            ?.takeIf { it.isNotEmpty() }
            ?: throw NuiError.Decoding("The server did not return a session token.")
        return OpenWebUISessionCredentials(
            token = accessToken,
            refreshToken = root["refresh_token"]?.jsonPrimitive?.contentOrNull,
            expiresAt = root["expires_at"]?.jsonPrimitive?.contentOrNull?.toLongOrNull(),
            refreshExpiresAt = root["refresh_expires_at"]?.jsonPrimitive?.contentOrNull
                ?.toLongOrNull(),
            sessionId = root["session_id"]?.jsonPrimitive?.contentOrNull,
        )
    }

    suspend fun downloadFile(id: String): ByteArray =
        withAuthorizedResponse(
            request("/api/v1/files/${encodePathSegment(id)}/content").get().build(),
        ) { response ->
            if (!response.isSuccessful) throw httpError(response)
            response.body?.bytes() ?: throw NuiError.Decoding("The file body is empty.")
        }

    suspend fun validateSession(): UserInfo {
        val root = executeJson(
            request("/api/v1/auths/").get().build(),
        )
        return parseUser(root)
    }

    override suspend fun listModels(): List<ChatModel> {
        val root = executeJson(request("/api/models").get().build())
        val rows = root["data"]?.jsonArray ?: emptyList()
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
    ): Flow<ChatStreamEvent> = streamChat(model, messages, webSearch = false)

    fun streamChat(
        model: String,
        messages: List<ChatMessage>,
        webSearch: Boolean,
        toolIds: List<String> = emptyList(),
        params: JsonObject = buildJsonObject { },
    ): Flow<ChatStreamEvent> = flow {
        val body = buildJsonObject {
            put("model", model)
            put("stream", true)
            if (webSearch) {
                put("features", buildJsonObject { put("web_search", true) })
            }
            if (toolIds.isNotEmpty()) {
                putJsonArray("tool_ids") { toolIds.forEach { add(JsonPrimitive(it)) } }
            }
            if (params.isNotEmpty()) {
                put("params", params)
            }
            putJsonArray("messages") {
                messages.forEach { message ->
                    add(
                        buildJsonObject {
                            put("role", message.role)
                            put(
                                "content",
                                com.morphdev.nui.core.backends.openAIContent(
                                    message.content,
                                    message.imageDataUrls,
                                ),
                            )
                        },
                    )
                }
            }
        }
        fun buildRequest(token: String) = request("/api/chat/completions")
            .post(body.toString().toRequestBody(JSON_MEDIA_TYPE))
            .header("Authorization", "Bearer $token")
            .build()
        val streamToken = ensureFreshToken()
        val job = currentCoroutineContext().job
        var call = httpClient.newCall(buildRequest(streamToken))
        var cancellation = job.invokeOnCompletion { call.cancel() }
        try {
            var response = call.execute()
            if (response.code == 401) {
                response.close()
                val refreshed = refreshSession(failedToken = streamToken)
                if (refreshed != null) {
                    cancellation.dispose()
                    call = httpClient.newCall(buildRequest(refreshed.token))
                    cancellation = job.invokeOnCompletion { call.cancel() }
                    response = call.execute()
                } else {
                    throw NuiError.Unauthenticated("The session expired. Please sign in again.")
                }
            }
            response.use { streamResponse ->
                if (!streamResponse.isSuccessful) {
                    throw httpError(streamResponse)
                }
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
                    val root = try {
                        kotlinx.serialization.json.Json.parseToJsonElement(payload).jsonObject
                    } catch (_: Exception) {
                        continue
                    }
                    (root["error"] as? JsonObject)
                        ?.get("message")?.jsonPrimitive?.contentOrNull
                        ?.let { throw NuiError.Remote(it, null) }
                    if (root["type"]?.jsonPrimitive?.contentOrNull == "status") {
                        val status = root["data"] as? JsonObject ?: root
                        emit(ChatStreamEvent.Status(parseSocketStatus(status)))
                    }
                    root["sources"]?.let { emit(ChatStreamEvent.Sources(it)) }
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
                    emit(
                        ChatStreamEvent.Interrupted(
                            "The provider stream ended before completion.",
                        ),
                    )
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

    /** Executes a request whose success response may have an empty body. */
    internal suspend fun executeUnit(request: Request) {
        withAuthorizedResponse(request) { response ->
            if (!response.isSuccessful) throw httpError(response)
        }
    }

    internal suspend fun executeJson(request: Request): JsonObject {
        val element = executeJsonElement(request)
        return element as? JsonObject
            ?: throw NuiError.Decoding("The server response could not be read.")
    }

    internal suspend fun executeJsonElement(
        request: Request,
    ): kotlinx.serialization.json.JsonElement =
        withAuthorizedResponse(request) { response ->
            if (!response.isSuccessful) throw httpError(response)
            val text = response.body?.string()
                ?: throw NuiError.Decoding("The server returned no body.")
            try {
                kotlinx.serialization.json.Json.parseToJsonElement(text)
            } catch (_: Exception) {
                throw NuiError.Decoding("The server response could not be read.")
            }
        }

    internal suspend fun executeJsonRaw(request: Request): JsonObject {
        val response = try {
            withIo { httpClient.newCall(request).execute() }
        } catch (error: CancellationException) {
            throw error
        } catch (_: IOException) {
            throw NuiError.Network("The server could not be reached.")
        }
        response.use {
            if (!it.isSuccessful) throw httpError(it)
            val text = it.body?.string()
                ?: throw NuiError.Decoding("The server returned no body.")
            return try {
                kotlinx.serialization.json.Json.parseToJsonElement(text).jsonObject
            } catch (_: Exception) {
                throw NuiError.Decoding("The server response could not be read.")
            }
        }
    }

    private suspend fun <T> withAuthorizedResponse(
        request: Request,
        block: (Response) -> T,
    ): T {
        var effective = request
        var usedToken: String? = null
        var refreshedOnce = false
        val authorized = request.header("Authorization") != null
        if (authorized) {
            val fresh = ensureFreshToken()
            usedToken = fresh
            effective = request.newBuilder()
                .header("Authorization", "Bearer $fresh")
                .build()
        }
        while (true) {
            val response = try {
                withIo { httpClient.newCall(effective).execute() }
            } catch (error: CancellationException) {
                throw error
            } catch (_: IOException) {
                throw NuiError.Network("The server could not be reached.")
            }
            if (response.code == 401 && authorized && usedToken != null && !refreshedOnce) {
                response.close()
                val refreshed = refreshSession(failedToken = usedToken)
                if (refreshed != null) {
                    refreshedOnce = true
                    usedToken = refreshed.token
                    effective = request.newBuilder()
                        .header("Authorization", "Bearer ${refreshed.token}")
                        .build()
                    continue
                }
                throw NuiError.Unauthenticated("The session expired. Please sign in again.")
            }
            return response.use(block)
        }
    }

    internal suspend fun <T> withIo(block: () -> T): T =
        kotlinx.coroutines.withContext(Dispatchers.IO) { block() }

    internal fun audioHttpClient(): OkHttpClient = httpClient.newBuilder()
        .callTimeout(30, TimeUnit.SECONDS)
        .build()

    internal fun request(path: String): Request.Builder {
        val builder = Request.Builder()
            .url(baseUrl + path)
            .header("Accept", "application/json")
        headers.forEach { (name, value) -> builder.header(name, value) }
        token?.takeIf { it.isNotEmpty() }?.let {
            builder.header("Authorization", "Bearer $it")
        }
        return builder
    }

    internal fun httpError(response: Response): NuiError {
        val text = response.body?.string().orEmpty()
        val detail = runCatching {
            kotlinx.serialization.json.Json.parseToJsonElement(text).jsonObject
                .let { root ->
                    root["detail"]?.jsonPrimitive?.contentOrNull
                        ?: (root["error"] as? JsonObject)
                            ?.get("message")?.jsonPrimitive?.contentOrNull
                        ?: root["error"]?.jsonPrimitive?.contentOrNull
                }
        }.getOrNull()
        return when (response.code) {
            401, 403 -> NuiError.Unauthenticated(
                detail ?: "The server rejected this account.",
            )
            else -> NuiError.Remote(
                detail ?: "The server returned HTTP ${response.code}.",
                response.code,
            )
        }
    }

    companion object {
        private val JSON_MEDIA_TYPE = "application/json".toMediaType()

        suspend fun signIn(
            baseUrl: String,
            email: String,
            password: String,
            headers: Map<String, String> = emptyMap(),
            httpClient: OkHttpClient = defaultHttpClient(),
        ): SignInResult = companionSignIn(baseUrl, email, password, headers, httpClient)

        private suspend fun companionSignIn(
            baseUrl: String,
            email: String,
            password: String,
            headers: Map<String, String>,
            httpClient: OkHttpClient,
        ): SignInResult {
            val normalized = ConnectionValidator.normalizedBaseUrl(baseUrl)
            ConnectionValidator.validateHeaders(headers)
            val body = buildJsonObject {
                put("email", email)
                put("password", password)
            }
            val builder = Request.Builder()
                .url("$normalized/api/v1/auths/signin")
                .post(body.toString().toRequestBody(JSON_MEDIA_TYPE))
                .header("Accept", "application/json")
            headers.forEach { (name, value) -> builder.header(name, value) }
            val response = try {
                kotlinx.coroutines.withContext(Dispatchers.IO) {
                    httpClient.newCall(builder.build()).execute()
                }
            } catch (error: CancellationException) {
                throw error
            } catch (_: IOException) {
                throw NuiError.Network("The server could not be reached.")
            }
            response.use {
                val text = it.body?.string()
                    ?: throw NuiError.Decoding("The server returned no body.")
                if (!it.isSuccessful) {
                    val detail = runCatching {
                        kotlinx.serialization.json.Json.parseToJsonElement(text).jsonObject
                            .get("detail")?.jsonPrimitive?.contentOrNull
                    }.getOrNull()
                    if (it.code == 401 || it.code == 403) {
                        throw NuiError.Unauthenticated(
                            detail ?: "The server rejected these credentials.",
                        )
                    }
                    throw NuiError.Remote(
                        detail ?: "The server returned HTTP ${it.code}.",
                        it.code,
                    )
                }
                val root = try {
                    kotlinx.serialization.json.Json.parseToJsonElement(text).jsonObject
                } catch (_: Exception) {
                    throw NuiError.Decoding("The sign-in response could not be read.")
                }
                val userObject = root["user"]?.jsonObject ?: root
                val token = root["token"]?.jsonPrimitive?.contentOrNull
                    ?.takeIf { it.isNotEmpty() }
                    ?: throw NuiError.Unauthenticated(
                        "The server did not return a session token.",
                    )
                return SignInResult(parseUser(userObject), token)
            }
        }

        private fun parseUser(root: JsonObject): UserInfo = UserInfo(
            id = root["id"]?.jsonPrimitive?.contentOrNull.orEmpty(),
            email = root["email"]?.jsonPrimitive?.contentOrNull.orEmpty(),
            name = root["name"]?.jsonPrimitive?.contentOrNull.orEmpty(),
            role = root["role"]?.jsonPrimitive?.contentOrNull.orEmpty(),
            profileImageUrl = root["profile_image_url"]?.jsonPrimitive?.contentOrNull,
        )

        fun defaultHttpClient(): OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(120, TimeUnit.SECONDS)
            .callTimeout(0, TimeUnit.SECONDS)
            .retryOnConnectionFailure(true)
            .build()
    }
}
