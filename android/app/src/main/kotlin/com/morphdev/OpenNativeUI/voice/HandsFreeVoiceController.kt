package com.morphdev.OpenNativeUI.voice

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceChatPort
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceInputPort
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceLoop
import com.morphdev.OpenNativeUI.core.voice.StandardVoicePolicy
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceSpeechPort
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceStatus
import kotlinx.coroutines.CoroutineScope

/** Adapts the existing Android dictation service to the Standard voice input port. */
class DictationVoiceInput(
    private val dictation: SpeechDictation,
) : StandardVoiceInputPort {
    override fun start(
        onFinal: (String) -> Unit,
        onFailure: (String) -> Unit,
        onLevel: (Float) -> Unit,
    ): Boolean {
        if (!dictation.isAvailable) {
            onFailure("Speech recognition is unavailable.")
            return false
        }
        dictation.startLevelAware(
            onPartial = {},
            onFinal = { text -> onFinal(text) },
            onError = { message -> onFailure(message) },
            onLevel = onLevel,
        )
        return true
    }

    override fun stop(finalize: Boolean) {
        if (finalize) dictation.stop() else dictation.cancel()
    }

    fun destroy() {
        dictation.destroy()
    }
}

/** Adapts the existing Android TTS service to the Standard voice speech port. */
class HandsFreeSpeech(
    private val playback: SpeechPlayback,
) : StandardVoiceSpeechPort {
    override suspend fun speak(text: String) {
        kotlinx.coroutines.suspendCancellableCoroutine { continuation ->
            playback.speak(text) {
                if (continuation.isActive) continuation.resumeWith(Result.success(Unit))
            }
        }
    }

    override fun stop() {
        playback.stop()
    }

    fun destroy() {
        playback.destroy()
    }
}

/**
 * Compose-facing hands-free controller: listen → dispatch → speak → rearm, with
 * mute/pause/stop and pending-decision handling.
 */
class HandsFreeVoiceController(
    scope: CoroutineScope,
    private val input: StandardVoiceInputPort,
    chat: StandardVoiceChatPort,
    private val speech: HandsFreeSpeech,
    policy: StandardVoicePolicy = StandardVoicePolicy(),
    private val destroyInput: () -> Unit = {},
) {
    var status by mutableStateOf<StandardVoiceStatus>(StandardVoiceStatus.Off)
        private set
    var isMuted by mutableStateOf(false)
        private set
    var level by mutableStateOf(0f)
        private set
    var onStateChange: ((StandardVoiceStatus, Boolean) -> Unit)? = null

    private var loopRef: StandardVoiceLoop? = null
    private val loop: StandardVoiceLoop = StandardVoiceLoop(
        scope = scope,
        input = input,
        chat = chat,
        speech = speech,
        policy = policy,
    ) { value ->
        status = value
        isMuted = loopRef?.isMuted ?: false
        onStateChange?.invoke(status, isMuted)
    }.also { loopRef = it }

    init {
        loop.onLevel = { value -> level = value.coerceIn(0f, 1f) }
    }

    val isActive: Boolean get() = loop.isActive
    val isVisible: Boolean get() = status != StandardVoiceStatus.Off
    val dispatches: Int get() = loop.dispatches

    fun start() {
        level = 0f
        loop.start()
        isMuted = loop.isMuted
        onStateChange?.invoke(status, isMuted)
    }

    fun stop() {
        loop.stop()
        isMuted = false
        level = 0f
        onStateChange?.invoke(status, isMuted)
    }

    fun toggleMute() {
        loop.toggleMute()
        isMuted = loop.isMuted
        if (isMuted) level = 0f
        onStateChange?.invoke(status, isMuted)
    }

    fun resume() {
        loop.resume()
        isMuted = loop.isMuted
        onStateChange?.invoke(status, isMuted)
    }

    fun interrupt() {
        loop.interrupt()
    }

    fun notifyPendingDecision() {
        loop.notifyPendingDecision()
        isMuted = false
    }

    fun destroy() {
        loop.stop()
        destroyInput()
        speech.destroy()
    }
}
