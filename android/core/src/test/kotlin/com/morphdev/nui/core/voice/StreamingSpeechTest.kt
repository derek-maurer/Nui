package com.morphdev.nui.core.voice

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class StreamingSpeechTest {
    @Test
    fun firstSentenceEmitsAsSoonAsWhitespaceFollowsTerminator() {
        val pipeline = StreamingSpeechPipeline()
        assertEquals(emptyList<String>(), pipeline.append("Streaming speech starts "))
        assertEquals(
            listOf("Streaming speech starts early."),
            pipeline.append("early. As soon as"),
        )
        assertEquals(
            listOf("As soon as the next sentence finishes here."),
            pipeline.append(" the next sentence finishes here. More"),
        )
        assertEquals(listOf("More"), pipeline.finish())
    }

    @Test
    fun firstChunkClauseFallbackStartsSpeechEarly() {
        val pipeline = StreamingSpeechPipeline()
        val chunks = pipeline.append("One two three four five six seven eight, nine ten")
        assertEquals(listOf("One two three four five six seven eight,"), chunks)
    }

    @Test
    fun firstChunkWordCountFallbackForLongUnpunctuatedSentence() {
        val pipeline = StreamingSpeechPipeline()
        val text =
            "one two three four five six seven eight nine ten eleven twelve thirteen fourteen "
        assertEquals(
            listOf(
                "one two three four five six seven eight nine ten eleven twelve thirteen fourteen",
            ),
            pipeline.append(text),
        )
    }

    @Test
    fun laterChunkWaitsForSentenceOrStreamingFlush() {
        val pipeline = StreamingSpeechPipeline()
        assertEquals(listOf("First."), pipeline.append("First. "))
        assertTrue(pipeline.append("word ".repeat(60)).isEmpty())
        val chunks = pipeline.append("more ".repeat(60))
        assertEquals(1, chunks.size)
        assertTrue(chunks[0].length > StreamingSpeechChunker.STREAMING_FLUSH_CHARACTERS - 10)
    }

    @Test
    fun newlineIsASentenceBoundary() {
        val pipeline = StreamingSpeechPipeline()
        assertEquals(
            listOf("First line", "Second line"),
            pipeline.append("First line\nSecond line\n"),
        )
    }

    @Test
    fun markdownLinksUrlsAndInlineCodeAreSanitized() {
        val pipeline = StreamingSpeechPipeline()
        val chunks = pipeline.append(
            "**Bold** and `code here` plus [link](https://x.test) and " +
                "![img](https://x/y.png) [1] see https://example.test/a now. ",
        )
        assertEquals(1, chunks.size)
        val chunk = chunks[0]
        assertTrue(chunk.contains("Bold"))
        assertTrue(chunk.contains("code here"))
        assertTrue(chunk.contains("link"))
        assertTrue(chunk.contains("see"))
        assertFalse(chunk.contains("*"))
        assertFalse(chunk.contains("http"))
        assertFalse(chunk.contains("["))
        assertFalse(chunk.contains("`"))
    }

    @Test
    fun fencedCodeBlocksAreSuppressedAcrossDeltas() {
        val pipeline = StreamingSpeechPipeline()
        val spoken = mutableListOf<String>()
        spoken += pipeline.append("Intro.\n```")
        spoken += pipeline.append("swift\nlet secret = 42\n")
        spoken += pipeline.append("```\nOutro.")
        spoken += pipeline.finish()
        assertEquals(listOf("Intro.", "Outro."), spoken)
        assertFalse(spoken.joinToString(" ").contains("secret"))
        assertFalse(spoken.joinToString(" ").contains("swift"))
    }

    @Test
    fun unclosedInlineCodeIsDroppedOnFinish() {
        val pipeline = StreamingSpeechPipeline()
        assertEquals(emptyList<String>(), pipeline.append("Use `let x"))
        assertEquals(listOf("Use"), pipeline.finish())
    }

    @Test
    fun replaceExtensionSpeaksOnlyTheSuffix() {
        val pipeline = StreamingSpeechPipeline()
        assertEquals(emptyList<String>(), pipeline.append("Hello"))
        assertEquals(emptyList<String>(), pipeline.replace("Hello world."))
        assertEquals(emptyList<String>(), pipeline.replace("Hello world."))
        assertEquals(listOf("Hello world."), pipeline.finish())
    }

    @Test
    fun replaceDivergenceNeverRepeatsSpokenPrefix() {
        val pipeline = StreamingSpeechPipeline()
        assertEquals(listOf("Hello world."), pipeline.append("Hello world. "))
        assertEquals(emptyList<String>(), pipeline.replace("Different text. "))
        assertEquals(emptyList<String>(), pipeline.replace("Hello world. "))
        assertEquals(listOf("Next."), pipeline.append("Next. "))
    }

    @Test
    fun tapRequiresShortDurationAndSmallMovement() {
        assertTrue(DictationGesture.isTap(239, 7.9f))
        assertFalse(DictationGesture.isTap(240, 0f))
        assertFalse(DictationGesture.isTap(100, 8f))
    }

    @Test
    fun gestureClassifiesSendAndSendAndSpeakCones() {
        assertEquals(
            DictationGestureTarget.SEND,
            DictationGesture.classify(0f, -80f, null),
        )
        assertEquals(
            DictationGestureTarget.SEND_AND_SPEAK,
            DictationGesture.classify(-60f, -60f, null),
        )
        assertNull(DictationGesture.classify(80f, 0f, null))
        assertNull(DictationGesture.classify(60f, -20f, null))
        assertNull(DictationGesture.classify(0f, -53f, null))
    }

    @Test
    fun floatingButtonTargetsResolveAgainstOffsets() {
        assertEquals(
            DictationGestureTarget.SEND,
            DictationGesture.buttonTarget(0f, -182f, null),
        )
        assertEquals(
            DictationGestureTarget.SEND_AND_SPEAK,
            DictationGesture.buttonTarget(0f, -108f, null),
        )
        assertNull(DictationGesture.buttonTarget(0f, 0f, null))
        assertEquals(
            DictationGestureTarget.SEND,
            DictationGesture.buttonTarget(0f, -150f, DictationGestureTarget.SEND),
        )
        assertNull(DictationGesture.buttonTarget(0f, -40f, null))
    }

    @Test
    fun gestureUsesHysteresisToKeepEngagedTarget() {
        assertNull(DictationGesture.classify(0f, -45f, null))
        assertEquals(
            DictationGestureTarget.SEND,
            DictationGesture.classify(0f, -45f, DictationGestureTarget.SEND),
        )
        assertNull(
            DictationGesture.classify(0f, -40f, DictationGestureTarget.SEND),
        )
    }

    @Test
    fun gestureConeBoundaryFallsToNearestTarget() {
        val send = DictationGesture.classify(-30f, -74.2f, null)
        assertEquals(DictationGestureTarget.SEND, send)
        val speak = DictationGesture.classify(-31.3f, -73.6f, null)
        assertEquals(DictationGestureTarget.SEND_AND_SPEAK, speak)
    }
}
