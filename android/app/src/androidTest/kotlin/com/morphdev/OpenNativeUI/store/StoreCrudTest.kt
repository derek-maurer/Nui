package com.morphdev.OpenNativeUI.store

import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class StoreCrudTest {
    private lateinit var database: NuiDatabase
    private lateinit var dao: NuiDao
    private lateinit var repository: NuiStoreRepository

    @Before
    fun setUp() {
        database = Room.inMemoryDatabaseBuilder(
            InstrumentationRegistry.getInstrumentation().targetContext,
            NuiDatabase::class.java,
        ).allowMainThreadQueries().build()
        dao = database.dao()
        repository = NuiStoreRepository(dao)
    }

    @After
    fun tearDown() {
        database.close()
    }

    @Test
    fun attachmentCrudAndOrdering() = runBlocking {
        seedScopeAndConversation()
        dao.insertMessage(message("m1"))
        dao.insertAttachment(attachment("one", ordinal = 1))
        dao.insertAttachment(attachment("zero", ordinal = 0))
        dao.insertAttachment(attachment("one", ordinal = 1))

        val rows = dao.attachments("c", "a", "chat", "m1")
        assertEquals(listOf("zero", "one"), rows.map { it.attachmentKey })
        dao.updateAttachmentStatus(rows.first { it.attachmentKey == "one" }.recordKey, "failed")
        assertEquals(
            "failed",
            dao.attachments("c", "a", "chat", "m1").first { it.attachmentKey == "one" }.status,
        )
    }

    @Test
    fun turnLifecycle() = runBlocking {
        seedScopeAndConversation()
        dao.insertTurn(turn("t1", state = "streaming"))
        assertEquals(
            "t1",
            dao.activeTurn("c", "a", "chat")?.turnId,
        )
        dao.closeTurn(turn("t1").recordKey, "completed", null, 20, 20)
        assertNull(dao.activeTurn("c", "a", "chat"))
        assertEquals("completed", dao.turn("t1", "c", "a")?.state)
        assertEquals(20L, dao.turn("t1", "c", "a")?.terminalAtMs)
    }

    @Test
    fun queueUpsertAndClear() = runBlocking {
        seedScopeAndConversation()
        dao.saveQueuedMessage(
            QueuedMessageEntity(
                recordKey = "c|a|chat",
                connectionId = "c",
                accountId = "a",
                conversationId = "chat",
                queueMessageId = "q1",
                content = "first",
            ),
        )
        dao.saveQueuedMessage(
            QueuedMessageEntity(
                recordKey = "c|a|chat",
                connectionId = "c",
                accountId = "a",
                conversationId = "chat",
                queueMessageId = "q2",
                content = "second",
            ),
        )
        assertEquals("second", dao.queuedMessage("c", "a", "chat")?.content)
        dao.clearQueue("c", "a", "chat")
        assertNull(dao.queuedMessage("c", "a", "chat"))
    }

    @Test
    fun remoteResourceSummaryDoesNotOverwriteDetail() = runBlocking {
        seedScopeAndConversation()
        val detail = RemoteResourceEntity(
            recordKey = "c|a|model|m1",
            connectionId = "c",
            accountId = "a",
            kind = "model",
            resourceId = "m1",
            representation = "detail",
            payloadJson = "{\"detail\":true}",
            lastUsedAtMs = 5,
        )
        assertTrue(repository.upsertRemoteResource(detail))
        val summary = detail.copy(
            representation = "summary",
            payloadJson = "{\"summary\":true}",
            lastUsedAtMs = 9,
        )
        assertFalse(repository.upsertRemoteResource(summary))
        val rows = dao.resources("c", "a", "model")
        assertEquals("{\"detail\":true}", rows.single().payloadJson)
        assertEquals("detail", rows.single().representation)
    }

    @Test
    fun preferencesAndModelPins() = runBlocking {
        seedScopeAndConversation()
        dao.saveAccountPreference(
            AccountPreferenceEntity("c|a", "c", "a", selectedModelId = "m1", updatedAtMs = 1),
        )
        dao.saveAccountPreference(
            AccountPreferenceEntity("c|a", "c", "a", selectedModelId = "m2", updatedAtMs = 2),
        )
        assertEquals("m2", dao.accountPreference("c", "a")?.selectedModelId)

        dao.saveModelPreference(
            ModelPreferenceEntity("c|a|m2", "c", "a", "m2", thinkingJson = "null", pinnedOrder = 1),
        )
        dao.saveModelPreference(
            ModelPreferenceEntity("c|a|m1", "c", "a", "m1", thinkingJson = null, pinnedOrder = 0),
        )
        val pins = dao.modelPreferences("c", "a")
        assertEquals(listOf("m1", "m2"), pins.map { it.modelId })
        assertEquals("null", pins.last().thinkingJson)
    }

    @Test
    fun gatewayDecisionsResolveAndClear() = runBlocking {
        seedScopeAndConversation()
        val decision = GatewayDecisionEntity(
            recordKey = "c|a|s|d1",
            connectionId = "c",
            accountId = "a",
            sessionId = "s",
            decisionId = "d1",
            kind = "approval",
            payloadJson = "{}",
            createdAtMs = 10,
        )
        dao.insertGatewayDecision(decision)
        dao.insertGatewayDecision(decision)
        assertEquals(1, dao.gatewayDecisions("c", "a", "s").size)
        dao.resolveGatewayDecision(decision.recordKey)
        assertTrue(dao.gatewayDecisions("c", "a", "s").isEmpty())
        dao.deleteGatewayDecisions("c", "a", "s")
    }

    @Test
    fun gatewayDecisionBoundsAndTtl() = runBlocking {
        seedScopeAndConversation()
        for (index in 0 until 70) {
            dao.insertGatewayDecision(
                GatewayDecisionEntity(
                    recordKey = "c|a|s|d$index",
                    connectionId = "c",
                    accountId = "a",
                    sessionId = "s",
                    decisionId = "d$index",
                    kind = "approval",
                    payloadJson = "{}",
                    createdAtMs = index.toLong(),
                ),
            )
        }
        repository.pruneGatewayDecisions("c", "a", nowMs = 100)
        val kept = dao.unresolvedGatewayDecisions("c", "a")
        assertEquals(64, kept.size)
        assertFalse(kept.any { it.decisionId == "d0" })
        assertTrue(kept.any { it.decisionId == "d69" })

        dao.insertGatewayDecision(
            GatewayDecisionEntity(
                recordKey = "c|a|s|expired",
                connectionId = "c",
                accountId = "a",
                sessionId = "s",
                decisionId = "expired",
                kind = "approval",
                payloadJson = "{}",
                createdAtMs = 0,
            ),
        )
        repository.pruneGatewayDecisions(
            "c",
            "a",
            nowMs = 24L * 60L * 60L * 1_000L + 1,
        )
        assertFalse(
            dao.unresolvedGatewayDecisions("c", "a").any { it.decisionId == "expired" },
        )
    }

    @Test
    fun deleteAccountScopesAllRecords() = runBlocking {
        seedScopeAndConversation()
        dao.insertMessage(message("m1"))
        dao.insertAttachment(attachment("k", ordinal = 0))
        dao.insertTurn(turn("t1"))
        dao.saveQueuedMessage(
            QueuedMessageEntity("c|a|chat", "c", "a", "chat", "q", "x"),
        )
        dao.saveRemoteResource(
            RemoteResourceEntity("c|a|model|m1", "c", "a", "model", "m1", payloadJson = "{}"),
        )
        dao.saveAccountPreference(AccountPreferenceEntity("c|a", "c", "a"))
        dao.saveModelPreference(ModelPreferenceEntity("c|a|m1", "c", "a", "m1"))
        dao.insertGatewayDecision(
            GatewayDecisionEntity("c|a|s|d", "c", "a", "s", "d", "approval", "{}"),
        )

        repository.deleteAccount("c", "a")

        assertTrue(dao.attachments("c", "a", "chat", "m1").isEmpty())
        assertNull(dao.activeTurn("c", "a", "chat"))
        assertNull(dao.queuedMessage("c", "a", "chat"))
        assertTrue(dao.resources("c", "a", "model").isEmpty())
        assertNull(dao.accountPreference("c", "a"))
        assertTrue(dao.modelPreferences("c", "a").isEmpty())
        assertTrue(dao.gatewayDecisions("c", "a", "s").isEmpty())
        assertEquals(0, dao.accountCount())
        assertEquals(0, dao.conversationCount())
        assertEquals(0, dao.messageCount())
    }

    private suspend fun seedScopeAndConversation() {
        dao.insertAccount(
            AccountScopeEntity(
                recordKey = "c|a",
                connectionId = "c",
                accountId = "a",
                backendKind = "openai",
                label = "Direct",
                needsReauth = true,
                origin = "legacy-rn",
            ),
        )
        dao.insertConversation(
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
                origin = "legacy-rn",
            ),
        )
    }

    private fun message(id: String) = MessageEntity(
        recordKey = "c|a|chat|$id",
        connectionId = "c",
        accountId = "a",
        conversationId = "chat",
        messageId = id,
        role = "user",
        content = "hi",
        createdAtMs = 0,
        payloadJson = "{}",
        origin = "legacy-rn",
    )

    private fun attachment(key: String, ordinal: Int) = AttachmentEntity(
        recordKey = "c|a|chat|m1|$key",
        connectionId = "c",
        accountId = "a",
        conversationId = "chat",
        messageId = "m1",
        attachmentKey = key,
        ordinal = ordinal,
        name = "$key.png",
    )

    private fun turn(id: String, state: String = "preparing") = TurnEntity(
        recordKey = "c|a|$id",
        connectionId = "c",
        accountId = "a",
        turnId = id,
        conversationId = "chat",
        userMessageId = "u",
        assistantMessageId = "m",
        state = state,
    )
}
