package com.morphdev.OpenNativeUI.store

import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.morphdev.OpenNativeUI.core.migration.LegacyMigrationImporter
import com.morphdev.OpenNativeUI.core.migration.LegacyMigrationJournal
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class LegacyStoreImporterTest {
    private lateinit var database: NuiDatabase
    private lateinit var importer: LegacyStoreImporter

    private val fixture = """
    {
      "format": "nui.native-import.v1",
      "accounts": [
        {
          "connectionId": "conn-1",
          "accountId": "acct-1",
          "backendKind": "openAI",
          "label": "Direct",
          "needsReauth": true
        },
        {
          "connectionId": "conn-1",
          "accountId": "acct-2",
          "backendKind": "ollama",
          "label": "Other",
          "needsReauth": true
        }
      ],
      "conversations": [
        {
          "connectionId": "conn-1",
          "accountId": "acct-1",
          "conversationId": "conv-1",
          "backendKind": "openai",
          "ownership": "local",
          "title": "Imported",
          "model": "gpt-test",
          "updatedAt": 1767225600,
          "custom": {"x": 1},
          "messages": [
            {"id": "m1", "role": "user", "content": "Hello", "createdAt": 1767225600, "extra": true},
            {"id": "m2", "parentId": "m1", "role": "assistant", "content": "Hi", "createdAt": 1767225601}
          ]
        },
        {
          "connectionId": "conn-1",
          "accountId": "acct-2",
          "conversationId": "conv-1",
          "backendKind": "ollama",
          "ownership": "local",
          "title": "Other account"
        },
        {
          "connectionId": "conn-1",
          "accountId": "acct-1",
          "conversationId": "server-1",
          "backendKind": "openWebUI",
          "ownership": "remote"
        }
      ]
    }
    """.trimIndent()

    @Before
    fun setUp() {
        database = Room.inMemoryDatabaseBuilder(
            InstrumentationRegistry.getInstrumentation().targetContext,
            NuiDatabase::class.java,
        ).allowMainThreadQueries().build()
        importer = LegacyStoreImporter(database)
    }

    @After
    fun tearDown() {
        database.close()
    }

    @Test
    fun importsScopedRowsWithRawJsonAndParentLinks() = runBlocking {
        val plan = plan()
        val summary = importer.import(plan)
        assertEquals(2, summary.accountsInserted)
        assertEquals(2, summary.conversationsInserted)
        assertEquals(2, summary.messagesInserted)

        val dao = database.dao()
        assertEquals(2, dao.accountCount())
        assertEquals(2, dao.conversationCount())
        assertEquals(2, dao.messageCount())

        val conversations = dao.conversations()
        assertEquals(
            setOf("acct-1|conv-1", "acct-2|conv-1"),
            conversations.map { "${it.accountId}|${it.conversationId}" }.toSet(),
        )
        val conv1 = conversations.first { it.accountId == "acct-1" }
        assertTrue(conv1.rawEnvelopeJson.contains("\"custom\""))
        assertEquals(1_767_225_600_000L, conv1.updatedAtMs)
        assertEquals("legacy-rn", conv1.origin)

        val messages = dao.messages()
        val reply = messages.first { it.messageId == "m2" }
        assertEquals("m1", reply.parentMessageId)
        val user = messages.first { it.messageId == "m1" }
        assertTrue(user.payloadJson.contains("\"extra\""))
        assertEquals("legacy-rn", user.origin)
    }

    @Test
    fun secondImportIsIdempotent() = runBlocking {
        val plan = plan()
        importer.import(plan)
        val before = importer.counts()
        val second = importer.import(plan)
        assertEquals(0, second.accountsInserted)
        assertEquals(0, second.conversationsInserted)
        assertEquals(0, second.messagesInserted)
        assertTrue(second.skipped > 0)
        assertEquals(before, importer.counts())
    }

    private fun plan() = LegacyMigrationImporter().plan(
        LegacyMigrationImporter().parse(fixture),
        LegacyMigrationJournal(),
    )
}
