package com.morphdev.nui.voice

import android.content.Context
import android.media.MediaPlayer
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import com.morphdev.nui.core.backends.openwebui.OpenWebUIClient
import com.morphdev.nui.core.backends.openwebui.ServerSpeechAudio
import com.morphdev.nui.core.backends.openwebui.synthesizeSpeech
import com.morphdev.nui.core.voice.StreamingSpeechPipeline
import com.morphdev.nui.core.voice.VoiceTextSanitizer
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.File
import java.util.Locale
import java.util.UUID

/**
 * Unified read-aloud playback for both manual play and dictation auto-speak.
 * Text is split into streaming chunks so server TTS starts after the first
 * sentence/clause instead of waiting for the whole reply. Open WebUI server
 * voice prefetches one chunk ahead while the current one plays, and falls back
 * to device voice for remaining chunks on failure.
 *
 * Mirrors Apple's `ReadAloudSpeaker`.
 */
class ReadAloudPlayback(
    context: Context,
    private val clientProvider: () -> OpenWebUIClient?,
    private val serverEnabled: () -> Boolean,
    private val voice: () -> String?,
    private val speed: () -> Double,
) : SpeechPlayback {
    private val appContext = context.applicationContext
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val prefs = appContext.getSharedPreferences("nui", 0)
    private var stateListener: ((SpeechPlaybackState) -> Unit)? = null

    private var engine: TextToSpeech? = null
    private var ttsReady = false
    private var ttsFailed = false
    private val pendingTtsIds = mutableSetOf<String>()
    private val pendingDeviceTexts = ArrayDeque<String>()
    private var firstDeviceChunk = true

    private var sessionToken = 0
    private var active = false
    private var doneCallback: (() -> Unit)? = null
    private var streamFinished = false
    private val chunks = mutableListOf<String>()
    private var signal = Channel<Unit>(Channel.CONFLATED)
    private var playbackJob: Job? = null
    private var mediaPlayer: MediaPlayer? = null
    private var currentFile: File? = null
    private var paused = false
    private var preparing = false
    private var serverSession = false

    override val isServerBacked: Boolean get() = serverSession
    override val supportsPause: Boolean get() = serverSession
    override val supportsSeek: Boolean get() = false

    init {
        engine = TextToSpeech(appContext) { status ->
            ttsReady = status == TextToSpeech.SUCCESS
            ttsFailed = !ttsReady
            if (!ttsReady) {
                pendingDeviceTexts.clear()
                pendingTtsIds.clear()
            }
            if (ttsReady) {
                engine?.setLanguage(Locale.getDefault())
                engine?.setSpeechRate(prefs.getFloat("nui.deviceTtsRate", 1f))
                engine?.setPitch(prefs.getFloat("nui.deviceTtsPitch", 1f))
                engine?.setOnUtteranceProgressListener(
                    object : UtteranceProgressListener() {
                        override fun onStart(utteranceId: String?) = Unit

                        override fun onDone(utteranceId: String?) {
                            if (utteranceId != null) pendingTtsIds.remove(utteranceId)
                        }

                        @Deprecated("Deprecated in Java")
                        override fun onError(utteranceId: String?) {
                            if (utteranceId != null) pendingTtsIds.remove(utteranceId)
                        }
                    },
                )
                val queued = pendingDeviceTexts.toList()
                pendingDeviceTexts.clear()
                queued.forEach { speakDeviceChunk(it) }
            }
        }
    }

    override fun setStateListener(listener: ((SpeechPlaybackState) -> Unit)?) {
        stateListener = listener
    }

    private fun emit() {
        stateListener?.invoke(
            SpeechPlaybackState(
                isPreparing = preparing,
                isPaused = paused,
                positionMs = 0L,
                durationMs = 0L,
            ),
        )
    }

    override fun speak(text: String, onDone: () -> Unit) {
        val pipeline = StreamingSpeechPipeline()
        val speakable = pipeline.append(text) + pipeline.finish()
        if (speakable.isEmpty()) {
            stopInternal()
            onDone()
            return
        }
        beginStream(onDone)
        speakable.forEach { appendChunk(it) }
        finishStream()
    }

    override fun beginStream(onDone: () -> Unit) {
        stopInternal()
        sessionToken += 1
        val token = sessionToken
        active = true
        doneCallback = onDone
        streamFinished = false
        chunks.clear()
        signal = Channel(Channel.CONFLATED)
        paused = false
        preparing = false
        firstDeviceChunk = true
        val client = if (serverEnabled()) clientProvider() else null
        serverSession = client != null
        if (client != null) {
            preparing = true
            emit()
            val resolvedVoice = voice()
            val resolvedSpeed = speed()
            playbackJob = scope.launch {
                playServer(client, resolvedVoice, resolvedSpeed, token)
            }
        } else {
            emit()
            playbackJob = scope.launch { playDevice(token) }
        }
    }

    override fun appendChunk(text: String) {
        if (!active) return
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return
        chunks.add(trimmed)
        signal.trySend(Unit)
    }

    override fun finishStream() {
        if (!active) return
        streamFinished = true
        signal.trySend(Unit)
    }

    override fun pause() {
        if (!active || !supportsPause || paused) return
        paused = true
        mediaPlayer?.let { runCatching { it.pause() } }
        emit()
    }

    override fun resume() {
        if (!active || !supportsPause || !paused) return
        paused = false
        mediaPlayer?.let { runCatching { it.start() } }
        emit()
    }

    override fun seekBy(deltaMs: Long) = Unit

    override fun stop() {
        stopInternal()
        emit()
    }

    override fun destroy() {
        stop()
        scope.cancel()
        engine?.shutdown()
        engine = null
        ttsReady = false
    }

    private fun stopInternal() {
        playbackJob?.cancel()
        playbackJob = null
        releasePlayer()
        engine?.stop()
        pendingTtsIds.clear()
        pendingDeviceTexts.clear()
        firstDeviceChunk = true
        active = false
        doneCallback = null
        streamFinished = false
        chunks.clear()
        paused = false
        preparing = false
        serverSession = false
        signal.close()
    }

    private fun complete(token: Int) {
        if (token != sessionToken || !active) return
        active = false
        preparing = false
        paused = false
        serverSession = false
        val callback = doneCallback
        doneCallback = null
        emit()
        callback?.invoke()
    }

    private suspend fun playDevice(token: Int) = coroutineScope {
        var index = 0
        while (isActive && active) {
            if (index >= chunks.size) {
                if (streamFinished) break
                signal.receive()
                continue
            }
            speakDeviceChunk(VoiceTextSanitizer.sanitize(chunks[index]))
            index++
        }
        waitForDeviceDrain()
        if (isActive && active) complete(token)
    }

    private suspend fun playServer(
        client: OpenWebUIClient,
        requestedVoice: String?,
        requestedSpeed: Double,
        token: Int,
    ) = coroutineScope {
        var index = 0
        var prefetched: Pair<Int, Deferred<ServerSpeechAudio>>? = null
        var fallback = false
        var activePlayer: MediaPlayer? = null
        var activeFile: File? = null
        try {
            while (isActive && active) {
                if (index >= chunks.size) {
                    if (streamFinished) break
                    signal.receive()
                    continue
                }
                val text = chunks[index]
                if (fallback) {
                    speakDeviceChunk(VoiceTextSanitizer.sanitize(text))
                    index++
                    continue
                }

                val synth: Deferred<ServerSpeechAudio>
                val current = prefetched
                if (current != null && current.first == index) {
                    synth = current.second
                    prefetched = null
                } else {
                    current?.second?.cancel()
                    prefetched = null
                    synth = async {
                        client.synthesizeSpeech(text, requestedVoice, requestedSpeed)
                    }
                }

                val audio = try {
                    synth.await()
                } catch (cancel: CancellationException) {
                    throw cancel
                } catch (error: Exception) {
                    Log.w("NuiReadAloud", "Server TTS failed for chunk $index", error)
                    prefetched?.second?.cancel()
                    prefetched = null
                    fallback = true
                    serverSession = false
                    preparing = false
                    emit()
                    speakDeviceChunk(VoiceTextSanitizer.sanitize(text))
                    index++
                    continue
                }
                if (!isActive || !active) return@coroutineScope
                Log.d("NuiReadAloud", "Server audio chunk=$index bytes=${audio.data.size} mime=${audio.mimeType}")

                // Start next request only after this one completed, overlapping
                // synthesis with playback instead of issuing parallel requests.
                if (index + 1 < chunks.size) {
                    val nextText = chunks[index + 1]
                    prefetched = index + 1 to async {
                        client.synthesizeSpeech(nextText, requestedVoice, requestedSpeed)
                    }
                }

                val output = File(
                    appContext.cacheDir,
                    "nui-tts-${UUID.randomUUID()}.${extension(audio.mimeType)}",
                )
                currentFile = output
                activeFile = output
                output.writeBytes(audio.data)
                if (!isActive || !active) {
                    output.delete()
                    return@coroutineScope
                }
                val player = MediaPlayer()
                activePlayer = player
                mediaPlayer = player
                var played = false
                try {
                    player.setDataSource(output.absolutePath)
                    player.prepare()
                    preparing = false
                    emit()
                    if (!paused) player.start()
                    played = true
                    while (active && (player.isPlaying || paused)) {
                        if (prefetched == null && index + 1 < chunks.size) {
                            val nextText = chunks[index + 1]
                            prefetched = index + 1 to async {
                                client.synthesizeSpeech(nextText, requestedVoice, requestedSpeed)
                            }
                        }
                        delay(60)
                    }
                } catch (cancel: CancellationException) {
                    throw cancel
                } catch (error: Exception) {
                    Log.w("NuiReadAloud", "Server audio playback failed for chunk $index", error)
                    played = false
                }
                releasePlayer(player, output)
                activePlayer = null
                activeFile = null
                if (!active) return@coroutineScope
                if (!played) {
                    prefetched?.second?.cancel()
                    prefetched = null
                    fallback = true
                    serverSession = false
                    preparing = false
                    emit()
                    speakDeviceChunk(VoiceTextSanitizer.sanitize(text))
                }
                index++
            }
            if (fallback) waitForDeviceDrain()
            prefetched?.second?.cancel()
            if (isActive && active) complete(token)
        } finally {
            prefetched?.second?.cancel()
            releasePlayer(activePlayer, activeFile)
        }
    }

    private fun speakDeviceChunk(text: String) {
        val cleaned = VoiceTextSanitizer.sanitize(text)
        if (cleaned.isEmpty()) return
        if (ttsFailed) return
        val tts = engine
        if (!ttsReady || tts == null) {
            pendingDeviceTexts.addLast(cleaned)
            return
        }
        tts.setSpeechRate(prefs.getFloat("nui.deviceTtsRate", 1f))
        tts.setPitch(prefs.getFloat("nui.deviceTtsPitch", 1f))
        prefs.getString("nui.deviceTtsVoice", null)?.let { name ->
            tts.voices?.firstOrNull { it.name == name }?.let { tts.voice = it }
        }
        val id = UUID.randomUUID().toString()
        pendingTtsIds.add(id)
        val mode = if (firstDeviceChunk) TextToSpeech.QUEUE_FLUSH else TextToSpeech.QUEUE_ADD
        firstDeviceChunk = false
        val result = tts.speak(
            cleaned,
            mode,
            Bundle().apply {
                putFloat(
                    TextToSpeech.Engine.KEY_PARAM_VOLUME,
                    prefs.getFloat("nui.deviceTtsVolume", 1f),
                )
            },
            id,
        )
        if (result != TextToSpeech.SUCCESS) {
            Log.w("NuiReadAloud", "Device TTS rejected utterance result=$result")
            pendingTtsIds.remove(id)
        }
    }

    private suspend fun waitForDeviceDrain() {
        while (currentCoroutineContext().isActive &&
            (pendingTtsIds.isNotEmpty() || pendingDeviceTexts.isNotEmpty())
        ) {
            delay(50)
        }
        delay(120)
    }

    private fun releasePlayer(
        player: MediaPlayer? = mediaPlayer,
        file: File? = currentFile,
    ) {
        player?.let {
            runCatching { it.stop() }
            runCatching { it.release() }
        }
        if (mediaPlayer === player) mediaPlayer = null
        file?.delete()
        if (currentFile === file) currentFile = null
    }

    private fun extension(mimeType: String): String = when {
        mimeType.contains("wav") -> "wav"
        mimeType.contains("ogg") -> "ogg"
        mimeType.contains("mp4") || mimeType.contains("m4a") -> "m4a"
        mimeType.contains("webm") -> "webm"
        else -> "mp3"
    }
}
