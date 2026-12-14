package com.morphdev.OpenNativeUI.voice

import android.content.Context
import android.media.MediaPlayer
import com.morphdev.OpenNativeUI.core.backends.openwebui.OpenWebUIClient
import com.morphdev.OpenNativeUI.core.backends.openwebui.synthesizeSpeech
import com.morphdev.OpenNativeUI.core.voice.VoiceTextSanitizer
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.io.File
import java.util.UUID

/** Open WebUI `/audio/speech` playback with device fallback handled by the caller. */
class ServerSpeechPlayback(
    private val context: Context,
    private val client: () -> OpenWebUIClient?,
    private val voice: () -> String?,
    private val speed: () -> Double,
    private val onError: () -> Unit = {},
) : SpeechPlayback {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var speaker: MediaPlayer? = null
    private var file: File? = null
    private var job: Job? = null

    override fun speak(text: String, onDone: () -> Unit) {
        stop()
        val cleaned = VoiceTextSanitizer.sanitize(text)
        if (cleaned.isEmpty()) {
            onDone()
            return
        }
        val api = client()
        if (api == null) {
            onError()
            onDone()
            return
        }
        job = scope.launch {
            try {
                val audio = api.synthesizeSpeech(
                    input = cleaned,
                    voice = voice()?.takeIf { it.isNotBlank() },
                    speed = speed(),
                )
                val output = File(
                    context.cacheDir,
                    "nui-tts-${UUID.randomUUID()}.${extension(audio.mimeType)}",
                )
                output.writeBytes(audio.data)
                file = output
                val player = MediaPlayer()
                player.setDataSource(output.absolutePath)
                player.setOnCompletionListener {
                    finish()
                    onDone()
                }
                player.setOnErrorListener { _, _, _ ->
                    finish()
                    onError()
                    onDone()
                    true
                }
                player.prepare()
                player.start()
                speaker = player
            } catch (error: Exception) {
                finish()
                onError()
                onDone()
            }
        }
    }

    override fun stop() {
        job?.cancel()
        job = null
        speaker?.let {
            runCatching { it.stop() }
            runCatching { it.release() }
        }
        speaker = null
        file?.delete()
        file = null
    }

    override fun destroy() {
        stop()
        scope.coroutineContext[Job]?.cancel()
    }

    private fun finish() {
        speaker?.let {
            runCatching { it.release() }
        }
        speaker = null
        file?.delete()
        file = null
    }

    private fun extension(mimeType: String): String = when {
        mimeType.contains("wav") -> "wav"
        mimeType.contains("ogg") -> "ogg"
        mimeType.contains("mp4") || mimeType.contains("m4a") -> "m4a"
        mimeType.contains("webm") -> "webm"
        else -> "mp3"
    }
}
