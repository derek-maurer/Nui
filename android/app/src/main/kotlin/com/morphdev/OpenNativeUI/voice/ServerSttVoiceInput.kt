package com.morphdev.OpenNativeUI.voice

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import androidx.core.content.ContextCompat
import com.morphdev.OpenNativeUI.core.voice.ServerAudioCapturePort
import com.morphdev.OpenNativeUI.core.voice.ServerRecordingController
import com.morphdev.OpenNativeUI.core.voice.ServerRecordingPolicy
import com.morphdev.OpenNativeUI.core.voice.ServerRecordingResult
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceInputPort
import com.morphdev.OpenNativeUI.core.voice.StandardVoicePreferences
import kotlinx.coroutines.CoroutineScope

/** Server-STT input: records audio, transcribes it, and feeds the hands-free loop. */
class ServerSttVoiceInput(
    private val scope: CoroutineScope,
    private val preferences: StandardVoicePreferences,
    private val transcribe: suspend (ByteArray, String?) -> String,
    private val captureFactory: () -> ServerAudioCapturePort,
    private val permissionGranted: () -> Boolean,
    private val clock: () -> Long = { System.currentTimeMillis() },
) : StandardVoiceInputPort {
    private var controller: ServerRecordingController? = null

    override fun start(
        onFinal: (String) -> Unit,
        onFailure: (String) -> Unit,
        onLevel: (Float) -> Unit,
    ): Boolean {
        if (!permissionGranted()) {
            onFailure("Microphone permission is required.")
            return false
        }
        val recorder = ServerRecordingController(
            scope = scope,
            capture = captureFactory(),
            transcribe = transcribe,
            policy = ServerRecordingPolicy(
                silenceHoldMilliseconds = preferences.silenceHoldMilliseconds,
                thresholdDBFS = preferences.thresholdDBFS,
            ),
            language = preferences.language,
            clock = clock,
        )
        recorder.onFinish = { result ->
            when (result) {
                is ServerRecordingResult.Transcribed -> onFinal(result.text)
                is ServerRecordingResult.Failed -> onFailure(result.message)
                ServerRecordingResult.Cancelled -> Unit
            }
        }
        recorder.onLevel = { dbfs ->
            onLevel(((dbfs + 60) / 60).coerceIn(0.0, 1.0).toFloat())
        }
        return try {
            recorder.start()
            controller = recorder
            true
        } catch (error: Exception) {
            onFailure(error.message ?: "Server recording could not start.")
            false
        }
    }

    override fun stop(finalize: Boolean) {
        if (finalize) {
            controller?.finish()
        } else {
            controller?.cancel()
            controller = null
        }
    }

    fun destroy() {
        controller?.cancel()
        controller = null
    }

    companion object {
        fun microphonePermission(context: Context): () -> Boolean = {
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.RECORD_AUDIO,
            ) == PackageManager.PERMISSION_GRANTED
        }
    }
}
