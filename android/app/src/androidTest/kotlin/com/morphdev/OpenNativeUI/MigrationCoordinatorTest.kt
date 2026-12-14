package com.morphdev.OpenNativeUI

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.morphdev.OpenNativeUI.core.migration.LegacyMigrationException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class MigrationCoordinatorTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val fixture = """
    {
      "format": "nui.native-import.v1",
      "exportedAt": 1767225600,
      "accounts": [
        {
          "connectionId": "conn-1",
          "accountId": "acct-1",
          "backendKind": "openAI",
          "label": "Direct",
          "apiKey": "secret"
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
          "access_token": "secret",
          "messages": [
            {"id": "m1", "role": "user", "content": "Hello", "password": "secret"}
          ]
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
        context.getSharedPreferences("nui_migration", android.content.Context.MODE_PRIVATE)
            .edit().clear().commit()
        File(context.filesDir, "migration/imported.json").delete()
    }

    @Test
    fun importsJournalsStagesRedactedDataAndIsIdempotent() {
        val coordinator = MigrationCoordinator(context)
        val plan = coordinator.import(fixture)
        assertEquals(1, plan.accounts.size)
        assertEquals(1, plan.conversations.size)
        assertEquals(1, plan.skippedConversations)
        assertTrue(plan.droppedCredentials >= 3)

        val journal = coordinator.journal()
        assertTrue(journal.completed)
        assertEquals(listOf("conn-1|acct-1"), journal.accountKeys)
        assertEquals(listOf("conn-1|acct-1|conv-1"), journal.conversationKeys)

        val staged = File(context.filesDir, "migration/imported.json")
        assertTrue(staged.exists())
        val text = staged.readText()
        assertTrue(text.contains("conv-1"))
        assertFalse(text.contains("secret"))
        assertFalse(text.contains("access_token"))
        assertFalse(text.contains("password"))

        val second = coordinator.import(fixture)
        assertTrue(second.accounts.isEmpty())
        assertTrue(second.conversations.isEmpty())
        assertTrue(second.skippedJournalEntries >= 2)

        val summary = coordinator.summary(plan)
        assertTrue(summary.contains("1 conversations"))
        assertTrue(summary.contains("1 accounts"))
    }

    @Test
    fun malformedImportLeavesJournalEmpty() {
        val coordinator = MigrationCoordinator(context)
        try {
            coordinator.import("not json")
            throw AssertionError("Expected malformed import failure")
        } catch (_: LegacyMigrationException) {
            // expected
        }
        assertFalse(coordinator.journal().completed)
    }
}
