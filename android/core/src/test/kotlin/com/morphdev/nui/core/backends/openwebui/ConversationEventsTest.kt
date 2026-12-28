package com.morphdev.nui.core.backends.openwebui

import com.morphdev.nui.core.NuiJson
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ConversationEventsTest {
    @Test
    fun parsesChatActiveEvent() {
        val payload = Json.parseToJsonElement(
            """
            {"chat_id":"chat-1","data":{"type":"chat:active","data":{"active":true,"folder_id":"folder-1"}}}
            """.trimIndent(),
        )
        assertEquals(
            ConversationListSocketEvent.ChatActive(
                chatId = "chat-1",
                active = true,
                folderId = "folder-1",
            ),
            parseConversationListSocketEvent(payload),
        )
    }

    @Test
    fun parsesChatListReadEventWithFolderCounts() {
        val payload = Json.parseToJsonElement(
            """
            {"chat_id":"chat-1","data":{"type":"chat:list","data":{"chat_id":"chat-1","last_read_at":1200,"folder_unread_counts":{"folder-1":0,"folder-2":3}}}}
            """.trimIndent(),
        )
        assertEquals(
            ConversationListSocketEvent.ChatList(
                chatId = "chat-1",
                lastReadAt = 1200L,
                folderId = null,
                folderUnreadCounts = mapOf("folder-1" to 0, "folder-2" to 3),
            ),
            parseConversationListSocketEvent(payload),
        )
    }

    @Test
    fun ignoresUnrelatedEvents() {
        val payload = Json.parseToJsonElement(
            """{"chat_id":"chat-1","data":{"type":"status","data":{"description":"Searching"}}}""",
        )
        assertNull(parseConversationListSocketEvent(payload))
    }

    @Test
    fun computesUnreadFromReadStateAndActive() {
        val summary = ConversationSummary(
            id = "chat-1",
            title = "Chat",
            updatedAt = 200,
            lastReadAt = 150,
        )
        assertTrue(summary.isUnread)
        assertFalse(summary.copy(lastReadAt = 200).isUnread)
        assertFalse(summary.copy(active = true).isUnread)
        assertTrue(summary.copy(lastReadAt = null).isUnread)
    }

    @Test
    fun folderDecodesUnreadCount() {
        val folder = NuiJson.decodeFromString(
            Folder.serializer(),
            """{"id":"folder-1","name":"Work","unread_count":4,"created_at":1,"updated_at":2}""",
        )
        assertEquals(4, folder.unreadCount)
    }
}
