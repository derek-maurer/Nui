package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.chat.QueueSendNowAction
import com.morphdev.OpenNativeUI.core.chat.QueueSendNowPolicy
import org.junit.Assert.assertEquals
import org.junit.Test

class QueueSendNowPolicyContractTest {
    @Test
    fun promotesOnlyWhileStreamingWithQueuedMessage() {
        assertEquals(
            QueueSendNowAction.SETTLE_ACTIVE_TURN_AND_SEND,
            QueueSendNowPolicy.action(hasQueued = true, isStreaming = true),
        )
        assertEquals(
            QueueSendNowAction.NONE,
            QueueSendNowPolicy.action(hasQueued = false, isStreaming = true),
        )
        assertEquals(
            QueueSendNowAction.NONE,
            QueueSendNowPolicy.action(hasQueued = true, isStreaming = false),
        )
    }

    @Test
    fun settledTurnIsCancelled() {
        assertEquals("cancelled", QueueSendNowPolicy.SETTLED_TURN_STATE)
    }
}
