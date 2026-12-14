package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.voice.StandardVoiceAction
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceChatPort
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceInputPort
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceLoop
import com.morphdev.OpenNativeUI.core.voice.StandardVoicePhase
import com.morphdev.OpenNativeUI.core.voice.StandardVoicePolicy
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceReply
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceSpeechPort
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceStateMachine
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceStatus
import com.morphdev.OpenNativeUI.core.voice.VoiceTextSanitizer
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class StandardVoiceContractTest {
    private val fastPolicy = StandardVoicePolicy(
        emptyRetryDelays = listOf(10),
        maxEmptyResults = 1,
        drainGraceMilliseconds = 1,
    )

    @Test
    fun legalityTableMatchesContract() {
        assertTrue(StandardVoiceStateMachine.isLegal(StandardVoicePhase.IDLE, StandardVoicePhase.STARTING))
        assertFalse(StandardVoiceStateMachine.isLegal(StandardVoicePhase.IDLE, StandardVoicePhase.LISTENING))
        assertTrue(StandardVoiceStateMachine.isLegal(StandardVoicePhase.SPEAKING, StandardVoicePhase.LISTENING))
        assertFalse(StandardVoiceStateMachine.isLegal(StandardVoicePhase.ENDED, StandardVoicePhase.LISTENING))
        assertTrue(StandardVoiceStateMachine.isLegal(StandardVoicePhase.FAILED, StandardVoicePhase.STARTING))
        assertTrue(StandardVoiceStateMachine.isLegal(StandardVoicePhase.PAUSED, StandardVoicePhase.SPEAKING))
    }

    @Test
    fun machineDispatchesOnceAndResetsEmptyCount() {
        val machine = StandardVoiceStateMachine()
        assertEquals(listOf(StandardVoiceAction.StartInput), machine.start())
        val token = machine.sessionToken
        machine.inputStarted(token)
        machine.partial("Hel", token)
        machine.transcribing(token)
        machine.final("Hello", token)
        assertEquals(
            listOf(
                StandardVoiceAction.Dispatch("Hello"),
                StandardVoiceAction.StopInput(finalize = false),
            ),
            machine.inputEnded(token),
        )
        assertEquals(StandardVoicePhase.THINKING, machine.phase)
        assertEquals(0, machine.emptyCount)
    }

    @Test
    fun emptyBackoffThenPauseAndResume() {
        val machine = StandardVoiceStateMachine(
            StandardVoicePolicy(emptyRetryDelays = listOf(250, 500), maxEmptyResults = 2),
        )
        machine.start()
        val token = machine.sessionToken
        machine.inputStarted(token)
        assertEquals(
            listOf(StandardVoiceAction.ScheduleEmptyRetry(250)),
            machine.inputEnded(token),
        )
        machine.inputStarted(token)
        assertEquals(
            listOf(StandardVoiceAction.ScheduleEmptyRetry(500)),
            machine.inputEnded(token),
        )
        machine.inputStarted(token)
        assertEquals(listOf(StandardVoiceAction.PauseAfterSilence), machine.inputEnded(token))
        assertEquals(StandardVoicePhase.PAUSED, machine.phase)
        assertEquals(listOf(StandardVoiceAction.BeginListening), machine.resume())
        assertEquals(StandardVoicePhase.LISTENING, machine.phase)
        assertEquals(0, machine.emptyCount)
    }

    @Test
    fun muteDispatchesPendingFinal() {
        val machine = StandardVoiceStateMachine()
        machine.start()
        val token = machine.sessionToken
        machine.inputStarted(token)
        machine.final("Muted text", token)
        assertEquals(
            listOf(
                StandardVoiceAction.Dispatch("Muted text"),
                StandardVoiceAction.StopInput(finalize = false),
            ),
            machine.toggleMute(),
        )
        assertTrue(machine.muted)
        assertEquals(StandardVoicePhase.THINKING, machine.phase)
    }

    @Test
    fun staleTokenIsIgnored() {
        val machine = StandardVoiceStateMachine()
        machine.start()
        val stale = machine.sessionToken
        machine.stop()
        assertEquals(StandardVoicePhase.ENDED, machine.phase)
        assertEquals(emptyList<StandardVoiceAction>(), machine.inputStarted(stale))
        machine.partial("late", stale)
        assertEquals("", machine.transcript)
        assertEquals(emptyList<StandardVoiceAction>(), machine.speechStopped(stale))
    }

    @Test
    fun sanitizerRemovesCodeLinksUrlsAndMarkdown() {
        val cleaned = VoiceTextSanitizer.sanitize(
            "**Bold** `code` [link](https://example.test) [1] <b>html</b> https://x.test",
        )
        assertEquals("Bold code link html", cleaned)
    }

    @Test
    fun loopDispatchesSpeaksAndRearms() = runTest {
        val input = FakeInput()
        val chat = FakeChat(listOf(StandardVoiceReply("**Hello** there")))
        val speech = FakeSpeech()
        val loop = StandardVoiceLoop(this, input, chat, speech, fastPolicy)
        loop.start()
        runCurrent()
        assertEquals(1, input.startCount)
        assertEquals(StandardVoiceStatus.Listening, loop.status)

        input.emitFinal("What is this?")
        advanceUntilIdle()

        assertEquals(listOf("What is this?"), chat.sent)
        assertEquals(listOf("Hello there"), speech.spoken)
        assertEquals(1, loop.dispatches)
        assertEquals(2, input.startCount)
        assertEquals(StandardVoiceStatus.Listening, loop.status)
    }

    @Test
    fun loopStopsOnPendingDecisionWithoutSpeaking() = runTest {
        val input = FakeInput()
        val chat = FakeChat(listOf(StandardVoiceReply("", hasPendingDecision = true)))
        val speech = FakeSpeech()
        val loop = StandardVoiceLoop(this, input, chat, speech, fastPolicy)
        loop.start()
        runCurrent()
        input.emitFinal("Do something risky")
        advanceUntilIdle()

        assertEquals(StandardVoiceStatus.Off, loop.status)
        assertTrue(speech.spoken.isEmpty())
        assertFalse(loop.isActive)
        assertTrue(input.stops.isNotEmpty())
    }

    @Test
    fun loopRetriesEmptyResultsAndPauses() = runTest {
        val input = FakeInput()
        val loop = StandardVoiceLoop(
            this,
            input,
            FakeChat(emptyList()),
            FakeSpeech(),
            fastPolicy,
        )
        loop.start()
        runCurrent()
        assertEquals(1, input.startCount)

        input.emitFinal("")
        advanceUntilIdle()
        assertEquals(2, input.startCount)

        input.emitFinal("")
        advanceUntilIdle()
        assertEquals(StandardVoiceStatus.Paused, loop.status)
        assertEquals(StandardVoicePhase.PAUSED, loop.machine.phase)

        loop.resume()
        advanceUntilIdle()
        assertEquals(3, input.startCount)
        assertEquals(StandardVoiceStatus.Listening, loop.status)
    }

    @Test
    fun loopMuteAndUnmuteRestartsCapture() = runTest {
        val input = FakeInput()
        val loop = StandardVoiceLoop(
            this,
            input,
            FakeChat(emptyList()),
            FakeSpeech(),
            fastPolicy,
        )
        loop.start()
        runCurrent()

        loop.toggleMute()
        advanceUntilIdle()
        assertTrue(loop.isMuted)
        assertEquals(listOf(true), input.stops)

        loop.toggleMute()
        advanceUntilIdle()
        assertFalse(loop.isMuted)
        assertEquals(2, input.startCount)
    }

    @Test
    fun loopChatFailureStopsAndReports() = runTest {
        val input = FakeInput()
        val chat = FakeChat(emptyList())
        chat.error = IllegalStateException("offline")
        val speech = FakeSpeech()
        val loop = StandardVoiceLoop(this, input, chat, speech, fastPolicy)
        loop.start()
        runCurrent()
        input.emitFinal("Hello")
        advanceUntilIdle()

        assertTrue(loop.status is StandardVoiceStatus.Failed)
        assertEquals(StandardVoicePhase.FAILED, loop.machine.phase)
        assertTrue(speech.spoken.isEmpty())
        assertTrue(input.stops.contains(false))
    }

    @Test
    fun loopStopResetsAndStopsAudio() = runTest {
        val input = FakeInput()
        val speech = FakeSpeech()
        val loop = StandardVoiceLoop(
            this,
            input,
            FakeChat(emptyList()),
            speech,
            fastPolicy,
        )
        loop.start()
        runCurrent()
        loop.stop()

        assertEquals(StandardVoiceStatus.Off, loop.status)
        assertEquals(StandardVoicePhase.ENDED, loop.machine.phase)
        assertTrue(input.stops.contains(false))
        assertTrue(speech.stopped)
    }

    @Test
    fun loopInputStartFailureReports() = runTest {
        val input = FakeInput()
        input.startResult = false
        val loop = StandardVoiceLoop(
            this,
            input,
            FakeChat(emptyList()),
            FakeSpeech(),
            fastPolicy,
        )
        loop.start()
        runCurrent()

        assertTrue(loop.status is StandardVoiceStatus.Failed)
        assertEquals(StandardVoicePhase.FAILED, loop.machine.phase)
    }

    @Test
    fun loopIgnoresFinalsAfterStop() = runTest {
        val input = FakeInput()
        val chat = FakeChat(listOf(StandardVoiceReply("Hi")))
        val loop = StandardVoiceLoop(this, input, chat, FakeSpeech(), fastPolicy)
        loop.start()
        runCurrent()
        loop.stop()
        input.emitFinal("late")
        advanceUntilIdle()

        assertTrue(chat.sent.isEmpty())
        assertEquals(StandardVoiceStatus.Off, loop.status)
    }

    private class FakeInput : StandardVoiceInputPort {
        var startResult = true
        var startCount = 0
        var stops = mutableListOf<Boolean>()
        private var final: ((String) -> Unit)? = null

        override fun start(
            onFinal: (String) -> Unit,
            onFailure: (String) -> Unit,
            onLevel: (Float) -> Unit,
        ): Boolean {
            startCount += 1
            final = onFinal
            return startResult
        }

        override fun stop(finalize: Boolean) {
            stops.add(finalize)
        }

        fun emitFinal(text: String) {
            final?.invoke(text)
        }
    }

    private class FakeChat(
        replies: List<StandardVoiceReply>,
    ) : StandardVoiceChatPort {
        private val replies = replies.toMutableList()
        val sent = mutableListOf<String>()
        var error: Exception? = null

        override suspend fun send(text: String): StandardVoiceReply {
            sent.add(text)
            error?.let { throw it }
            return replies.removeFirstOrNull() ?: StandardVoiceReply("")
        }
    }

    private class FakeSpeech : StandardVoiceSpeechPort {
        val spoken = mutableListOf<String>()
        var stopped = false

        override suspend fun speak(text: String) {
            spoken.add(text)
        }

        override fun stop() {
            stopped = true
        }
    }
}
