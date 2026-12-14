package com.morphdev.OpenNativeUI.chat

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatAttachment
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class QueueSendNowCoordinatorTest {
    @Test
    fun clearsQueueSettlesActiveTurnThenSends() = runBlocking {
        val order = mutableListOf<String>()
        var sent: Pair<String, List<ChatAttachment>>? = null
        val coordinator = QueueSendNowCoordinator(
            clearQueue = { order += "clear" },
            settleActiveTurn = { order += "settle" },
            send = { content, attachments ->
                order += "send"
                sent = content to attachments
            },
        )
        coordinator.promote("Hello", emptyList())
        assertEquals(listOf("clear", "settle", "send"), order)
        assertEquals("Hello", sent?.first)
        assertEquals(emptyList<ChatAttachment>(), sent?.second)
    }

    @Test
    fun failedSettlementDoesNotSend() = runBlocking {
        val order = mutableListOf<String>()
        val coordinator = QueueSendNowCoordinator(
            clearQueue = { order += "clear" },
            settleActiveTurn = {
                order += "settle"
                throw IllegalStateException("stop failed")
            },
            send = { _, _ -> order += "send" },
        )
        runCatching { coordinator.promote("Hello", emptyList()) }
        assertEquals(listOf("clear", "settle"), order)
    }

    @Test
    fun attachmentMessageIsPromotedUnchanged() = runBlocking {
        val attachment = ChatAttachment(name = "a.txt", mimeType = "text/plain", bytes = byteArrayOf(1))
        var sent: Pair<String, List<ChatAttachment>>? = null
        val coordinator = QueueSendNowCoordinator(
            clearQueue = {},
            settleActiveTurn = {},
            send = { content, attachments -> sent = content to attachments },
        )
        coordinator.promote("", listOf(attachment))
        assertEquals("", sent?.first)
        assertEquals(listOf(attachment), sent?.second)
    }
}
