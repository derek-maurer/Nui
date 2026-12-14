package com.morphdev.nui.core.backends

import com.morphdev.nui.core.backends.openwebui.ChatMessage
import com.morphdev.nui.core.backends.openwebui.ChatModel
import com.morphdev.nui.core.backends.openwebui.ChatStreamEvent
import kotlinx.coroutines.flow.Flow

interface ChatBackend {
    suspend fun listModels(): List<ChatModel>
    fun streamChat(model: String, messages: List<ChatMessage>): Flow<ChatStreamEvent>
}
