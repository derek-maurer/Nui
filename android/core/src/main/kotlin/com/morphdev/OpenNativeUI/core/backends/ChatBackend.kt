package com.morphdev.OpenNativeUI.core.backends

import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatModel
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatStreamEvent
import kotlinx.coroutines.flow.Flow

interface ChatBackend {
    suspend fun listModels(): List<ChatModel>
    fun streamChat(model: String, messages: List<ChatMessage>): Flow<ChatStreamEvent>
}
