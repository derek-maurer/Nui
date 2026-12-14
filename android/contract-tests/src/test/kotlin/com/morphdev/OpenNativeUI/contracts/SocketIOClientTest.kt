package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.backends.openwebui.OkHttpSocketIOClient
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketIOEvent
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.atomic.AtomicReference

class SocketIOClientTest {
    private lateinit var server: MockWebServer
    private val serverSocket = AtomicReference<WebSocket?>()

    @After
    fun tearDown() {
        serverSocket.get()?.close(1000, null)
        if (::server.isInitialized) {
            runCatching { server.shutdown() }
        }
    }

    @Test
    fun connectsAuthenticatesParsesEventsAndPongs(): Unit = runBlocking {
        val pong = CompletableDeferred<Unit>()
        val listener = object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                serverSocket.set(webSocket)
                webSocket.send("0{\"sid\":\"engine-1\",\"pingInterval\":25000}")
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                when {
                    text.startsWith("40") -> {
                        assertTrue(text.contains("\"token\":\"token-1\""))
                        webSocket.send("40{\"sid\":\"socket-1\"}")
                    }
                    text == "3" -> pong.complete(Unit)
                }
            }
        }
        server = MockWebServer()
        server.enqueue(MockResponse().withWebSocketUpgrade(listener))
        server.start()

        val client = OkHttpSocketIOClient(server.url("/").toString(), "token-1")
        client.connect()
        assertEquals("socket-1", client.sessionId)

        val request = server.takeRequest()
        assertTrue(request.path!!.startsWith("/ws/socket.io/"))
        assertTrue(request.path!!.contains("EIO=4"))
        assertTrue(request.path!!.contains("transport=websocket"))

        serverSocket.get()!!.send(
            """42["events",{"chat_id":"chat-1","data":{"type":"status"}}]""",
        )
        val event = withTimeout(5_000) {
            client.events.first { it is SocketIOEvent.Event }
        } as SocketIOEvent.Event
        assertEquals("events", event.name)
        assertTrue(event.payload.toString().contains("chat-1"))

        serverSocket.get()!!.send("2")
        withTimeout(5_000) { pong.await() }

        client.close()
        serverSocket.get()?.close(1000, null)
        Unit
    }
}
