package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.migration.LegacyMigrationException
import com.morphdev.OpenNativeUI.core.migration.LegacyMigrationImporter
import com.morphdev.OpenNativeUI.core.migration.LegacyMigrationJournal
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class LegacyImportContractTest {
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
          "needsReauth": true,
          "unknownAccountField": {"keep": true},
          "apiKey": "secret"
        },
        {
          "connectionId": "conn-1",
          "accountId": "acct-1",
          "backendKind": "openAI"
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
          "access_token": "dropped",
          "messages": [
            {
              "id": "m1",
              "role": "user",
              "content": "Hello",
              "createdAt": 1767225600,
              "unknownMessageField": true,
              "password": "dropped"
            },
            {
              "id": "m2",
              "parentId": "m1",
              "role": "assistant",
              "content": "Hi",
              "createdAtMs": 1767225601000
            }
          ]
        },
        {
          "connectionId": "conn-1",
          "accountId": "acct-1",
          "conversationId": "server-1",
          "backendKind": "openWebUI",
          "ownership": "remote",
          "title": "Server chat"
        },
        {
          "connectionId": "conn-1",
          "accountId": "acct-2",
          "conversationId": "conv-1",
          "backendKind": "ollama",
          "ownership": "local",
          "title": "Other account"
        }
      ]
    }
    """

    @Test
    fun parsePreservesUnknownFieldsAndNormalizesTimestamps() {
        val envelope = LegacyMigrationImporter().parse(fixture)
        assertEquals(1_767_225_600_000L, envelope.exportedAtMs)
        assertEquals(2, envelope.accounts.size)
        val account = envelope.accounts.first()
        assertEquals("conn-1|acct-1", account.scopeKey)
        assertNotNull(account.raw["unknownAccountField"])
        assertNull(account.raw["apiKey"])
        assertTrue(envelope.droppedCredentials >= 3)

        val conversation = envelope.conversations.first {
            it.conversationId == "conv-1" && it.accountId == "acct-1"
        }
        assertEquals(1_767_225_600_000L, conversation.updatedAtMs)
        assertNotNull(conversation.raw["custom"])
        assertNull(conversation.raw["access_token"])
        assertEquals(2, conversation.messages.size)
        assertNotNull(conversation.messages[0].raw["unknownMessageField"])
        assertNull(conversation.messages[0].raw["password"])
        assertEquals("m1", conversation.messages[1].parentId)
        assertEquals(1_767_225_601_000L, conversation.messages[1].createdAtMs)
    }

    @Test
    fun planKeepsOnlyDirectLocalConversationsAndIsolatesAccounts() {
        val importer = LegacyMigrationImporter()
        val envelope = importer.parse(fixture)
        val plan = importer.plan(envelope, LegacyMigrationJournal())

        assertEquals(1, plan.accounts.size)
        assertEquals(2, plan.conversations.size)
        assertEquals(1, plan.skippedConversations)
        assertEquals(1, plan.skippedJournalEntries)
        assertEquals(
            setOf("conn-1|acct-1|conv-1", "conn-1|acct-2|conv-1"),
            plan.conversations.map { it.recordKey }.toSet(),
        )
    }

    @Test
    fun commitIsIdempotentAndResumable() {
        val importer = LegacyMigrationImporter()
        val envelope = importer.parse(fixture)
        var journal = LegacyMigrationJournal()
        val first = importer.plan(envelope, journal)
        journal = importer.commit(first, journal)
        assertTrue(journal.completed)
        assertEquals(listOf("conn-1|acct-1"), journal.accountKeys)
        assertEquals(2, journal.conversationKeys.size)

        val second = importer.plan(envelope, journal)
        assertTrue(second.accounts.isEmpty())
        assertTrue(second.conversations.isEmpty())
        assertEquals(4, second.skippedJournalEntries)

        val decoded = LegacyMigrationJournal.fromJson(journal.toJson())
        assertEquals(journal, decoded)
    }

    @Test
    fun redactionIsRecursive() {
        val importer = LegacyMigrationImporter()
        val value = kotlinx.serialization.json.Json.parseToJsonElement(
            """{"keep":"x","nested":[{"secret":"drop","stay":1}],"authorization":"drop"}""",
        )
        val (redacted, dropped) = importer.redact(value)
        assertEquals(2, dropped)
        val objectValue = redacted.jsonObject
        assertEquals("x", objectValue["keep"]?.jsonPrimitive?.content)
        assertNull(objectValue["authorization"])
        val nested = objectValue["nested"]?.jsonArray?.first()?.jsonObject
        assertNull(nested?.get("secret"))
        assertNotNull(nested?.get("stay"))
    }

    @Test
    fun journalWithoutKeysDecodesDefaults() {
        val empty = LegacyMigrationJournal.fromJson(null)
        assertTrue(!empty.completed)
        assertTrue(empty.accountKeys.isEmpty())
        assertTrue(empty.conversationKeys.isEmpty())
    }

    @Test
    fun rejectsUnsupportedFormatAndMalformedJson() {
        try {
            LegacyMigrationImporter().parse("""{"format":"other"}""")
            fail("Expected unsupported format")
        } catch (error: LegacyMigrationException) {
            assertTrue(error.message!!.contains("Unsupported import format"))
        }
        try {
            LegacyMigrationImporter().parse("not json")
            fail("Expected malformed JSON")
        } catch (error: LegacyMigrationException) {
            assertTrue(error.message!!.contains("not valid JSON"))
        }
    }
}
