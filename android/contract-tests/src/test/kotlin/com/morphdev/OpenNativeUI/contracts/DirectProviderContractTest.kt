package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.NuiError
import com.morphdev.OpenNativeUI.core.backends.direct.DirectProviderKind
import com.morphdev.OpenNativeUI.core.backends.direct.OllamaClient
import com.morphdev.OpenNativeUI.core.backends.direct.OpenAICompatibleClient
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatStreamEvent
import com.sun.net.httpserver.HttpExchange
import com.sun.net.httpserver.HttpServer
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.net.InetSocketAddress
import java.util.concurrent.CopyOnWriteArrayList

class DirectProviderContractTest {
    private lateinit var server: HttpServer
    private val seenPaths = CopyOnWriteArrayList<String>()
    private val seenAuth = CopyOnWriteArrayList<String?>()
    private val seenBodies = java.util.concurrent.ConcurrentHashMap<String, String>()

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
    fun openAICompatibleModelsAndSSE() = runBlocking {
        val client = OpenAICompatibleClient(
            baseUrl = "$baseUrl/v1",
            kind = DirectProviderKind.OPEN_AI,
            token = "secret",
            authMode = "api-key-header",
        )
        val models = client.listModels()
        assertEquals(listOf("gpt-test"), models.map { it.id })
        assertEquals("secret", seenApiKey)

        val events = client.streamChat(
            "gpt-test",
            listOf(ChatMessage(role = "user", content = "Hi")),
        ).toList()
        assertEquals(
            listOf(
                ChatStreamEvent.Reasoning("Think"),
                ChatStreamEvent.Text("Hel"),
                ChatStreamEvent.Text("lo"),
                ChatStreamEvent.Done,
            ),
            events,
        )
        assertTrue(seenPaths.contains("/v1/chat/completions"))
    }

    @Test
    fun openAIInlineImageDataUrl() = runBlocking {
        val client = OpenAICompatibleClient(
            baseUrl = "$baseUrl/v1",
            kind = DirectProviderKind.OPEN_AI,
            token = "secret",
            authMode = "api-key-header",
        )
        client.streamChat(
            "gpt-test",
            listOf(
                ChatMessage(
                    role = "user",
                    content = "What is this?",
                    imageDataUrls = listOf("data:image/png;base64,AAAA"),
                ),
            ),
        ).toList()
        val body = seenBodies["/v1/chat/completions"].orEmpty()
        assertTrue(body.contains("\"type\":\"image_url\""))
        assertTrue(body.contains("data:image/png;base64,AAAA"))
    }

    @Test
    fun ollamaInlineImageDataUrl() = runBlocking {
        val client = OllamaClient(baseUrl = baseUrl)
        client.streamChat(
            "llama-test:latest",
            listOf(
                ChatMessage(
                    role = "user",
                    content = "What is this?",
                    imageDataUrls = listOf("data:image/png;base64,AAAA"),
                ),
            ),
        ).toList()
        val body = seenBodies["/api/chat"].orEmpty()
        assertTrue(body.contains("\"images\":["))
        assertTrue(body.contains("AAAA"))
        assertFalse(body.contains("data:image/png"))
    }

    @Test
    fun openRouterUsesUserModelEndpoint() = runBlocking {
        val client = OpenAICompatibleClient(
            baseUrl = "$baseUrl/api/v1",
            kind = DirectProviderKind.OPEN_ROUTER,
            token = "router-key",
        )
        val models = client.listModels()
        assertEquals(listOf("router-model"), models.map { it.id })
        assertTrue(seenPaths.contains("/api/v1/models/user"))
        assertEquals("Bearer router-key", seenBearer)
    }

    @Test
    fun ollamaTagsAndNDJSON() = runBlocking {
        val client = OllamaClient(baseUrl = "$baseUrl/api")
        val models = client.listModels()
        assertEquals(listOf("llama-test:latest"), models.map { it.id })

        val events = client.streamChat(
            "llama-test:latest",
            listOf(ChatMessage(role = "user", content = "Hi")),
        ).toList()
        assertEquals(
            listOf(
                ChatStreamEvent.Reasoning("Plan"),
                ChatStreamEvent.Text(" Hel"),
                ChatStreamEvent.Text("lo"),
                ChatStreamEvent.Done,
            ),
            events,
        )
        assertTrue(seenPaths.contains("/api/chat"))
    }

    @Test
    fun unauthorizedDirectProviderMapsToAuthenticationError() = runBlocking {
        val client = OpenAICompatibleClient(
            baseUrl = "$baseUrl/v1",
            kind = DirectProviderKind.OPEN_AI,
            token = "bad",
        )
        try {
            client.listModels()
            throw AssertionError("Expected an authentication error.")
        } catch (_: NuiError.Unauthenticated) {
            // expected
        }
    }

    private var seenApiKey: String? = null
    private var seenBearer: String? = null

    private fun route(exchange: HttpExchange) {
        val path = exchange.requestURI.path
        seenPaths.add(path)
        if (path == "/v1/chat/completions" || path == "/api/chat" || path == "/register") {
            seenBodies[path] = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
        }
        seenAuth.add(exchange.requestHeaders.getFirst("Authorization"))
        exchange.requestHeaders.getFirst("api-key")?.let { seenApiKey = it }
        exchange.requestHeaders.getFirst("Authorization")?.let { seenBearer = it }

        when (path) {
            "/v1/models" -> {
                if (exchange.requestHeaders.getFirst("api-key") != "secret") {
                    exchange.sendResponseHeaders(401, -1)
                    exchange.close()
                    return
                }
                respond(
                    exchange,
                    """{"data":[{"id":"gpt-test","name":"GPT","owned_by":"openai"},{"id":"batch:batch"}]}""",
                )
            }

            "/v1/chat/completions" -> {
                exchange.responseHeaders.add("Content-Type", "text/event-stream")
                exchange.sendResponseHeaders(200, 0)
                exchange.responseBody.write(
                    """
                    data: {"choices":[{"delta":{"reasoning_content":"Think"}}]}

                    data: {"choices":[{"delta":{"content":"Hel"}}]}

                    data: {"choices":[{"delta":{"content":"lo"}}]}

                    data: {"choices":[{"delta":{},"finish_reason":"stop"}]}

                    """.trimIndent().toByteArray(),
                )
                exchange.close()
            }

            "/api/v1/models/user" -> {
                if (exchange.requestHeaders.getFirst("Authorization") != "Bearer router-key") {
                    exchange.sendResponseHeaders(401, -1)
                    exchange.close()
                    return
                }
                respond(exchange, """{"data":[{"id":"router-model","name":"Router"}]}""")
            }

            "/api/tags" -> respond(
                exchange,
                """{"models":[{"name":"llama-test:latest","model":"llama-test:latest"}]}""",
            )

            "/api/chat" -> {
                exchange.responseHeaders.add("Content-Type", "application/x-ndjson")
                exchange.sendResponseHeaders(200, 0)
                exchange.responseBody.write(
                    """
                    {"message":{"thinking":"Plan"},"done":false}
                    {"message":{"content":" Hel"},"done":false}
                    {"message":{"content":"lo"},"done":false}
                    {"message":{"content":""},"done":true}

                    """.trimIndent().toByteArray(),
                )
                exchange.close()
            }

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
}
