package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.backends.openwebui.OpenWebUIClient
import com.morphdev.OpenNativeUI.core.backends.openwebui.createFolder
import com.morphdev.OpenNativeUI.core.backends.openwebui.createNote
import com.morphdev.OpenNativeUI.core.backends.openwebui.deleteConversation
import com.morphdev.OpenNativeUI.core.backends.openwebui.deleteFolder
import com.morphdev.OpenNativeUI.core.backends.openwebui.deleteNote
import com.morphdev.OpenNativeUI.core.backends.openwebui.listAutomations
import com.morphdev.OpenNativeUI.core.backends.openwebui.listServerVoices
import com.morphdev.OpenNativeUI.core.backends.openwebui.loadChat
import com.morphdev.OpenNativeUI.core.backends.openwebui.saveChat
import com.morphdev.OpenNativeUI.core.backends.openwebui.synthesizeSpeech
import com.morphdev.OpenNativeUI.core.backends.openwebui.updateNote
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.util.UUID

/** Opt-in live validation against a real Open WebUI server. */
class LiveOpenWebUIContractTest {
    private val baseUrl = System.getenv("NUI_LIVE_BASE_URL")
    private val email = System.getenv("NUI_LIVE_EMAIL")
    private val password = System.getenv("NUI_LIVE_PASSWORD")

    @Test
    fun liveOpenWebUISmoke() = runBlocking {
        assumeTrue(
            "Live Open WebUI credentials are not configured.",
            !baseUrl.isNullOrEmpty() && !email.isNullOrEmpty() && !password.isNullOrEmpty(),
        )
        val signIn = OpenWebUIClient.signIn(baseUrl!!, email!!, password!!)
        val client = OpenWebUIClient(baseUrl = baseUrl, token = signIn.token)
        val user = client.validateSession()
        println("LIVE signin ok role=${user.role} name=${user.name}")

        val models = client.listModels()
        println("LIVE models=${models.size} ids=${models.joinToString(",") { it.id }}")

        val marker = "nui-live-${UUID.randomUUID().toString().take(8)}"
        val note = client.createNote(title = marker, markdown = "live note")
        val updated = client.updateNote(note.id, marker, "live note updated")
        assertTrue(updated.title.contains(marker))
        client.deleteNote(note.id)
        println("LIVE notes CRUD ok")

        val folder = client.createFolder("$marker folder")
        client.deleteFolder(folder.id)
        println("LIVE folders CRUD ok")

        val voices = client.listServerVoices()
        assertFalse(voices.isEmpty())
        val audio = client.synthesizeSpeech(
            input = "Hello from Nui live test",
            voice = voices.first().id,
        )
        assertFalse(audio.data.isEmpty())
        println("LIVE speech ok voices=${voices.size} bytes=${audio.data.size} mime=${audio.mimeType}")

        val chatId = client.saveChat(
            conversationId = null,
            title = marker,
            model = "smoke",
            messages = listOf(
                ChatMessage(
                    role = "user",
                    content = "Smoke",
                    timestamp = System.currentTimeMillis() / 1_000,
                ),
            ),
        )
        val loaded = client.loadChat(chatId)
        assertTrue(loaded.title.contains(marker))
        client.deleteConversation(chatId)
        println("LIVE chat save/load/delete ok id=$chatId")

        try {
            val automations = client.listAutomations()
            println("LIVE automations=${automations.items.size}")
        } catch (error: Exception) {
            println("LIVE automations unavailable: ${error.message}")
        }

        if (models.isEmpty()) {
            println("LIVE chat streaming skipped: no models assigned to this account")
        }
    }
}
