package com.morphdev.OpenNativeUI.chat

import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.connections.AccountScope
import com.morphdev.OpenNativeUI.store.AccountScopeEntity
import com.morphdev.OpenNativeUI.store.ConversationEntity
import com.morphdev.OpenNativeUI.store.NuiDatabase
import com.morphdev.OpenNativeUI.store.NuiStoreRepository
import com.morphdev.OpenNativeUI.store.TurnEntity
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
class TurnResumeCoordinatorTest {
    private lateinit var database: NuiDatabase
    private lateinit var store: NuiStoreRepository
    private val scope = AccountScope("c", "a")

    @Before
    fun setUp() {
        database = Room.inMemoryDatabaseBuilder(
            InstrumentationRegistry.getInstrumentation().targetContext,
            NuiDatabase::class.java,
        ).allowMainThreadQueries().build()
        store = NuiStoreRepository(database.dao())
        runBlocking {
            database.dao().insertAccount(
                AccountScopeEntity(
                    recordKey = "c|a",
                    connectionId = "c",
                    accountId = "a",
                    backendKind = "openwebui",
                    label = "Open WebUI",
                    needsReauth = false,
                    origin = "native",
                ),
            )
            database.dao().insertConversation(
                ConversationEntity(
                    recordKey = "c|a|chat",
                    connectionId = "c",
                    accountId = "a",
                    conversationId = "chat",
                    ownership = "remote",
                    title = "Chat",
                    model = "m",
                    createdAtMs = 0,
                    updatedAtMs = 0,
                    rawEnvelopeJson = "{}",
                    origin = "server",
                ),
            )
            database.dao().insertTurn(
                TurnEntity(
                    recordKey = "c|a|t1",
                    connectionId = "c",
                    accountId = "a",
                    turnId = "t1",
                    conversationId = "chat",
                    userMessageId = "u1",
                    assistantMessageId = "a1",
                    state = "streaming",
                    updatedAtMs = 1,
                ),
            )
        }
    }

    @After
    fun tearDown() {
        database.close()
    }

    @Test
    fun terminalAssistantIsAdoptedWithoutResubmit() = runBlocking {
        var loads = 0
        val coordinator = TurnResumeCoordinator(store) { conversationId ->
            loads += 1
            assertEquals("chat", conversationId)
            listOf(
                ChatMessage(id = "u1", role = "user", content = "Hello"),
                ChatMessage(id = "a1", role = "assistant", content = "Done", done = true),
            )
        }
        val outcome = coordinator.resume(scope, turn())
        assertEquals(1, loads)
        assertTrue(outcome!!.adopted)
        assertEquals("chat", outcome.conversationId)
        assertEquals(2, outcome.messages.size)
        assertEquals("completed", database.dao().turn("t1", "c", "a")?.state)
        assertTrue(database.dao().activeTurns("c", "a").isEmpty())
    }

    @Test
    fun streamingAssistantIsInterrupted() = runBlocking {
        val coordinator = TurnResumeCoordinator(store) {
            listOf(
                ChatMessage(id = "u1", role = "user", content = "Hello"),
                ChatMessage(id = "a1", role = "assistant", content = "Partial", done = false),
            )
        }
        val outcome = coordinator.resume(scope, turn())
        assertFalse(outcome!!.adopted)
        assertEquals("interrupted", database.dao().turn("t1", "c", "a")?.state)
        assertTrue(database.dao().activeTurns("c", "a").isEmpty())
    }

    @Test
    fun missingSnapshotInterruptsTurn() = runBlocking {
        val coordinator = TurnResumeCoordinator(store) { null }
        assertNull(coordinator.resume(scope, turn()))
        assertEquals("interrupted", database.dao().turn("t1", "c", "a")?.state)
    }

    private fun turn(): TurnEntity = runBlocking {
        database.dao().turn("t1", "c", "a")!!
    }
}
