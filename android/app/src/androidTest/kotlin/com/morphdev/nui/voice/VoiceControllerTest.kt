package com.morphdev.nui.voice

import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class VoiceControllerTest {
    @Test
    fun dictationStreamsPartialAndFinalIntoComposer() {
        val dictation = FakeDictation()
        val controller = VoiceController(dictation, FakePlayback())
        var composer = "Hello"
        controller.startDictation(composer) { composer = it }
        assertTrue(controller.isListening)
        assertEquals("Listening…", controller.status)

        dictation.emitPartial("Hi")
        assertEquals("Hello Hi", composer)
        dictation.finish("Hi there")
        assertEquals("Hello Hi there", composer)
        assertFalse(controller.isListening)
        assertEquals("Transcription complete", controller.status)
    }

    @Test
    fun dictationErrorAndUnavailableState() {
        val dictation = FakeDictation()
        val controller = VoiceController(dictation, FakePlayback())
        controller.startDictation("") {}
        dictation.fail("No speech was recognized.")
        assertFalse(controller.isListening)
        assertEquals("No speech was recognized.", controller.status)

        dictation.available = false
        controller.startDictation("") {}
        assertEquals("Speech recognition is unavailable.", controller.status)
    }

    @Test
    fun readAloudSpeaksAndStops() {
        val playback = FakePlayback()
        val controller = VoiceController(FakeDictation(), playback)
        controller.speak("Hello from Nui")
        assertTrue(controller.isSpeaking)
        assertEquals("Hello from Nui", playback.lastText)
        playback.complete()
        assertFalse(controller.isSpeaking)

        controller.speak("Again")
        assertTrue(controller.isSpeaking)
        controller.toggleSpeak("Again")
        assertFalse(controller.isSpeaking)
        assertTrue(playback.stopped)
    }

    @Test
    fun autoSpeakStreamsThroughSamePlayerAndStops() {
        val playback = FakePlayback()
        val controller = VoiceController(FakeDictation(), playback)
        var finished: String? = null
        controller.beginAutoSpeak("m1", null) { finished = it }
        assertTrue(controller.isSpeaking)
        assertEquals("m1", controller.speakingMessageId)
        controller.appendAutoSpeakChunk("Hello.")
        controller.updateAutoSpeakTitle("Hello.")
        assertEquals(listOf("Hello."), playback.streamChunks)
        assertEquals("Hello.", controller.readingTitle)
        controller.finishAutoSpeak()
        assertTrue(playback.streamFinished)
        playback.complete()
        assertFalse(controller.isSpeaking)
        assertEquals("m1", finished)

        controller.beginAutoSpeak("m2", null) { finished = it }
        controller.stopSpeaking()
        assertFalse(controller.isSpeaking)
        assertEquals("m2", finished)
        assertTrue(playback.stopped)
    }

    private class FakeDictation : SpeechDictation {
        var available = true
        private var partial: ((String) -> Unit)? = null
        private var final: ((String) -> Unit)? = null
        private var error: ((String) -> Unit)? = null

        override val isAvailable: Boolean get() = available

        override fun start(
            onPartial: (String) -> Unit,
            onFinal: (String) -> Unit,
            onError: (String) -> Unit,
        ) {
            partial = onPartial
            final = onFinal
            error = onError
        }

        override fun stop() = Unit
        override fun cancel() = Unit
        override fun destroy() = Unit

        fun emitPartial(text: String) = partial?.invoke(text)
        fun finish(text: String) = final?.invoke(text)
        fun fail(message: String) = error?.invoke(message)
    }

    private class FakePlayback : SpeechPlayback {
        var lastText: String? = null
        var stopped = false
        val streamChunks = mutableListOf<String>()
        var streamFinished = false
        private var onDone: (() -> Unit)? = null

        override fun speak(text: String, onDone: () -> Unit) {
            lastText = text
            this.onDone = onDone
        }

        override fun beginStream(onDone: () -> Unit) {
            streamChunks.clear()
            streamFinished = false
            this.onDone = onDone
        }

        override fun appendChunk(text: String) {
            streamChunks.add(text)
        }

        override fun finishStream() {
            streamFinished = true
        }

        override fun stop() {
            stopped = true
        }

        override fun destroy() = Unit

        fun complete() = onDone?.invoke()
    }
}
