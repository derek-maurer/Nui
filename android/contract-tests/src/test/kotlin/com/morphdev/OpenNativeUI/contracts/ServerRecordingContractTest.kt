package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.voice.ServerAudioCapturePort
import com.morphdev.OpenNativeUI.core.voice.ServerRecordingController
import com.morphdev.OpenNativeUI.core.voice.ServerRecordingDecision
import com.morphdev.OpenNativeUI.core.voice.ServerRecordingDetector
import com.morphdev.OpenNativeUI.core.voice.ServerRecordingPolicy
import com.morphdev.OpenNativeUI.core.voice.ServerRecordingResult
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ServerRecordingContractTest {
    @Test
    fun detectorEndsOnSilenceAfterSpeech() {
        val detector = ServerRecordingDetector(
            ServerRecordingPolicy(silenceHoldMilliseconds = 1_200),
        )
        detector.reset(0)
        assertEquals(ServerRecordingDecision.CONTINUE, detector.ingest(-20.0, 0))
        assertEquals(ServerRecordingDecision.CONTINUE, detector.ingest(-70.0, 500))
        assertEquals(ServerRecordingDecision.CONTINUE, detector.ingest(-70.0, 1_199))
        assertEquals(ServerRecordingDecision.END_SILENCE, detector.ingest(-70.0, 1_200))
    }

    @Test
    fun detectorDoesNotSilenceBeforeSpeechAndCapsAtSixtySeconds() {
        val detector = ServerRecordingDetector(ServerRecordingPolicy())
        detector.reset(0)
        assertEquals(ServerRecordingDecision.CONTINUE, detector.ingest(-80.0, 5_000))
        assertEquals(ServerRecordingDecision.CONTINUE, detector.ingest(-80.0, 59_999))
        assertEquals(ServerRecordingDecision.END_MAX_DURATION, detector.ingest(-80.0, 60_000))
    }

    @Test
    fun detectorThresholdBoundary() {
        val detector = ServerRecordingDetector(
            ServerRecordingPolicy(thresholdDBFS = -45.0),
        )
        detector.reset(1_000)
        assertEquals(ServerRecordingDecision.CONTINUE, detector.ingest(-45.0, 1_100))
        assertEquals(ServerRecordingDecision.CONTINUE, detector.ingest(-46.0, 2_200))
        assertEquals(ServerRecordingDecision.END_SILENCE, detector.ingest(-46.0, 2_300))
    }

    @Test
    fun controllerTranscribesOnSilence() = runTest {
        val clock = ClockBox()
        val capture = FakeCapture()
        val results = mutableListOf<ServerRecordingResult>()
        var sentLanguage: String? = null
        val controller = ServerRecordingController(
            scope = this,
            capture = capture,
            transcribe = { audio, language ->
                assertTrue(audio.contentEquals(FakeCapture.audio))
                sentLanguage = language
                " hello "
            },
            policy = ServerRecordingPolicy(silenceHoldMilliseconds = 1_000),
            language = "en-US",
            clock = { clock.now },
        )
        controller.onFinish = { results.add(it) }

        controller.start()
        assertTrue(controller.isRecording)
        capture.emit(-20.0)
        clock.now = 1_000
        capture.emit(-70.0)
        advanceUntilIdle()

        assertEquals(listOf(ServerRecordingResult.Transcribed(" hello ")), results)
        assertEquals("en-US", sentLanguage)
        assertEquals(ServerRecordingDecision.END_SILENCE, controller.endReason)
        assertTrue(capture.stopped)
    }

    @Test
    fun controllerCapsAtSixtySeconds() = runTest {
        val clock = ClockBox()
        val capture = FakeCapture()
        val results = mutableListOf<ServerRecordingResult>()
        val controller = ServerRecordingController(
            scope = this,
            capture = capture,
            transcribe = { _, _ -> "capped" },
            clock = { clock.now },
        )
        controller.onFinish = { results.add(it) }
        controller.start()
        clock.now = 60_000
        capture.emit(-70.0)
        advanceUntilIdle()
        assertEquals(listOf(ServerRecordingResult.Transcribed("capped")), results)
        assertEquals(ServerRecordingDecision.END_MAX_DURATION, controller.endReason)
    }

    @Test
    fun quietRecordingWaitsUntilCap() = runTest {
        val clock = ClockBox()
        val capture = FakeCapture()
        val results = mutableListOf<ServerRecordingResult>()
        val controller = ServerRecordingController(
            scope = this,
            capture = capture,
            transcribe = { _, _ -> "quiet" },
            clock = { clock.now },
        )
        controller.onFinish = { results.add(it) }
        controller.start()
        clock.now = 30_000
        capture.emit(-80.0)
        assertTrue(results.isEmpty())
        assertTrue(controller.isRecording)
        clock.now = 60_000
        capture.emit(-80.0)
        advanceUntilIdle()
        assertEquals(listOf(ServerRecordingResult.Transcribed("quiet")), results)
    }

    @Test
    fun cancelSkipsTranscription() {
        val capture = FakeCapture()
        val results = mutableListOf<ServerRecordingResult>()
        var transcribed = 0
        val controller = ServerRecordingController(
            scope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Unconfined),
            capture = capture,
            transcribe = { _, _ ->
                transcribed += 1
                "never"
            },
        )
        controller.onFinish = { results.add(it) }
        controller.start()
        controller.cancel()
        assertEquals(listOf(ServerRecordingResult.Cancelled), results)
        assertTrue(capture.cancelled)
        assertEquals(0, transcribed)
    }

    @Test
    fun manualFinishAndEmptyAudio() = runTest {
        val capture = FakeCapture()
        val results = mutableListOf<ServerRecordingResult>()
        val controller = ServerRecordingController(
            scope = this,
            capture = capture,
            transcribe = { _, _ -> "manual" },
        )
        controller.onFinish = { results.add(it) }
        controller.start()
        controller.finish()
        advanceUntilIdle()
        assertEquals(listOf(ServerRecordingResult.Transcribed("manual")), results)

        val empty = FakeCapture()
        empty.audio = null
        val emptyResults = mutableListOf<ServerRecordingResult>()
        val emptyController = ServerRecordingController(
            scope = this,
            capture = empty,
            transcribe = { _, _ -> "unused" },
        )
        emptyController.onFinish = { emptyResults.add(it) }
        emptyController.start()
        emptyController.finish()
        assertEquals(
            listOf(ServerRecordingResult.Failed("No audio was recorded.")),
            emptyResults,
        )
    }

    @Test
    fun transcriptionFailureIsReported() = runTest {
        val capture = FakeCapture()
        val results = mutableListOf<ServerRecordingResult>()
        val controller = ServerRecordingController(
            scope = this,
            capture = capture,
            transcribe = { _, _ -> throw IllegalStateException("offline") },
        )
        controller.onFinish = { results.add(it) }
        controller.start()
        controller.finish()
        advanceUntilIdle()
        assertEquals(listOf(ServerRecordingResult.Failed("offline")), results)
    }

    @Test
    fun levelsAreReported() {
        val capture = FakeCapture()
        val levels = mutableListOf<Double>()
        val controller = ServerRecordingController(
            scope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Unconfined),
            capture = capture,
            transcribe = { _, _ -> "unused" },
        )
        controller.onLevel = { levels.add(it) }
        controller.start()
        capture.emit(-30.0)
        assertEquals(-30.0, controller.levelDBFS, 0.001)
        assertEquals(listOf(-30.0), levels)
    }

    private class ClockBox {
        var now: Long = 0
    }

    private class FakeCapture : ServerAudioCapturePort {
        var audio: ByteArray? = Companion.audio
        var started = false
        var stopped = false
        var cancelled = false
        private var onLevel: ((Double) -> Unit)? = null

        override fun start(onLevel: (Double) -> Unit) {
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
            val audio = byteArrayOf(1, 2, 3, 4)
        }
    }
}
