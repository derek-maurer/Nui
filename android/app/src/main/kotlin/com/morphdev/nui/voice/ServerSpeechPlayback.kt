package com.morphdev.nui.voice

import android.content.Context
import android.media.MediaPlayer
import com.morphdev.nui.core.backends.openwebui.OpenWebUIClient
import com.morphdev.nui.core.backends.openwebui.synthesizeSpeech
import com.morphdev.nui.core.voice.VoiceTextSanitizer
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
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
    private var progressJob: Job? = null
    private var stateListener: ((SpeechPlaybackState) -> Unit)? = null
    private var preparing = false
    private var paused = false
    private var durationMs = 0L

    override val isServerBacked: Boolean = true
    override val supportsPause: Boolean = true
    override val supportsSeek: Boolean = true

    override fun setStateListener(listener: ((SpeechPlaybackState) -> Unit)?) {
        stateListener = listener
    }

    private fun emit(positionMs: Long? = null) {
        val position = positionMs
            ?: speaker?.let { runCatching { it.currentPosition.toLong() }.getOrDefault(0L) }
            ?: 0L
        stateListener?.invoke(
            SpeechPlaybackState(
                isPreparing = preparing,
                isPaused = paused,
                positionMs = position.coerceAtLeast(0L),
                durationMs = durationMs,
            ),
        )
    }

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
        preparing = true
        paused = false
        durationMs = 0L
        emit(0L)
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
                if (!isActive) {
                    output.delete()
                    return@launch
                }
                file = output
                val player = MediaPlayer()
                speaker = player
                player.setDataSource(output.absolutePath)
                player.setOnCompletionListener {
                    if (speaker === player) {
                        finish()
                        preparing = false
                        paused = false
                        durationMs = 0L
                        emit(0L)
                        onDone()
                    }
                }
                player.setOnErrorListener { _, _, _ ->
                    if (speaker === player) {
                        finish()
                        preparing = false
                        paused = false
                        durationMs = 0L
                        emit(0L)
                        onError()
                        onDone()
                    }
                    true
                }
                player.prepare()
                durationMs = player.duration
                    .takeIf { it > 0 }
                    ?.toLong()
                    ?: 0L
                preparing = false
                paused = false
                if (!isActive) {
                    finish()
                    return@launch
                }
                player.start()
                emit(0L)
                startProgress(player)
            } catch (cancel: CancellationException) {
                throw cancel
            } catch (error: Exception) {
                finish()
                preparing = false
                paused = false
                durationMs = 0L
                emit(0L)
                onError()
                onDone()
            }
        }
    }

    override fun pause() {
        val player = speaker ?: return
        if (!paused) {
            runCatching { player.pause() }
            paused = true
            emit()
        }
    }

    override fun resume() {
        val player = speaker ?: return
        if (paused) {
            runCatching { player.start() }
            paused = false
            emit()
        }
    }

    override fun seekBy(deltaMs: Long) {
        val player = speaker ?: return
        val current = runCatching { player.currentPosition.toLong() }.getOrDefault(0L)
        val max = if (durationMs > 0L) durationMs else Long.MAX_VALUE
        val target = (current + deltaMs).coerceIn(0L, max)
        runCatching { player.seekTo(target.toInt()) }
        emit(target)
    }

    private fun startProgress(player: MediaPlayer) {
        progressJob?.cancel()
        progressJob = scope.launch {
            while (isActive && speaker === player) {
                val position = runCatching { player.currentPosition.toLong() }
                    .getOrDefault(0L)
                emit(position)
                delay(200)
            }
        }
    }

    override fun stop() {
        job?.cancel()
        job = null
        releaseSpeaker()
        preparing = false
        paused = false
        durationMs = 0L
        emit(0L)
    }

    override fun destroy() {
        stop()
        scope.coroutineContext[Job]?.cancel()
    }

    private fun finish() {
        releaseSpeaker()
    }

    private fun releaseSpeaker() {
        progressJob?.cancel()
        progressJob = null
        speaker?.let {
            runCatching { it.stop() }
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
