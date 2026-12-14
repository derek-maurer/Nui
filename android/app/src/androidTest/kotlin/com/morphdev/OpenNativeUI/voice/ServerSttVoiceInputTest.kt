package com.morphdev.OpenNativeUI.voice

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.morphdev.OpenNativeUI.core.voice.ServerAudioCapturePort
import com.morphdev.OpenNativeUI.core.voice.StandardVoicePreferences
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
class ServerSttVoiceInputTest {
    @Test
    fun recordsTranscribesAndCallsFinal() = runBlocking {
        val capture = FakeCapture()
        val clock = ClockBox()
        val finals = mutableListOf<String>()
        val failures = mutableListOf<String>()
        val input = input(
            capture = capture,
            clock = clock,
            transcribe = { audio, language ->
                assertTrue(audio.contentEquals(FakeCapture.audio))
                assertEquals("en-US", language)
                " hello "
            },
        )
        assertTrue(input.start({ finals.add(it) }, { failures.add(it) }))
        capture.emit(-20.0)
        clock.now = 1_000
        capture.emit(-70.0)
        await { finals.isNotEmpty() }
        assertEquals(listOf(" hello "), finals)
        assertTrue(failures.isEmpty())
        assertTrue(capture.stopped)
    }

    @Test
    fun manualStopFinalizesAndTranscribes() = runBlocking {
        val capture = FakeCapture()
        val finals = mutableListOf<String>()
        val input = input(capture = capture, transcribe = { _, _ -> "manual" })
        input.start({ finals.add(it) }, {})
        input.stop(finalize = true)
        await { finals.isNotEmpty() }
        assertEquals(listOf("manual"), finals)
    }

    @Test
    fun cancelDoesNotTranscribe() = runBlocking {
        val capture = FakeCapture()
        val finals = mutableListOf<String>()
        var transcribed = 0
        val input = input(
            capture = capture,
            transcribe = { _, _ ->
                transcribed += 1
                "never"
            },
        )
        input.start({ finals.add(it) }, {})
        input.stop(finalize = false)
        delay(50)
        assertTrue(finals.isEmpty())
        assertEquals(0, transcribed)
        assertTrue(capture.cancelled)
    }

    @Test
    fun permissionDeniedFailsWithoutRecording() {
        val capture = FakeCapture()
        val failures = mutableListOf<String>()
        val input = input(capture = capture, permission = { false })
        assertFalse(input.start({}, { failures.add(it) }))
        assertEquals(listOf("Microphone permission is required."), failures)
        assertFalse(capture.started)
    }

    @Test
    fun transcriptionFailureReports() = runBlocking {
        val capture = FakeCapture()
        val failures = mutableListOf<String>()
        val input = input(
            capture = capture,
            transcribe = { _, _ -> throw IllegalStateException("offline") },
        )
        input.start({}, { failures.add(it) })
        input.stop(finalize = true)
        await { failures.isNotEmpty() }
        assertEquals(listOf("offline"), failures)
    }

    @Test
    fun captureStartFailureReports() {
        val capture = FakeCapture().apply { throwOnStart = true }
        val failures = mutableListOf<String>()
        val input = input(capture = capture)
        assertFalse(input.start({}, { failures.add(it) }))
        assertTrue(failures.isNotEmpty())
    }

    private fun input(
        capture: FakeCapture,
        clock: ClockBox = ClockBox(),
        transcribe: suspend (ByteArray, String?) -> String = { _, _ -> "text" },
        permission: () -> Boolean = { true },
    ) = ServerSttVoiceInput(
        scope = CoroutineScope(Dispatchers.Unconfined),
        preferences = StandardVoicePreferences(
            silenceHoldMilliseconds = 1_000,
            language = "en-US",
        ),
        transcribe = transcribe,
        captureFactory = { capture },
        permissionGranted = permission,
        clock = { clock.now },
    )

    private suspend fun await(timeoutMillis: Long = 2_000, condition: () -> Boolean) {
        val deadline = System.currentTimeMillis() + timeoutMillis
        while (System.currentTimeMillis() < deadline) {
            if (condition()) return
            delay(10)
        }
        fail("Condition was not met within ${timeoutMillis}ms")
    }

    private class ClockBox {
        var now: Long = 0
    }

    private class FakeCapture : ServerAudioCapturePort {
        var started = false
        var stopped = false
        var cancelled = false
        var throwOnStart = false
        private var onLevel: ((Double) -> Unit)? = null

        override fun start(onLevel: (Double) -> Unit) {
            if (throwOnStart) throw IllegalStateException("capture failed")
            started = true
            this.onLevel = onLevel
        }

        override fun stop(): ByteArray? {
            stopped = true
            onLevel = null
            return audio
        }

        override fun cancel() {
            cancelled = true
            onLevel = null
        }

        fun emit(level: Double) {
            onLevel?.invoke(level)
        }

        companion object {
            val audio = byteArrayOf(1, 2, 3)
        }
    }
}
