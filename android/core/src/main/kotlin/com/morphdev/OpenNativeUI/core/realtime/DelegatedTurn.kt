package com.morphdev.OpenNativeUI.core.realtime

import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketTurnEvent

/**
 * Accumulates a delegated Socket.IO chat turn into a terminal status plus the
 * visible answer text. Replace events reset the content; deltas append.
 */
class DelegatedTurnAccumulator {
    var content: String = ""
        private set
    var terminal: String? = null
        private set

    fun apply(event: SocketTurnEvent) {
        when (event) {
            is SocketTurnEvent.Replace -> content = event.content
            is SocketTurnEvent.Text -> content += event.delta
            is SocketTurnEvent.Reasoning -> Unit
            is SocketTurnEvent.Sources -> Unit
            is SocketTurnEvent.Status -> Unit
            is SocketTurnEvent.AskUser -> Unit
            is SocketTurnEvent.Approval -> Unit
            SocketTurnEvent.Completed -> terminal = "completed"
            SocketTurnEvent.Cancelled -> terminal = "cancelled"
            is SocketTurnEvent.Error -> {
                terminal = "failed"
                if (content.isBlank()) content = event.message
            }
        }
    }

    /** Visible answer text, falling back to the contract message per status. */
    fun answer(): String = content.ifBlank {
        when (terminal) {
            "cancelled" ->
                "The backend request was cancelled. Completed actions have not been undone."
            else -> "The chat turn failed."
        }
    }

    fun status(): String = terminal ?: "failed"
}
