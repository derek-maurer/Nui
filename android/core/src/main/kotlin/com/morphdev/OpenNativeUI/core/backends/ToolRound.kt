package com.morphdev.OpenNativeUI.core.backends

import kotlinx.coroutines.flow.Flow
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject

data class DirectToolDefinition(
    val name: String,
    val description: String,
    val parameters: JsonElement = JsonObject(emptyMap()),
) {
    val openAIJson: JsonObject
        get() = JsonObject(
            mapOf(
                "type" to kotlinx.serialization.json.JsonPrimitive("function"),
                "function" to JsonObject(
                    mapOf(
                        "name" to kotlinx.serialization.json.JsonPrimitive(name),
                        "description" to kotlinx.serialization.json.JsonPrimitive(description),
                        "parameters" to parameters,
                    ),
                ),
            ),
        )
}

data class DirectToolCall(
    val id: String,
    val name: String,
    val arguments: JsonElement,
)

data class DirectToolMessage(
    val role: String,
    val content: String,
    val toolCalls: List<DirectToolCall> = emptyList(),
    val toolCallId: String? = null,
    val toolName: String? = null,
    val imageDataUrls: List<String> = emptyList(),
)

sealed interface ToolRoundEvent {
    data class Text(val delta: String) : ToolRoundEvent
    data class Reasoning(val delta: String) : ToolRoundEvent
    data class ToolCalls(val calls: List<DirectToolCall>) : ToolRoundEvent
    data object Completed : ToolRoundEvent
    data class Interrupted(val message: String) : ToolRoundEvent
}

interface ToolRoundProvider {
    fun streamToolRound(
        model: String,
        messages: List<DirectToolMessage>,
        tools: List<DirectToolDefinition>,
    ): Flow<ToolRoundEvent>
}
