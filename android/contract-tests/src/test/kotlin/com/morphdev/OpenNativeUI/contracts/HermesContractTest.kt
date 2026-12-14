package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.backends.hermes.HermesChatBackend
import com.morphdev.OpenNativeUI.core.backends.hermes.HermesClient
import com.morphdev.OpenNativeUI.core.backends.hermes.HermesRunEvent
import com.morphdev.OpenNativeUI.core.backends.hermes.HermesRunRequest
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatStreamEvent
import com.sun.net.httpserver.HttpExchange
import com.sun.net.httpserver.HttpServer
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.net.InetSocketAddress

class HermesContractTest {
    private lateinit var server: HttpServer
    private var runBody: String? = null
    private var stopCount = 0

    @Before
    fun setUp() {
        server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/") { exchange -> route(exchange) }
        server.start()
    }

    @After
    fun tearDown() {
        server.stop(0)
    }

    private val baseUrl: String get() = "http://127.0.0.1:${server.address.port}"

    @Test
    fun probeModelsAndCapabilities() = runBlocking {
        val client = HermesClient(baseUrl = baseUrl, token = "hermes-token")
        assertEquals(true, client.probe().reachable)
        assertTrue(client.probe().authenticated)
        assertEquals(listOf("hermes-agent"), client.listModels().map { it.id })
        val caps = client.capabilities()
        assertTrue(caps.attachments)
        assertTrue(caps.runApproval)
        assertTrue(caps.jobs)
        assertTrue(caps.runs)
    }

    @Test
    fun createRunStreamsAndStops() = runBlocking {
        val client = HermesClient(
            baseUrl = "$baseUrl/v1",
            token = "hermes-token",
            recoveryAttempts = 2,
            recoveryDelayMillis = 1,
        )
        val runId = client.createRun(HermesRunRequest(input = "Hello", sessionId = "s1"))
        assertEquals("run-1", runId)
        assertTrue(runBody!!.contains("\"input\":\"Hello\""))
        assertTrue(runBody!!.contains("\"session_id\":\"s1\""))

        val events = client.streamRun(runId).toList()
        assertEquals(
            listOf(
                HermesRunEvent.Started,
                HermesRunEvent.Text("Hello"),
                HermesRunEvent.Reasoning("Think"),
                HermesRunEvent.Completed,
            ),
            events,
        )
        client.stopRun(runId)
        assertEquals(1, stopCount)
    }

    @Test
    fun sseEofRecoversFromRunStatus() = runBlocking {
        val client = HermesClient(
            baseUrl = baseUrl,
            token = "hermes-token",
            recoveryAttempts = 2,
            recoveryDelayMillis = 1,
        )
        val events = client.streamRun("run-2").toList()
        assertEquals(
            listOf(HermesRunEvent.Text("Part"), HermesRunEvent.Completed),
            events,
        )
    }

    @Test
    fun sessionLifecycleAndHistory() = runBlocking {
        val client = HermesClient(baseUrl = baseUrl, token = "hermes-token")
        val sessions = client.listSessions()
        assertEquals(listOf("s1"), sessions.map { it.id })
        assertEquals("One", sessions.first().title)
        val created = client.createSession("Two")
        assertEquals("s2", created.id)
        val history = client.history("s1")
        assertTrue(history.toString().contains("Hello"))
        client.renameSession("s1", "Renamed")
        client.deleteSession("s1")
    }

    @Test
    fun chatBackendProjectsTextAndCompletion() = runBlocking {
        val backend = HermesChatBackend(
            HermesClient(baseUrl = baseUrl, token = "hermes-token"),
        )
        val events = backend.streamChat(
            "hermes-agent",
            listOf(ChatMessage(role = "user", content = "Hi")),
        ).toList()
        assertEquals(
            listOf(
                ChatStreamEvent.Text("Hello"),
                ChatStreamEvent.Reasoning("Think"),
                ChatStreamEvent.Done,
            ),
            events,
        )
    }

    private fun route(exchange: HttpExchange) {
        val path = exchange.requestURI.path
        when {
            path == "/health" -> respond(exchange, """{"status":"ok"}""")
            path == "/v1/models" || path == "/api/v1/models" ->
                respond(exchange, """{"data":[{"id":"hermes-agent","name":"Hermes"}]}""")
            path == "/v1/capabilities" -> respond(
                exchange,
                """{"features":{"responses_streaming":true,"run_approval":true},"jobs":true}""",
            )
            path == "/v1/runs" && exchange.requestMethod == "POST" -> {
                runBody = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
                respond(exchange, """{"run_id":"run-1"}""")
            }
            path == "/v1/runs/run-1/events" -> sse(
                exchange,
                """
                data: {"type":"run.started"}

                data: {"type":"response.output_text.delta","delta":"Hello"}

                data: {"type":"response.reasoning_text.delta","delta":"Think"}

                data: {"type":"run.completed"}

                """.trimIndent(),
            )
            path == "/v1/runs/run-2/events" ->
                sse(exchange, """data: {"type":"response.output_text.delta","delta":"Part"}""")
            path == "/v1/runs/run-2" -> respond(exchange, """{"status":"completed"}""")
            path == "/v1/runs/run-1/stop" -> {
                stopCount += 1
                respond(exchange, """{"status":true}""")
            }
            path == "/api/sessions" && exchange.requestMethod == "POST" ->
                respond(exchange, """{"id":"s2","title":"Two"}""")
            path == "/api/sessions" -> respond(
                exchange,
                """{"sessions":[{"id":"s1","title":"One","updated_at":5}]}""",
            )
            path == "/api/sessions/s1/messages" -> respond(
                exchange,
                """{"messages":[{"role":"user","content":"Hello"}]}""",
            )
            path == "/api/sessions/s1" -> respond(exchange, """{"id":"s1"}""")
            path == "/api/sessions/s1/fork" -> respond(exchange, """{"id":"s3"}""")
            else -> {
                exchange.sendResponseHeaders(404, -1)
                exchange.close()
            }
        }
    }

    private fun respond(exchange: HttpExchange, json: String) {
        exchange.responseHeaders.add("Content-Type", "application/json")
        exchange.sendResponseHeaders(200, json.length.toLong())
        exchange.responseBody.write(json.toByteArray())
        exchange.close()
    }

    private fun sse(exchange: HttpExchange, body: String) {
        exchange.responseHeaders.add("Content-Type", "text/event-stream")
        exchange.sendResponseHeaders(200, 0)
        exchange.responseBody.write(body.toByteArray())
        exchange.close()
    }
}
