package com.morphdev.nui.voice

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume
import java.util.Locale
import java.util.UUID

interface SpeechDictation {
    val isAvailable: Boolean
    fun start(
        onPartial: (String) -> Unit,
        onFinal: (String) -> Unit,
        onError: (String) -> Unit,
    )

    /**
     * Dictation bar variant: also reports a normalized 0..1 microphone level so
     * the waveform can animate. Implementations without metering fall back to
     * plain recognition.
     */
    fun startLevelAware(
        onPartial: (String) -> Unit,
        onFinal: (String) -> Unit,
        onError: (String) -> Unit,
        onLevel: (Float) -> Unit,
    ) {
        start(onPartial, onFinal, onError)
    }

    fun stop()
    fun cancel()
    fun destroy()
}

data class SpeechPlaybackState(
    val isPreparing: Boolean = false,
    val isPaused: Boolean = false,
    val positionMs: Long = 0L,
    val durationMs: Long = 0L,
)

interface SpeechPlayback {
    val isServerBacked: Boolean get() = false
    val supportsPause: Boolean get() = false
    val supportsSeek: Boolean get() = false
    fun setStateListener(listener: ((SpeechPlaybackState) -> Unit)?) {}
    fun speak(text: String, onDone: () -> Unit)
    /** Streaming session: enqueue chunks then call [finishStream]. */
    fun beginStream(onDone: () -> Unit) { onDone() }
    fun appendChunk(text: String) {}
    fun finishStream() {}
    fun pause() {}
    fun resume() {}
    fun seekBy(deltaMs: Long) {}
    fun stop()
    fun destroy()
}

/**
 * Dictation engine. Android 13+ streams our own microphone PCM into the
 * on-device SpeechRecognizer (or the default service preferring offline) for
 * immediate partials and PCM-derived levels; older devices use the platform
 * recognizer's own microphone path.
 */
@SuppressLint("NewApi")
class AndroidSpeechDictation(
    private val context: Context,
) : SpeechDictation {
    private var streaming: AndroidStreamingDictation? = null
    private var legacy: LegacyAndroidSpeechDictation? = null

    override val isAvailable: Boolean
        get() = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            SpeechRecognizer.isOnDeviceRecognitionAvailable(context) ||
                SpeechRecognizer.isRecognitionAvailable(context)
        } else {
            SpeechRecognizer.isRecognitionAvailable(context)
        }

    override fun start(
        onPartial: (String) -> Unit,
        onFinal: (String) -> Unit,
        onError: (String) -> Unit,
    ) = startLevelAware(onPartial, onFinal, onError) {}

    override fun startLevelAware(
        onPartial: (String) -> Unit,
        onFinal: (String) -> Unit,
        onError: (String) -> Unit,
        onLevel: (Float) -> Unit,
    ) {
        cancel()
        if (!isAvailable) {
            onError("Speech recognition is unavailable.")
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val engine = AndroidStreamingDictation(context, onPartial, onFinal, onError, onLevel)
            streaming = engine
            engine.start()
        } else {
            val engine = LegacyAndroidSpeechDictation(context)
            legacy = engine
            engine.startLevelAware(onPartial, onFinal, onError, onLevel)
        }
    }

    override fun stop() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            streaming?.stop()
        }
        legacy?.stop()
    }

    override fun cancel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            streaming?.cancel()
        }
        streaming = null
        legacy?.cancel()
        legacy = null
    }

    override fun destroy() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            streaming?.destroy()
        }
        streaming = null
        legacy?.destroy()
        legacy = null
    }
}

private class LegacyAndroidSpeechDictation(
    private val context: Context,
) : SpeechDictation {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var recognizer: SpeechRecognizer? = null

    override val isAvailable: Boolean
        get() = SpeechRecognizer.isRecognitionAvailable(context)

    override fun start(
        onPartial: (String) -> Unit,
        onFinal: (String) -> Unit,
        onError: (String) -> Unit,
    ) = startLevelAware(onPartial, onFinal, onError) {}

    override fun startLevelAware(
        onPartial: (String) -> Unit,
        onFinal: (String) -> Unit,
        onError: (String) -> Unit,
        onLevel: (Float) -> Unit,
    ) {
        if (!isAvailable) {
            onError("Speech recognition is unavailable.")
            return
        }
        stop()
        val recognizer = SpeechRecognizer.createSpeechRecognizer(context).also {
            this.recognizer = it
        }
        recognizer.setRecognitionListener(
            object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) = Unit
                override fun onBeginningOfSpeech() = Unit
                override fun onRmsChanged(rmsdB: Float) {
                    val level = ((rmsdB + 2f) / 12f).coerceIn(0f, 1f)
                    mainHandler.post { onLevel(level) }
                }
                override fun onBufferReceived(buffer: ByteArray?) = Unit
                override fun onEndOfSpeech() = Unit

                override fun onError(error: Int) {
                    mainHandler.post { onError(errorMessage(error)) }
                }

                override fun onResults(results: Bundle?) {
                    val text = results
                        ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        ?.firstOrNull()
                        .orEmpty()
                    mainHandler.post { onFinal(text.trim()) }
                }

                override fun onPartialResults(partialResults: Bundle?) {
                    val text = partialResults
                        ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        ?.firstOrNull()
                        .orEmpty()
                    mainHandler.post { onPartial(text.trim()) }
                }

                override fun onEvent(eventType: Int, params: Bundle?) = Unit
            },
        )
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
            )
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.getDefault().toLanguageTag())
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
        }
        recognizer.startListening(intent)
    }

    override fun stop() {
        recognizer?.stopListening()
    }

    override fun cancel() {
        recognizer?.cancel()
        recognizer?.destroy()
        recognizer = null
    }

    override fun destroy() {
        cancel()
    }

    private fun errorMessage(error: Int): String = when (error) {
        SpeechRecognizer.ERROR_NO_MATCH -> "No speech was recognized."
        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "No speech was detected."
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "Microphone permission is required."
        SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT ->
            "Speech recognition needs a network connection."
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "Speech recognition is busy."
        else -> "Dictation stopped."
    }
}

class AndroidSpeechPlayback(
    context: Context,
) : SpeechPlayback {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val prefs = context.getSharedPreferences("nui", 0)
    private var ready = false
    private var pending: Pair<String, () -> Unit>? = null
    private var engine: TextToSpeech? = null

    init {
        engine = TextToSpeech(context.applicationContext) { status ->
        ready = status == TextToSpeech.SUCCESS
        if (ready) {
            engine?.setLanguage(Locale.getDefault())
            engine?.setSpeechRate(prefs.getFloat("nui.deviceTtsRate", 1f))
            engine?.setPitch(prefs.getFloat("nui.deviceTtsPitch", 1f))
            engine?.setOnUtteranceProgressListener(
                object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) = Unit

                    override fun onDone(utteranceId: String?) {
                        pending?.second?.let { callback ->
                            mainHandler.post { callback() }
                        }
                        pending = null
                    }

                    @Deprecated("Deprecated in Java")
                    override fun onError(utteranceId: String?) {
                        pending?.second?.let { callback ->
                            mainHandler.post { callback() }
                        }
                        pending = null
                    }
                },
            )
            pending?.let { (text, callback) ->
                pending = null
                speak(text, callback)
            }
        }
        }
    }

    override fun speak(text: String, onDone: () -> Unit) {
        val cleaned = sanitize(text)
        if (cleaned.isEmpty()) {
            onDone()
            return
        }
        if (!ready) {
            pending = cleaned to onDone
            return
        }
        engine?.setSpeechRate(prefs.getFloat("nui.deviceTtsRate", 1f))
        engine?.setPitch(prefs.getFloat("nui.deviceTtsPitch", 1f))
        prefs.getString("nui.deviceTtsVoice", null)?.let { name ->
            engine?.voices?.firstOrNull { it.name == name }?.let { engine?.voice = it }
        }
        engine?.speak(
            cleaned,
            TextToSpeech.QUEUE_FLUSH,
            Bundle().apply {
                putFloat(
                    TextToSpeech.Engine.KEY_PARAM_VOLUME,
                    prefs.getFloat("nui.deviceTtsVolume", 1f),
                )
            },
            UUID.randomUUID().toString(),
        )
    }

    override fun stop() {
        pending = null
        engine?.stop()
    }

    override fun destroy() {
        pending = null
        engine?.stop()
        engine?.shutdown()
        engine = null
    }

    private fun sanitize(text: String): String = text
        .replace(Regex("```[\\s\\S]*?```"), " ")
        .replace(Regex("`([^`]+)`"), "$1")
        .replace(Regex("!\\[[^\\]]*\\]\\([^\\)]*\\)"), " ")
        .replace(Regex("\\[([^\\]]+)\\]\\([^\\)]*\\)"), "$1")
        .replace(Regex("https?://\\S+"), " ")
        .replace(Regex("[#>*_~\\[\\]]"), " ")
        .split(Regex("\\s+"))
        .filter { it.isNotBlank() }
        .joinToString(" ")
}

/** Lists the device TTS engines' voices for the settings picker. */
suspend fun deviceVoiceNames(context: Context): List<String> =
    suspendCancellableCoroutine { continuation ->
        var engine: TextToSpeech? = null
        engine = TextToSpeech(context.applicationContext) { status ->
            val names = if (status == TextToSpeech.SUCCESS) {
                engine?.voices?.map { it.name }?.distinct()?.sorted().orEmpty()
            } else {
                emptyList()
            }
            engine?.shutdown()
            if (continuation.isActive) continuation.resume(names)
        }
    }
