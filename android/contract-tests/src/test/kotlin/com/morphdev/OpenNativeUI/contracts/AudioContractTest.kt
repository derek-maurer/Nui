package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.NuiError
import com.morphdev.OpenNativeUI.core.backends.openwebui.OpenWebUIClient
import com.morphdev.OpenNativeUI.core.backends.openwebui.listServerVoices
import com.morphdev.OpenNativeUI.core.backends.openwebui.synthesizeSpeech
import com.morphdev.OpenNativeUI.core.backends.openwebui.transcribeSpeech
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList

class AudioContractTest {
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
    fun voicesAcceptArrayAndObjectForms() = runBlocking {
        server.enqueue(
            MockResponse().setBody(
                """{"voices":["alloy",{"id":"verse","name":"Verse"},{"voice":"nova","label":"Nova"}]}""",
            ),
        )
        val client = OpenWebUIClient(baseUrl = server.url("/").toString(), token = "token-1")
        val voices = client.listServerVoices()
        assertEquals(3, voices.size)
        assertEquals("alloy", voices[0].id)
        assertEquals("Verse", voices[1].name)
        assertEquals("nova", voices[2].id)
        assertEquals("Nova", voices[2].name)
        server.takeRequest().let {
            assertEquals("/api/v1/audio/voices", it.path)
            assertEquals("Bearer token-1", it.getHeader("Authorization"))
        }
    }

    @Test
    fun speechAcceptsRawAudioAndSendsVoiceSpeed() = runBlocking {
        server.enqueue(
            MockResponse()
                .setHeader("Content-Type", "audio/wav")
                .setBody(okio.Buffer().write(byteArrayOf(1, 2, 3))),
        )
        val client = OpenWebUIClient(baseUrl = server.url("/").toString(), token = "token-1")
        val audio = client.synthesizeSpeech("  Hello  ", voice = "verse", speed = 1.4)
        assertEquals("audio/wav", audio.mimeType)
        assertTrue(audio.data.contentEquals(byteArrayOf(1, 2, 3)))
        val request = server.takeRequest()
        assertEquals("/api/v1/audio/speech", request.path)
        assertTrue(request.getHeader("Accept")?.contains("audio/") == true)
        val body = request.body.readUtf8()
        assertTrue(body.contains("\"input\":\"Hello\""))
        assertTrue(body.contains("\"voice\":\"verse\""))
        assertTrue(body.contains("\"speed\":1.4"))
    }

    @Test
    fun speechAcceptsJsonBase64AndDataUrlMime() = runBlocking {
        server.enqueue(
            MockResponse()
                .setHeader("Content-Type", "application/json")
                .setBody(
                    """{"audio":"data:audio/ogg;base64,AAAA","mime_type":"audio/ogg"}""",
                ),
        )
        val client = OpenWebUIClient(baseUrl = server.url("/").toString(), token = "token-1")
        val audio = client.synthesizeSpeech("Hello")
        assertEquals("audio/ogg", audio.mimeType)
        assertTrue(audio.data.contentEquals(byteArrayOf(0, 0, 0)))
    }

    @Test
    fun speechRetriesOnceWithoutSpeedOn422() = runBlocking {
        server.enqueue(MockResponse().setResponseCode(422).setBody("""{"detail":"speed"}"""))
        server.enqueue(
            MockResponse()
                .setHeader("Content-Type", "audio/mpeg")
                .setBody(okio.Buffer().write(byteArrayOf(9))),
        )
        val client = OpenWebUIClient(baseUrl = server.url("/").toString(), token = "token-1")
        val audio = client.synthesizeSpeech("Hello", speed = 1.5)
        assertTrue(audio.data.contentEquals(byteArrayOf(9)))
        val first = server.takeRequest().body.readUtf8()
        val second = server.takeRequest().body.readUtf8()
        assertTrue(first.contains("\"speed\":1.5"))
        assertTrue(!second.contains("\"speed\""))
    }

    @Test
    fun transcriptionSendsMultipartAndTrimsText() = runBlocking {
        server.enqueue(MockResponse().setBody("""{"text":"  hello world  "}"""))
        val client = OpenWebUIClient(baseUrl = server.url("/").toString(), token = "token-1")
        val text = client.transcribeSpeech(
            audio = byteArrayOf(1, 2, 3),
            filename = "utterance.m4a",
            mimeType = "audio/mp4",
            language = "en-US",
        )
        assertEquals("hello world", text)
        val request = server.takeRequest()
        assertEquals("/api/v1/audio/transcriptions", request.path)
        assertTrue(request.getHeader("Content-Type")!!.startsWith("multipart/form-data; boundary="))
        val body = request.body.readUtf8()
        assertTrue(body.contains("name=\"file\"; filename=\"utterance.m4a\""))
        assertTrue(body.contains("Content-Type: audio/mp4"))
        assertTrue(body.contains("name=\"language\""))
        assertTrue(body.contains("en-US"))
    }

    @Test
    fun unauthorizedMapsToAuthenticationError() = runBlocking {
        server.enqueue(MockResponse().setResponseCode(401).setBody("""{"detail":"bad"}"""))
        val client = OpenWebUIClient(baseUrl = server.url("/").toString(), token = "token-1")
        try {
            client.listServerVoices()
            throw AssertionError("Expected authentication failure")
        } catch (error: NuiError.Unauthenticated) {
            assertEquals(401, error.code)
        }
    }
}
