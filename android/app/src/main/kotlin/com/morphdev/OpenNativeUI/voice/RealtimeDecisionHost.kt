package com.morphdev.OpenNativeUI.voice

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketAskUser
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketToolApproval
import kotlinx.coroutines.CompletableDeferred
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject

/**
 * Bridges delegated-turn AskUser/approval events to the call UI. A delegated turn
 * suspends here until the user answers or the call ends, which keeps the turn (and
 * therefore `bridge.respond`) paused until the decision is resolved.
 */
class RealtimeDecisionHost {
    var pendingAskUser by mutableStateOf<SocketAskUser?>(null)
        private set
    var pendingApproval by mutableStateOf<SocketToolApproval?>(null)
        private set

    private var askDeferred: CompletableDeferred<JsonElement>? = null
    private var approvalDeferred: CompletableDeferred<Boolean>? = null

    suspend fun askUser(prompt: SocketAskUser): JsonElement {
        val deferred = CompletableDeferred<JsonElement>()
        askDeferred = deferred
        pendingAskUser = prompt
        return try {
            deferred.await()
        } finally {
            if (askDeferred === deferred) askDeferred = null
            if (pendingAskUser === prompt) pendingAskUser = null
        }
    }

    fun answerAskUser(answers: JsonElement) {
        askDeferred?.complete(answers)
    }

    suspend fun approval(approval: SocketToolApproval): Boolean {
        val deferred = CompletableDeferred<Boolean>()
        approvalDeferred = deferred
        pendingApproval = approval
        return try {
            deferred.await()
        } finally {
            if (approvalDeferred === deferred) approvalDeferred = null
            if (pendingApproval === approval) pendingApproval = null
        }
    }

    fun resolveApproval(approve: Boolean) {
        approvalDeferred?.complete(approve)
    }

    /** Resolves anything still pending with safe defaults (empty answers / reject). */
    fun cancelPending() {
        askDeferred?.complete(JsonObject(emptyMap()))
        approvalDeferred?.complete(false)
    }

    fun isPending(): Boolean = askDeferred != null || approvalDeferred != null
}
