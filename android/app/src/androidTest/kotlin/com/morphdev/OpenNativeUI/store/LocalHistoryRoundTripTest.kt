package com.morphdev.OpenNativeUI.store

import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class LocalHistoryRoundTripTest {
    private lateinit var database: NuiDatabase
    private lateinit var dao: NuiDao
    private lateinit var store: NuiStoreRepository

    @Before
    fun setUp() {
        database = Room.inMemoryDatabaseBuilder(
            InstrumentationRegistry.getInstrumentation().targetContext,
            NuiDatabase::class.java,
        ).allowMainThreadQueries().build()
        dao = database.dao()
        store = NuiStoreRepository(dao)
    }

    @After
    fun tearDown() {
        database.close()
    }

    @Test
    fun attachmentsQueueAndModelCacheRoundTrip() = runBlocking {
        dao.insertAccount(
            AccountScopeEntity(
                recordKey = "c|a",
                connectionId = "c",
                accountId = "a",
                backendKind = "openai",
                label = "Direct",
                needsReauth = false,
                origin = "native",
            ),
        )
        store.upsertConversation(
            ConversationEntity(
                recordKey = "c|a|chat",
                connectionId = "c",
                accountId = "a",
                conversationId = "chat",
                ownership = "local",
                title = "Chat",
                model = "m",
                createdAtMs = 0,
                updatedAtMs = 0,
                rawEnvelopeJson = "{}",
                origin = "native",
            ),
        )
        store.upsertMessage(
            MessageEntity(
                recordKey = "c|a|chat|m1",
                connectionId = "c",
                accountId = "a",
                conversationId = "chat",
                messageId = "m1",
                role = "user",
                content = "hi",
                createdAtMs = 0,
                payloadJson = "{}",
                origin = "native",
            ),
        )
        store.saveAttachment(
            AttachmentEntity(
                recordKey = "c|a|chat|m1|file-1",
                connectionId = "c",
                accountId = "a",
                conversationId = "chat",
                messageId = "m1",
                attachmentKey = "file-1",
                ordinal = 0,
                name = "photo.png",
                mimeType = "image/png",
            ),
        )
        assertEquals(
            listOf("photo.png"),
            store.attachments("c", "a", "chat", "m1").map { it.name },
        )

        store.saveQueuedMessage(
            QueuedMessageEntity(
                recordKey = "c|a|chat",
                connectionId = "c",
                accountId = "a",
                conversationId = "chat",
                queueMessageId = "q1",
                content = "queued text",
            ),
        )
        assertEquals("queued text", store.queuedMessage("c", "a", "chat")?.content)
        store.clearQueue("c", "a", "chat")
        assertNull(store.queuedMessage("c", "a", "chat"))

        store.saveRemoteResource(
            RemoteResourceEntity(
                recordKey = "c|a|model|m",
                connectionId = "c",
                accountId = "a",
                kind = "model",
                resourceId = "m",
                payloadJson = "{\"id\":\"m\",\"name\":\"Model\",\"ownedBy\":\"x\"}",
            ),
        )
        assertEquals(
            listOf("m"),
            store.resources("c", "a", "model").map { it.resourceId },
        )

        val decision = GatewayDecisionEntity(
            recordKey = "c|a|s|d",
            connectionId = "c",
            accountId = "a",
            sessionId = "s",
            decisionId = "d",
            kind = "approval",
            payloadJson = "{\"session_id\":\"s\",\"request_id\":\"d\"}",
        )
        store.saveGatewayDecision(decision)
        assertEquals(
            listOf("d"),
            store.unresolvedGatewayDecisions("c", "a").map { it.decisionId },
        )
        store.resolveGatewayDecision(decision.recordKey)
        assertEquals(0, store.unresolvedGatewayDecisions("c", "a").size)
    }

    @Test
    fun persistsAndReloadsDirectConversation() = runBlocking {
        dao.insertAccount(
            AccountScopeEntity(
                recordKey = "c|a",
                connectionId = "c",
                accountId = "a",
                backendKind = "openai",
                label = "Direct",
                needsReauth = false,
                origin = "native",
            ),
        )
        store.upsertConversation(
            ConversationEntity(
                recordKey = "c|a|chat",
                connectionId = "c",
                accountId = "a",
                conversationId = "chat",
                ownership = "local",
                title = "Hello",
                model = "gpt-test",
                createdAtMs = 1,
                updatedAtMs = 3,
                rawEnvelopeJson = "{}",
                origin = "native",
            ),
        )
        store.upsertMessage(
            MessageEntity(
                recordKey = "c|a|chat|m2",
                connectionId = "c",
                accountId = "a",
                conversationId = "chat",
                messageId = "m2",
                parentMessageId = "m1",
                role = "assistant",
                content = "Hi",
                createdAtMs = 3,
                payloadJson = "{}",
                origin = "native",
            ),
        )
        store.upsertMessage(
            MessageEntity(
                recordKey = "c|a|chat|m1",
                connectionId = "c",
                accountId = "a",
                conversationId = "chat",
                messageId = "m1",
                role = "user",
                content = "Hello",
                createdAtMs = 2,
                payloadJson = "{}",
                origin = "native",
            ),
        )
        store.saveTurn(
            TurnEntity(
                recordKey = "c|a|t1",
                connectionId = "c",
                accountId = "a",
                turnId = "t1",
                conversationId = "chat",
                userMessageId = "m1",
                assistantMessageId = "m2",
                state = "completed",
                updatedAtMs = 4,
                terminalAtMs = 4,
            ),
        )
        store.saveAccountPreference(
            AccountPreferenceEntity(
                recordKey = "c|a",
                connectionId = "c",
                accountId = "a",
                selectedModelId = "gpt-test",
                updatedAtMs = 5,
            ),
        )

        val conversations = store.conversations("c", "a")
        assertEquals(1, conversations.size)
        assertEquals("Hello", conversations.first().title)
        val messages = store.messages("c", "a", "chat")
        assertEquals(listOf("m1", "m2"), messages.map { it.messageId })
        assertEquals("m1", messages.last().parentMessageId)
        assertEquals("gpt-test", store.accountPreference("c", "a")?.selectedModelId)
        assertEquals("completed", dao.turn("t1", "c", "a")?.state)

        store.renameConversation("c", "a", "chat", "Renamed")
        assertEquals("Renamed", store.conversations("c", "a").first().title)

        store.deleteConversation("c", "a", "chat")
        assertEquals(0, store.conversations("c", "a").size)
        assertEquals(0, store.messages("c", "a", "chat").size)
        assertNull(store.accountPreference("c", "a")?.copy(selectedModelId = null)?.selectedModelId)
    }
}
