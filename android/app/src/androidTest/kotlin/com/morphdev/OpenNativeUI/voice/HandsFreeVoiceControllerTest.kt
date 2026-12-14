package com.morphdev.OpenNativeUI.voice

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceChatPort
import com.morphdev.OpenNativeUI.core.voice.StandardVoicePolicy
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceReply
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceStatus
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class HandsFreeVoiceControllerTest {
    private val fastPolicy = StandardVoicePolicy(
        emptyRetryDelays = listOf(1),
        maxEmptyResults = 1,
        drainGraceMilliseconds = 1,
    )

    @Test
    fun dispatchSpeaksAndRearms() = runBlocking {
        val dictation = FakeDictation()
        val playback = FakePlayback()
        val chat = FakeChat(listOf(StandardVoiceReply("**Hello** there")))
        val controller = controller(dictation, playback, chat)
        controller.start()
        await { dictation.startCount == 1 }
        assertEquals(StandardVoiceStatus.Listening, controller.status)

        dictation.emitFinal("What is this?")
        await { chat.sent == listOf("What is this?") }
        await { playback.spoken.isNotEmpty() }
        assertEquals(listOf("Hello there"), playback.spoken)
        assertEquals(1, controller.dispatches)
        await { dictation.startCount == 2 }
        assertEquals(StandardVoiceStatus.Listening, controller.status)
        controller.destroy()
    }

    @Test
    fun pendingDecisionStopsWithoutSpeaking() = runBlocking {
        val dictation = FakeDictation()
        val playback = FakePlayback()
        val chat = FakeChat(listOf(StandardVoiceReply("", hasPendingDecision = true)))
        val controller = controller(dictation, playback, chat)
        controller.start()
        await { dictation.startCount == 1 }

        dictation.emitFinal("Do something risky")
        await { controller.status == StandardVoiceStatus.Off }
        assertTrue(playback.spoken.isEmpty())
        assertFalse(controller.isActive)
        controller.destroy()
    }

    @Test
    fun emptyResultsRetryThenPauseAndResume() = runBlocking {
        val dictation = FakeDictation()
        val controller = controller(dictation, FakePlayback(), FakeChat(emptyList()))
        controller.start()
        await { dictation.startCount == 1 }

        dictation.emitFinal("")
        await { dictation.startCount == 2 }
        dictation.emitFinal("")
        await { controller.status == StandardVoiceStatus.Paused }

        controller.resume()
        await { dictation.startCount == 3 }
        assertEquals(StandardVoiceStatus.Listening, controller.status)
        controller.destroy()
    }

    @Test
    fun muteAndUnmuteRestartsCapture() = runBlocking {
        val dictation = FakeDictation()
        val controller = controller(dictation, FakePlayback(), FakeChat(emptyList()))
        controller.start()
        await { dictation.startCount == 1 }

        controller.toggleMute()
        await { dictation.stopCount == 1 }
        assertTrue(controller.isMuted)

        controller.toggleMute()
        await { !controller.isMuted && dictation.startCount == 2 }
        controller.destroy()
    }

    @Test
    fun chatFailureReportsAndStops() = runBlocking {
        val dictation = FakeDictation()
        val chat = FakeChat(emptyList())
        chat.error = IllegalStateException("offline")
        val playback = FakePlayback()
        val controller = controller(dictation, playback, chat)
        controller.start()
        await { dictation.startCount == 1 }

        dictation.emitFinal("Hello")
        await { controller.status is StandardVoiceStatus.Failed }
        assertTrue(playback.spoken.isEmpty())
        assertTrue(dictation.cancelCount >= 1)
        controller.destroy()
    }

    @Test
    fun stopResetsAndDestroysAudio() = runBlocking {
        val dictation = FakeDictation()
        val playback = FakePlayback()
        val controller = controller(dictation, playback, FakeChat(emptyList()))
        controller.start()
        await { dictation.startCount == 1 }

        controller.stop()
        assertEquals(StandardVoiceStatus.Off, controller.status)
        assertFalse(controller.isActive)
        assertTrue(dictation.cancelCount >= 1)
        assertTrue(playback.stopped)

        controller.destroy()
        assertTrue(dictation.destroyed)
        assertTrue(playback.destroyed)
    }

    @Test
    fun inputErrorReportsFailure() = runBlocking {
        val dictation = FakeDictation()
        val controller = controller(dictation, FakePlayback(), FakeChat(emptyList()))
        controller.start()
        await { dictation.startCount == 1 }
        dictation.emitError("No speech was recognized.")
        await { controller.status is StandardVoiceStatus.Failed }
        controller.destroy()
    }

    @Test
    fun inputFailureReports() = runBlocking {
        val dictation = FakeDictation()
        dictation.available = false
        val controller = controller(dictation, FakePlayback(), FakeChat(emptyList()))
        controller.start()
        await { controller.status is StandardVoiceStatus.Failed }
        controller.destroy()
    }

    private fun controller(
        dictation: FakeDictation,
        playback: FakePlayback,
        chat: FakeChat,
    ) = HandsFreeVoiceController(
        scope = CoroutineScope(Dispatchers.Unconfined),
        input = DictationVoiceInput(dictation),
        chat = chat,
        speech = HandsFreeSpeech(playback),
        policy = fastPolicy,
        destroyInput = { dictation.destroy() },
    )

    private suspend fun await(
        timeoutMillis: Long = 2_000,
        condition: () -> Boolean,
    ) {
        val deadline = System.currentTimeMillis() + timeoutMillis
        while (System.currentTimeMillis() < deadline) {
            if (condition()) return
            delay(5)
        }
        fail("Condition was not met within ${timeoutMillis}ms")
    }

    private class FakeDictation : SpeechDictation {
        var available = true
        var startCount = 0
        var stopCount = 0
        var cancelCount = 0
        var destroyed = false
        private var onFinal: ((String) -> Unit)? = null
        private var onError: ((String) -> Unit)? = null

        override val isAvailable: Boolean get() = available

        override fun start(
            onPartial: (String) -> Unit,
            onFinal: (String) -> Unit,
            onError: (String) -> Unit,
        ) {
            startCount += 1
            this.onFinal = onFinal
            this.onError = onError
        }

        override fun stop() {
            stopCount += 1
        }

        override fun cancel() {
            cancelCount += 1
        }

        override fun destroy() {
            destroyed = true
        }

        fun emitFinal(text: String) {
            onFinal?.invoke(text)
        }

        fun emitError(message: String) {
            onError?.invoke(message)
        }
    }

    private class FakePlayback : SpeechPlayback {
        val spoken = mutableListOf<String>()
        var stopped = false
        var destroyed = false

        override fun speak(text: String, onDone: () -> Unit) {
            spoken.add(text)
            onDone()
        }

        override fun stop() {
            stopped = true
        }

        override fun destroy() {
            destroyed = true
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
}
