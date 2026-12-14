package com.morphdev.OpenNativeUI.core.migration

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put

data class LegacyImportAccount(
    val connectionId: String,
    val accountId: String,
    val backendKind: String,
    val label: String,
    val needsReauth: Boolean,
    val raw: JsonObject,
) {
    val scopeKey: String get() = "$connectionId|$accountId"
}

data class LegacyImportMessage(
    val id: String,
    val parentId: String?,
    val role: String,
    val content: String,
    val createdAtMs: Long,
    val raw: JsonObject,
)

data class LegacyImportConversation(
    val connectionId: String,
    val accountId: String,
    val conversationId: String,
    val backendKind: String,
    val ownership: String,
    val title: String,
    val model: String,
    val updatedAtMs: Long,
    val raw: JsonObject,
    val messages: List<LegacyImportMessage>,
) {
    val scopeKey: String get() = "$connectionId|$accountId"
    val recordKey: String get() = "$scopeKey|$conversationId"
}

data class LegacyImportEnvelope(
    val exportedAtMs: Long?,
    val accounts: List<LegacyImportAccount>,
    val conversations: List<LegacyImportConversation>,
    val droppedCredentials: Int,
)

data class LegacyMigrationJournal(
    val completed: Boolean = false,
    val accountKeys: List<String> = emptyList(),
    val conversationKeys: List<String> = emptyList(),
) {
    val accountKeySet: Set<String> get() = accountKeys.toSet()
    val conversationKeySet: Set<String> get() = conversationKeys.toSet()

    fun toJson(): String = buildJsonObject {
        put("completed", completed)
        put("accountKeys", buildJsonArray { accountKeys.forEach { add(JsonPrimitive(it)) } })
        put(
            "conversationKeys",
            buildJsonArray { conversationKeys.forEach { add(JsonPrimitive(it)) } },
        )
    }.toString()

    companion object {
        fun fromJson(text: String?): LegacyMigrationJournal {
            if (text.isNullOrBlank()) return LegacyMigrationJournal()
            val root = runCatching { Json.parseToJsonElement(text).jsonObject }.getOrNull()
                ?: return LegacyMigrationJournal()
            return LegacyMigrationJournal(
                completed = root["completed"]?.jsonPrimitive?.booleanOrNull ?: false,
                accountKeys = root["accountKeys"]?.jsonArray
                    ?.mapNotNull { it.jsonPrimitive.contentOrNull } ?: emptyList(),
                conversationKeys = root["conversationKeys"]?.jsonArray
                    ?.mapNotNull { it.jsonPrimitive.contentOrNull } ?: emptyList(),
            )
        }
    }
}

data class LegacyImportPlan(
    val accounts: List<LegacyImportAccount>,
    val conversations: List<LegacyImportConversation>,
    val skippedConversations: Int,
    val droppedCredentials: Int,
    val skippedJournalEntries: Int,
)

class LegacyMigrationException(message: String) : Exception(message)

/**
 * Parses `nui.native-import.v1` and plans an idempotent, account-scoped import.
 * Credentials are stripped and Open WebUI/Hermes remote history is never imported.
 */
class LegacyMigrationImporter {
    fun parse(text: String): LegacyImportEnvelope {
        val root = try {
            Json.parseToJsonElement(text).jsonObject
        } catch (_: Exception) {
            throw LegacyMigrationException("The import file is not valid JSON.")
        }
        val format = root["format"]?.jsonPrimitive?.contentOrNull
            ?: root["version"]?.jsonPrimitive?.contentOrNull
        if (format != FORMAT && format != "1") {
            throw LegacyMigrationException("Unsupported import format; expected $FORMAT.")
        }

        var dropped = 0
        val accounts = mutableListOf<LegacyImportAccount>()
        for (element in (root["accounts"] as? JsonArray).orEmpty()) {
            val redacted = redact(element)
            dropped += redacted.second
            val objectValue = redacted.first as? JsonObject ?: continue
            val connectionId = objectValue["connectionId"]?.jsonPrimitive?.contentOrNull
            val accountId = objectValue["accountId"]?.jsonPrimitive?.contentOrNull
            if (connectionId.isNullOrEmpty() || accountId.isNullOrEmpty()) continue
            accounts.add(
                LegacyImportAccount(
                    connectionId = connectionId,
                    accountId = accountId,
                    backendKind = objectValue["backendKind"]?.jsonPrimitive?.contentOrNull
                        ?.lowercase() ?: "openwebui",
                    label = objectValue["label"]?.jsonPrimitive?.contentOrNull.orEmpty(),
                    needsReauth = objectValue["needsReauth"]?.jsonPrimitive?.booleanOrNull ?: true,
                    raw = objectValue,
                ),
            )
        }

        val conversations = mutableListOf<LegacyImportConversation>()
        for (element in (root["conversations"] as? JsonArray).orEmpty()) {
            val redacted = redact(element)
            dropped += redacted.second
            val objectValue = redacted.first as? JsonObject ?: continue
            val connectionId = objectValue["connectionId"]?.jsonPrimitive?.contentOrNull
            val accountId = objectValue["accountId"]?.jsonPrimitive?.contentOrNull
            val conversationId = objectValue["conversationId"]?.jsonPrimitive?.contentOrNull
            if (connectionId.isNullOrEmpty() ||
                accountId.isNullOrEmpty() ||
                conversationId.isNullOrEmpty()
            ) {
                continue
            }
            val messages = mutableListOf<LegacyImportMessage>()
            for (messageElement in (objectValue["messages"] as? JsonArray).orEmpty()) {
                val messageRedacted = redact(messageElement)
                dropped += messageRedacted.second
                val message = messageRedacted.first as? JsonObject ?: continue
                val id = message["id"]?.jsonPrimitive?.contentOrNull
                val role = message["role"]?.jsonPrimitive?.contentOrNull
                if (id.isNullOrEmpty() || role.isNullOrEmpty()) continue
                messages.add(
                    LegacyImportMessage(
                        id = id,
                        parentId = message["parentId"]?.jsonPrimitive?.contentOrNull,
                        role = role,
                        content = message["content"]?.jsonPrimitive?.contentOrNull.orEmpty(),
                        createdAtMs = timestampMs(
                            message["createdAtMs"] ?: message["createdAt"],
                        ) ?: 0,
                        raw = message,
                    ),
                )
            }
            conversations.add(
                LegacyImportConversation(
                    connectionId = connectionId,
                    accountId = accountId,
                    conversationId = conversationId,
                    backendKind = objectValue["backendKind"]?.jsonPrimitive?.contentOrNull
                        ?.lowercase() ?: "openai",
                    ownership = objectValue["ownership"]?.jsonPrimitive?.contentOrNull
                        ?.lowercase() ?: "local",
                    title = objectValue["title"]?.jsonPrimitive?.contentOrNull
                        ?: "Imported Chat",
                    model = objectValue["model"]?.jsonPrimitive?.contentOrNull.orEmpty(),
                    updatedAtMs = timestampMs(
                        objectValue["updatedAtMs"] ?: objectValue["updatedAt"],
                    ) ?: 0,
                    raw = objectValue,
                    messages = messages,
                ),
            )
        }
        return LegacyImportEnvelope(
            exportedAtMs = timestampMs(root["exportedAtMs"] ?: root["exportedAt"]),
            accounts = accounts,
            conversations = conversations,
            droppedCredentials = dropped,
        )
    }

    fun plan(
        envelope: LegacyImportEnvelope,
        journal: LegacyMigrationJournal,
    ): LegacyImportPlan {
        val knownAccounts = journal.accountKeySet
        val knownConversations = journal.conversationKeySet
        val accountKeys = mutableSetOf<String>()
        val conversationKeys = mutableSetOf<String>()
        var skipped = 0
        var skippedJournal = 0

        val accounts = envelope.accounts.filter { account ->
            if (account.scopeKey in knownAccounts || !accountKeys.add(account.scopeKey)) {
                skippedJournal += 1
                false
            } else {
                true
            }
        }
        val conversations = mutableListOf<LegacyImportConversation>()
        for (conversation in envelope.conversations) {
            if (conversation.backendKind !in DIRECT_BACKENDS || conversation.ownership != "local") {
                skipped += 1
                continue
            }
            if (conversation.recordKey in knownConversations ||
                !conversationKeys.add(conversation.recordKey)
            ) {
                skippedJournal += 1
                continue
            }
            conversations.add(conversation)
        }
        return LegacyImportPlan(
            accounts = accounts,
            conversations = conversations,
            skippedConversations = skipped,
            droppedCredentials = envelope.droppedCredentials,
            skippedJournalEntries = skippedJournal,
        )
    }

    fun commit(
        plan: LegacyImportPlan,
        journal: LegacyMigrationJournal,
    ): LegacyMigrationJournal = journal.copy(
        completed = true,
        accountKeys = journal.accountKeys + plan.accounts.map { it.scopeKey },
        conversationKeys = journal.conversationKeys + plan.conversations.map { it.recordKey },
    )

    fun redact(value: JsonElement): Pair<JsonElement, Int> = when (value) {
        is JsonObject -> {
            var dropped = 0
            val result = buildJsonObject {
                for ((key, entry) in value) {
                    if (key.lowercase() in CREDENTIAL_KEYS) {
                        dropped += 1
                        continue
                    }
                    val redacted = redact(entry)
                    put(key, redacted.first)
                    dropped += redacted.second
                }
            }
            result to dropped
        }
        is JsonArray -> {
            var dropped = 0
            val result = buildJsonArray {
                for (entry in value) {
                    val redacted = redact(entry)
                    add(redacted.first)
                    dropped += redacted.second
                }
            }
            result to dropped
        }
        else -> value to 0
    }

    private fun timestampMs(value: JsonElement?): Long? {
        val raw = (value as? JsonPrimitive)?.longOrNull ?: return null
        return if (raw > 0 && raw < 100_000_000_000) raw * 1_000 else raw
    }

    companion object {
        const val FORMAT = "nui.native-import.v1"
        val DIRECT_BACKENDS = setOf("openai", "openrouter", "ollama")
        val CREDENTIAL_KEYS = setOf(
            "token", "access_token", "refresh_token", "password", "secret",
            "client_secret", "cookie", "authorization", "api_key", "apikey",
            "private_key", "privatekey", "session",
        )
    }
}
