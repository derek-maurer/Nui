package com.morphdev.OpenNativeUI.chat

import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.chat.TurnResumeAction
import com.morphdev.OpenNativeUI.core.chat.TurnResumePolicy
import com.morphdev.OpenNativeUI.core.connections.AccountScope
import com.morphdev.OpenNativeUI.store.NuiStoreRepository
import com.morphdev.OpenNativeUI.store.TurnEntity

/** Reattaches a persisted active turn without resubmitting the prompt. */
class TurnResumeCoordinator(
    private val store: NuiStoreRepository,
    private val loadMessages: suspend (conversationId: String) -> List<ChatMessage>?,
) {
    data class Outcome(
        val adopted: Boolean,
        val conversationId: String,
        val assistantMessageId: String?,
        val messages: List<ChatMessage>,
    )

    suspend fun resume(scope: AccountScope, turn: TurnEntity): Outcome? {
        val messages = loadMessages(turn.conversationId)
        if (messages == null) {
            close(scope, turn, "interrupted", "The turn could not be reloaded.")
            return null
        }
        val assistant = messages.firstOrNull { it.id == turn.assistantMessageId }
        val action = TurnResumePolicy.decide(
            active = true,
            assistantMessageId = turn.assistantMessageId,
            assistantDone = assistant?.done,
        )
        val state = TurnResumePolicy.terminalState(action) ?: return null
        close(
            scope,
            turn,
            state,
            if (state == "interrupted") "The turn was interrupted." else null,
        )
        return Outcome(
            adopted = action == TurnResumeAction.ADOPT,
            conversationId = turn.conversationId,
            assistantMessageId = turn.assistantMessageId,
            messages = messages,
        )
    }

    private suspend fun close(
        scope: AccountScope,
        turn: TurnEntity,
        state: String,
        error: String?,
    ) {
        store.closeTurn(
            recordKey = turn.recordKey,
            state = state,
            error = error,
            updatedAtMs = System.currentTimeMillis(),
            terminalAtMs = System.currentTimeMillis(),
        )
    }
}
