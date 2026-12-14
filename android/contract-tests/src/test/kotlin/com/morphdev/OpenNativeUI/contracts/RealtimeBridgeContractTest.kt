package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.realtime.RealtimeBridge
import com.morphdev.OpenNativeUI.core.realtime.RealtimeContextBuilder
import com.morphdev.OpenNativeUI.core.realtime.RealtimeEvent
import com.morphdev.OpenNativeUI.core.realtime.RealtimeTruncate
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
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
import org.junit.Before
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicReference

class RealtimeBridgeContractTest {
    private lateinit var server: MockWebServer
    private val serverSocket = AtomicReference<WebSocket?>()
    private val clientFrames = CopyOnWriteArrayList<String>()

    @Before
    fun setUp() {
        server = MockWebServer()
        server.start()
    }

    @After
    fun tearDown() {
        serverSocket.get()?.close(1000, null)
        runCatching { server.shutdown() }
    }

    @Test
    fun authReadyAudioContextRespondTruncateAndEvents() = runBlocking {
        val listener = object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                serverSocket.set(webSocket)
                webSocket.send(
                    """{"type":"bridge.ready","sample_rate":24000,"model":"m","voice":"v"}""",
                )
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                clientFrames.add(text)
            }
        }
        server.enqueue(MockResponse().withWebSocketUpgrade(listener))
        val bridge = RealtimeBridge(
            baseUrl = server.url("/").toString(),
            token = "token-1",
            chatId = "chat-1",
            modelId = "model-1",
            httpClient = okhttp3.OkHttpClient(),
        )
        val ready = bridge.connect()
        assertEquals(24_000, ready.sampleRate)
        assertEquals("m", ready.model)

        val handshake = server.takeRequest()
        assertEquals("/api/v1/audio/realtime", handshake.path)
        assertTrue(!handshake.path!!.contains("token="))
        withTimeout(2_000) {
            while (clientFrames.isEmpty()) delay(5)
        }
        val auth = clientFrames.first()
        assertTrue(auth.contains("\"type\":\"auth\""))
        assertTrue(auth.contains("\"token\":\"token-1\""))
        assertTrue(auth.contains("\"chat_id\":\"chat-1\""))
        assertTrue(auth.contains("\"model_id\":\"model-1\""))

        bridge.appendPcm(ByteArray(RealtimeBridge.FRAME_BYTES))
        bridge.sendContext(
            listOf(
                ChatMessage(role = "user", content = "Hello"),
                ChatMessage(role = "assistant", content = "Hi"),
            ),
        )
        bridge.respond("item-1")
        bridge.truncate(
            itemId = "item-1",
            contentIndex = 0,
            renderedSamples = 48_000,
            outputLatencyMs = 35,
        )
        withTimeout(2_000) {
            while (clientFrames.size < 5) delay(5)
        }
        assertTrue(clientFrames.any { it.contains("input_audio_buffer.append") })
        assertTrue(clientFrames.any {
            it.contains("bridge.context") && it.contains("\"content\":\"Hello\"")
        })
        assertTrue(clientFrames.any {
            it.contains("bridge.respond") && it.contains("\"item_id\":\"item-1\"")
        })
        assertTrue(clientFrames.any {
            it.contains("conversation.item.truncate") && it.contains("\"audio_end_ms\":1965")
        })

        val events = CopyOnWriteArrayList<RealtimeEvent>()
        val collector = launch {
            bridge.events.collect { events.add(it) }
        }
        val socket = serverSocket.get()!!
        socket.send(
            """{"type":"response.output_audio_transcript.delta","item_id":"i1","delta":"Hel"}""",
        )
        socket.send(
            """{"type":"response.output_audio_transcript.done","item_id":"i1","transcript":"Hello"}""",
        )
        socket.send("""{"type":"bridge.status","status":"approval","approval_id":"a1"}""")
        socket.send("""{"type":"bridge.status","status":"approval","approval_id":"a1"}""")
        socket.send(
            """{"type":"bridge.result","call_id":"c1","status":"completed","answer":"${"x".repeat(100_001)}"}""",
        )
        socket.send(
            """{"type":"generate_chat_completion","call_id":"c2","item_id":"i2","arguments":{"request":"Again"}}""",
        )
        socket.send(
            """{"type":"generate_chat_completion","call_id":"c2","item_id":"i2","arguments":{"request":"Again"}}""",
        )
        withTimeout(3_000) {
            while (events.size < 6) delay(5)
        }
        assertTrue(events.any { it is RealtimeEvent.TranscriptDelta })
        assertTrue(events.any { it is RealtimeEvent.TranscriptDone })
        assertEquals(1, events.count { it is RealtimeEvent.Approval })
        val result = events.filterIsInstance<RealtimeEvent.DelegatedResult>().single()
        assertEquals(
            "The complete answer is ready in chat. It is too long to read in this call.",
            result.answer,
        )
        assertEquals(1, events.count { it is RealtimeEvent.ChatCompletion })
        collector.cancel()
        bridge.close()
    }

    @Test
    fun delegatedChatCompletionParsesArgumentsAndMetadata() = runBlocking {
        val listener = object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                serverSocket.set(webSocket)
                webSocket.send("""{"type":"bridge.ready","sample_rate":24000}""")
            }
        }
        server.enqueue(MockResponse().withWebSocketUpgrade(listener))
        val bridge = RealtimeBridge(
            baseUrl = server.url("/").toString(),
            token = "token-1",
        )
        bridge.connect()
        val events = CopyOnWriteArrayList<RealtimeEvent>()
        val collector = launch { bridge.events.collect { events.add(it) } }
        val socket = serverSocket.get()!!
        socket.send(
            """{"type":"generate_chat_completion","call_id":"c1","item_id":"i1","arguments":{"request":"Plan a trip","input_item_id":"u1"}}""",
        )
        socket.send(
            """{"type":"generate_chat_completion","call_id":"c2","item_id":"i2","arguments":"{\"request\":\"Second\"}","response":{"metadata":{"input_item_id":"u2"}}}""",
        )
        withTimeout(3_000) {
            while (events.count { it is RealtimeEvent.ChatCompletion } < 2) delay(5)
        }
        val first = events.filterIsInstance<RealtimeEvent.ChatCompletion>()[0]
        assertEquals("c1", first.callId)
        assertEquals("i1", first.itemId)
        assertEquals("Plan a trip", first.request)
        assertEquals("u1", first.inputItemId)
        val second = events.filterIsInstance<RealtimeEvent.ChatCompletion>()[1]
        assertEquals("Second", second.request)
        assertEquals("u2", second.inputItemId)

        socket.send(
            """{"type":"generate_chat_completion","call_id":"c3","item_id":"i3","arguments":{"request":""}}""",
        )
        withTimeout(3_000) {
            while (events.none { it is RealtimeEvent.Error }) delay(5)
        }
        assertTrue(
            events.filterIsInstance<RealtimeEvent.Error>()
                .any { it.message.contains("without a request") },
        )
        collector.cancel()
        bridge.close()
    }

    @Test
    fun wrongSampleRateIsFatal() = runBlocking {
        val listener = object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                serverSocket.set(webSocket)
                webSocket.send("""{"type":"bridge.ready","sample_rate":44100}""")
            }
        }
        server.enqueue(MockResponse().withWebSocketUpgrade(listener))
        val bridge = RealtimeBridge(
            baseUrl = server.url("/").toString(),
            token = "token-1",
        )
        try {
            bridge.connect()
            throw AssertionError("Expected a fatal sample-rate failure.")
        } catch (_: Exception) {
            // expected
        }
        bridge.close()
    }

    @Test
    fun contextLimitAndTruncateMath() {
        val messages = (0 until 150).map { index ->
            ChatMessage(
                role = if (index % 2 == 0) "user" else "assistant",
                content = "message-$index",
            )
        }
        val context = RealtimeContextBuilder.build(messages)
        assertEquals(100, context.size)
        assertEquals("message-50", context.first().content)
        assertEquals("message-149", context.last().content)

        assertEquals(1_965L, RealtimeTruncate.audioEndMs(48_000, 35))
        assertEquals(2_000L, RealtimeTruncate.audioEndMs(48_000, 0))
        assertEquals(0L, RealtimeTruncate.audioEndMs(0, 35))
        assertEquals(0L, RealtimeTruncate.audioEndMs(1_000, 5_000))
    }
}
