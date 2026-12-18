package com.morphdev.nui.voice

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.morphdev.nui.core.backends.openwebui.ChatMessage
import com.morphdev.nui.VoiceCuePlayer
import com.morphdev.nui.core.realtime.RealtimeChannel
import com.morphdev.nui.core.realtime.RealtimeEvent
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.sqrt

class RealtimeCallController(
    private val channel: RealtimeChannel,
    private val capture: AudioCapture,
    private val playback: AudioPlayback,
    private val messages: List<ChatMessage>,
    private val sink: RealtimeChatSink? = null,
    private val turnRunner: RealtimeAssistantTurn? = null,
    private val decisions: RealtimeDecisionHost? = null,
    private val modelId: String? = null,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Main),
    private val cuePlayer: VoiceCuePlayer? = null,
) {
    var isStarting by mutableStateOf(false)
        private set
    var isActive by mutableStateOf(false)
        private set
    var status by mutableStateOf("Ready to call")
        private set
    var transcript by mutableStateOf("")
        private set
    var error by mutableStateOf<String?>(null)
        private set
    var lastItemId by mutableStateOf<String?>(null)
        private set
    var muted by mutableStateOf(false)
        private set
    var inputLevel by mutableStateOf(0f)
        private set
    var outputLevel by mutableStateOf(0f)
        private set
    var warning by mutableStateOf<String?>(null)
        private set
    var approval by mutableStateOf(false)
        private set
    var speaking by mutableStateOf(false)
        private set
    var working by mutableStateOf(false)
        private set
    var progress by mutableStateOf<String?>(null)
        private set
    var onStateChange: ((String, Boolean) -> Unit)? = null

    private var eventJob: Job? = null
    private var speakingJob: Job? = null
    private var delegatedJob: Job? = null
    private val transcriptByItem = mutableMapOf<String, String>()
    private val speechByItem = mutableMapOf<String, String>()
    private var callId: String? = null
    private var capturing = false
    private var gateUntilNanos = 0L
    private var cueActive = false
    private var activeResponseID: String? = null
    private val interruptedResponseIDs = mutableSetOf<String>()
    private val interruptedItemIDs = mutableSetOf<String>()

    fun start() {
        if (isStarting || isActive) return
        isStarting = true
        error = null
        warning = null
        approval = false
        speaking = false
        working = false
        progress = null
        muted = false
        inputLevel = 0f
        outputLevel = 0f
        activeResponseID = null
        interruptedResponseIDs.clear()
        interruptedItemIDs.clear()
        delegatedJob?.cancel()
        delegatedJob = null
        scope.launch {
            try {
                val ready = channel.connect()
                channel.sendContext(messages)
                val cue = cuePlayer
                if (cue != null) gateUntilNanos = Long.MAX_VALUE
                val started = capture.start { pcm -> handleCaptured(pcm) }
                if (!started) {
                    gateUntilNanos = 0L
                    error = "Microphone permission is required."
                    status = "Call could not start"
                    channel.close()
                    return@launch
                }
                capturing = true
                if (cue != null) {
                    // Keep the start cue out of the uplink; the mic is live but
                    // its first buffers are dropped until the cue has played.
                    gateUntilNanos = System.nanoTime() + cue.startCueMillis * 1_000_000L
                    cueActive = true
                    cue.playConversationStart()
                }
                isActive = true
                status = "Live${ready.model?.let { " · $it" } ?: ""}"
                publishState()
                eventJob = scope.launch {
                    channel.events.collect { handleEvent(it) }
                }
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = failure.message ?: "Realtime could not start."
                status = "Call failed"
                channel.close()
            } finally {
                isStarting = false
            }
        }
    }

    private fun handleCaptured(pcm: ByteArray) {
        if (muted || System.nanoTime() < gateUntilNanos) {
            inputLevel = 0f
            return
        }
        channel.appendPcm(pcm)
        scope.launch { inputLevel = normalizedLevel(pcm) }
    }

    fun toggleMute() {
        muted = !muted
        if (muted) inputLevel = 0f
        publishState()
    }

    fun showPermissionDenied() {
        error = "Microphone permission is required."
        status = "Call could not start"
    }

    /**
     * Mobile background terminates the call; partial speech is persisted best
     * effort before the transport closes.
     */
    fun handleBackground() {
        if (!isActive && !isStarting) return
        stop()
        status = "Call ended · app backgrounded"
    }

    /**
     * A route change (headset plug/unplug, Bluetooth switch) restarts capture on
     * the new device and drops queued audio so it is not played to a stale route.
     */
    fun handleRouteChange() {
        if (!isActive) return
        playback.stop()
        if (!capturing) return
        capture.stop()
        val started = capture.start { pcm -> handleCaptured(pcm) }
        capturing = started
        if (!started) {
            error = "The audio route changed and the microphone is unavailable."
            stop()
        }
    }

    /** Losing every output route ends the call rather than playing into nothing. */
    fun handleRouteLost() {
        if (!isActive) return
        error = "The audio output device was disconnected."
        stop()
    }

    fun stop() {
        speakingJob?.cancel()
        speakingJob = null
        delegatedJob?.cancel()
        delegatedJob = null
        eventJob?.cancel()
        eventJob = null
        activeResponseID = null
        interruptedResponseIDs.clear()
        interruptedItemIDs.clear()
        if (capturing) {
            capture.stop()
            capturing = false
        }
        gateUntilNanos = 0L
        if (cueActive) {
            cueActive = false
            cuePlayer?.playConversationEnd()
        }
        playback.stop()
        channel.close()
        decisions?.cancelPending()
        isActive = false
        working = false
        progress = null
        speaking = false
        approval = false
        muted = false
        inputLevel = 0f
        outputLevel = 0f
        status = "Call ended"
        flushSpeech()
        publishState()
    }

    fun stopAssistantTurn() {
        interruptAndTruncate()
        delegatedJob?.cancel()
        delegatedJob = null
        working = false
        progress = null
        approval = false
        status = "Live"
        publishState()
    }

    fun interruptAndTruncate() {
        if (!isActive) return
        val samples = playback.renderedSamples()
        // Stop local playback first even when the provider events have no
        // usable IDs: the stop control must always silence the assistant.
        playback.truncateTo(0)
        activeResponseID?.let { responseId ->
            interruptedResponseIDs.add(responseId)
            runCatching { channel.cancel(responseId) }
            activeResponseID = null
        }
        lastItemId?.let { itemId ->
            interruptedItemIDs.add(itemId)
            runCatching {
                channel.truncate(itemId, 0, samples, MOBILE_OUTPUT_LATENCY_MS)
            }
        }
        speakingJob?.cancel()
        speakingJob = null
        speaking = false
        outputLevel = 0f
        publishState()
    }

    fun respond() {
        val itemId = lastItemId ?: return
        if (!isActive) return
        channel.respond(itemId)
    }

    fun destroy() {
        stop()
        playback.release()
        capture.release()
    }

    private fun handleEvent(event: RealtimeEvent) {
        when (event) {
            is RealtimeEvent.Ready -> {
                status = "Live${event.model?.let { " · $it" } ?: ""}"
            }
            is RealtimeEvent.ResponseStarted -> {
                activeResponseID = event.id
            }
            is RealtimeEvent.ResponseDone -> {
                if (activeResponseID == event.id) activeResponseID = null
                interruptedResponseIDs.remove(event.id)
            }
            is RealtimeEvent.TranscriptDelta -> {
                if (event.itemId in interruptedItemIDs) {
                    publishState()
                    return
                }
                lastItemId = event.itemId
                transcriptByItem[event.itemId] =
                    (transcriptByItem[event.itemId] ?: "") + event.delta
                refreshTranscript()
            }
            is RealtimeEvent.TranscriptDone -> {
                if (event.itemId in interruptedItemIDs) {
                    publishState()
                    return
                }
                lastItemId = event.itemId
                transcriptByItem[event.itemId] = event.text
                refreshTranscript()
                recordSpeech(event.itemId, event.text)
            }
            is RealtimeEvent.Audio -> {
                if (event.responseId?.let { it in interruptedResponseIDs } == true ||
                    event.itemId?.let { it in interruptedItemIDs } == true
                ) {
                    publishState()
                    return
                }
                event.itemId?.let { lastItemId = it }
                playback.play(event.pcm)
                outputLevel = normalizedLevel(event.pcm)
                markSpeaking()
            }
            is RealtimeEvent.Approval -> {
                approval = true
                status = "Review the approval in chat"
            }
            is RealtimeEvent.DelegatedResult -> {
                approval = false
                working = false
                progress = null
                transcriptByItem[event.callId] = event.answer
                refreshTranscript()
                status = when (event.status) {
                    "completed" -> "Answer ready in chat"
                    "failed" -> "Answer failed"
                    else -> "Call ended"
                }
                persistDelegatedAnswer(event)
            }
            is RealtimeEvent.ChatCompletion -> {
                callId = event.callId
                working = true
                progress = null
                status = "Working on your request…"
                runDelegatedTurn(event)
            }
            is RealtimeEvent.Error -> {
                error = event.message
                working = false
                progress = null
                status = "Call failed"
                stop()
                status = "Call failed"
            }
            RealtimeEvent.Closed -> {
                if (isActive) status = "Call ended"
                isActive = false
                working = false
                speaking = false
                approval = false
                flushSpeech()
            }
        }
        publishState()
    }

    private fun recordSpeech(itemId: String, text: String) {
        if (text.isBlank()) return
        speechByItem[itemId] = text
        val sink = sink ?: return
        val snapshot = mapOf(itemId to text)
        scope.launch {
            val persisted = runCatching { sink.speech(callId, modelId, snapshot) }.isSuccess
            if (persisted) speechByItem.remove(itemId, text)
        }
    }

    /**
     * Persists the voice transcript, submits it through the normal Socket.IO turn
     * with `features.voice=true`, persists the assistant result, then acknowledges
     * the provider call with `bridge.respond`.
     */
    private fun runDelegatedTurn(event: RealtimeEvent.ChatCompletion) {
        val sink = sink
        val runner = turnRunner
        val model = modelId
        if (sink == null || runner == null || model == null) {
            status = "Voice answers need a signed-in Open WebUI chat."
            publishState()
            return
        }
        status = "Working on your request…"
        publishState()
        delegatedJob?.cancel()
        delegatedJob = scope.launch {
            try {
                val user = sink.userTranscript(
                    text = event.request,
                    callId = event.callId,
                    inputItemId = event.inputItemId,
                    model = model,
                )
                if (user == null) {
                    status = "No request was provided."
                    publishState()
                    return@launch
                }
                var outcomeStatus = "failed"
                var outcomeAnswer = "The chat turn failed."
                val published = runner.run(
                    userMessage = user,
                    model = model,
                    callId = event.callId,
                    inputItemId = event.inputItemId,
                    sink = sink,
                    onStatus = { text ->
                        progress = text
                        status = text
                        publishState()
                    },
                    onResult = { resultStatus, resultAnswer ->
                        outcomeStatus = resultStatus
                        outcomeAnswer = resultAnswer
                    },
                )
                if (published) {
                    working = false
                    progress = null
                    status = if (outcomeStatus == "completed") {
                        "Answer ready in chat"
                    } else {
                        "Answer failed"
                    }
                    channel.sendResult(event.callId, outcomeStatus, outcomeAnswer)
                    channel.respondToResult(event.callId)
                    publishState()
                } else {
                    working = false
                    progress = null
                    error = "The voice transcript could not be saved to a chat."
                    status = "Answer failed"
                    publishState()
                }
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                working = false
                progress = null
                error = failure.message ?: "The delegated chat turn failed."
                status = "Answer failed"
                publishState()
            }
        }
    }

    private fun persistDelegatedAnswer(event: RealtimeEvent.DelegatedResult) {
        val sink = sink ?: return
        scope.launch {
            runCatching {
                sink.delegatedAnswer(
                    callId = event.callId,
                    inputItemId = event.inputItemId ?: lastItemId,
                    status = event.status,
                    answer = event.answer,
                    model = modelId,
                )
            }
        }
    }

    private fun flushSpeech() {
        val sink = sink ?: return
        if (speechByItem.isEmpty()) return
        val snapshot = speechByItem.toMap()
        speechByItem.clear()
        scope.launch {
            runCatching { sink.speech(callId, modelId, snapshot) }
        }
    }

    private fun refreshTranscript() {
        transcript = transcriptByItem.values.filter { it.isNotBlank() }.joinToString("\n\n")
    }

    private val notificationStatus: String
        get() = when {
            error != null -> "Call disconnected"
            approval -> "Review approval in chat"
            speaking -> "Speaking"
            working -> progress ?: "Thinking…"
            muted -> "Microphone muted"
            else -> "Listening"
        }

    private var lastPublishedStatus: String? = null
    private var lastPublishedMuted: Boolean? = null

    private fun publishState() {
        val status = notificationStatus
        if (status == lastPublishedStatus && muted == lastPublishedMuted) return
        lastPublishedStatus = status
        lastPublishedMuted = muted
        onStateChange?.invoke(status, muted)
    }

    private fun markSpeaking() {
        speaking = true
        publishState()
        speakingJob?.cancel()
        speakingJob = scope.launch {
            delay(900)
            speaking = false
            outputLevel = 0f
            publishState()
        }
    }

    private fun normalizedLevel(pcm: ByteArray): Float {
        if (pcm.size < 2) return 0f
        var sum = 0.0
        var count = 0
        var index = 0
        while (index + 1 < pcm.size) {
            val sample = ((pcm[index + 1].toInt() shl 8) or (pcm[index].toInt() and 0xFF)).toShort()
            val normalized = sample / Short.MAX_VALUE.toDouble()
            sum += normalized * normalized
            count += 1
            index += 2
        }
        if (count == 0) return 0f
        return (sqrt(sum / count) * 5).toFloat().coerceIn(0f, 1f)
    }

    companion object {
        const val MOBILE_OUTPUT_LATENCY_MS = 35L
    }
}
