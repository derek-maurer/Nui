package com.morphdev.OpenNativeUI.core.chat

enum class QueueSendNowAction {
    NONE,
    SETTLE_ACTIVE_TURN_AND_SEND,
}

/** Send-now promotes the one-slot queue without resubmitting the active prompt. */
object QueueSendNowPolicy {
    const val SETTLED_TURN_STATE = "cancelled"

    fun action(hasQueued: Boolean, isStreaming: Boolean): QueueSendNowAction =
        if (hasQueued && isStreaming) {
            QueueSendNowAction.SETTLE_ACTIVE_TURN_AND_SEND
        } else {
            QueueSendNowAction.NONE
        }
}
