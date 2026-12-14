package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.chat.TurnResumeAction
import com.morphdev.OpenNativeUI.core.chat.TurnResumePolicy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TurnResumePolicyContractTest {
    @Test
    fun activeTurnWithTerminalAssistantIsAdopted() {
        val action = TurnResumePolicy.decide(
            active = true,
            assistantMessageId = "a1",
            assistantDone = true,
        )
        assertEquals(TurnResumeAction.ADOPT, action)
        assertEquals("completed", TurnResumePolicy.terminalState(action))
    }

    @Test
    fun activeTurnWithoutTerminalAssistantInterrupts() {
        assertEquals(
            TurnResumeAction.INTERRUPT,
            TurnResumePolicy.decide(true, "a1", false),
        )
        assertEquals(
            TurnResumeAction.INTERRUPT,
            TurnResumePolicy.decide(true, null, null),
        )
        assertEquals(
            "interrupted",
            TurnResumePolicy.terminalState(TurnResumeAction.INTERRUPT),
        )
    }

    @Test
    fun inactiveTurnDoesNothing() {
        assertEquals(
            TurnResumeAction.NONE,
            TurnResumePolicy.decide(false, "a1", true),
        )
    }

    @Test
    fun activeAndTerminalSetsMatchContract() {
        assertTrue(TurnResumePolicy.isActive("streaming"))
        assertTrue(TurnResumePolicy.isActive("awaitingDecision"))
        assertFalse(TurnResumePolicy.isActive("completed"))
        assertEquals(
            8,
            (TurnResumePolicy.ACTIVE_STATES + TurnResumePolicy.TERMINAL_STATES).size,
        )
    }
}
