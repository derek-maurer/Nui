package com.morphdev.OpenNativeUI.voice

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketAskUser
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketAskUserOption
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketAskUserQuestion
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketToolApproval
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketTurnEvent
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class RealtimeDelegatedTurnTest {
    private val user = ChatMessage(role = "user", content = "Do the thing")

    @Test
    fun askUserPausesTurnUntilAnsweredThenResumes() = runBlocking {
        val transport = FakeTransport()
        val decisions = RealtimeDecisionHost()
        val sink = RecordingSink()
        val runner = SocketRealtimeAssistantTurn(transport, decisions) { "assistant-1" }
        val job = launch(Dispatchers.Unconfined) {
            runner.run(user, "model-1", "call-1", "input-1", sink)
        }

        transport.emit(askUserEvent(acknowledgement = 7))
        withTimeout(2_000) {
            while (decisions.pendingAskUser == null) delay(5)
        }
        assertEquals(1, decisions.pendingAskUser!!.questions.size)
        assertTrue(transport.askAnswers.isEmpty())

        decisions.answerAskUser(
            JsonObject(mapOf("q1" to JsonObject(mapOf("type" to json("option"))))),
        )
        withTimeout(2_000) {
            while (transport.askAnswers.isEmpty()) delay(5)
        }
        assertEquals(7, transport.askAnswers.single().first)
        val sent = transport.askAnswers.single().second.jsonObject["q1"]!!.jsonObject
        assertEquals("option", sent["type"]!!.jsonPrimitive.content)

        transport.emit(SocketTurnEvent.Text("Hello"))
        transport.emit(SocketTurnEvent.Completed)
        job.join()

        val answer = sink.answers.single()
        assertEquals("call-1", answer.callId)
        assertEquals("completed", answer.status)
        assertEquals("Hello", answer.answer)
        assertTrue(transport.closed)
    }

    @Test
    fun modernAskUserResolvesWithoutAcknowledgement() = runBlocking {
        val transport = FakeTransport()
        val decisions = RealtimeDecisionHost()
        val sink = RecordingSink()
        val runner = SocketRealtimeAssistantTurn(transport, decisions) { "assistant-1" }
        val job = launch(Dispatchers.Unconfined) {
            runner.run(user, "model-1", "call-1", "input-1", sink)
        }

        transport.emit(
            SocketTurnEvent.AskUser(
                SocketAskUser(
                    questions = listOf(
                        SocketAskUserQuestion(
                            id = "q1",
                            question = "Which one?",
                            options = listOf(SocketAskUserOption("First")),
                        ),
                    ),
                    messageId = "assistant-1",
                    callId = "call-ask",
                ),
            ),
        )
        withTimeout(2_000) {
            while (decisions.pendingAskUser == null) delay(5)
        }
        decisions.answerAskUser(
            JsonObject(mapOf("q1" to JsonObject(mapOf("type" to json("option"))))),
        )
        withTimeout(2_000) {
            while (transport.askResolutions.isEmpty()) delay(5)
        }
        val resolution = transport.askResolutions.single()
        assertEquals("assistant-1", resolution.first)
        assertEquals("call-ask", resolution.second)

        transport.emit(SocketTurnEvent.Completed)
        job.join()
        assertTrue(transport.askAnswers.isEmpty())
        assertTrue(transport.closed)
    }

    @Test
    fun approvalPausesTurnAndSendsDecision() = runBlocking {        val transport = FakeTransport()
        val decisions = RealtimeDecisionHost()
        val sink = RecordingSink()
        val runner = SocketRealtimeAssistantTurn(transport, decisions) { "assistant-1" }
        val job = launch(Dispatchers.Unconfined) {
            runner.run(user, "model-1", "call-1", "input-1", sink)
        }

        transport.emit(
            SocketTurnEvent.Approval(
                SocketToolApproval(callId = "tool-1", name = "run", arguments = "{}"),
            ),
        )
        withTimeout(2_000) {
            while (decisions.pendingApproval == null) delay(5)
        }
        assertEquals("tool-1", decisions.pendingApproval!!.callId)
        assertTrue(transport.approvals.isEmpty())

        decisions.resolveApproval(true)
        withTimeout(2_000) {
            while (transport.approvals.isEmpty()) delay(5)
        }
        assertEquals("tool-1" to true, transport.approvals.single())

        transport.emit(SocketTurnEvent.Text("Done"))
        transport.emit(SocketTurnEvent.Completed)
        job.join()
        assertEquals("Done", sink.answers.single().answer)
        assertEquals("completed", sink.answers.single().status)
    }

    @Test
    fun decisionsDefaultWhenNoHostIsAttached() = runBlocking {
        val transport = FakeTransport()
        val runner = SocketRealtimeAssistantTurn(transport, decisions = null) { "assistant-1" }
        val job = launch(Dispatchers.Unconfined) {
            runner.run(user, "model-1", "call-1", "input-1", RecordingSink())
        }
        transport.emit(askUserEvent(acknowledgement = 3))
        transport.emit(
            SocketTurnEvent.Approval(SocketToolApproval("tool-2", "write", "{}")),
        )
        transport.emit(SocketTurnEvent.Completed)
        job.join()
        assertEquals(3, transport.askAnswers.single().first)
        assertEquals(0, (transport.askAnswers.single().second as JsonObject).size)
        assertEquals("tool-2" to false, transport.approvals.single())
    }

    @Test
    fun cancelPendingResolvesAskWithEmptyAnswersAndReject() = runBlocking {
        val decisions = RealtimeDecisionHost()
        var answers: JsonElement? = null
        var approval: Boolean? = null
        val askJob = launch(Dispatchers.Unconfined) {
            answers = decisions.askUser(askUserEvent(acknowledgement = 9).prompt)
        }
        withTimeout(2_000) { while (decisions.pendingAskUser == null) delay(5) }
        val approvalJob = launch(Dispatchers.Unconfined) {
            approval = decisions.approval(SocketToolApproval("tool-3", "run", "{}"))
        }
        withTimeout(2_000) { while (decisions.pendingApproval == null) delay(5) }

        decisions.cancelPending()
        askJob.join()
        approvalJob.join()
        assertEquals(0, (answers as JsonObject).size)
        assertEquals(false, approval)
        assertNull(decisions.pendingAskUser)
        assertNull(decisions.pendingApproval)
        assertFalse(decisions.isPending())
    }

    private fun json(value: String) = kotlinx.serialization.json.JsonPrimitive(value)

    private fun askUserEvent(acknowledgement: Int) = SocketTurnEvent.AskUser(
        SocketAskUser(
            questions = listOf(
                SocketAskUserQuestion(
                    id = "q1",
                    header = "Pick",
                    question = "Which one?",
                    options = listOf(
                        SocketAskUserOption("First"),
                        SocketAskUserOption("Second"),
                    ),
                ),
            ),
            allowOther = true,
            acknowledgementId = acknowledgement,
        ),
    )

    private class FakeTransport : RealtimeTurnTransport {
        private val flow = MutableSharedFlow<SocketTurnEvent>(extraBufferCapacity = 32)
        val askAnswers = mutableListOf<Pair<Int, JsonElement>>()
        val askResolutions = mutableListOf<Triple<String, String, JsonElement>>()
        val approvals = mutableListOf<Pair<String, Boolean>>()
        var closed = false

        override suspend fun start(
            userMessage: ChatMessage,
            model: String,
            assistantId: String,
        ): RealtimeTurnHandle {
            assertEquals("Do the thing", userMessage.content)
            assertEquals("model-1", model)
            assertEquals("assistant-1", assistantId)
            return RealtimeTurnHandle(
                events = flow,
                answerAskUser = { acknowledgement, answers ->
                    askAnswers.add(acknowledgement to answers)
                },
                resolveAskUser = { messageId, callId, answers, _ ->
                    askResolutions.add(Triple(messageId, callId, answers))
                },
                resolveApproval = { callId, approve ->
                    approvals.add(callId to approve)
                },
                close = { closed = true },
            )
        }

        fun emit(event: SocketTurnEvent) {
            flow.tryEmit(event)
        }
    }

    private class RecordingSink : RealtimeChatSink {
        data class Answer(
            val callId: String,
            val inputItemId: String?,
            val status: String,
            val answer: String,
            val model: String?,
        )

        val answers = mutableListOf<Answer>()
        val speeches = mutableListOf<Map<String, String>>()

        override suspend fun userTranscript(
            text: String,
            callId: String?,
            inputItemId: String?,
            model: String?,
        ): ChatMessage = ChatMessage(role = "user", content = text)

        override suspend fun delegatedAnswer(
            callId: String,
            inputItemId: String?,
            status: String,
            answer: String,
            model: String?,
        ) {
            answers.add(Answer(callId, inputItemId, status, answer, model))
        }

        override suspend fun speech(
            callId: String?,
            model: String?,
            speechByItem: Map<String, String>,
        ) {
            speeches.add(speechByItem)
        }

        override suspend fun markSuperseded(callId: String?, model: String?) = Unit
    }
}
