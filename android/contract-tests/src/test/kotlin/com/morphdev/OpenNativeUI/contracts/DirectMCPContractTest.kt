package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.backends.DirectToolCall
import com.morphdev.OpenNativeUI.core.backends.DirectToolDefinition
import com.morphdev.OpenNativeUI.core.backends.DirectToolMessage
import com.morphdev.OpenNativeUI.core.backends.ToolRoundEvent
import com.morphdev.OpenNativeUI.core.backends.ToolRoundProvider
import com.morphdev.OpenNativeUI.core.backends.direct.DirectProviderKind
import com.morphdev.OpenNativeUI.core.backends.direct.OllamaClient
import com.morphdev.OpenNativeUI.core.backends.direct.OllamaToolRoundProvider
import com.morphdev.OpenNativeUI.core.backends.direct.OpenAICompatibleClient
import com.morphdev.OpenNativeUI.core.backends.direct.OpenAIToolRoundProvider
import com.morphdev.OpenNativeUI.core.backends.mcp.DirectMCPClient
import com.morphdev.OpenNativeUI.core.backends.mcp.DirectMCPToolLoop
import com.morphdev.OpenNativeUI.core.backends.mcp.MCPLoopEvent
import com.morphdev.OpenNativeUI.core.backends.mcp.MCPServerDefinition
import com.sun.net.httpserver.HttpExchange
import com.sun.net.httpserver.HttpServer
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.net.InetSocketAddress
import java.util.concurrent.CopyOnWriteArrayList

class DirectMCPContractTest {
    private lateinit var server: HttpServer
    private var sessionHeader: String? = null
    private var mcpCallBody: String? = null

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
    fun mcpInitializeListAndCall() = runBlocking {
        val client = DirectMCPClient(
            MCPServerDefinition(
                id = "m1",
                name = "Files",
                url = "$baseUrl/mcp",
                bearerToken = "mcp-key",
            ),
        )
        assertEquals("2025-03-26", client.initialize())
        assertEquals("mcp-session", client.sessionIdentifier)
        val tools = client.listTools()
        assertEquals(listOf("read"), tools.map { it.name })

        val result = client.callTool(
            "read",
            JsonObject(mapOf("path" to JsonPrimitive("/a"))),
        )
        assertTrue(result.content.toString().contains("file contents"))
        assertEquals("mcp-session", sessionHeader)
        assertTrue(mcpCallBody!!.contains("\"name\":\"read\""))
    }

    @Test
    fun boundedToolLoopExecutesConsentedCallsAndContinues() = runBlocking {
        val provider = DynamicToolProvider()
        val loop = DirectMCPToolLoop(
            listOf(
                MCPServerDefinition(
                    id = "m1",
                    name = "Files",
                    url = "$baseUrl/mcp",
                ),
            ),
        )
        val events = loop.run(
            provider = provider,
            model = "gpt",
            messages = listOf(DirectToolMessage("user", "Read it")),
            consent = { true },
        ).toList()

        assertTrue(events.any { it is MCPLoopEvent.ToolStarted })
        assertTrue(events.any { event ->
            event is MCPLoopEvent.ToolCompleted && event.output.contains("file contents")
        })
        assertEquals(MCPLoopEvent.Completed, events.last())
        assertEquals(2, provider.rounds)
        val toolMessage = provider.seenMessages.last().last { it.role == "tool" }
        assertTrue(toolMessage.content.contains("file contents"))
    }

    @Test
    fun deniedToolReturnsErrorAndContinues() = runBlocking {
        val provider = DynamicToolProvider()
        val loop = DirectMCPToolLoop(
            listOf(
                MCPServerDefinition(
                    id = "m1",
                    name = "Files",
                    url = "$baseUrl/mcp",
                ),
            ),
        )
        val events = loop.run(
            provider = provider,
            model = "gpt",
            messages = listOf(DirectToolMessage("user", "Read it")),
            consent = { false },
        ).toList()
        assertTrue(events.any { it is MCPLoopEvent.ToolFailed })
        val toolMessage = provider.seenMessages.last().last { it.role == "tool" }
        assertTrue(toolMessage.content.contains("The user declined this tool call."))
    }

    @Test
    fun openAIToolRoundParsesCalls() = runBlocking {
        val provider = OpenAIToolRoundProvider(
            OpenAICompatibleClient(
                baseUrl = "$baseUrl/v1",
                kind = DirectProviderKind.OPEN_AI,
                token = "k",
            ),
        )
        val events = provider.streamToolRound(
            "gpt",
            listOf(DirectToolMessage("user", "Read")),
            listOf(DirectToolDefinition("read", "Read")),
        ).toList()
        val calls = (events.last() as ToolRoundEvent.ToolCalls).calls
        assertEquals("call-1", calls.single().id)
        assertEquals("read", calls.single().name)
        assertEquals("/a", (calls.single().arguments as? JsonObject)?.get("path")?.jsonPrimitive?.contentOrNull)
    }

    @Test
    fun ollamaToolRoundParsesCalls() = runBlocking {
        val provider = OllamaToolRoundProvider(
            OllamaClient(baseUrl = baseUrl),
        )
        val events = provider.streamToolRound(
            "llama",
            listOf(DirectToolMessage("user", "Read")),
            listOf(DirectToolDefinition("read", "Read")),
        ).toList()
        val calls = (events.first { it is ToolRoundEvent.ToolCalls } as ToolRoundEvent.ToolCalls).calls
        assertEquals("read", calls.single().name)
        assertEquals("/b", (calls.single().arguments as? JsonObject)?.get("path")?.jsonPrimitive?.contentOrNull)
    }

    private class DynamicToolProvider : ToolRoundProvider {
        var rounds = 0
        val seenMessages = CopyOnWriteArrayList<List<DirectToolMessage>>()

        override fun streamToolRound(
            model: String,
            messages: List<DirectToolMessage>,
            tools: List<DirectToolDefinition>,
        ): Flow<ToolRoundEvent> = flow {
            seenMessages.add(messages)
            if (rounds == 0) {
                emit(
                    ToolRoundEvent.ToolCalls(
                        listOf(
                            DirectToolCall(
                                id = "c1",
                                name = tools.first().name,
                                arguments = JsonObject(
                                    mapOf("path" to JsonPrimitive("/a")),
                                ),
                            ),
                        ),
                    ),
                )
            } else {
                emit(ToolRoundEvent.Completed)
            }
            rounds += 1
        }
    }

    private fun route(exchange: HttpExchange) {
        val path = exchange.requestURI.path
        exchange.responseHeaders.add("Access-Control-Allow-Origin", "*")
        when (path) {
            "/mcp" -> {
                val body = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
                val root = Json.parseToJsonElement(body).jsonObject
                val method = root["method"]?.jsonPrimitive?.contentOrNull
                if (method == "notifications/initialized") {
                    exchange.sendResponseHeaders(202, -1)
                    exchange.close()
                    return
                }
                val id = root["id"]?.jsonPrimitive?.contentOrNull ?: "0"
                var result = "{}"
                when (method) {
                    "initialize" -> {
                        sessionHeader = exchange.requestHeaders.getFirst("Mcp-Session-Id")
                        exchange.responseHeaders.add("Mcp-Session-Id", "mcp-session")
                        result = """{"protocolVersion":"2025-03-26"}"""
                    }
                    "tools/list" -> {
                        sessionHeader = exchange.requestHeaders.getFirst("Mcp-Session-Id")
                        result = """{"tools":[{"name":"read","inputSchema":{"type":"object"}}]}"""
                    }
                    "tools/call" -> {
                        sessionHeader = exchange.requestHeaders.getFirst("Mcp-Session-Id")
                        mcpCallBody = body
                        result = """{"content":[{"type":"text","text":"file contents"}],"isError":false}"""
                    }
                }
                val json = """{"jsonrpc":"2.0","id":"$id","result":$result}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                exchange.responseBody.write(json.toByteArray())
                exchange.close()
            }

            "/v1/chat/completions" -> {
                exchange.responseHeaders.add("Content-Type", "text/event-stream")
                exchange.sendResponseHeaders(200, 0)
                exchange.responseBody.write(
                    """
                    data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call-1","function":{"name":"read","arguments":"{\"path\":"}}]}}]}

                    data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\"/a\"}"}}]}}]}

                    data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}

                    """.trimIndent().toByteArray(),
                )
                exchange.close()
            }

            "/api/chat" -> {
                exchange.responseHeaders.add("Content-Type", "application/x-ndjson")
                exchange.sendResponseHeaders(200, 0)
                exchange.responseBody.write(
                    """
                    {"message":{"tool_calls":[{"function":{"name":"read","arguments":{"path":"/b"}}}]},"done":true}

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
}
