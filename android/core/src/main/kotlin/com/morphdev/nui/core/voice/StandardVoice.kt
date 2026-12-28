package com.morphdev.nui.core.voice

import kotlin.math.max
import kotlin.math.min

enum class StandardVoiceAdapter { DEVICE, SERVER, AUTO }

enum class StandardVoicePhase {
    IDLE,
    STARTING,
    LISTENING,
    TRANSCRIBING,
    THINKING,
    SPEAKING,
    PAUSED,
    ENDING,
    ENDED,
    FAILED,
}

data class StandardVoicePreferences(
    val adapter: StandardVoiceAdapter = StandardVoiceAdapter.AUTO,
    val silenceHoldMilliseconds: Int = 1_200,
    val thresholdDBFS: Double = -45.0,
    val serverVoiceID: String? = null,
    val speed: Double = 1.0,
    val language: String? = null,
    val serverTTSEnabled: Boolean = false,
    /** Dictation-only streaming reply speech. Off by default. */
    val autoSpeakDictationReplies: Boolean = false,
) {
    fun normalized(): StandardVoicePreferences = copy(
        silenceHoldMilliseconds = silenceHoldMilliseconds.coerceIn(600, 3_000),
        thresholdDBFS = thresholdDBFS.coerceIn(-60.0, -25.0),
        speed = speed.coerceIn(0.5, 2.0),
        serverVoiceID = serverVoiceID?.takeIf { it.isNotBlank() },
        language = language?.takeIf { it.isNotBlank() },
    )

    /** Preference order is device → server, with AUTO falling back. */
    fun resolvedAdapter(deviceAvailable: Boolean, serverAvailable: Boolean): StandardVoiceAdapter? =
        when (adapter) {
            StandardVoiceAdapter.DEVICE ->
                if (deviceAvailable) StandardVoiceAdapter.DEVICE
                else if (serverAvailable) StandardVoiceAdapter.SERVER else null
            StandardVoiceAdapter.SERVER ->
                if (serverAvailable) StandardVoiceAdapter.SERVER
                else if (deviceAvailable) StandardVoiceAdapter.DEVICE else null
            StandardVoiceAdapter.AUTO ->
                if (deviceAvailable) StandardVoiceAdapter.DEVICE
                else if (serverAvailable) StandardVoiceAdapter.SERVER else null
        }
}

data class StandardVoicePolicy(
    val emptyRetryDelays: List<Int> = listOf(250, 500, 1_000, 2_000),
    val maxEmptyResults: Int = 4,
    val utteranceCapMilliseconds: Int = 60_000,
    val speechWatchdogMilliseconds: Int = 120_000,
    val drainGraceMilliseconds: Int = 250,
)

sealed interface StandardVoiceAction {
    data object StartInput : StandardVoiceAction
    data class StopInput(val finalize: Boolean) : StandardVoiceAction
    data class Dispatch(val text: String) : StandardVoiceAction
    data class ScheduleEmptyRetry(val milliseconds: Int) : StandardVoiceAction
    data object PauseAfterSilence : StandardVoiceAction
    data object BeginListening : StandardVoiceAction
    data object SwitchToServer : StandardVoiceAction
    data object StopSpeech : StandardVoiceAction
    data class Fail(val message: String) : StandardVoiceAction
}

/**
 * Contract state machine for Standard voice: listen → transcribe → dispatch →
 * speak → rearm, with mute/pause/stop guards. Phase changes outside the legal
 * table are ignored and every callback is guarded by the session token.
 */
class StandardVoiceStateMachine(val policy: StandardVoicePolicy = StandardVoicePolicy()) {
    var phase: StandardVoicePhase = StandardVoicePhase.IDLE
        private set
    var sessionToken: Int = 0
        private set
    var transcript: String = ""
        private set
    var emptyCount: Int = 0
        private set
    var windowOpen: Boolean = false
        private set
    var muted: Boolean = false
        private set
    var sawStreaming: Boolean = false
        private set
    var turnFinished: Boolean = false
        private set
    var captured: Boolean = false
        private set
    var pendingFinal: String? = null
        private set

    private var switchedToServer = false

    val isActive: Boolean
        get() = phase != StandardVoicePhase.IDLE &&
            phase != StandardVoicePhase.ENDED &&
            phase != StandardVoicePhase.FAILED

    fun start(): List<StandardVoiceAction> {
        if (phase != StandardVoicePhase.IDLE &&
            phase != StandardVoicePhase.ENDED &&
            phase != StandardVoicePhase.FAILED
        ) {
            return emptyList()
        }
        sessionToken += 1
        phase = StandardVoicePhase.STARTING
        transcript = ""
        pendingFinal = null
        emptyCount = 0
        windowOpen = false
        muted = false
        sawStreaming = false
        turnFinished = false
        captured = false
        switchedToServer = false
        return listOf(StandardVoiceAction.StartInput)
    }

    fun inputStarted(token: Int): List<StandardVoiceAction> {
        if (token != sessionToken) return emptyList()
        if (phase != StandardVoicePhase.STARTING &&
            phase != StandardVoicePhase.LISTENING &&
            phase != StandardVoicePhase.PAUSED
        ) {
            return emptyList()
        }
        phase = StandardVoicePhase.LISTENING
        windowOpen = true
        captured = true
        return emptyList()
    }

    fun partial(text: String, token: Int) {
        if (token != sessionToken || !windowOpen || phase != StandardVoicePhase.LISTENING) return
        transcript = text
    }

    fun transcribing(token: Int) {
        if (token != sessionToken || !windowOpen) return
        if (!transition(StandardVoicePhase.TRANSCRIBING)) return
        captured = false
    }

    fun final(text: String, token: Int) {
        if (token != sessionToken || !windowOpen) return
        pendingFinal = text
        transcript = text
    }

    fun inputEnded(token: Int): List<StandardVoiceAction> {
        if (token != sessionToken || !windowOpen) return emptyList()
        windowOpen = false
        captured = false
        val text = pendingFinal ?: if (muted) transcript else ""
        pendingFinal = null
        if (text.trim().isNotEmpty()) {
            emptyCount = 0
            if (!transition(StandardVoicePhase.THINKING)) return emptyList()
            transcript = ""
            return listOf(
                StandardVoiceAction.Dispatch(text),
                StandardVoiceAction.StopInput(finalize = false),
            )
        }
        emptyCount += 1
        if (emptyCount > policy.maxEmptyResults) {
            if (!transition(StandardVoicePhase.PAUSED)) return emptyList()
            transcript = ""
            return listOf(StandardVoiceAction.PauseAfterSilence)
        }
        transition(StandardVoicePhase.LISTENING)
        val index = min(max(emptyCount - 1, 0), max(policy.emptyRetryDelays.size - 1, 0))
        val delay = policy.emptyRetryDelays.getOrNull(index) ?: 250
        return listOf(StandardVoiceAction.ScheduleEmptyRetry(delay))
    }

    fun fail(message: String): List<StandardVoiceAction> {
        if (!isActive) return emptyList()
        phase = StandardVoicePhase.FAILED
        windowOpen = false
        captured = false
        return listOf(StandardVoiceAction.Fail(message))
    }

    fun inputFailed(token: Int, mayFallbackToServer: Boolean): List<StandardVoiceAction> {
        if (token != sessionToken || !windowOpen) return emptyList()
        if (pendingFinal != null) return inputEnded(token)
        windowOpen = false
        captured = false
        if (mayFallbackToServer && !switchedToServer) {
            switchedToServer = true
            phase = StandardVoicePhase.STARTING
            return listOf(StandardVoiceAction.SwitchToServer)
        }
        phase = StandardVoicePhase.FAILED
        return listOf(StandardVoiceAction.Fail("Speech recognition failed."))
    }

    fun chatStreaming(token: Int) {
        if (token != sessionToken || !isActive) return
        sawStreaming = true
    }

    fun chatIdle(token: Int, hadAssistant: Boolean, hadError: Boolean): List<StandardVoiceAction> {
        if (token != sessionToken || !isActive) return emptyList()
        if (!sawStreaming || turnFinished) return emptyList()
        turnFinished = true
        if (hadError) {
            phase = StandardVoicePhase.FAILED
            return listOf(StandardVoiceAction.Fail("The reply could not be completed."))
        }
        if (!hadAssistant) {
            phase = StandardVoicePhase.FAILED
            return listOf(StandardVoiceAction.Fail("The reply was empty."))
        }
        return emptyList()
    }

    fun speechStarted(token: Int) {
        if (token != sessionToken || !isActive) return
        if (phase != StandardVoicePhase.THINKING && phase != StandardVoicePhase.LISTENING) return
        transition(StandardVoicePhase.SPEAKING)
    }

    fun speechStopped(token: Int): List<StandardVoiceAction> {
        if (token != sessionToken || !isActive) return emptyList()
        if (!turnFinished) return emptyList()
        if (phase != StandardVoicePhase.SPEAKING && phase != StandardVoicePhase.THINKING) {
            return emptyList()
        }
        phase = StandardVoicePhase.LISTENING
        windowOpen = true
        captured = true
        return listOf(StandardVoiceAction.BeginListening)
    }

    fun toggleMute(): List<StandardVoiceAction> {
        if (!isActive) return emptyList()
        muted = !muted
        if (muted) {
            if (phase == StandardVoicePhase.LISTENING) {
                val pending = pendingFinal
                if (!pending.isNullOrEmpty()) return inputEnded(sessionToken)
                return listOf(StandardVoiceAction.StopInput(finalize = true))
            }
            return emptyList()
        }
        if (phase == StandardVoicePhase.LISTENING) {
            windowOpen = true
            return listOf(StandardVoiceAction.StartInput)
        }
        return emptyList()
    }

    fun resume(): List<StandardVoiceAction> {
        if (phase != StandardVoicePhase.PAUSED) return emptyList()
        muted = false
        emptyCount = 0
        phase = StandardVoicePhase.LISTENING
        windowOpen = true
        captured = true
        return listOf(StandardVoiceAction.BeginListening)
    }

    /** Interrupt the assistant's turn and re-arm the mic without ending the session. */
    fun interrupt(): List<StandardVoiceAction> {
        if (phase != StandardVoicePhase.THINKING && phase != StandardVoicePhase.SPEAKING) {
            return emptyList()
        }
        phase = StandardVoicePhase.LISTENING
        windowOpen = true
        captured = true
        sawStreaming = false
        turnFinished = false
        emptyCount = 0
        return listOf(
            StandardVoiceAction.StopSpeech,
            StandardVoiceAction.StopInput(finalize = false),
            StandardVoiceAction.BeginListening,
        )
    }

    fun stop(): List<StandardVoiceAction> {
        if (!isActive && phase != StandardVoicePhase.PAUSED) return emptyList()
        sessionToken += 1
        phase = StandardVoicePhase.ENDED
        transcript = ""
        pendingFinal = null
        emptyCount = 0
        windowOpen = false
        captured = false
        muted = false
        sawStreaming = false
        turnFinished = false
        return listOf(
            StandardVoiceAction.StopInput(finalize = false),
            StandardVoiceAction.StopSpeech,
        )
    }

    private fun transition(next: StandardVoicePhase): Boolean {
        if (!isLegal(phase, next)) return false
        phase = next
        return true
    }

    companion object {
        fun isLegal(from: StandardVoicePhase, to: StandardVoicePhase): Boolean = when (from) {
            StandardVoicePhase.IDLE -> to == StandardVoicePhase.STARTING
            StandardVoicePhase.STARTING ->
                to in setOf(
                    StandardVoicePhase.LISTENING,
                    StandardVoicePhase.PAUSED,
                    StandardVoicePhase.ENDING,
                    StandardVoicePhase.FAILED,
                )
            StandardVoicePhase.LISTENING ->
                to in setOf(
                    StandardVoicePhase.TRANSCRIBING,
                    StandardVoicePhase.THINKING,
                    StandardVoicePhase.PAUSED,
                    StandardVoicePhase.ENDING,
                    StandardVoicePhase.FAILED,
                )
            StandardVoicePhase.TRANSCRIBING ->
                to in setOf(
                    StandardVoicePhase.THINKING,
                    StandardVoicePhase.LISTENING,
                    StandardVoicePhase.PAUSED,
                    StandardVoicePhase.ENDING,
                    StandardVoicePhase.FAILED,
                )
            StandardVoicePhase.THINKING ->
                to in setOf(
                    StandardVoicePhase.SPEAKING,
                    StandardVoicePhase.LISTENING,
                    StandardVoicePhase.PAUSED,
                    StandardVoicePhase.ENDING,
                    StandardVoicePhase.FAILED,
                )
            StandardVoicePhase.SPEAKING ->
                to in setOf(
                    StandardVoicePhase.LISTENING,
                    StandardVoicePhase.THINKING,
                    StandardVoicePhase.PAUSED,
                    StandardVoicePhase.ENDING,
                    StandardVoicePhase.FAILED,
                )
            StandardVoicePhase.PAUSED ->
                to in setOf(
                    StandardVoicePhase.LISTENING,
                    StandardVoicePhase.THINKING,
                    StandardVoicePhase.SPEAKING,
                    StandardVoicePhase.ENDING,
                    StandardVoicePhase.FAILED,
                )
            StandardVoicePhase.ENDING ->
                to in setOf(StandardVoicePhase.ENDED, StandardVoicePhase.FAILED)
            StandardVoicePhase.ENDED -> to == StandardVoicePhase.STARTING
            StandardVoicePhase.FAILED ->
                to in setOf(StandardVoicePhase.STARTING, StandardVoicePhase.ENDING)
        }
    }
}

/** Strips code/URLs/citations/Markdown before text is spoken. */
object VoiceTextSanitizer {
    private val codeFence = Regex("```[\\s\\S]*?```")
    private val inlineCode = Regex("`([^`]+)`")
    private val images = Regex("!\\[[^\\]]*\\]\\([^\\)]*\\)")
    private val links = Regex("\\[([^\\]]+)\\]\\([^\\)]*\\)")
    private val citations = Regex("\\[\\^?\\d+\\]")
    private val urls = Regex("https?://\\S+")
    private val html = Regex("<[^>]+>")
    private val headings = Regex("(?m)^#{1,6}\\s*")
    private val markdown = Regex("[*_~>|]")
    private val whitespace = Regex("\\s+")

    fun sanitize(text: String): String {
        var value = text
        value = codeFence.replace(value, " ")
        value = inlineCode.replace(value, "$1")
        value = images.replace(value, " ")
        value = links.replace(value, "$1")
        value = citations.replace(value, " ")
        value = urls.replace(value, " ")
        value = html.replace(value, " ")
        value = headings.replace(value, "")
        value = markdown.replace(value, " ")
        return value.split(whitespace).filter { it.isNotEmpty() }.joinToString(" ")
    }
}
