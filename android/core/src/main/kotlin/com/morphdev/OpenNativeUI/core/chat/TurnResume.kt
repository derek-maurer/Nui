package com.morphdev.OpenNativeUI.core.chat

enum class TurnResumeAction {
    NONE,
    ADOPT,
    INTERRUPT,
}

/** Decides how to recover a persisted accepted/streaming turn; never resubmits. */
object TurnResumePolicy {
    val ACTIVE_STATES = setOf("preparing", "accepted", "streaming", "awaitingDecision")
    val TERMINAL_STATES = setOf("completed", "failed", "cancelled", "interrupted")

    fun isActive(state: String): Boolean = state in ACTIVE_STATES

    fun decide(
        active: Boolean,
        assistantMessageId: String?,
        assistantDone: Boolean?,
    ): TurnResumeAction = when {
        !active -> TurnResumeAction.NONE
        assistantMessageId != null && assistantDone == true -> TurnResumeAction.ADOPT
        else -> TurnResumeAction.INTERRUPT
    }

    fun terminalState(action: TurnResumeAction): String? = when (action) {
        TurnResumeAction.NONE -> null
        TurnResumeAction.ADOPT -> "completed"
        TurnResumeAction.INTERRUPT -> "interrupted"
    }
}
