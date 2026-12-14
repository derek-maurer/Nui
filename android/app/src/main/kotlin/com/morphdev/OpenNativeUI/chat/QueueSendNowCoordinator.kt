package com.morphdev.OpenNativeUI.chat

import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatAttachment

/** Promotes the one-slot queue: clear it, settle the active turn, then send. */
class QueueSendNowCoordinator(
    private val clearQueue: suspend () -> Unit,
    private val settleActiveTurn: suspend () -> Unit,
    private val send: (String, List<ChatAttachment>) -> Unit,
) {
    suspend fun promote(content: String, attachments: List<ChatAttachment>) {
        clearQueue()
        settleActiveTurn()
        send(content, attachments)
    }
}
