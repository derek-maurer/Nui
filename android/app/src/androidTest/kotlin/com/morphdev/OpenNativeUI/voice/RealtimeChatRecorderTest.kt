package com.morphdev.OpenNativeUI.voice

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.realtime.VoiceMetadata
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class RealtimeChatRecorderTest {
    private var messages: List<ChatMessage> = emptyList()

    private fun recorder(
        saver: FakeSaver,
        conversation: RealtimeConversation = RealtimeConversation(null),
    ) = RealtimeChatRecorder(
        saver = saver,
        messagesProvider = { messages },
        applyMessages = { messages = it },
        conversation = conversation,
        title = "Voice call",
        model = "model-1",
        saveTimeoutMillis = 500,
        clock = { 1_700_000_000 },
    )

    @Test
    fun userTranscriptAppendsVoiceMetaAndPersists() = runBlocking {
        val saver = FakeSaver()
        val conversation = RealtimeConversation(null)
        val returned = recorder(saver, conversation).userTranscript(
            text = "Hello there",
            callId = "call-1",
            inputItemId = "input-1",
            model = "model-9",
        )
        val message = messages.single()
        assertEquals(message, returned)
        assertEquals("user", message.role)
        assertEquals("Hello there", message.content)
        assertEquals(1_700_000_000L, message.timestamp)
        assertEquals("call-1", VoiceMetadata.callId(message.meta))
        val voice = VoiceMetadata.voiceObject(message.meta)!!
        assertEquals("input-1", voice["input_item_id"].toString().trim('"'))
        assertEquals("model-9", voice["model"].toString().trim('"'))
        assertEquals(1, saver.saves.size)
        assertEquals(messages, saver.saves.single())
        assertEquals("chat-saved", conversation.id)
    }

    @Test
    fun delegatedAnswerPersistsAssistantMetaAndMergesSpeech() = runBlocking {
        val saver = FakeSaver()
        val conversation = RealtimeConversation("chat-existing")
        val subject = recorder(saver, conversation)

        subject.delegatedAnswer(
            callId = "call-1",
            inputItemId = "input-1",
            status = "completed",
            answer = "The answer",
            model = "model-1",
        )
        val assistant = messages.single()
        assertEquals("assistant", assistant.role)
        assertEquals("The answer", assistant.content)
        val voice = VoiceMetadata.voiceObject(assistant.meta)!!
        assertEquals("call-1", voice["call_id"].toString().trim('"'))
        assertEquals("input-1", voice["input_item_id"].toString().trim('"'))
        assertEquals("generate_chat_completion", voice["function"].toString().trim('"'))
        assertEquals("completed", voice["task"].toString().trim('"'))
        assertEquals("chat-existing", conversation.id)

        subject.speech("call-1", "model-1", mapOf("item-1" to "The"))
        subject.speech("call-1", "model-1", mapOf("item-2" to " answer"))
        val merged = VoiceMetadata.voiceObject(messages.single().meta)!!
        val speech = merged["speech"].toString()
        assertTrue(speech.contains("item-1"))
        assertTrue(speech.contains("item-2"))
        assertEquals("The", VoiceMetadata.speechText(messages.single().meta, "item-1"))
        assertEquals(" answer", VoiceMetadata.speechText(messages.single().meta, "item-2"))
        assertEquals(3, saver.saves.size)
    }

    @Test
    fun markSupersededFlagsAssistantAndPersists() = runBlocking {
        val saver = FakeSaver()
        val subject = recorder(saver)
        subject.delegatedAnswer("call-1", "input-1", "completed", "First", "model-1")
        subject.markSuperseded("call-1", "model-1")
        assertTrue(VoiceMetadata.isSuperseded(messages.single().meta))
        assertEquals(2, saver.saves.size)
    }

    @Test
    fun blankTranscriptIsIgnored() = runBlocking {
        val saver = FakeSaver()
        recorder(saver).userTranscript("   ", "call-1", "input-1", "model-1")
        assertTrue(messages.isEmpty())
        assertTrue(saver.saves.isEmpty())
    }

    @Test
    fun slowSaveIsBoundedAndKeepsLocalMessage() = runBlocking {
        val saver = FakeSaver(delayMillis = 400)
        val conversation = RealtimeConversation(null)
        val subject = RealtimeChatRecorder(
            saver = saver,
            messagesProvider = { messages },
            applyMessages = { messages = it },
            conversation = conversation,
            title = "Voice call",
            model = "model-1",
            saveTimeoutMillis = 50,
        )
        val started = System.currentTimeMillis()
        subject.userTranscript("Hello", "call-1", "input-1", "model-1")
        val elapsed = System.currentTimeMillis() - started
        assertTrue("elapsed=$elapsed", elapsed < 350)
        assertEquals(1, messages.size)
        assertTrue(saver.saves.isEmpty())
        assertNull(conversation.id)
    }

    @Test
    fun speechWithoutAssistantRowIsSkipped() = runBlocking {
        val saver = FakeSaver()
        recorder(saver).speech("call-1", "model-1", mapOf("item-1" to "Hi"))
        assertTrue(messages.isEmpty())
        assertTrue(saver.saves.isEmpty())
    }

    private class FakeSaver(
        private val delayMillis: Long = 0,
    ) : RealtimeChatSaver {
        val saves = mutableListOf<List<ChatMessage>>()

        override suspend fun save(
            conversationId: String?,
            title: String,
            model: String,
            messages: List<ChatMessage>,
        ): String {
            if (delayMillis > 0) delay(delayMillis)
            assertEquals("Voice call", title)
            assertEquals("model-1", model)
            saves.add(messages)
            return conversationId ?: "chat-saved"
        }
    }
}
