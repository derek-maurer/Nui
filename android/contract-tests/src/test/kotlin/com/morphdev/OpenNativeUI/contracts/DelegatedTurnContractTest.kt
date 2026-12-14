package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketAskUser
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketAskUserOption
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketAskUserQuestion
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketTurnEvent
import com.morphdev.OpenNativeUI.core.backends.openwebui.buildAskUserAnswers
import com.morphdev.OpenNativeUI.core.realtime.DelegatedTurnAccumulator
import org.junit.Assert.assertEquals
import org.junit.Test
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class DelegatedTurnContractTest {
    @Test
    fun replaceAndDeltasAccumulateIntoCompletedAnswer() {
        val accumulator = DelegatedTurnAccumulator()
        accumulator.apply(SocketTurnEvent.Replace("Hel"))
        accumulator.apply(SocketTurnEvent.Text("lo"))
        accumulator.apply(SocketTurnEvent.Reasoning("ignored"))
        accumulator.apply(SocketTurnEvent.Completed)
        assertEquals("Hello", accumulator.answer())
        assertEquals("completed", accumulator.status())
    }

    @Test
    fun cancelledWithoutContentUsesContractMessage() {
        val accumulator = DelegatedTurnAccumulator()
        accumulator.apply(SocketTurnEvent.Cancelled)
        assertEquals("cancelled", accumulator.status())
        assertEquals(
            "The backend request was cancelled. Completed actions have not been undone.",
            accumulator.answer(),
        )
    }

    @Test
    fun askUserAnswersSerializeOptionsOtherAndCancel() {
        val prompt = SocketAskUser(
            questions = listOf(
                SocketAskUserQuestion(
                    id = "q1",
                    header = "Pick",
                    question = "Which one?",
                    options = listOf(
                        SocketAskUserOption("First", "one"),
                        SocketAskUserOption("Second", "two"),
                    ),
                ),
            ),
        )
        val answer = buildAskUserAnswers(
            prompt = prompt,
            selections = mapOf("q1" to prompt.questions.first().options[1]),
        )
        val option = answer["q1"]!!.jsonObject
        assertEquals("option", option["type"]?.jsonPrimitive?.content)
        assertEquals("1", option["option_index"]?.jsonPrimitive?.content)
        assertEquals("Second", option["label"]?.jsonPrimitive?.content)
        assertEquals("two", option["description"]?.jsonPrimitive?.content)

        val other = buildAskUserAnswers(
            prompt = prompt,
            selections = emptyMap(),
            others = mapOf("q1" to "  Something else  "),
        )
        assertEquals(
            "Something else",
            other["q1"]!!.jsonObject["text"]?.jsonPrimitive?.content,
        )

        val skipped = buildAskUserAnswers(
            prompt = prompt,
            selections = mapOf("q1" to prompt.questions.first().options[0]),
            cancelled = true,
        )
        assertEquals(0, skipped.size)
    }

    @Test
    fun errorKeepsPartialContentAndFailsOtherwise() {
        val partial = DelegatedTurnAccumulator()
        partial.apply(SocketTurnEvent.Text("Partial answer"))
        partial.apply(SocketTurnEvent.Error("network"))
        assertEquals("failed", partial.status())
        assertEquals("Partial answer", partial.answer())

        val empty = DelegatedTurnAccumulator()
        empty.apply(SocketTurnEvent.Error("boom"))
        assertEquals("failed", empty.status())
        assertEquals("boom", empty.answer())

        val noTerminal = DelegatedTurnAccumulator()
        assertEquals("failed", noTerminal.status())
    }
}
