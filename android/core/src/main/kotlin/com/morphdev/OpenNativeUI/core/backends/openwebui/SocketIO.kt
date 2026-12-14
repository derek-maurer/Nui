package com.morphdev.OpenNativeUI.core.backends.openwebui

import com.morphdev.OpenNativeUI.core.NuiError
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import java.util.concurrent.TimeUnit

sealed interface SocketIOEvent {
    data object Connected : SocketIOEvent
    data class Event(
        val name: String,
        val payload: JsonElement,
        val acknowledgementId: Int? = null,
    ) : SocketIOEvent
    data class Acknowledgement(val id: Int, val payload: JsonElement) : SocketIOEvent
    data class Disconnected(val reason: String) : SocketIOEvent
}

object SocketIOCodec {
    fun connect(auth: JsonObject): String = "40" + auth.toString()

    fun encodeEvent(name: String, payload: JsonElement): String =
        "42" + buildJsonArray {
            add(JsonPrimitive(name))
            add(payload)
        }.toString()

    fun encodeAck(id: Int, payload: JsonElement): String = "43$id${payload}"

    fun parse(packet: String): SocketIOEvent? {
        if (packet == "2") return null
        if (packet == "40") return SocketIOEvent.Connected
        if (packet.startsWith("41")) return SocketIOEvent.Disconnected("Socket disconnected")
        if (packet.startsWith("44")) {
            return SocketIOEvent.Disconnected(packet.drop(2))
        }
        if (packet.startsWith("42")) {
            return parseEventBody(packet.drop(2))
        }
        if (packet.startsWith("43")) {
            val body = packet.drop(2)
            val digits = body.takeWhile { it.isDigit() }
            if (digits.isEmpty()) return null
            val payload = parseJson(body.drop(digits.length)) ?: return null
            return SocketIOEvent.Acknowledgement(digits.toInt(), payload)
        }
        return null
    }

    private fun parseEventBody(body: String): SocketIOEvent? {
        val digits = body.takeWhile { it.isDigit() }
        val ackId = digits.toIntOrNull()
        val json = if (digits.isEmpty()) body else body.drop(digits.length)
        val array = parseJson(json) as? JsonArray ?: return null
        val first = array.firstOrNull()?.jsonPrimitive?.contentOrNull ?: return null
        val payload = array.getOrNull(1) ?: JsonNull
        return SocketIOEvent.Event(first, payload, ackId)
    }

    private fun parseJson(text: String): JsonElement? = runCatching {
        Json.parseToJsonElement(text)
    }.getOrNull()
}

interface SocketIOClient {
    val events: Flow<SocketIOEvent>
    val sessionId: String?
    suspend fun connect()
    suspend fun sendEvent(name: String, payload: JsonElement)
    suspend fun acknowledge(id: Int, payload: JsonElement)
    fun close()
}

class OkHttpSocketIOClient(
    baseUrl: String,
    private val token: String,
    private val headers: Map<String, String> = emptyMap(),
    private val httpClient: OkHttpClient = defaultSocketClient(),
) : SocketIOClient {
    private val socketUrl = buildSocketUrl(baseUrl)
    private val channel = Channel<SocketIOEvent>(Channel.UNLIMITED)
    private val connected = CompletableDeferred<Unit>()
    private var webSocket: WebSocket? = null

    override val events: Flow<SocketIOEvent> = channel.receiveAsFlow()
    @Volatile
    override var sessionId: String? = null
        private set

    override suspend fun connect() {
        val request = Request.Builder()
            .url(socketUrl)
            .apply {
                headers.forEach { (name, value) -> header(name, value) }
            }
            .build()
        webSocket = httpClient.newWebSocket(request, listener)
        connected.await()
    }

    override suspend fun sendEvent(name: String, payload: JsonElement) {
        val socket = webSocket ?: throw NuiError.Network("Socket.IO is not connected.")
        if (!socket.send(SocketIOCodec.encodeEvent(name, payload))) {
            throw NuiError.Network("The Socket.IO frame could not be sent.")
        }
    }

    override suspend fun acknowledge(id: Int, payload: JsonElement) {
        val socket = webSocket ?: throw NuiError.Network("Socket.IO is not connected.")
        if (!socket.send(SocketIOCodec.encodeAck(id, payload))) {
            throw NuiError.Network("The Socket.IO acknowledgement could not be sent.")
        }
    }

    override fun close() {
        webSocket?.close(1000, null)
        webSocket = null
        channel.close()
    }

    private val listener = object : WebSocketListener() {
        override fun onMessage(webSocket: WebSocket, text: String) {
            if (text == "2") {
                webSocket.send("3")
                return
            }
            if (text.startsWith("0")) {
                webSocket.send(
                    SocketIOCodec.connect(
                        buildJsonObject { put("token", JsonPrimitive(token)) },
                    ),
                )
                return
            }
            if (text.startsWith("40")) {
                val body = text.drop(2)
                val value = runCatching {
                    Json.parseToJsonElement(body).jsonObject
                }.getOrNull()
                sessionId = value?.get("sid")?.jsonPrimitive?.contentOrNull
                if (!connected.isCompleted) connected.complete(Unit)
                channel.trySend(SocketIOEvent.Connected)
                return
            }
            if (text.startsWith("44")) {
                val error = NuiError.Unauthenticated("The Socket.IO connection was rejected.")
                if (!connected.isCompleted) connected.completeExceptionally(error)
                channel.trySend(SocketIOEvent.Disconnected(error.message ?: "rejected"))
                return
            }
            SocketIOCodec.parse(text)?.let { channel.trySend(it) }
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            val error = NuiError.Network(t.message ?: "The Socket.IO connection failed.")
            if (!connected.isCompleted) connected.completeExceptionally(error)
            channel.trySend(SocketIOEvent.Disconnected(error.message ?: "failed"))
            channel.close(error)
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
            channel.trySend(SocketIOEvent.Disconnected(reason))
        }
    }

    companion object {
        private fun buildSocketUrl(baseUrl: String): String {
            val normalized = com.morphdev.OpenNativeUI.core.connections.ConnectionValidator
                .normalizedBaseUrl(baseUrl)
            val root = java.net.URI(normalized)
            val scheme = if (root.scheme == "https") "wss" else "ws"
            val prefix = root.rawPath.orEmpty().trim('/')
            val path = if (prefix.isEmpty()) "/ws/socket.io/" else "/$prefix/ws/socket.io/"
            val port = if (root.port == -1) "" else ":${root.port}"
            return "$scheme://${root.host}$port$path?EIO=4&transport=websocket"
        }

        fun defaultSocketClient(): OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(0, TimeUnit.MILLISECONDS)
            .build()
    }
}
