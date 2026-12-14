package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.backends.openwebui.OpenWebUIClient
import com.morphdev.OpenNativeUI.core.backends.openwebui.loadChat
import com.morphdev.OpenNativeUI.core.backends.openwebui.saveChat
import com.morphdev.OpenNativeUI.core.realtime.VoiceMetadata
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList

class VoiceMetadataContractTest {
    private lateinit var server: MockWebServer
    private val bodies = CopyOnWriteArrayList<String>()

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
    fun userAndAssistantVoiceMetadataHaveContractFields() {
        val user = VoiceMetadata.merge(
            null,
            VoiceMetadata.user(callId = "call-1", inputItemId = "input-1", model = "model-1"),
        )
        val voice = VoiceMetadata.voiceObject(user)!!
        assertEquals("call-1", voice["call_id"]?.jsonPrimitive?.contentOrNull)
        assertEquals("input-1", voice["input_item_id"]?.jsonPrimitive?.contentOrNull)
        assertEquals("model-1", voice["model"]?.jsonPrimitive?.contentOrNull)
        assertEquals("true", voice["voice"]?.jsonPrimitive?.contentOrNull)
        assertNull(VoiceMetadata.callId(null))

        val assistant = VoiceMetadata.merge(
            null,
            VoiceMetadata.assistant(
                callId = "call-1",
                inputItemId = "input-1",
                model = "model-1",
                status = "completed",
                superseded = true,
            ),
        )
        val assistantVoice = VoiceMetadata.voiceObject(assistant)!!
        assertEquals(
            "generate_chat_completion",
            assistantVoice["function"]?.jsonPrimitive?.contentOrNull,
        )
        assertEquals("completed", assistantVoice["task"]?.jsonPrimitive?.contentOrNull)
        assertTrue(VoiceMetadata.isSuperseded(assistant))
    }

    @Test
    fun speechMergeKeepsEarlierItemsAndUnknownMetadata() {
        val base = buildJsonObject {
            put("custom", buildJsonObject { put("keep", JsonPrimitive(1)) })
            put(
                "voice",
                buildJsonObject {
                    put("call_id", JsonPrimitive("call-1"))
                    put("unknown", JsonPrimitive("kept"))
                },
            )
        }
        val first = VoiceMetadata.withSpeech(base, "item-1", "Hello")
        val second = VoiceMetadata.withSpeech(first, "item-2", " there")
        assertEquals(listOf("item-1", "item-2"), VoiceMetadata.speechItemIds(second).sorted())
        assertEquals("Hello", VoiceMetadata.speechText(second, "item-1"))
        assertEquals(" there", VoiceMetadata.speechText(second, "item-2"))
        assertEquals("call-1", VoiceMetadata.callId(second))
        assertEquals(
            "kept",
            VoiceMetadata.voiceObject(second)!!["unknown"]?.jsonPrimitive?.contentOrNull,
        )
        assertEquals(
            "1",
            second["custom"]?.jsonObject?.get("keep")?.jsonPrimitive?.contentOrNull,
        )
    }

    @Test
    fun saveChatWritesMetaAndLoadChatPreservesIt() = runBlocking {
        server.dispatcher = object : okhttp3.mockwebserver.Dispatcher() {
            override fun dispatch(request: okhttp3.mockwebserver.RecordedRequest): MockResponse {
                bodies.add(request.body.readUtf8())
                return if (request.method == "POST") {
                    MockResponse().setBody("""{"id":"chat-1"}""")
                } else {
                    MockResponse().setBody(
                        """
                        {
                          "id": "chat-1",
                          "title": "Voice",
                          "messages": [
                            {
                              "id": "m1",
                              "role": "user",
                              "content": "Hello",
                              "meta": {
                                "custom": {"keep": true},
                                "voice": {
                                  "call_id": "call-1",
                                  "input_item_id": "input-1",
                                  "model": "model-1",
                                  "voice": true
                                }
                              }
                            }
                          ]
                        }
                        """.trimIndent(),
                    )
                }
            }
        }
        val client = OpenWebUIClient(
            baseUrl = server.url("/").toString(),
            token = "token-1",
        )
        val meta = VoiceMetadata.merge(
            buildJsonObject { put("custom", buildJsonObject { put("keep", JsonPrimitive(true)) }) },
            VoiceMetadata.user("call-1", "input-1", "model-1"),
        )
        client.saveChat(
            conversationId = null,
            title = "Voice",
            model = "model-1",
            messages = listOf(
                ChatMessage(role = "user", content = "Hello", meta = meta),
            ),
        )
        val saved = bodies.last()
        assertTrue(saved.contains("\"meta\""))
        assertTrue(saved.contains("\"call_id\":\"call-1\""))
        assertTrue(saved.contains("\"input_item_id\":\"input-1\""))
        assertTrue(saved.contains("\"custom\""))

        val loaded = client.loadChat("chat-1")
        val loadedMeta = loaded.messages.single().meta
        assertEquals("call-1", VoiceMetadata.callId(loadedMeta))
        assertTrue(loadedMeta?.get("custom") is JsonObject)
        assertEquals(
            "true",
            (loadedMeta?.get("custom") as JsonObject)["keep"]?.jsonPrimitive?.contentOrNull,
        )
    }

    @Test
    fun saveChatOmitsMetaWhenMessageHasNone() = runBlocking {
        server.dispatcher = object : okhttp3.mockwebserver.Dispatcher() {
            override fun dispatch(request: okhttp3.mockwebserver.RecordedRequest): MockResponse {
                bodies.add(request.body.readUtf8())
                return MockResponse().setBody("""{"id":"chat-1"}""")
            }
        }
        val client = OpenWebUIClient(
            baseUrl = server.url("/").toString(),
            token = "token-1",
        )
        client.saveChat(
            conversationId = "chat-1",
            title = "Plain",
            model = "model-1",
            messages = listOf(ChatMessage(role = "user", content = "Hello")),
        )
        assertTrue(!bodies.last().contains("\"meta\""))
        assertNull(VoiceMetadata.voiceObject(null))
    }
}
