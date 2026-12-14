package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.backends.hermesgateway.HermesGatewayChatBackend
import com.morphdev.OpenNativeUI.core.backends.hermesgateway.HermesGatewayClient
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatStreamEvent
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList

class HermesGatewayContractTest {
    private lateinit var server: MockWebServer
    private val methods = CopyOnWriteArrayList<String>()
    private val jobBodies = CopyOnWriteArrayList<String>()
    private var ticketHeader: String? = null
    private var wsPaths = CopyOnWriteArrayList<String>()

    @Before
    fun setUp() {
        server = MockWebServer()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val path = request.path.orEmpty()
                return when {
                    path.startsWith("/api/status") -> MockResponse().setBody(
                        """{"desktop_contract":2,"auth_required":true}""",
                    ).addHeader("Content-Type", "application/json")
                    path.startsWith("/api/auth/ws-ticket") -> {
                        ticketHeader = request.getHeader("Authorization")
                        MockResponse().setBody("""{"ticket":"ticket-1"}""")
                            .addHeader("Content-Type", "application/json")
                    }
                    path.startsWith("/api/ws") -> {
                        wsPaths.add(path)
                        MockResponse().withWebSocketUpgrade(listener)
                    }
                    path.startsWith("/api/cron/jobs") && request.method == "POST" -> {
                        jobBodies.add(request.body.readUtf8())
                        MockResponse().setBody(
                            """{"id":"j-1","name":"Daily","schedule":"0 9 * * *"}""",
                        ).addHeader("Content-Type", "application/json")
                    }
                    path.startsWith("/api/cron/jobs") -> MockResponse().setBody(
                        """{"jobs":[{"id":"j-1","name":"Daily","schedule":"0 9 * * *"}]}""",
                    ).addHeader("Content-Type", "application/json")
                    path.startsWith("/api/mcp/servers") -> MockResponse().setBody(
                        """{"servers":[{"name":"files","enabled":true}]}""",
                    ).addHeader("Content-Type", "application/json")
                    path.startsWith("/api/models") -> MockResponse().setBody(
                        """{"data":[{"id":"hermes-agent","name":"Hermes"}]}""",
                    ).addHeader("Content-Type", "application/json")
                    else -> MockResponse().setResponseCode(404)
                }
            }
        }
        server.start()
    }

    @After
    fun tearDown() {
        runCatching { server.shutdown() }
    }

    private val listener = object : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            webSocket.send("""{"jsonrpc":"2.0","method":"gateway.ready","params":{}}""")
        }

        override fun onMessage(webSocket: WebSocket, text: String) {
            val root = runCatching { Json.parseToJsonElement(text).jsonObject }.getOrNull()
                ?: return
            val id = root["id"]?.jsonPrimitive?.contentOrNull ?: return
            val method = root["method"]?.jsonPrimitive?.contentOrNull ?: ""
            methods.add(method)
            if (method.startsWith("mcp.servers.")) {
                webSocket.send(
                    """{"jsonrpc":"2.0","id":"$id","error":{"code":-32601,"message":"method not found"}}""",
                )
                return
            }
            val result = when (method) {
                "session.create", "session.branch" ->
                    """{"session_id":"runtime-1"}"""
                "session.resume" ->
                    """{"session_id":"runtime-1","pending_approval":{"id":"req-1","prompt":"Run?","choices":["once","deny"]}}"""
                "profiles.list" ->
                    """{"profiles":[{"name":"bot-1","display_name":"Bot One"},{"id":"bot-2"}]}"""
                else -> "{}"
            }
            webSocket.send("""{"jsonrpc":"2.0","id":"$id","result":$result}""")
            if (method == "prompt.submit") {
                webSocket.send(
                    """{"jsonrpc":"2.0","method":"event","params":{"type":"message.delta","session_id":"runtime-1","payload":{"delta":"Hi"}}}""",
                )
                webSocket.send(
                    """{"jsonrpc":"2.0","method":"event","params":{"type":"reasoning.delta","session_id":"runtime-1","payload":{"delta":"Think"}}}""",
                )
                webSocket.send(
                    """{"jsonrpc":"2.0","method":"event","params":{"type":"message.complete","session_id":"runtime-1","payload":{"content":"!"}}}""",
                )
            }
        }
    }

    @Test
    fun ticketConnectionSessionsAndPrompt() = runBlocking {
        val client = HermesGatewayClient(
            baseUrl = server.url("/").toString(),
            token = "tok",
        )
        val status = client.connect()
        assertEquals(2, status.desktopContract)
        assertTrue(status.authRequired)
        assertEquals("Bearer tok", ticketHeader)
        assertTrue(wsPaths.first().startsWith("/api/ws?ticket=ticket-1"))

        val runtime = client.createSession(title = "One", model = "hermes-agent")
        assertEquals("runtime-1", runtime)
        client.submitPrompt(runtime, "Hello")
        client.interrupt(runtime)
        assertTrue(methods.containsAll(listOf("session.create", "prompt.submit", "session.interrupt")))
    }

    @Test
    fun jobsAndMcpFallback() = runBlocking {
        val client = HermesGatewayClient(
            baseUrl = server.url("/").toString(),
            token = "tok",
        )
        client.connect()
        val jobs = client.listJobs()
        assertEquals(listOf("j-1"), jobs.map { it.id })
        client.createJob("Daily", "Run", "0 9 * * *")
        assertTrue(jobBodies.single().contains("\"deliver\":\"local\""))

        val mcp = client.listMcp()
        assertTrue(mcp.toString().contains("files"))
        assertTrue(methods.contains("mcp.servers.list"))
    }

    @Test
    fun reconnectResumesWithoutPromptResubmission() = runBlocking {
        val client = HermesGatewayClient(
            baseUrl = server.url("/").toString(),
            token = "tok",
        )
        client.connect()
        val runtime = client.resumeSession("stored-1")
        assertEquals("runtime-1", runtime)
        client.reconnectAndResume()
        assertTrue(methods.count { it == "session.resume" } >= 2)
        assertTrue(methods.none { it == "prompt.submit" })
        client.disconnect()
    }

    @Test
    fun resumeStoresRouteAndPendingMetadata() = runBlocking {
        val client = HermesGatewayClient(
            baseUrl = server.url("/").toString(),
            token = "tok",
        )
        client.connect()
        val runtime = client.resumeSession("stored-1")
        assertEquals("runtime-1", runtime)
        assertEquals("runtime-1", client.runtimeId("stored-1"))
        assertEquals(1, client.pendingMetadata.pending.size)
        assertEquals("req-1", client.pendingMetadata.pending.first().id)

        client.respondApproval("runtime-1", "req-1", approve = true)
        assertTrue(client.pendingMetadata.pending.isEmpty())

        val restored = HermesGatewayClient(
            baseUrl = server.url("/").toString(),
            token = "tok",
        )
        restored.restoreMetadata(client.metadataJson())
        assertEquals("runtime-1", restored.runtimeId("stored-1"))
    }

    @Test
    fun botsParseProfiles() = runBlocking {
        val client = HermesGatewayClient(
            baseUrl = server.url("/").toString(),
            token = "tok",
        )
        client.connect()
        val bots = client.listBots()
        assertEquals(2, bots.size)
        assertEquals("bot-1", bots[0].name)
        assertEquals("Bot One", bots[0].displayName)
        assertEquals("bot-2", bots[1].name)
        assertEquals("bot-2", bots[1].displayName)
    }

    @Test
    fun chatBackendProjectsEvents() = runBlocking {
        val backend = HermesGatewayChatBackend(
            HermesGatewayClient(baseUrl = server.url("/").toString(), token = "tok"),
        )
        val events = backend.streamChat(
            "hermes-agent",
            listOf(ChatMessage(role = "user", content = "Hi")),
        ).toList()
        assertEquals(
            listOf(
                ChatStreamEvent.Text("Hi"),
                ChatStreamEvent.Reasoning("Think"),
                ChatStreamEvent.Text("!"),
                ChatStreamEvent.Done,
            ),
            events,
        )
    }
}
