package com.morphdev.nui.voice

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.morphdev.nui.core.backends.openwebui.ChatMessage
import com.morphdev.nui.core.realtime.RealtimeChannel
import com.morphdev.nui.core.realtime.RealtimeEvent
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class RealtimeCallControllerTest {
    private val messages = listOf(ChatMessage(role = "user", content = "Hello"))

    @Test
    fun startSendsContextAndStreamsCapture() {
        val channel = FakeChannel()
        val capture = FakeCapture()
        val playback = FakePlayback()
        val controller = controller(channel, capture, playback)

        controller.start()

        assertTrue(controller.isActive)
        assertTrue(controller.isStarting.not())
        assertTrue(capture.started)
        assertEquals(messages, channel.sentContext)
        capture.emit(ByteArray(1_920))
        assertEquals(1, channel.appendedPcm.size)

        controller.stop()
        assertFalse(controller.isActive)
        assertTrue(channel.closed)
        assertTrue(playback.stopped)
        assertFalse(capture.started)
    }

    @Test
    fun conversationCuesGateStartInputAndMarkEnd() = runBlocking {
        val channel = FakeChannel()
        val capture = FakeCapture()
        val cues = FakeCues(startCueMillis = 30)
        val controller = RealtimeCallController(
            channel = channel,
            capture = capture,
            playback = FakePlayback(),
            messages = messages,
            scope = CoroutineScope(Dispatchers.Unconfined),
            cuePlayer = cues,
        )

        controller.start()
        assertEquals(1, cues.starts)
        capture.emit(ByteArray(10))
        assertTrue(channel.appendedPcm.isEmpty())
        delay(60)
        capture.emit(ByteArray(10))
        assertEquals(1, channel.appendedPcm.size)

        controller.stop()
        assertEquals(1, cues.ends)
        controller.stop()
        assertEquals(1, cues.ends)
    }

    @Test
    fun connectFailureAndMicDeniedSurfaceErrors() {
        val failing = FakeChannel(error = IllegalStateException("boom"))
        val controller = controller(failing, FakeCapture(), FakePlayback())
        controller.start()
        assertFalse(controller.isActive)
        assertEquals("boom", controller.error)
        assertEquals("Call failed", controller.status)

        val denied = FakeChannel()
        val capture = FakeCapture(startResult = false)
        val deniedController = controller(denied, capture, FakePlayback())
        deniedController.start()
        assertFalse(deniedController.isActive)
        assertEquals("Microphone permission is required.", deniedController.error)
        assertEquals("Call could not start", deniedController.status)
        assertTrue(denied.closed)

        deniedController.showPermissionDenied()
        assertEquals("Microphone permission is required.", deniedController.error)
    }

    @Test
    fun eventsUpdateTranscriptAndPlayback() {
        val channel = FakeChannel()
        val playback = FakePlayback()
        val controller = controller(channel, FakeCapture(), playback)
        controller.start()

        channel.emit(RealtimeEvent.TranscriptDelta("i1", "Hel"))
        channel.emit(RealtimeEvent.TranscriptDelta("i1", "lo"))
        assertEquals("Hello", controller.transcript)
        assertEquals("i1", controller.lastItemId)

        channel.emit(RealtimeEvent.Audio("i1", ByteArray(4)))
        assertEquals(1, playback.played.size)

        controller.respond()
        assertEquals("i1", channel.lastResponded)

        channel.emit(RealtimeEvent.TranscriptDone("i1", "Hello world"))
        assertEquals("Hello world", controller.transcript)

        channel.emit(RealtimeEvent.Approval("a1"))
        assertEquals("Review the approval in chat", controller.status)

        channel.emit(RealtimeEvent.ChatCompletion("c1", "i2", "Do the thing", "i1"))
        assertEquals("Voice answers need a signed-in Open WebUI chat.", controller.status)

        channel.emit(RealtimeEvent.DelegatedResult("c2", "i1", "completed", "Answer"))
        assertEquals("Hello world\n\nAnswer", controller.transcript)
    }

    @Test
    fun muteStopsPcmAndLevelsFollowAudio() {
        val channel = FakeChannel()
        val capture = FakeCapture()
        val playback = FakePlayback()
        val controller = controller(channel, capture, playback)

        capture.emit(byteArrayOf(0x00, 0x40, 0x00, 0x40))
        assertEquals(1, channel.appendedPcm.size)
        assertTrue(controller.inputLevel > 0f)

        controller.toggleMute()
        assertTrue(controller.muted)
        capture.emit(byteArrayOf(0x00, 0x40, 0x00, 0x40))
        assertEquals(1, channel.appendedPcm.size)
        assertEquals(0f, controller.inputLevel)

        channel.emit(RealtimeEvent.Audio("i1", byteArrayOf(0x00, 0x40)))
        assertEquals(1, playback.played.size)
        assertTrue(controller.speaking)
        assertTrue(controller.outputLevel > 0f)
    }

    @Test
    fun interruptTruncatesAndErrorEndsCall() {
        val channel = FakeChannel()
        val playback = FakePlayback()
        val controller = controller(channel, FakeCapture(), playback)
        controller.start()
        channel.emit(RealtimeEvent.TranscriptDone("i9", "Text"))
        playback.rendered = 48_000

        controller.interruptAndTruncate()

        assertEquals("i9", channel.truncatedItem)
        assertEquals(0L, playback.truncatedTo)
        assertEquals(48_000, channel.truncatedSamples)
        assertEquals(RealtimeCallController.MOBILE_OUTPUT_LATENCY_MS, channel.truncatedLatency)

        channel.emit(RealtimeEvent.Error("connection lost"))
        assertFalse(controller.isActive)
        assertEquals("connection lost", controller.error)
        assertEquals("Call failed", controller.status)
        assertTrue(channel.closed)
    }

    @Test
    fun interruptCancelsActiveResponseAndDropsLateAudioAndTranscript() {
        val channel = FakeChannel()
        val playback = FakePlayback()
        val controller = controller(channel, FakeCapture(), playback)
        channel.emit(RealtimeEvent.ResponseStarted("r1"))
        channel.emit(RealtimeEvent.Audio("i1", ByteArray(4), "r1"))
        assertEquals(1, playback.played.size)
        playback.rendered = 24_000

        controller.interruptAndTruncate()

        assertEquals(listOf("r1"), channel.cancelled)
        assertEquals("i1", channel.truncatedItem)
        assertEquals(0L, playback.truncatedTo)
        assertFalse(controller.speaking)

        channel.emit(RealtimeEvent.Audio("i1", ByteArray(4), "r1"))
        channel.emit(RealtimeEvent.TranscriptDone("i1", "late words"))
        assertEquals(1, playback.played.size)
        assertFalse(controller.transcript.contains("late words"))
    }

    @Test
    fun interruptStopsLocalPlaybackEvenWithoutProviderIds() {
        val channel = FakeChannel()
        val playback = FakePlayback()
        val controller = controller(channel, FakeCapture(), playback)
        playback.rendered = 12_000

        controller.interruptAndTruncate()

        assertEquals(0L, playback.truncatedTo)
        assertNull(channel.truncatedItem)
        assertTrue(channel.cancelled.isEmpty())
    }

    @Test
    fun stopBeforeAnyCallIsIdempotent() {
        val channel = FakeChannel()
        val controller = controller(channel, FakeCapture(), FakePlayback())
        controller.stop()
        assertFalse(controller.isActive)
        assertEquals("Call ended", controller.status)
        assertNull(controller.error)
    }

    private fun controller(
        channel: FakeChannel,
        capture: FakeCapture,
        playback: FakePlayback,
        sink: RealtimeChatSink? = null,
        turnRunner: RealtimeAssistantTurn? = null,
    ): RealtimeCallController = runBlocking {
        RealtimeCallController(
            channel = channel,
            capture = capture,
            playback = playback,
            messages = messages,
            sink = sink,
            turnRunner = turnRunner,
            modelId = "model-1",
            scope = CoroutineScope(Dispatchers.Unconfined),
        ).also { it.start() }
    }

    private class FakeChannel(
        private val error: Exception? = null,
    ) : RealtimeChannel {
        private val flow = MutableSharedFlow<RealtimeEvent>(extraBufferCapacity = 64)
        override val events: SharedFlow<RealtimeEvent> get() = flow
        var sentContext: List<ChatMessage>? = null
        val appendedPcm = mutableListOf<ByteArray>()
        var closed = false
        var lastResponded: String? = null
        var lastRespondedCallId: String? = null
        val results = mutableListOf<Triple<String, String, String>>()
        val cancelled = mutableListOf<String>()
        var truncatedItem: String? = null
        var truncatedSamples: Long = 0
        var truncatedLatency: Long? = null

        override suspend fun connect(): RealtimeEvent.Ready {
            error?.let { throw it }
            return RealtimeEvent.Ready(24_000, "model", "voice")
        }

        override fun appendPcm(pcm: ByteArray) {
            appendedPcm.add(pcm)
        }

        override fun sendContext(messages: List<ChatMessage>) {
            sentContext = messages
        }

        override fun respond(itemId: String) {
            lastResponded = itemId
        }

        override fun sendResult(callId: String, status: String, answer: String) {
            results.add(Triple(callId, status, answer))
        }

        override fun respondToResult(callId: String) {
            lastRespondedCallId = callId
        }

        override fun cancel(responseId: String) {
            cancelled.add(responseId)
        }

        override fun truncate(
            itemId: String,
            contentIndex: Int,
            renderedSamples: Long,
            outputLatencyMs: Long,
        ) {
            truncatedItem = itemId
            truncatedSamples = renderedSamples
            truncatedLatency = outputLatencyMs
        }

        override fun close() {
            closed = true
        }

        fun emit(event: RealtimeEvent) {
            flow.tryEmit(event)
        }
    }

    private class FakeCapture(
        private var startResult: Boolean = true,
    ) : AudioCapture {
        var started = false
        var startCount = 0
        var released = false
        private var onPcm: ((ByteArray) -> Unit)? = null

        override fun start(onPcm: (ByteArray) -> Unit): Boolean {
            startCount += 1
            started = startResult
            this.onPcm = if (startResult) onPcm else null
            return startResult
        }

        override fun stop() {
            started = false
        }

        override fun release() {
            released = true
        }

        fun emit(pcm: ByteArray) = onPcm?.invoke(pcm)
    }

    private class FakeCues(
        override val startCueMillis: Long,
    ) : com.morphdev.nui.VoiceCuePlayer {
        override val endCueMillis: Long = 0L
        var starts = 0
        var ends = 0

        override fun playConversationStart() {
            starts += 1
        }

        override fun playConversationEnd() {
            ends += 1
        }
    }

    private class FakePlayback : AudioPlayback {
        val played = mutableListOf<ByteArray>()
        var stopped = false
        var rendered = 0L
        var truncatedTo: Long? = null

        override fun play(pcm: ByteArray) {
            played.add(pcm)
        }

        override fun renderedSamples(): Long = rendered

        override fun truncateTo(audioEndMs: Long) {
            truncatedTo = audioEndMs
        }

        override fun stop() {
            stopped = true
        }

        override fun release() = Unit
    }

    @Test
    fun delegatedResultPersistsAnswerWithVoiceMetadata() {
        val channel = FakeChannel()
        val sink = RecordingSink()
        val controller = controller(channel, FakeCapture(), FakePlayback(), sink)
        channel.emit(RealtimeEvent.DelegatedResult("call-7", "input-7", "completed", "Answer"))
        val answer = sink.answers.single()
        assertEquals("call-7", answer.callId)
        assertEquals("input-7", answer.inputItemId)
        assertEquals("completed", answer.status)
        assertEquals("Answer", answer.answer)
        assertEquals("model-1", answer.model)
        assertEquals("Answer ready in chat", controller.status)
    }

    @Test
    fun transcriptDonePersistsSpeechAndStopFlushesPending() {
        val channel = FakeChannel()
        val sink = RecordingSink()
        val controller = controller(channel, FakeCapture(), FakePlayback(), sink)
        channel.emit(RealtimeEvent.TranscriptDone("item-1", "Hello"))
        assertEquals(mapOf("item-1" to "Hello"), sink.speeches.single())

        controller.stop()
        assertTrue(sink.speeches.size == 1)
    }

    @Test
    fun backgroundEndsCallAndIsIdempotent() {
        val channel = FakeChannel()
        val capture = FakeCapture()
        val playback = FakePlayback()
        val controller = controller(channel, capture, playback)
        controller.handleBackground()
        assertFalse(controller.isActive)
        assertEquals("Call ended · app backgrounded", controller.status)
        assertFalse(capture.started)
        assertTrue(playback.stopped)
        assertTrue(channel.closed)

        controller.handleBackground()
        assertEquals("Call ended · app backgrounded", controller.status)
    }

    @Test
    fun routeChangeRestartsCaptureAndRouteLossEndsCall() {
        val channel = FakeChannel()
        val capture = FakeCapture()
        val playback = FakePlayback()
        val controller = controller(channel, capture, playback)
        assertTrue(controller.isActive)
        assertEquals(1, capture.startCount)

        controller.handleRouteChange()
        assertEquals(2, capture.startCount)
        assertTrue(playback.stopped)
        assertTrue(controller.isActive)

        controller.handleRouteLost()
        assertFalse(controller.isActive)
        assertEquals("The audio output device was disconnected.", controller.error)
        assertTrue(channel.closed)
    }

    @Test
    fun chatCompletionSubmitsDelegatedTurnAndAcknowledges() {
        val channel = FakeChannel()
        val sink = RecordingSink()
        val runner = FakeRunner()
        val controller = controller(channel, FakeCapture(), FakePlayback(), sink, runner)

        channel.emit(
            RealtimeEvent.ChatCompletion(
                callId = "call-9",
                itemId = "item-9",
                request = "Do the thing",
                inputItemId = "input-9",
            ),
        )

        assertEquals(listOf("Do the thing"), sink.users)
        val call = runner.calls.single()
        assertEquals("Do the thing", call.userMessage.content)
        assertEquals("call-9", call.callId)
        assertEquals("input-9", call.inputItemId)
        assertEquals("model-1", call.model)
        assertNull(channel.lastResponded)
        assertEquals("call-9", channel.lastRespondedCallId)
        assertEquals(
            Triple("call-9", "completed", "Answer"),
            channel.results.single(),
        )
        assertEquals("Answer ready in chat", controller.status)
    }

    @Test
    fun chatCompletionWithoutRunnerDoesNotAcknowledge() {
        val channel = FakeChannel()
        controller(channel, FakeCapture(), FakePlayback(), RecordingSink(), null)
        channel.emit(
            RealtimeEvent.ChatCompletion("call-9", "item-9", "Do the thing", "input-9"),
        )
        assertNull(channel.lastResponded)
        assertNull(channel.lastRespondedCallId)
    }

    private class FakeRunner : RealtimeAssistantTurn {
        data class Call(
            val userMessage: ChatMessage,
            val model: String,
            val callId: String,
            val inputItemId: String?,
        )

        val calls = mutableListOf<Call>()

        override suspend fun run(
            userMessage: ChatMessage,
            model: String,
            callId: String,
            inputItemId: String?,
            sink: RealtimeChatSink,
            onStatus: (String) -> Unit,
            onResult: (status: String, answer: String) -> Unit,
        ): Boolean {
            calls.add(Call(userMessage, model, callId, inputItemId))
            onStatus("Searching the web")
            sink.delegatedAnswer(callId, inputItemId, "completed", "Answer", model)
            onResult("completed", "Answer")
            return true
        }
    }

    private class RecordingSink : RealtimeChatSink {
        data class Answer(
            val callId: String,
            val inputItemId: String?,
            val status: String,
            val answer: String,
            val model: String?,
        )

        val answers = mutableListOf<Answer>()
        val speeches = mutableListOf<Map<String, String>>()
        val superseded = mutableListOf<String?>()
        val users = mutableListOf<String>()

        override suspend fun userTranscript(
            text: String,
            callId: String?,
            inputItemId: String?,
            model: String?,
        ): ChatMessage {
            users.add(text)
            return ChatMessage(role = "user", content = text)
        }

        override suspend fun delegatedAnswer(
            callId: String,
            inputItemId: String?,
            status: String,
            answer: String,
            model: String?,
        ) {
            answers.add(Answer(callId, inputItemId, status, answer, model))
        }

        override suspend fun speech(
            callId: String?,
            model: String?,
            speechByItem: Map<String, String>,
        ) {
            speeches.add(speechByItem)
        }

        override suspend fun markSuperseded(callId: String?, model: String?) {
            superseded.add(callId)
        }
    }
}
