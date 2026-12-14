package com.morphdev.OpenNativeUI.store

/** Runtime helpers that need read-modify-write semantics over the DAO. */
class NuiStoreRepository(private val dao: NuiDao) {
    suspend fun conversations(
        connectionId: String,
        accountId: String,
    ): List<ConversationEntity> = dao.conversationsForAccount(connectionId, accountId)

    suspend fun messages(
        connectionId: String,
        accountId: String,
        conversationId: String,
    ): List<MessageEntity> = dao.messagesForConversation(connectionId, accountId, conversationId)

    suspend fun upsertConversation(conversation: ConversationEntity) =
        dao.upsertConversation(conversation)

    suspend fun upsertMessage(message: MessageEntity) = dao.upsertMessage(message)

    suspend fun deleteConversation(
        connectionId: String,
        accountId: String,
        conversationId: String,
    ) {
        dao.deleteConversationAttachments(connectionId, accountId, conversationId)
        dao.deleteConversationMessages(connectionId, accountId, conversationId)
        dao.deleteConversationRow(connectionId, accountId, conversationId)
    }

    suspend fun renameConversation(
        connectionId: String,
        accountId: String,
        conversationId: String,
        title: String,
    ) = dao.renameConversation(connectionId, accountId, conversationId, title)

    suspend fun accountPreference(
        connectionId: String,
        accountId: String,
    ): AccountPreferenceEntity? = dao.accountPreference(connectionId, accountId)

    suspend fun ensureAccount(account: AccountScopeEntity) =
        dao.insertAccount(account)

    suspend fun saveAccountPreference(preference: AccountPreferenceEntity) =
        dao.saveAccountPreference(preference)

    suspend fun modelPreferences(
        connectionId: String,
        accountId: String,
    ): List<ModelPreferenceEntity> = dao.modelPreferences(connectionId, accountId)

    suspend fun saveModelPreference(preference: ModelPreferenceEntity) =
        dao.saveModelPreference(preference)

    suspend fun deleteModelPreference(
        connectionId: String,
        accountId: String,
        modelId: String,
    ) = dao.deleteModelPreference(connectionId, accountId, modelId)

    suspend fun saveTurn(turn: TurnEntity) = dao.insertTurn(turn)

    suspend fun activeTurns(
        connectionId: String,
        accountId: String,
    ): List<TurnEntity> = dao.activeTurns(connectionId, accountId)

    suspend fun attachments(
        connectionId: String,
        accountId: String,
        conversationId: String,
        messageId: String,
    ): List<AttachmentEntity> = dao.attachments(connectionId, accountId, conversationId, messageId)

    suspend fun saveAttachment(attachment: AttachmentEntity) = dao.insertAttachment(attachment)

    suspend fun saveQueuedMessage(queued: QueuedMessageEntity) = dao.saveQueuedMessage(queued)

    suspend fun queuedMessage(
        connectionId: String,
        accountId: String,
        conversationId: String,
    ): QueuedMessageEntity? = dao.queuedMessage(connectionId, accountId, conversationId)

    suspend fun clearQueue(connectionId: String, accountId: String, conversationId: String) =
        dao.clearQueue(connectionId, accountId, conversationId)

    suspend fun saveGatewayDecision(decision: GatewayDecisionEntity) =
        dao.insertGatewayDecision(decision)

    suspend fun unresolvedGatewayDecisions(
        connectionId: String,
        accountId: String,
    ): List<GatewayDecisionEntity> = dao.unresolvedGatewayDecisions(connectionId, accountId)

    suspend fun resolveGatewayDecision(recordKey: String) = dao.resolveGatewayDecision(recordKey)

    /** Contract bounds: newest 64 unresolved decisions and a 24-hour TTL. */
    suspend fun pruneGatewayDecisions(
        connectionId: String,
        accountId: String,
        nowMs: Long = System.currentTimeMillis(),
    ) {
        val cutoff = nowMs - GATEWAY_DECISION_TTL_MS
        dao.deleteExpiredGatewayDecisions(connectionId, accountId, cutoff)
        val extra = dao.gatewayDecisionKeysBeyond(
            connectionId,
            accountId,
            GATEWAY_DECISION_LIMIT,
        )
        if (extra.isNotEmpty()) {
            dao.deleteGatewayDecisionsByKey(extra)
        }
    }

    private companion object {
        const val GATEWAY_DECISION_LIMIT = 64
        const val GATEWAY_DECISION_TTL_MS = 24L * 60L * 60L * 1_000L
    }

    suspend fun saveRemoteResource(resource: RemoteResourceEntity) =
        dao.saveRemoteResource(resource)

    suspend fun resources(
        connectionId: String,
        accountId: String,
        kind: String,
    ): List<RemoteResourceEntity> = dao.resources(connectionId, accountId, kind)

    suspend fun closeTurn(
        recordKey: String,
        state: String,
        error: String?,
        updatedAtMs: Long,
        terminalAtMs: Long?,
    ) = dao.closeTurn(recordKey, state, error, updatedAtMs, terminalAtMs)

    /** Summary rows never overwrite an existing detail representation. */
    suspend fun upsertRemoteResource(resource: RemoteResourceEntity): Boolean {
        val existing = dao.resource(resource.recordKey)
        if (existing?.representation == "detail" && resource.representation == "summary") {
            return false
        }
        dao.saveRemoteResource(resource)
        return existing == null
    }

    suspend fun deleteAccount(connectionId: String, accountId: String) {
        dao.deleteAttachments(connectionId, accountId)
        dao.deleteTurns(connectionId, accountId)
        dao.deleteQueues(connectionId, accountId)
        dao.deleteResources(connectionId, accountId)
        dao.deleteAccountPreferences(connectionId, accountId)
        dao.deleteModelPreferences(connectionId, accountId)
        dao.deleteGatewayDecisionsForAccount(connectionId, accountId)
        dao.deleteMessages(connectionId, accountId)
        dao.deleteConversations(connectionId, accountId)
        dao.deleteAccountScope(connectionId, accountId)
    }
}
