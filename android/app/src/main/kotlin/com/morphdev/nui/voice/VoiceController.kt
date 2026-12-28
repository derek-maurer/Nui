package com.morphdev.nui.voice

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

class VoiceController(
    private val dictation: SpeechDictation,
    private val playback: SpeechPlayback,
) {
    var isListening by mutableStateOf(false)
        private set
    var isSpeaking by mutableStateOf(false)
        private set
    var status by mutableStateOf("")
        private set
    var barActive by mutableStateOf(false)
        private set
    var partialText by mutableStateOf("")
        private set

    /** Latest microphone level for the scope; read per frame without recomposing the composer. */
    @Volatile
    var latestLevel: Float = 0f
        private set
    var speakingMessageId by mutableStateOf<String?>(null)
        private set
    var readingTitle by mutableStateOf<String?>(null)
        private set
    var isReadAloudPreparing by mutableStateOf(false)
        private set
    var isReadAloudPaused by mutableStateOf(false)
        private set
    var readAloudPositionMs by mutableStateOf(0L)
        private set
    var readAloudDurationMs by mutableStateOf(0L)
        private set
    var isReadAloudServerBacked by mutableStateOf(playback.isServerBacked)
        private set
    var canPauseReadAloud by mutableStateOf(playback.supportsPause)
        private set
    var canSeekReadAloud by mutableStateOf(playback.supportsSeek)
        private set

    val isDictationAvailable: Boolean get() = dictation.isAvailable
    val readAloudSourceLabel: String
        get() = if (isReadAloudServerBacked) "Open WebUI voice" else "Device voice"

    private var baseText = ""
    private var onText: ((String) -> Unit)? = null
    private var finalDeferred: CompletableDeferred<String>? = null
    private var readGeneration = 0
    private var streamMessageId: String? = null
    private var streamFinishedCallback: (() -> Unit)? = null

    init {
        playback.setStateListener { state ->
            if (!isSpeaking) return@setStateListener
            isReadAloudPreparing = state.isPreparing
            isReadAloudPaused = state.isPaused
            readAloudPositionMs = state.positionMs
            readAloudDurationMs = state.durationMs
            syncPlaybackCapabilities()
        }
    }

    private fun syncPlaybackCapabilities() {
        isReadAloudServerBacked = playback.isServerBacked
        canPauseReadAloud = playback.supportsPause
        canSeekReadAloud = playback.supportsSeek
    }

    fun toggleDictation(currentText: String, consumer: (String) -> Unit) {
        if (isListening) {
            stopDictation()
        } else {
            startDictation(currentText, consumer)
        }
    }

    fun startDictation(currentText: String, consumer: (String) -> Unit) {
        if (!dictation.isAvailable) {
            status = "Speech recognition is unavailable."
            return
        }
        baseText = currentText.trimEnd()
        onText = consumer
        isListening = true
        status = "Listening…"
        dictation.start(
            onPartial = { partial ->
                if (partial.isNotEmpty()) {
                    consumer(join(baseText, partial))
                }
            },
            onFinal = { final ->
                isListening = false
                status = if (final.isEmpty()) "No speech was recognized." else "Transcription complete"
                if (final.isNotEmpty()) consumer(join(baseText, final))
                onText = null
            },
            onError = { message ->
                isListening = false
                status = message
                onText = null
            },
        )
    }

    fun stopDictation() {
        dictation.stop()
        isListening = false
        status = ""
        onText = null
    }

    /** Starts the ChatGPT-style bar: live words and a level waveform. */
    fun startDictationBar() {
        if (!dictation.isAvailable) {
            status = "Speech recognition is unavailable."
            return
        }
        barActive = true
        isListening = true
        partialText = ""
        latestLevel = 0f
        status = ""
        finalDeferred = CompletableDeferred()
        dictation.startLevelAware(
            onPartial = { partial -> partialText = partial },
            onFinal = { final ->
                partialText = final
                isListening = false
                finalDeferred?.complete(final)
            },
            onError = { message ->
                status = message
                isListening = false
                finalDeferred?.complete(partialText)
            },
            onLevel = { level ->
                latestLevel = level.coerceIn(0f, 1f)
            },
        )
    }

    /** Stops recognition and resolves with the final transcript. */
    suspend fun finishDictationBar(): String {
        val fallback = partialText
        val pending = finalDeferred
        if (pending == null) {
            resetBar()
            return fallback
        }
        if (!pending.isCompleted) {
            dictation.stop()
        }
        val final = withTimeoutOrNull(2_500) { pending.await() } ?: fallback
        if (!pending.isCompleted) dictation.cancel()
        resetBar()
        return final
    }

    fun cancelDictationBar() {
        dictation.cancel()
        resetBar()
    }

    private fun resetBar() {
        barActive = false
        isListening = false
        partialText = ""
        latestLevel = 0f
        finalDeferred = null
        status = ""
    }

    fun toggleSpeak(text: String, messageId: String? = null, title: String? = null) {
        if (isSpeaking) {
            stopSpeaking()
        } else {
            speak(text, messageId, title)
        }
    }

    fun speak(text: String, messageId: String? = null, title: String? = null) {
        if (text.isBlank()) return
        streamMessageId = null
        streamFinishedCallback = null
        readGeneration += 1
        val generation = readGeneration
        isSpeaking = true
        speakingMessageId = messageId
        readingTitle = title
        isReadAloudPreparing = playback.isServerBacked
        isReadAloudPaused = false
        readAloudPositionMs = 0L
        readAloudDurationMs = 0L
        status = ""
        playback.speak(text) {
            if (generation == readGeneration) {
                finishReadAloud()
            }
        }
        syncPlaybackCapabilities()
    }

    /** Auto-speak session driven by [appendAutoSpeakChunk] / [finishAutoSpeak]. */
    fun beginAutoSpeak(
        messageId: String,
        title: String?,
        onFinished: (String) -> Unit,
    ) {
        readGeneration += 1
        val generation = readGeneration
        isSpeaking = true
        speakingMessageId = messageId
        readingTitle = title
        isReadAloudPreparing = playback.isServerBacked
        isReadAloudPaused = false
        readAloudPositionMs = 0L
        readAloudDurationMs = 0L
        status = ""
        streamMessageId = messageId
        streamFinishedCallback = { onFinished(messageId) }
        playback.beginStream {
            if (generation == readGeneration) {
                val callback = streamFinishedCallback
                streamFinishedCallback = null
                streamMessageId = null
                finishReadAloud()
                callback?.invoke()
            }
        }
        syncPlaybackCapabilities()
    }

    fun appendAutoSpeakChunk(text: String) {
        if (!isSpeaking || streamMessageId == null) return
        playback.appendChunk(text)
    }

    fun finishAutoSpeak() {
        if (!isSpeaking || streamMessageId == null) return
        playback.finishStream()
    }

    fun updateAutoSpeakTitle(title: String) {
        if (!isSpeaking || !readingTitle.isNullOrBlank()) return
        val trimmed = title.trim()
        if (trimmed.isNotEmpty()) readingTitle = trimmed.take(90)
    }

    fun pauseReadAloud() {
        if (!isSpeaking || !playback.supportsPause) return
        playback.pause()
        isReadAloudPaused = true
    }

    fun resumeReadAloud() {
        if (!isSpeaking || !playback.supportsPause) return
        playback.resume()
        isReadAloudPaused = false
    }

    fun seekReadAloud(deltaMs: Long) {
        if (!isSpeaking || !playback.supportsSeek) return
        playback.seekBy(deltaMs)
    }

    fun stopSpeaking() {
        val callback = streamFinishedCallback
        streamFinishedCallback = null
        streamMessageId = null
        readGeneration += 1
        playback.stop()
        finishReadAloud()
        callback?.invoke()
    }

    private fun finishReadAloud() {
        isSpeaking = false
        speakingMessageId = null
        readingTitle = null
        isReadAloudPreparing = false
        isReadAloudPaused = false
        readAloudPositionMs = 0L
        readAloudDurationMs = 0L
        isReadAloudServerBacked = false
        canPauseReadAloud = false
        canSeekReadAloud = false
        status = ""
    }

    fun showStatus(message: String) {
        status = message
    }

    fun destroy() {
        dictation.destroy()
        playback.destroy()
    }

    private fun join(base: String, addition: String): String =
        if (base.isBlank()) addition else "$base $addition"
}
