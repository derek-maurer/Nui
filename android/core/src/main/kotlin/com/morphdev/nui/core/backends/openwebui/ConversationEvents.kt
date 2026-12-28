package com.morphdev.nui.core.backends.openwebui

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

/** A user-room `events` frame that affects the conversation list. */
sealed interface ConversationListSocketEvent {
    data class ChatActive(
        val chatId: String?,
        val active: Boolean,
        val folderId: String?,
    ) : ConversationListSocketEvent

    data class ChatList(
        val chatId: String?,
        val lastReadAt: Long?,
        val folderId: String?,
        val folderUnreadCounts: Map<String, Int>,
    ) : ConversationListSocketEvent
}

/**
 * Parses the Open WebUI Socket.IO `events` payloads for the conversation list.
 * Single-chat read updates arrive as `chat:list` with `last_read_at`; active
 * generation arrives as `chat:active`.
 */
fun parseConversationListSocketEvent(payload: JsonElement): ConversationListSocketEvent? {
    val objectValue = payload as? JsonObject ?: return null
    val envelope = objectValue["data"] as? JsonObject ?: return null
    val type = envelope["type"]?.jsonPrimitive?.contentOrNull ?: return null
    val topChatId = objectValue["chat_id"]?.jsonPrimitive?.contentOrNull
    val data = envelope["data"] as? JsonObject ?: JsonObject(emptyMap())
    return when (type) {
        "chat:active" -> ConversationListSocketEvent.ChatActive(
            chatId = topChatId
                ?: data["chat_id"]?.jsonPrimitive?.contentOrNull,
            active = data["active"]?.jsonPrimitive?.booleanOrNull ?: false,
            folderId = data["folder_id"]?.jsonPrimitive?.contentOrNull,
        )
        "chat:list" -> {
            val counts = mutableMapOf<String, Int>()
            (data["folder_unread_counts"] as? JsonObject)?.forEach { (folderId, value) ->
                val count = (value as? JsonPrimitive)?.intOrNull
                if (count != null) counts[folderId] = count
            }
            ConversationListSocketEvent.ChatList(
                chatId = data["chat_id"]?.jsonPrimitive?.contentOrNull ?: topChatId,
                lastReadAt = (data["last_read_at"] as? JsonPrimitive)
                    ?.contentOrNull?.toLongOrNull(),
                folderId = data["folder_id"]?.jsonPrimitive?.contentOrNull,
                folderUnreadCounts = counts,
            )
        }
        else -> null
    }
}

/** Creates a Socket.IO connection for account-level events (not a turn). */
suspend fun OpenWebUIClient.createEventSocket(): SocketIOClient {
    val bearer = ensureFreshToken()
    return socketFactory(baseUrl, bearer, headers)
}

/**
 * Marks one conversation read on the server. Open WebUI only exposes this over
 * Socket.IO (`events:chat`); there is no per-chat REST read endpoint.
 */
suspend fun SocketIOClient.sendConversationRead(chatId: String) {
    sendEvent(
        "events:chat",
        buildJsonObject {
            put("chat_id", chatId)
            put(
                "data",
                buildJsonObject {
                    put("type", "last_read_at")
                },
            )
        },
    )
}
