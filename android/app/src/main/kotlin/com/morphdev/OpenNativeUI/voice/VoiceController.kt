package com.morphdev.OpenNativeUI.voice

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
    var levels by mutableStateOf<List<Float>>(emptyList())
        private set

    val isDictationAvailable: Boolean get() = dictation.isAvailable

    private var baseText = ""
    private var onText: ((String) -> Unit)? = null
    private var finalDeferred: CompletableDeferred<String>? = null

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
        levels = emptyList()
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
                levels = (levels + level.coerceIn(0f, 1f)).takeLast(48)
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
        levels = emptyList()
        finalDeferred = null
        status = ""
    }

    fun toggleSpeak(text: String) {
        if (isSpeaking) {
            stopSpeaking()
        } else {
            speak(text)
        }
    }

    fun speak(text: String) {
        if (text.isBlank()) return
        isSpeaking = true
        status = "Reading aloud…"
        playback.speak(text) {
            isSpeaking = false
            status = ""
        }
    }

    fun stopSpeaking() {
        playback.stop()
        isSpeaking = false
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
