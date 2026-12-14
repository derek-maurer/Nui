package com.morphdev.OpenNativeUI.store

import androidx.room.Dao
import androidx.room.Database
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.RoomDatabase

@Dao
interface NuiDao {
    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insertAccount(account: AccountScopeEntity)

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insertConversation(conversation: ConversationEntity)

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insertMessage(message: MessageEntity)

    @Query("SELECT recordKey FROM account_scope")
    suspend fun accountKeys(): List<String>

    @Query("SELECT recordKey FROM conversation")
    suspend fun conversationKeys(): List<String>

    @Query("SELECT recordKey FROM message")
    suspend fun messageKeys(): List<String>

    @Query("SELECT * FROM message")
    suspend fun messages(): List<MessageEntity>

    @Query("SELECT * FROM conversation")
    suspend fun conversations(): List<ConversationEntity>

    @Query("SELECT * FROM account_scope")
    suspend fun accounts(): List<AccountScopeEntity>

    @Query(
        "UPDATE message SET parentMessageId = :parent " +
            "WHERE connectionId = :connectionId AND accountId = :accountId " +
            "AND conversationId = :conversationId AND messageId = :messageId",
    )
    suspend fun setParent(
        connectionId: String,
        accountId: String,
        conversationId: String,
        messageId: String,
        parent: String,
    )

    @Query("SELECT COUNT(*) FROM account_scope")
    suspend fun accountCount(): Int

    @Query("SELECT COUNT(*) FROM conversation")
    suspend fun conversationCount(): Int

    @Query("SELECT COUNT(*) FROM message")
    suspend fun messageCount(): Int

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insertAttachment(attachment: AttachmentEntity)

    @Query(
        "SELECT * FROM attachment WHERE connectionId = :connectionId " +
            "AND accountId = :accountId AND conversationId = :conversationId " +
            "AND messageId = :messageId ORDER BY ordinal",
    )
    suspend fun attachments(
        connectionId: String,
        accountId: String,
        conversationId: String,
        messageId: String,
    ): List<AttachmentEntity>

    @Query("UPDATE attachment SET status = :status WHERE recordKey = :recordKey")
    suspend fun updateAttachmentStatus(recordKey: String, status: String)

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insertTurn(turn: TurnEntity)

    @Query(
        "SELECT * FROM turn WHERE connectionId = :connectionId AND accountId = :accountId " +
            "AND conversationId = :conversationId AND state IN (:states) LIMIT 1",
    )
    suspend fun activeTurn(
        connectionId: String,
        accountId: String,
        conversationId: String,
        states: List<String> = listOf("preparing", "accepted", "streaming", "awaitingDecision"),
    ): TurnEntity?

    @Query("SELECT * FROM turn WHERE turnId = :turnId AND connectionId = :connectionId AND accountId = :accountId")
    suspend fun turn(turnId: String, connectionId: String, accountId: String): TurnEntity?

    @Query(
        "SELECT * FROM turn WHERE connectionId = :connectionId AND accountId = :accountId " +
            "AND state IN (:states) ORDER BY updatedAtMs DESC",
    )
    suspend fun activeTurns(
        connectionId: String,
        accountId: String,
        states: List<String> = listOf("preparing", "accepted", "streaming", "awaitingDecision"),
    ): List<TurnEntity>

    @Query(
        "UPDATE turn SET state = :state, error = :error, updatedAtMs = :updatedAtMs, " +
            "terminalAtMs = :terminalAtMs WHERE recordKey = :recordKey",
    )
    suspend fun closeTurn(
        recordKey: String,
        state: String,
        error: String?,
        updatedAtMs: Long,
        terminalAtMs: Long?,
    )

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun saveQueuedMessage(queued: QueuedMessageEntity)

    @Query(
        "SELECT * FROM queued_message WHERE connectionId = :connectionId " +
            "AND accountId = :accountId AND conversationId = :conversationId",
    )
    suspend fun queuedMessage(
        connectionId: String,
        accountId: String,
        conversationId: String,
    ): QueuedMessageEntity?

    @Query(
        "DELETE FROM queued_message WHERE connectionId = :connectionId " +
            "AND accountId = :accountId AND conversationId = :conversationId",
    )
    suspend fun clearQueue(connectionId: String, accountId: String, conversationId: String)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun saveRemoteResource(resource: RemoteResourceEntity)

    @Query("SELECT * FROM remote_resource WHERE recordKey = :recordKey")
    suspend fun resource(recordKey: String): RemoteResourceEntity?

    @Query(
        "SELECT * FROM remote_resource WHERE connectionId = :connectionId " +
            "AND accountId = :accountId AND kind = :kind ORDER BY lastUsedAtMs DESC",
    )
    suspend fun resources(
        connectionId: String,
        accountId: String,
        kind: String,
    ): List<RemoteResourceEntity>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun saveAccountPreference(preference: AccountPreferenceEntity)

    @Query(
        "SELECT * FROM account_preference WHERE connectionId = :connectionId " +
            "AND accountId = :accountId",
    )
    suspend fun accountPreference(
        connectionId: String,
        accountId: String,
    ): AccountPreferenceEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun saveModelPreference(preference: ModelPreferenceEntity)

    @Query(
        "DELETE FROM model_preference WHERE connectionId = :connectionId " +
            "AND accountId = :accountId AND modelId = :modelId",
    )
    suspend fun deleteModelPreference(
        connectionId: String,
        accountId: String,
        modelId: String,
    )

    @Query(
        "SELECT * FROM model_preference WHERE connectionId = :connectionId " +
            "AND accountId = :accountId ORDER BY pinnedOrder ASC",
    )
    suspend fun modelPreferences(
        connectionId: String,
        accountId: String,
    ): List<ModelPreferenceEntity>

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insertGatewayDecision(decision: GatewayDecisionEntity)

    @Query(
        "SELECT * FROM gateway_decision WHERE connectionId = :connectionId " +
            "AND accountId = :accountId AND sessionId = :sessionId AND resolved = 0 " +
            "ORDER BY createdAtMs DESC",
    )
    suspend fun gatewayDecisions(
        connectionId: String,
        accountId: String,
        sessionId: String,
    ): List<GatewayDecisionEntity>

    @Query(
        "SELECT * FROM gateway_decision WHERE connectionId = :connectionId " +
            "AND accountId = :accountId AND resolved = 0 ORDER BY createdAtMs DESC",
    )
    suspend fun unresolvedGatewayDecisions(
        connectionId: String,
        accountId: String,
    ): List<GatewayDecisionEntity>

    @Query(
        "DELETE FROM gateway_decision WHERE connectionId = :connectionId " +
            "AND accountId = :accountId AND resolved = 0 AND createdAtMs < :cutoff",
    )
    suspend fun deleteExpiredGatewayDecisions(
        connectionId: String,
        accountId: String,
        cutoff: Long,
    )

    @Query(
        "SELECT recordKey FROM gateway_decision WHERE connectionId = :connectionId " +
            "AND accountId = :accountId AND resolved = 0 " +
            "ORDER BY createdAtMs DESC LIMIT -1 OFFSET :keep",
    )
    suspend fun gatewayDecisionKeysBeyond(
        connectionId: String,
        accountId: String,
        keep: Int,
    ): List<String>

    @Query("DELETE FROM gateway_decision WHERE recordKey IN (:keys)")
    suspend fun deleteGatewayDecisionsByKey(keys: List<String>)

    @Query("UPDATE gateway_decision SET resolved = 1 WHERE recordKey = :recordKey")
    suspend fun resolveGatewayDecision(recordKey: String)

    @Query(
        "DELETE FROM gateway_decision WHERE connectionId = :connectionId " +
            "AND accountId = :accountId AND sessionId = :sessionId",
    )
    suspend fun deleteGatewayDecisions(connectionId: String, accountId: String, sessionId: String)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertConversation(conversation: ConversationEntity)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertMessage(message: MessageEntity)

    @Query(
        "SELECT * FROM conversation WHERE connectionId = :connectionId " +
            "AND accountId = :accountId ORDER BY updatedAtMs DESC",
    )
    suspend fun conversationsForAccount(
        connectionId: String,
        accountId: String,
    ): List<ConversationEntity>

    @Query(
        "SELECT * FROM message WHERE connectionId = :connectionId AND accountId = :accountId " +
            "AND conversationId = :conversationId ORDER BY createdAtMs, messageId",
    )
    suspend fun messagesForConversation(
        connectionId: String,
        accountId: String,
        conversationId: String,
    ): List<MessageEntity>

    @Query(
        "DELETE FROM attachment WHERE connectionId = :connectionId AND accountId = :accountId " +
            "AND conversationId = :conversationId",
    )
    suspend fun deleteConversationAttachments(
        connectionId: String,
        accountId: String,
        conversationId: String,
    )

    @Query(
        "DELETE FROM message WHERE connectionId = :connectionId AND accountId = :accountId " +
            "AND conversationId = :conversationId",
    )
    suspend fun deleteConversationMessages(
        connectionId: String,
        accountId: String,
        conversationId: String,
    )

    @Query(
        "DELETE FROM conversation WHERE connectionId = :connectionId AND accountId = :accountId " +
            "AND conversationId = :conversationId",
    )
    suspend fun deleteConversationRow(
        connectionId: String,
        accountId: String,
        conversationId: String,
    )

    @Query(
        "UPDATE conversation SET title = :title WHERE connectionId = :connectionId " +
            "AND accountId = :accountId AND conversationId = :conversationId",
    )
    suspend fun renameConversation(
        connectionId: String,
        accountId: String,
        conversationId: String,
        title: String,
    )

    @Query("DELETE FROM attachment WHERE connectionId = :connectionId AND accountId = :accountId")
    suspend fun deleteAttachments(connectionId: String, accountId: String)

    @Query("DELETE FROM turn WHERE connectionId = :connectionId AND accountId = :accountId")
    suspend fun deleteTurns(connectionId: String, accountId: String)

    @Query("DELETE FROM queued_message WHERE connectionId = :connectionId AND accountId = :accountId")
    suspend fun deleteQueues(connectionId: String, accountId: String)

    @Query("DELETE FROM remote_resource WHERE connectionId = :connectionId AND accountId = :accountId")
    suspend fun deleteResources(connectionId: String, accountId: String)

    @Query("DELETE FROM account_preference WHERE connectionId = :connectionId AND accountId = :accountId")
    suspend fun deleteAccountPreferences(connectionId: String, accountId: String)

    @Query("DELETE FROM model_preference WHERE connectionId = :connectionId AND accountId = :accountId")
    suspend fun deleteModelPreferences(connectionId: String, accountId: String)

    @Query("DELETE FROM gateway_decision WHERE connectionId = :connectionId AND accountId = :accountId")
    suspend fun deleteGatewayDecisionsForAccount(connectionId: String, accountId: String)

    @Query("DELETE FROM message WHERE connectionId = :connectionId AND accountId = :accountId")
    suspend fun deleteMessages(connectionId: String, accountId: String)

    @Query("DELETE FROM conversation WHERE connectionId = :connectionId AND accountId = :accountId")
    suspend fun deleteConversations(connectionId: String, accountId: String)

    @Query("DELETE FROM account_scope WHERE connectionId = :connectionId AND accountId = :accountId")
    suspend fun deleteAccountScope(connectionId: String, accountId: String)
}

@Database(
    entities = [
        AccountScopeEntity::class,
        ConversationEntity::class,
        MessageEntity::class,
        AttachmentEntity::class,
        TurnEntity::class,
        QueuedMessageEntity::class,
        RemoteResourceEntity::class,
        AccountPreferenceEntity::class,
        ModelPreferenceEntity::class,
        GatewayDecisionEntity::class,
    ],
    version = 1,
    exportSchema = false,
)
abstract class NuiDatabase : RoomDatabase() {
    abstract fun dao(): NuiDao
}
