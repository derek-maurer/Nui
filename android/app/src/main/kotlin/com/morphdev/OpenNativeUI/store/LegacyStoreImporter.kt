package com.morphdev.OpenNativeUI.store

import androidx.room.withTransaction
import com.morphdev.OpenNativeUI.core.migration.LegacyImportPlan
import com.morphdev.OpenNativeUI.core.migration.LegacyImportConversation
import kotlinx.serialization.json.Json

data class LegacyStoreImportSummary(
    val accountsInserted: Int,
    val conversationsInserted: Int,
    val messagesInserted: Int,
    val skipped: Int,
)

/** Applies a legacy plan to Room v1 in one transaction with idempotent inserts. */
class LegacyStoreImporter(private val database: NuiDatabase) {
    suspend fun import(plan: LegacyImportPlan): LegacyStoreImportSummary {
        val dao = database.dao()
        var accounts = 0
        var conversations = 0
        var messages = 0
        var skipped = 0
        database.withTransaction {
            val knownAccounts = dao.accountKeys().toSet()
            val knownConversations = dao.conversationKeys().toSet()
            val knownMessages = dao.messageKeys().toSet()

            for (account in plan.accounts) {
                val recordKey = scopeKey(account.connectionId, account.accountId)
                if (recordKey in knownAccounts) {
                    skipped += 1
                    continue
                }
                dao.insertAccount(
                    AccountScopeEntity(
                        recordKey = recordKey,
                        connectionId = account.connectionId,
                        accountId = account.accountId,
                        backendKind = account.backendKind,
                        label = account.label,
                        needsReauth = account.needsReauth,
                        origin = "legacy-rn",
                    ),
                )
                accounts += 1
            }

            for (conversation in plan.conversations) {
                val conversationKey = conversationKey(conversation)
                if (conversationKey in knownConversations) {
                    skipped += 1
                    continue
                }
                dao.insertConversation(
                    ConversationEntity(
                        recordKey = conversationKey,
                        connectionId = conversation.connectionId,
                        accountId = conversation.accountId,
                        conversationId = conversation.conversationId,
                        ownership = conversation.ownership,
                        title = conversation.title,
                        model = conversation.model,
                        createdAtMs = 0,
                        updatedAtMs = conversation.updatedAtMs,
                        rawEnvelopeJson = conversation.raw.toString(),
                        origin = "legacy-rn",
                        sourceImportId = conversationKey,
                    ),
                )
                conversations += 1

                val inserted = mutableListOf<com.morphdev.OpenNativeUI.core.migration.LegacyImportMessage>()
                for (message in conversation.messages) {
                    val messageKey = messageKey(conversation, message.id)
                    if (messageKey in knownMessages) {
                        skipped += 1
                        continue
                    }
                    dao.insertMessage(
                        MessageEntity(
                            recordKey = messageKey,
                            connectionId = conversation.connectionId,
                            accountId = conversation.accountId,
                            conversationId = conversation.conversationId,
                            messageId = message.id,
                            parentMessageId = null,
                            role = message.role,
                            content = message.content,
                            createdAtMs = message.createdAtMs,
                            payloadJson = message.raw.toString(),
                            origin = "legacy-rn",
                            sourceImportId = conversationKey,
                        ),
                    )
                    inserted.add(message)
                    messages += 1
                }
                val insertedIds = inserted.map { it.id }.toSet()
                for (message in inserted) {
                    val parent = message.parentId ?: continue
                    if (parent !in insertedIds) continue
                    dao.setParent(
                        connectionId = conversation.connectionId,
                        accountId = conversation.accountId,
                        conversationId = conversation.conversationId,
                        messageId = message.id,
                        parent = parent,
                    )
                }
            }
        }
        return LegacyStoreImportSummary(accounts, conversations, messages, skipped)
    }

    suspend fun counts(): Triple<Int, Int, Int> {
        val dao = database.dao()
        return Triple(dao.accountCount(), dao.conversationCount(), dao.messageCount())
    }

    private fun scopeKey(connectionId: String, accountId: String) = "$connectionId|$accountId"

    private fun conversationKey(conversation: LegacyImportConversation) =
        "${conversation.connectionId}|${conversation.accountId}|${conversation.conversationId}"

    private fun messageKey(
        conversation: LegacyImportConversation,
        messageId: String,
    ) = "${conversation.connectionId}|${conversation.accountId}|" +
        "${conversation.conversationId}|$messageId"
}
