package com.morphdev.OpenNativeUI.core.voice

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

sealed interface StandardVoiceStatus {
    data object Off : StandardVoiceStatus
    data object Starting : StandardVoiceStatus
    data object Listening : StandardVoiceStatus
    data object Thinking : StandardVoiceStatus
    data object Speaking : StandardVoiceStatus
    data object Paused : StandardVoiceStatus
    data object WaitingForDecision : StandardVoiceStatus
    data class Failed(val message: String) : StandardVoiceStatus
}

data class StandardVoiceReply(
    val content: String,
    val hadError: Boolean = false,
    val hasPendingDecision: Boolean = false,
)

interface StandardVoiceInputPort {
    fun start(
        onFinal: (String) -> Unit,
        onFailure: (String) -> Unit,
        onLevel: (Float) -> Unit = {},
    ): Boolean
    fun stop(finalize: Boolean)
}

interface StandardVoiceChatPort {
    suspend fun send(text: String): StandardVoiceReply
    /** Aborts the in-flight assistant turn for an interrupt. */
    fun cancel() = Unit
}

interface StandardVoiceSpeechPort {
    suspend fun speak(text: String)
    fun stop()
}

/**
 * Drives the hands-free loop: listen → transcribe → dispatch → reply → speak → rearm.
 * Approval/AskUser replies stop the loop and return control to the typed UI.
 */
class StandardVoiceLoop(
    private val scope: CoroutineScope,
    private val input: StandardVoiceInputPort,
    private val chat: StandardVoiceChatPort,
    private val speech: StandardVoiceSpeechPort,
    policy: StandardVoicePolicy = StandardVoicePolicy(),
    private val onStatus: (StandardVoiceStatus) -> Unit = {},
) {
    val machine = StandardVoiceStateMachine(policy)

    var status: StandardVoiceStatus = StandardVoiceStatus.Off
        private set
    var dispatches: Int = 0
        private set

    private var retryJob: Job? = null
    private var turnJob: Job? = null

    /** Normalized 0..1 microphone level, forwarded from the active input port. */
    var onLevel: ((Float) -> Unit)? = null

    val isActive: Boolean get() = machine.isActive
    val isMuted: Boolean get() = machine.muted

    fun start() {
        if (machine.isActive) return
        setStatus(StandardVoiceStatus.Starting)
        handle(machine.start())
    }

    fun stop() {
        retryJob?.cancel()
        retryJob = null
        turnJob?.cancel()
        turnJob = null
        handle(machine.stop())
        setStatus(StandardVoiceStatus.Off)
    }

    fun toggleMute() {
        if (!machine.isActive) return
        handle(machine.toggleMute())
    }

    fun resume() {
        if (machine.phase != StandardVoicePhase.PAUSED) return
        handle(machine.resume())
    }

    /** Interrupt the assistant mid-reply and hand the turn back to the mic. */
    fun interrupt() {
        if (machine.phase != StandardVoicePhase.THINKING &&
            machine.phase != StandardVoicePhase.SPEAKING
        ) {
            return
        }
        turnJob?.cancel()
        turnJob = null
        chat.cancel()
        handle(machine.interrupt())
    }

    fun notifyPendingDecision() {
        retryJob?.cancel()
        retryJob = null
        turnJob?.cancel()
        turnJob = null
        input.stop(finalize = false)
        speech.stop()
        machine.stop()
        setStatus(StandardVoiceStatus.WaitingForDecision)
    }

    fun handleInputFinal(text: String) {
        if (!machine.isActive) return
        val token = machine.sessionToken
        machine.final(text, token)
        machine.transcribing(token)
        handle(machine.inputEnded(token))
    }

    fun handleInputFailure() {
        if (!machine.isActive) return
        handle(machine.inputFailed(machine.sessionToken, mayFallbackToServer = false))
    }

    private fun handle(actions: List<StandardVoiceAction>) {
        for (action in actions) {
            when (action) {
                StandardVoiceAction.StartInput,
                StandardVoiceAction.BeginListening,
                -> beginListening()
                is StandardVoiceAction.StopInput -> input.stop(action.finalize)
                is StandardVoiceAction.Dispatch -> runTurn(action.text)
                is StandardVoiceAction.ScheduleEmptyRetry -> {
                    if (machine.muted) continue
                    retryJob?.cancel()
                    retryJob = scope.launch {
                        delay(action.milliseconds.toLong())
                        if (!machine.isActive) return@launch
                        machine.inputStarted(machine.sessionToken)
                        beginListening()
                    }
                }
                StandardVoiceAction.PauseAfterSilence -> {
                    setStatus(StandardVoiceStatus.Paused)
                    input.stop(finalize = false)
                }
                StandardVoiceAction.SwitchToServer -> {
                    setStatus(StandardVoiceStatus.Failed("Server speech recognition is unavailable."))
                    input.stop(finalize = false)
                }
                StandardVoiceAction.StopSpeech -> speech.stop()
                is StandardVoiceAction.Fail -> {
                    setStatus(StandardVoiceStatus.Failed(action.message))
                    input.stop(finalize = false)
                    speech.stop()
                }
            }
        }
        syncStatus()
    }

    private fun beginListening() {
        if (!machine.isActive || machine.muted) return
        val token = machine.sessionToken
        setStatus(StandardVoiceStatus.Listening)
        // Input callbacks are delivered on the caller's dispatcher (main on Android).
        val started = input.start(
            onFinal = { text -> handleInputFinal(text) },
            onFailure = { _ -> handleInputFailure() },
            onLevel = { level -> onLevel?.invoke(level) },
        )
        if (!started) {
            setStatus(
                StandardVoiceStatus.Failed(
                    "Microphone permission or speech recognition is unavailable.",
                ),
            )
            handle(machine.fail("Speech recognition is unavailable."))
            return
        }
        if (machine.sessionToken == token) {
            machine.inputStarted(token)
        }
        syncStatus()
    }

    private fun runTurn(text: String) {
        if (text.isBlank()) return
        dispatches += 1
        setStatus(StandardVoiceStatus.Thinking)
        val token = machine.sessionToken
        turnJob?.cancel()
        turnJob = scope.launch {
            try {
                val reply = chat.send(text.trim())
                if (token != machine.sessionToken || !machine.isActive) return@launch
                if (reply.hasPendingDecision) {
                    // RN parity: stop the voice session and leave the typed
                    // approval cards rather than parking a "waiting" dock.
                    stop()
                    return@launch
                }
                machine.chatStreaming(token)
                handle(
                    machine.chatIdle(
                        token = token,
                        hadAssistant = reply.content.isNotEmpty(),
                        hadError = reply.hadError,
                    ),
                )
                if (machine.phase == StandardVoicePhase.FAILED) return@launch
                val spoken = VoiceTextSanitizer.sanitize(reply.content)
                if (spoken.isNotEmpty()) {
                    machine.speechStarted(token)
                    setStatus(StandardVoiceStatus.Speaking)
                    speech.speak(spoken)
                    if (token != machine.sessionToken || !machine.isActive) return@launch
                    delay(machine.policy.drainGraceMilliseconds.toLong())
                }
                handle(machine.speechStopped(token))
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                if (token == machine.sessionToken) {
                    handle(machine.fail(error.message ?: "Voice stopped."))
                }
            }
        }
    }

    private fun syncStatus() {
        if (status == StandardVoiceStatus.WaitingForDecision) return
        when (machine.phase) {
            StandardVoicePhase.IDLE,
            StandardVoicePhase.ENDED,
            StandardVoicePhase.ENDING,
            -> if (!machine.isActive) setStatus(StandardVoiceStatus.Off)
            StandardVoicePhase.STARTING -> setStatus(StandardVoiceStatus.Starting)
            StandardVoicePhase.LISTENING,
            StandardVoicePhase.TRANSCRIBING,
            -> {
                if (status !is StandardVoiceStatus.Failed) {
                    setStatus(StandardVoiceStatus.Listening)
                }
            }
            StandardVoicePhase.THINKING -> setStatus(StandardVoiceStatus.Thinking)
            StandardVoicePhase.SPEAKING -> setStatus(StandardVoiceStatus.Speaking)
            StandardVoicePhase.PAUSED -> setStatus(StandardVoiceStatus.Paused)
            StandardVoicePhase.FAILED -> {
                if (status !is StandardVoiceStatus.Failed) {
                    setStatus(StandardVoiceStatus.Failed("Voice stopped."))
                }
            }
        }
    }

    private fun setStatus(value: StandardVoiceStatus) {
        status = value
        onStatus(value)
    }
}
