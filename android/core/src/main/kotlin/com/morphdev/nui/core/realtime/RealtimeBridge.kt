package com.morphdev.nui.core.realtime

import com.morphdev.nui.core.NuiError
import com.morphdev.nui.core.backends.openwebui.ChatMessage
import com.morphdev.nui.core.connections.ConnectionValidator
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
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
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import java.net.URI
import java.util.Base64
import java.util.concurrent.TimeUnit

interface RealtimeChannel {
    val events: Flow<RealtimeEvent>
    suspend fun connect(): RealtimeEvent.Ready
    fun appendPcm(pcm: ByteArray)
    fun sendContext(messages: List<ChatMessage>)
    fun respond(itemId: String)

    fun sendResult(callId: String, status: String, answer: String)

    fun respondToResult(callId: String)

    fun cancel(responseId: String)
    fun truncate(
        itemId: String,
        contentIndex: Int,
        renderedSamples: Long,
        outputLatencyMs: Long,
    )
    fun close()
}

sealed interface RealtimeEvent {
    data class Ready(
        val sampleRate: Int,
        val model: String? = null,
        val voice: String? = null,
    ) : RealtimeEvent

    data class TranscriptDelta(val itemId: String, val delta: String) : RealtimeEvent
    data class TranscriptDone(val itemId: String, val text: String) : RealtimeEvent
    data class ResponseStarted(val id: String) : RealtimeEvent
    data class ResponseDone(val id: String) : RealtimeEvent
    data class Audio(
        val itemId: String?,
        val pcm: ByteArray,
        val responseId: String? = null,
    ) : RealtimeEvent
    data class Approval(val id: String) : RealtimeEvent
    data class DelegatedResult(
        val callId: String,
        val inputItemId: String?,
        val status: String,
        val answer: String,
    ) : RealtimeEvent

    data class ChatCompletion(
        val callId: String,
        val itemId: String,
        val request: String,
        val inputItemId: String?,
    ) : RealtimeEvent
    data class Error(val message: String) : RealtimeEvent
    data object Closed : RealtimeEvent
}

data class RealtimeContextMessage(val role: String, val content: String)

object RealtimeContextBuilder {
    const val maxMessages = 100
    const val maxTotalCharacters = 64_000
    const val maxMessageCharacters = 32_000

    fun build(messages: List<ChatMessage>): List<RealtimeContextMessage> {
        val visible = messages.filter { it.role == "user" || it.role == "assistant" }
        val selected = mutableListOf<RealtimeContextMessage>()
        var total = 0
        for (message in visible.asReversed()) {
            if (selected.size >= maxMessages) break
            val content = message.content.take(maxMessageCharacters)
            if (content.isEmpty()) continue
            if (total + content.length > maxTotalCharacters) break
            total += content.length
            selected.add(RealtimeContextMessage(message.role, content))
        }
        return selected.asReversed()
    }
}

object RealtimeTruncate {
    fun audioEndMs(renderedSamples: Long, outputLatencyMs: Long): Long {
        val latency = outputLatencyMs.coerceIn(0, 2_000)
        return maxOf(0, renderedSamples / 24 - latency)
    }
}

class RealtimeBridge(
    baseUrl: String,
    private val token: String,
    private val chatId: String? = null,
    private val modelId: String? = null,
    private val httpClient: OkHttpClient = defaultClient(),
    private val keepaliveIntervalMillis: Long = 10_000,
    private val readyTimeoutMillis: Long = 45_000,
    private val pongTimeoutMillis: Long = 45_000,
) : RealtimeChannel {
    enum class State { IDLE, CONNECTING, READY, CLOSED }

    private val root = ConnectionValidator.normalizedBaseUrl(baseUrl)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val channel = Channel<RealtimeEvent>(Channel.UNLIMITED)
    private var socket: WebSocket? = null
    private var readyDeferred: CompletableDeferred<RealtimeEvent.Ready>? = null
    private var keepaliveJob: Job? = null
    private var lastPongAt = 0L
    private val seenApprovals = mutableSetOf<String>()
    private val seenCompletions = mutableSetOf<String>()
    private val responseInputItemIds = mutableMapOf<String, String>()
    private var latestInputItemId: String? = null

    @Volatile
    var state: State = State.IDLE
        private set

    override val events: Flow<RealtimeEvent> = channel.receiveAsFlow()

    override suspend fun connect(): RealtimeEvent.Ready {
        if (token.isEmpty()) throw NuiError.Unauthenticated("Realtime requires a bearer token.")
        val url = socketUrl()
        state = State.CONNECTING
        val deferred = CompletableDeferred<RealtimeEvent.Ready>()
        readyDeferred = deferred
        socket = httpClient.newWebSocket(
            Request.Builder().url(url).build(),
            listener,
        )
        return try {
            withTimeout(readyTimeoutMillis) { deferred.await() }.also {
                state = State.READY
                startKeepalive()
            }
        } catch (error: TimeoutCancellationException) {
            close()
            throw NuiError.Timeout("Realtime did not become ready.")
        } catch (error: CancellationException) {
            close()
            throw error
        } catch (error: NuiError) {
            close()
            throw error
        } catch (error: Exception) {
            close()
            throw NuiError.Network(error.message ?: "Realtime did not become ready.")
        }
    }

    override fun appendPcm(pcm: ByteArray) {
        ensureReady()
        if (pcm.isEmpty() || pcm.size % 2 != 0) {
            throw NuiError.InvalidConfiguration("Realtime audio must be even-length PCM16.")
        }
        var offset = 0
        while (offset < pcm.size) {
            val end = minOf(offset + FRAME_BYTES, pcm.size)
            val frame = pcm.copyOfRange(offset, end)
            send(
                buildJsonObject {
                    put("type", "input_audio_buffer.append")
                    put("audio", Base64.getEncoder().encodeToString(frame))
                },
            )
            offset = end
        }
    }

    override fun sendContext(messages: List<ChatMessage>) {
        ensureReady()
        val context = RealtimeContextBuilder.build(messages)
        send(
            buildJsonObject {
                put("type", "bridge.context")
                putJsonArray("messages") {
                    context.forEach { message ->
                        add(
                            buildJsonObject {
                                put("role", message.role)
                                put("content", message.content)
                            },
                        )
                    }
                }
            },
        )
    }

    override fun respond(itemId: String) {
        ensureReady()
        send(
            buildJsonObject {
                put("type", "bridge.respond")
                put("item_id", itemId)
            },
        )
    }

    override fun sendResult(callId: String, status: String, answer: String) {
        ensureReady()
        val bounded = if (answer.length > 100_000) {
            "The complete answer is ready in chat. It is too long to read in this call."
        } else {
            answer
        }
        send(
            buildJsonObject {
                put("type", "bridge.result")
                put("call_id", callId)
                put("status", status)
                put("answer", bounded)
            },
        )
    }

    override fun respondToResult(callId: String) {
        ensureReady()
        send(
            buildJsonObject {
                put("type", "bridge.respond")
                put("call_id", callId)
            },
        )
    }

    override fun cancel(responseId: String) {
        ensureReady()
        send(
            buildJsonObject {
                put("type", "response.cancel")
                put("response_id", responseId)
            },
        )
    }

    override fun truncate(
        itemId: String,
        contentIndex: Int,
        renderedSamples: Long,
        outputLatencyMs: Long,
    ) {
        ensureReady()
        send(
            buildJsonObject {
                put("type", "conversation.item.truncate")
                put("item_id", itemId)
                put("content_index", contentIndex)
                put(
                    "audio_end_ms",
                    RealtimeTruncate.audioEndMs(renderedSamples, outputLatencyMs),
                )
            },
        )
    }

    override fun close() {
        state = State.CLOSED
        keepaliveJob?.cancel()
        keepaliveJob = null
        socket?.close(1000, null)
        socket = null
        if (!channel.isClosedForSend) {
            channel.trySend(RealtimeEvent.Closed)
            channel.close()
        }
        readyDeferred?.cancel()
        readyDeferred = null
    }

    private fun ensureReady() {
        if (state != State.READY) {
            throw NuiError.Network("Realtime is not ready.")
        }
    }

    private fun send(frame: JsonObject) {
        val socket = socket ?: throw NuiError.Network("Realtime is not connected.")
        if (!socket.send(frame.toString())) {
            throw NuiError.Network("Realtime frame could not be sent.")
        }
    }

    private fun startKeepalive() {
        lastPongAt = System.currentTimeMillis()
        keepaliveJob?.cancel()
        keepaliveJob = scope.launch {
            while (state == State.READY) {
                delay(keepaliveIntervalMillis)
                if (state != State.READY) return@launch
                if (System.currentTimeMillis() - lastPongAt > pongTimeoutMillis) {
                    fail("Realtime keepalive timed out.")
                    return@launch
                }
                runCatching {
                    send(buildJsonObject { put("type", "bridge.ping") })
                }.onFailure { fail(it.message ?: "Realtime ping failed.") }
            }
        }
    }

    private fun handle(text: String) {
        val root = runCatching { Json.parseToJsonElement(text).jsonObject }.getOrNull()
        if (root == null) {
            fail("Realtime sent invalid JSON.")
            return
        }
        when (root["type"]?.jsonPrimitive?.contentOrNull) {
            "bridge.ready" -> {
                val sampleRate = root["sample_rate"]?.jsonPrimitive?.contentOrNull
                    ?.toIntOrNull()
                if (sampleRate != 24_000) {
                    fail("Realtime requires 24 kHz output.")
                    return
                }
                val ready = RealtimeEvent.Ready(
                    sampleRate = sampleRate,
                    model = root["model"]?.jsonPrimitive?.contentOrNull,
                    voice = root["voice"]?.jsonPrimitive?.contentOrNull,
                )
                state = State.READY
                lastPongAt = System.currentTimeMillis()
                readyDeferred?.complete(ready)
                channel.trySend(ready)
                startKeepalive()
            }

            "bridge.pong" -> lastPongAt = System.currentTimeMillis()

            "bridge.error" -> fail(
                root["message"]?.jsonPrimitive?.contentOrNull
                    ?: root["error"]?.jsonPrimitive?.contentOrNull
                    ?: "Realtime failed.",
            )

            "response.created" -> {
                val response = root["response"] as? JsonObject ?: return
                val responseId = response["id"]?.jsonPrimitive?.contentOrNull ?: return
                (response["metadata"] as? JsonObject)
                    ?.get("input_item_id")?.jsonPrimitive?.contentOrNull
                    ?.let { inputId ->
                        responseInputItemIds[responseId] = inputId
                        latestInputItemId = inputId
                    }
                channel.trySend(RealtimeEvent.ResponseStarted(responseId))
            }

            "response.done" -> {
                val response = root["response"] as? JsonObject ?: return
                val responseId = response["id"]?.jsonPrimitive?.contentOrNull ?: return
                responseInputItemIds.remove(responseId)
                channel.trySend(RealtimeEvent.ResponseDone(responseId))
            }

            "response.output_item.done" -> {
                val item = root["item"] as? JsonObject ?: return
                if (item["type"]?.jsonPrimitive?.contentOrNull != "function_call") return
                val status = item["status"]?.jsonPrimitive?.contentOrNull
                if (status != null && status != "completed") return
                if (item["name"]?.jsonPrimitive?.contentOrNull != "generate_chat_completion") {
                    return
                }
                val callId = item["call_id"]?.jsonPrimitive?.contentOrNull
                    ?: item["id"]?.jsonPrimitive?.contentOrNull
                    ?: return
                val itemId = item["id"]?.jsonPrimitive?.contentOrNull ?: callId
                val request = requestFromArguments(item["arguments"])
                if (request.isBlank()) {
                    fail("Realtime delegated a chat turn without a request.")
                    return
                }
                if (!seenCompletions.add(callId)) return
                val responseId = root["response_id"]?.jsonPrimitive?.contentOrNull
                val inputId = responseId?.let { responseInputItemIds[it] }
                    ?: latestInputItemId
                    ?: item["input_item_id"]?.jsonPrimitive?.contentOrNull
                channel.trySend(
                    RealtimeEvent.ChatCompletion(
                        callId = callId,
                        itemId = itemId,
                        request = request,
                        inputItemId = inputId,
                    ),
                )
            }

            "response.output_audio_transcript.delta" -> {
                val itemId = root["item_id"]?.jsonPrimitive?.contentOrNull ?: return
                val delta = root["delta"]?.jsonPrimitive?.contentOrNull ?: return
                channel.trySend(RealtimeEvent.TranscriptDelta(itemId, delta))
            }

            "response.output_audio_transcript.done" -> {
                val itemId = root["item_id"]?.jsonPrimitive?.contentOrNull ?: return
                val text = root["transcript"]?.jsonPrimitive?.contentOrNull
                    ?: root["text"]?.jsonPrimitive?.contentOrNull
                    ?: return
                channel.trySend(RealtimeEvent.TranscriptDone(itemId, text))
            }

            "response.audio.delta", "response.output_audio.delta" -> {
                val encoded = root["delta"]?.jsonPrimitive?.contentOrNull
                    ?: root["audio"]?.jsonPrimitive?.contentOrNull
                    ?: return
                val pcm = runCatching { Base64.getDecoder().decode(encoded) }.getOrNull()
                if (pcm == null || pcm.size % 2 != 0) {
                    fail("Realtime sent invalid PCM.")
                    return
                }
                channel.trySend(
                    RealtimeEvent.Audio(
                        itemId = root["item_id"]?.jsonPrimitive?.contentOrNull,
                        pcm = pcm,
                        responseId = root["response_id"]?.jsonPrimitive?.contentOrNull,
                    ),
                )
            }

            "bridge.status" -> {
                if (root["status"]?.jsonPrimitive?.contentOrNull != "approval") return
                val id = root["approval_id"]?.jsonPrimitive?.contentOrNull
                    ?: root["id"]?.jsonPrimitive?.contentOrNull
                    ?: return
                if (seenApprovals.add(id)) {
                    channel.trySend(RealtimeEvent.Approval(id))
                }
            }

            "bridge.result" -> {
                val callId = root["call_id"]?.jsonPrimitive?.contentOrNull ?: return
                val status = root["status"]?.jsonPrimitive?.contentOrNull ?: return
                val answer = root["answer"]?.jsonPrimitive?.contentOrNull.orEmpty()
                val inputItemId = root["input_item_id"]?.jsonPrimitive?.contentOrNull
                    ?: root["item_id"]?.jsonPrimitive?.contentOrNull
                val bounded = if (answer.length > 100_000) {
                    "The complete answer is ready in chat. It is too long to read in this call."
                } else {
                    answer
                }
                channel.trySend(RealtimeEvent.DelegatedResult(callId, inputItemId, status, bounded))
            }

            "generate_chat_completion" -> {
                val callId = root["call_id"]?.jsonPrimitive?.contentOrNull ?: return
                val itemId = root["item_id"]?.jsonPrimitive?.contentOrNull ?: return
                if (!seenCompletions.add(callId)) return
                val request = root.delegatedRequest()
                if (request.isBlank()) {
                    fail("Realtime delegated a chat turn without a request.")
                    return
                }
                channel.trySend(
                    RealtimeEvent.ChatCompletion(
                        callId = callId,
                        itemId = itemId,
                        request = request,
                        inputItemId = root.delegatedInputItemId() ?: latestInputItemId,
                    ),
                )
            }
        }
    }

    private fun fail(message: String) {
        if (state == State.CLOSED) return
        state = State.CLOSED
        keepaliveJob?.cancel()
        keepaliveJob = null
        socket?.close(1000, null)
        socket = null
        readyDeferred?.completeExceptionally(NuiError.Network(message))
        readyDeferred = null
        channel.trySend(RealtimeEvent.Error(message))
        channel.close()
    }

    private val listener = object : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            webSocket.send(
                buildJsonObject {
                    put("type", "auth")
                    put("token", token)
                    chatId?.let { put("chat_id", it) }
                    modelId?.let { put("model_id", it) }
                }.toString(),
            )
        }

        override fun onMessage(webSocket: WebSocket, text: String) {
            handle(text)
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            fail(t.message ?: "Realtime connection failed.")
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
            if (state != State.CLOSED) {
                state = State.CLOSED
                channel.trySend(RealtimeEvent.Closed)
                channel.close()
            }
        }
    }

    private fun requestFromArguments(raw: JsonElement?): String {
        val arguments = when (raw) {
            is JsonObject -> raw
            is JsonPrimitive -> raw.contentOrNull?.let {
                runCatching { Json.parseToJsonElement(it).jsonObject }.getOrNull()
            }
            else -> null
        }
        return arguments?.get("request")?.jsonPrimitive?.contentOrNull.orEmpty()
    }

    private fun JsonObject.delegatedArguments(): JsonObject? {
        val raw = this["arguments"] ?: this["args"] ?: return null
        return when (raw) {
            is JsonObject -> raw
            is JsonPrimitive -> raw.contentOrNull?.let {
                runCatching { Json.parseToJsonElement(it).jsonObject }.getOrNull()
            }
            else -> null
        }
    }

    private fun JsonObject.delegatedRequest(): String =
        delegatedArguments()?.get("request")?.jsonPrimitive?.contentOrNull
            ?: this["request"]?.jsonPrimitive?.contentOrNull
            ?: ""

    private fun JsonObject.delegatedInputItemId(): String? =
        delegatedArguments()?.get("input_item_id")?.jsonPrimitive?.contentOrNull
            ?: (this["response"] as? JsonObject)
                ?.get("metadata")?.jsonObject
                ?.get("input_item_id")?.jsonPrimitive?.contentOrNull
            ?: this["input_item_id"]?.jsonPrimitive?.contentOrNull
            ?: this["item_id"]?.jsonPrimitive?.contentOrNull

    private fun socketUrl(): String {
        val uri = URI(root)
        val scheme = if (uri.scheme == "https") "wss" else "ws"
        if (scheme == "ws" && uri.host !in setOf("127.0.0.1", "localhost", "::1")) {
            throw NuiError.InvalidConfiguration("Realtime requires wss outside loopback.")
        }
        val prefix = uri.path.orEmpty().trim('/')
        val path = if (prefix.isEmpty()) {
            "/api/v1/audio/realtime"
        } else {
            "/$prefix/api/v1/audio/realtime"
        }
        val port = if (uri.port == -1) "" else ":${uri.port}"
        return "$scheme://${uri.host}$port$path"
    }

    companion object {
        const val FRAME_BYTES = 1_920
        const val SAMPLE_RATE = 24_000

        fun defaultClient(): OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(0, TimeUnit.MILLISECONDS)
            .build()
    }
}
