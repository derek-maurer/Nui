package com.morphdev.OpenNativeUI.core.chat

import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage

object ChatTurnPolicy {
    /** The turn to replace when retrying: the triggering user message and everything after it. */
    fun retryRange(messages: List<ChatMessage>, assistantId: String): IntRange? {
        val assistantIndex = messages.indexOfFirst { it.id == assistantId }
        if (assistantIndex <= 0) return null
        val userIndex = messages.subList(0, assistantIndex)
            .indexOfLast { it.role == "user" }
        if (userIndex < 0) return null
        return userIndex..messages.lastIndex
    }
}
