package com.morphdev.OpenNativeUI.core.voice

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

data class ServerRecordingPolicy(
    val maxDurationMilliseconds: Int = 60_000,
    val silenceHoldMilliseconds: Int = 1_200,
    val thresholdDBFS: Double = -45.0,
)

enum class ServerRecordingDecision { CONTINUE, END_SILENCE, END_MAX_DURATION }

/** Decides when a server-recorded utterance ends: 60 s cap or silence after speech. */
class ServerRecordingDetector(val policy: ServerRecordingPolicy) {
    var startedAt: Long = 0
        private set
    var lastVoiceAt: Long? = null
        private set

    fun reset(at: Long) {
        startedAt = at
        lastVoiceAt = null
    }

    fun ingest(levelDBFS: Double, at: Long): ServerRecordingDecision {
        if (at - startedAt >= policy.maxDurationMilliseconds) {
            return ServerRecordingDecision.END_MAX_DURATION
        }
        if (levelDBFS >= policy.thresholdDBFS) {
            lastVoiceAt = at
        }
        val lastVoice = lastVoiceAt
        if (lastVoice != null &&
            at - lastVoice >= policy.silenceHoldMilliseconds &&
            at - startedAt >= policy.silenceHoldMilliseconds
        ) {
            return ServerRecordingDecision.END_SILENCE
        }
        return ServerRecordingDecision.CONTINUE
    }
}

sealed interface ServerRecordingResult {
    data class Transcribed(val text: String) : ServerRecordingResult
    data object Cancelled : ServerRecordingResult
    data class Failed(val message: String) : ServerRecordingResult
}

interface ServerAudioCapturePort {
    fun start(onLevel: (Double) -> Unit)
    /** Stops capture and returns the recorded audio bytes, or null when empty. */
    fun stop(): ByteArray?
    fun cancel()
}

/**
 * Records a server-STT utterance: meter levels, stop on silence/cap/cancel, then
 * transcribe the captured audio once.
 */
class ServerRecordingController(
    private val scope: CoroutineScope,
    private val capture: ServerAudioCapturePort,
    private val transcribe: suspend (ByteArray, String?) -> String,
    val policy: ServerRecordingPolicy = ServerRecordingPolicy(),
    private val language: String? = null,
    private val clock: () -> Long = { System.currentTimeMillis() },
) {
    var isRecording: Boolean = false
        private set
    var levelDBFS: Double = -160.0
        private set
    var endReason: ServerRecordingDecision? = null
        private set

    var onFinish: ((ServerRecordingResult) -> Unit)? = null
    var onLevel: ((Double) -> Unit)? = null

    private val detector = ServerRecordingDetector(policy)
    private var finished = false

    fun start() {
        if (isRecording || finished) return
        finished = false
        endReason = null
        levelDBFS = -160.0
        detector.reset(clock())
        isRecording = true
        try {
            capture.start { level -> handle(level) }
        } catch (error: Exception) {
            isRecording = false
            finished = true
            throw error
        }
    }

    /** Manual end (mute finalization): stop and transcribe what was captured. */
    fun finish() {
        if (!isRecording || finished) return
        endReason = null
        stopAndTranscribe()
    }

    fun cancel() {
        if (!isRecording || finished) return
        finished = true
        isRecording = false
        capture.cancel()
        onFinish?.invoke(ServerRecordingResult.Cancelled)
    }

    private fun handle(level: Double) {
        if (!isRecording || finished) return
        levelDBFS = level
        onLevel?.invoke(level)
        val decision = detector.ingest(level, clock())
        when (decision) {
            ServerRecordingDecision.CONTINUE -> Unit
            ServerRecordingDecision.END_SILENCE,
            ServerRecordingDecision.END_MAX_DURATION,
            -> {
                endReason = decision
                stopAndTranscribe()
            }
        }
    }

    private fun stopAndTranscribe() {
        finished = true
        isRecording = false
        val audio = capture.stop()
        if (audio == null || audio.isEmpty()) {
            onFinish?.invoke(ServerRecordingResult.Failed("No audio was recorded."))
            return
        }
        scope.launch {
            try {
                onFinish?.invoke(ServerRecordingResult.Transcribed(transcribe(audio, language)))
            } catch (error: Exception) {
                onFinish?.invoke(
                    ServerRecordingResult.Failed(
                        error.message ?: "The recording could not be transcribed.",
                    ),
                )
            }
        }
    }
}
