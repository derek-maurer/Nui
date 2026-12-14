package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.backends.openwebui.OpenWebUIClient
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** The composer tool selection must ride on the completion body as `tool_ids`. */
class OpenWebUIToolPayloadContractTest {
    private lateinit var server: MockWebServer

    @Before
    fun setUp() {
        server = MockWebServer()
        server.start()
    }

    @After
    fun tearDown() {
        runCatching { server.shutdown() }
    }

    @Test
    fun completionCarriesToolIdsAndWebSearch() {
        server.enqueue(
            MockResponse().setBody(
                """data: {"choices":[{"delta":{"content":"hi"},"finish_reason":"stop"}]}""" +
                    "\n\n",
            ),
        )
        val client = OpenWebUIClient(
            baseUrl = server.url("/").toString(),
            token = "token",
        )

        runBlocking {
            client.streamChat(
                model = "mock-model",
                messages = listOf(ChatMessage(role = "user", content = "Hello")),
                webSearch = true,
                toolIds = listOf("web_search", "server:mcp:files"),
            ).toList()
        }

        val body = server.takeRequest().body.readUtf8()
        assertTrue(body.contains("\"web_search\":true"))
        assertTrue(
            body.contains("\"tool_ids\":[\"web_search\",\"server:mcp:files\"]"),
        )
    }
}
