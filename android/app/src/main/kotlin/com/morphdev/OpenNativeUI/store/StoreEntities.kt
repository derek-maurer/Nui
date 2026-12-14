package com.morphdev.OpenNativeUI.store

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.ForeignKey
import androidx.room.Index

@Entity(
    tableName = "account_scope",
    primaryKeys = ["connectionId", "accountId"],
    indices = [Index(value = ["recordKey"], unique = true)],
)
data class AccountScopeEntity(
    @ColumnInfo(name = "recordKey") val recordKey: String,
    val connectionId: String,
    val accountId: String,
    val backendKind: String,
    val label: String,
    val registryRevision: Int = 0,
    val needsReauth: Boolean,
    val cachedUserJson: String? = null,
    val origin: String,
    val createdAtMs: Long = 0,
    val updatedAtMs: Long = 0,
)

@Entity(
    tableName = "conversation",
    primaryKeys = ["connectionId", "accountId", "conversationId"],
    indices = [
        Index(value = ["recordKey"], unique = true),
        Index(value = ["connectionId", "accountId", "updatedAtMs"]),
    ],
    foreignKeys = [
        ForeignKey(
            entity = AccountScopeEntity::class,
            parentColumns = ["connectionId", "accountId"],
            childColumns = ["connectionId", "accountId"],
            onDelete = ForeignKey.CASCADE,
        ),
    ],
)
data class ConversationEntity(
    @ColumnInfo(name = "recordKey") val recordKey: String,
    val connectionId: String,
    val accountId: String,
    val conversationId: String,
    val ownership: String,
    val title: String,
    val model: String,
    val createdAtMs: Long,
    val updatedAtMs: Long,
    val pinned: Boolean = false,
    val archived: Boolean = false,
    val rawEnvelopeJson: String,
    val origin: String,
    val sourceImportId: String? = null,
)

@Entity(
    tableName = "message",
    primaryKeys = ["connectionId", "accountId", "conversationId", "messageId"],
    indices = [
        Index(value = ["recordKey"], unique = true),
        Index(value = ["connectionId", "accountId", "conversationId", "createdAtMs"]),
    ],
    foreignKeys = [
        ForeignKey(
            entity = ConversationEntity::class,
            parentColumns = ["connectionId", "accountId", "conversationId"],
            childColumns = ["connectionId", "accountId", "conversationId"],
            onDelete = ForeignKey.CASCADE,
        ),
    ],
)
data class MessageEntity(
    @ColumnInfo(name = "recordKey") val recordKey: String,
    val connectionId: String,
    val accountId: String,
    val conversationId: String,
    val messageId: String,
    val parentMessageId: String? = null,
    val role: String,
    val content: String,
    val createdAtMs: Long,
    val model: String? = null,
    val doneState: Int = 1,
    val payloadJson: String,
    val origin: String,
    val sourceImportId: String? = null,
)

@Entity(
    tableName = "attachment",
    primaryKeys = ["connectionId", "accountId", "conversationId", "messageId", "attachmentKey"],
    indices = [Index(value = ["recordKey"], unique = true)],
    foreignKeys = [
        ForeignKey(
            entity = MessageEntity::class,
            parentColumns = ["connectionId", "accountId", "conversationId", "messageId"],
            childColumns = ["connectionId", "accountId", "conversationId", "messageId"],
            onDelete = ForeignKey.CASCADE,
        ),
    ],
)
data class AttachmentEntity(
    val recordKey: String,
    val connectionId: String,
    val accountId: String,
    val conversationId: String,
    val messageId: String,
    val attachmentKey: String,
    val ordinal: Int = 0,
    val serverId: String? = null,
    val name: String,
    val sizeBytes: Long = 0,
    val status: String = "ready",
    val uri: String? = null,
    val mimeType: String? = null,
    val payloadJson: String = "{}",
)

@Entity(
    tableName = "turn",
    primaryKeys = ["connectionId", "accountId", "turnId"],
    indices = [
        Index(value = ["recordKey"], unique = true),
        Index(value = ["connectionId", "accountId", "conversationId", "state"]),
    ],
    foreignKeys = [
        ForeignKey(
            entity = ConversationEntity::class,
            parentColumns = ["connectionId", "accountId", "conversationId"],
            childColumns = ["connectionId", "accountId", "conversationId"],
            onDelete = ForeignKey.CASCADE,
        ),
    ],
)
data class TurnEntity(
    val recordKey: String,
    val connectionId: String,
    val accountId: String,
    val turnId: String,
    val conversationId: String,
    val userMessageId: String,
    val assistantMessageId: String,
    val state: String = "preparing",
    val updatedAtMs: Long = 0,
    val terminalAtMs: Long? = null,
    val error: String? = null,
)

@Entity(
    tableName = "queued_message",
    primaryKeys = ["connectionId", "accountId", "conversationId"],
    indices = [Index(value = ["recordKey"], unique = true)],
    foreignKeys = [
        ForeignKey(
            entity = ConversationEntity::class,
            parentColumns = ["connectionId", "accountId", "conversationId"],
            childColumns = ["connectionId", "accountId", "conversationId"],
            onDelete = ForeignKey.CASCADE,
        ),
    ],
)
data class QueuedMessageEntity(
    val recordKey: String,
    val connectionId: String,
    val accountId: String,
    val conversationId: String,
    val queueMessageId: String,
    val content: String,
    val attachmentsJson: String = "[]",
    val createdAtMs: Long = 0,
)

@Entity(
    tableName = "remote_resource",
    primaryKeys = ["connectionId", "accountId", "kind", "resourceId"],
    indices = [Index(value = ["recordKey"], unique = true)],
    foreignKeys = [
        ForeignKey(
            entity = AccountScopeEntity::class,
            parentColumns = ["connectionId", "accountId"],
            childColumns = ["connectionId", "accountId"],
            onDelete = ForeignKey.CASCADE,
        ),
    ],
)
data class RemoteResourceEntity(
    val recordKey: String,
    val connectionId: String,
    val accountId: String,
    val kind: String,
    val resourceId: String,
    val representation: String = "detail",
    val payloadJson: String,
    val fetchedAtMs: Long = 0,
    val refreshAfterMs: Long = 0,
    val lastUsedAtMs: Long = 0,
    val etag: String? = null,
)

@Entity(
    tableName = "account_preference",
    primaryKeys = ["connectionId", "accountId"],
    indices = [Index(value = ["recordKey"], unique = true)],
    foreignKeys = [
        ForeignKey(
            entity = AccountScopeEntity::class,
            parentColumns = ["connectionId", "accountId"],
            childColumns = ["connectionId", "accountId"],
            onDelete = ForeignKey.CASCADE,
        ),
    ],
)
data class AccountPreferenceEntity(
    val recordKey: String,
    val connectionId: String,
    val accountId: String,
    val selectedModelId: String? = null,
    val defaultModelId: String? = null,
    val updatedAtMs: Long = 0,
)

@Entity(
    tableName = "model_preference",
    primaryKeys = ["connectionId", "accountId", "modelId"],
    indices = [Index(value = ["recordKey"], unique = true)],
    foreignKeys = [
        ForeignKey(
            entity = AccountScopeEntity::class,
            parentColumns = ["connectionId", "accountId"],
            childColumns = ["connectionId", "accountId"],
            onDelete = ForeignKey.CASCADE,
        ),
    ],
)
data class ModelPreferenceEntity(
    val recordKey: String,
    val connectionId: String,
    val accountId: String,
    val modelId: String,
    val thinkingJson: String? = null,
    val pinnedOrder: Int? = null,
    val updatedAtMs: Long = 0,
)

@Entity(
    tableName = "gateway_decision",
    primaryKeys = ["connectionId", "accountId", "sessionId", "decisionId"],
    indices = [Index(value = ["recordKey"], unique = true)],
    foreignKeys = [
        ForeignKey(
            entity = AccountScopeEntity::class,
            parentColumns = ["connectionId", "accountId"],
            childColumns = ["connectionId", "accountId"],
            onDelete = ForeignKey.CASCADE,
        ),
    ],
)
data class GatewayDecisionEntity(
    val recordKey: String,
    val connectionId: String,
    val accountId: String,
    val sessionId: String,
    val decisionId: String,
    val kind: String,
    val payloadJson: String,
    val createdAtMs: Long = 0,
    val expiresAtMs: Long = 0,
    val resolved: Boolean = false,
)
