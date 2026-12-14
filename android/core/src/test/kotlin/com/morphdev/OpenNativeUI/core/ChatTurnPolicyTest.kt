package com.morphdev.OpenNativeUI.core

import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.chat.ChatTurnPolicy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ChatTurnPolicyTest {
    private fun message(id: String, role: String) = ChatMessage(
        id = id,
        role = role,
        content = id,
    )

    @Test
    fun retryRangeIncludesTriggeringUserAndFollowingAssistant() {
        val messages = listOf(
            message("u1", "user"),
            message("a1", "assistant"),
            message("u2", "user"),
            message("a2", "assistant"),
        )

        assertEquals(2..3, ChatTurnPolicy.retryRange(messages, "a2"))
        assertNull(ChatTurnPolicy.retryRange(messages, "missing"))
    }

    @Test
    fun retryRangeRejectsOrphanAssistant() {
        assertNull(
            ChatTurnPolicy.retryRange(
                listOf(message("a1", "assistant")),
                "a1",
            ),
        )
    }
}
