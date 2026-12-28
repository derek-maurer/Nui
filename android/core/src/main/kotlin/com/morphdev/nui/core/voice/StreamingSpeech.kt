package com.morphdev.nui.core.voice

import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot

// MARK: - Dictation gesture contract

/** The destination engaged by a press-and-hold dictation gesture. */
enum class DictationGestureTarget {
    SEND,
    SEND_AND_SPEAK,
}

/**
 * Pure geometry for the composer mic's press-and-hold radial menu. Mirrors
 * Apple's `DictationGesture` in NuiCore.
 */
object DictationGesture {
    const val TAP_MAX_DURATION_MILLIS = 240
    const val TAP_MAX_MOVEMENT = 8f
    const val ENGAGE_DISTANCE = 54f
    const val DISENGAGE_DISTANCE = 42f
    const val CONE_HALF_ANGLE_DEGREES = 34.0
    const val SEND_ANGLE_DEGREES = -90.0
    const val SEND_AND_SPEAK_ANGLE_DEGREES = -135.0
    const val SEND_TARGET_OFFSET_X = 0f
    const val SEND_TARGET_OFFSET_Y = -182f
    const val SEND_AND_SPEAK_TARGET_OFFSET_X = 0f
    const val SEND_AND_SPEAK_TARGET_OFFSET_Y = -108f

    /** Radius of the floating hold buttons' hover hit area, in dp. */
    const val TARGET_HIT_RADIUS = 34f

    /**
     * Resolves the finger position (relative to the mic centre) against the
     * floating action buttons positioned above the composer.
     */
    fun buttonTarget(
        dx: Float,
        dy: Float,
        previous: DictationGestureTarget?,
    ): DictationGestureTarget? {
        val candidates = listOf(
            Triple(DictationGestureTarget.SEND, SEND_TARGET_OFFSET_X, SEND_TARGET_OFFSET_Y),
            Triple(
                DictationGestureTarget.SEND_AND_SPEAK,
                SEND_AND_SPEAK_TARGET_OFFSET_X,
                SEND_AND_SPEAK_TARGET_OFFSET_Y,
            ),
        )
        var bestTarget: DictationGestureTarget? = null
        var bestDistance = Float.MAX_VALUE
        for ((target, x, y) in candidates) {
            val distance = hypot(dx - x, dy - y)
            val radius = if (previous == target) TARGET_HIT_RADIUS + 10f else TARGET_HIT_RADIUS
            if (distance <= radius && distance < bestDistance) {
                bestTarget = target
                bestDistance = distance
            }
        }
        return bestTarget
    }

    fun isTap(durationMillis: Long, movement: Float): Boolean =
        durationMillis < TAP_MAX_DURATION_MILLIS && movement < TAP_MAX_MOVEMENT

    /**
     * Resolves the drag vector (px from the mic centre) to a target.
     * [previous] supplies hysteresis while a target is already engaged.
     */
    fun classify(
        dx: Float,
        dy: Float,
        previous: DictationGestureTarget?,
    ): DictationGestureTarget? {
        val distance = hypot(dx, dy)
        val threshold = if (previous == null) ENGAGE_DISTANCE else DISENGAGE_DISTANCE
        if (distance < threshold) return null
        val angle = Math.toDegrees(atan2(dy.toDouble(), dx.toDouble()))
        val sendDelta = abs(angleDelta(angle, SEND_ANGLE_DEGREES))
        val speakDelta = abs(angleDelta(angle, SEND_AND_SPEAK_ANGLE_DEGREES))
        if (sendDelta <= CONE_HALF_ANGLE_DEGREES && sendDelta <= speakDelta) {
            return DictationGestureTarget.SEND
        }
        if (speakDelta <= CONE_HALF_ANGLE_DEGREES) {
            return DictationGestureTarget.SEND_AND_SPEAK
        }
        return null
    }

    private fun angleDelta(angle: Double, center: Double): Double {
        var delta = (angle - center) % 360.0
        if (delta > 180.0) delta -= 360.0
        if (delta < -180.0) delta += 360.0
        return delta
    }
}

// MARK: - Streaming speech chunker

/**
 * Splits streaming sanitized text into TTS chunks. Mirrors Apple's
 * `StreamingSpeechChunker`.
 */
object StreamingSpeechChunker {
    const val FIRST_CLAUSE_MINIMUM_WORDS = 8
    const val FIRST_CLAUSE_MINIMUM_CHARACTERS = 48
    const val FIRST_FALLBACK_WORDS = 14
    const val FIRST_FALLBACK_MAX_CHARACTERS = 120
    const val STREAMING_FLUSH_CHARACTERS = 500
    const val MAX_CHUNK_CHARACTERS = 1_000

    private data class Cut(val end: Int, val next: Int)

    fun drain(
        buffer: StringBuilder,
        isFirst: Boolean,
        flush: Boolean,
    ): List<String> {
        val chunks = mutableListOf<String>()
        var firstPending = isFirst

        while (true) {
            trimLeadingWhitespace(buffer)
            if (buffer.isEmpty()) break

            val boundary = sentenceBoundary(buffer)
            if (boundary != null) {
                val chunk = buffer.substring(0, boundary.end).trim()
                buffer.delete(0, boundary.next)
                if (chunk.isNotEmpty()) {
                    chunks.add(chunk)
                    firstPending = false
                }
                continue
            }

            if (firstPending) {
                val fallback = firstChunkFallback(buffer)
                if (fallback != null) {
                    val chunk = buffer.substring(0, fallback.end).trim()
                    buffer.delete(0, fallback.next)
                    if (chunk.isNotEmpty()) {
                        chunks.add(chunk)
                        firstPending = false
                    }
                    continue
                }
            }

            if (!firstPending && buffer.length >= STREAMING_FLUSH_CHARACTERS) {
                val limit = minOf(buffer.length, STREAMING_FLUSH_CHARACTERS)
                val cut = safeCut(buffer, limit)
                val chunk = buffer.substring(0, cut.end).trim()
                buffer.delete(0, cut.next)
                if (chunk.isNotEmpty()) {
                    chunks.add(chunk)
                }
                continue
            }

            break
        }

        if (flush) {
            trimLeadingWhitespace(buffer)
            val remainder = buffer.toString().trim()
            buffer.setLength(0)
            if (remainder.isNotEmpty()) {
                if (remainder.length > MAX_CHUNK_CHARACTERS) {
                    chunks.addAll(splitLongRemainder(remainder))
                } else {
                    chunks.add(remainder)
                }
            }
        }
        return chunks
    }

    private fun splitLongRemainder(text: String): List<String> {
        val result = mutableListOf<String>()
        var remaining = text
        while (remaining.length > MAX_CHUNK_CHARACTERS) {
            val window = remaining.substring(0, MAX_CHUNK_CHARACTERS)
            val sentence = window.indexOfLast { it == '.' || it == '!' || it == '?' || it == '\n' }
            val whitespace = window.indexOfLast { it.isWhitespace() }
            val splitAt = when {
                sentence >= 0 -> sentence + 1
                whitespace >= 0 -> whitespace + 1
                else -> MAX_CHUNK_CHARACTERS
            }
            val chunk = remaining.substring(0, splitAt).trim()
            if (chunk.isNotEmpty()) result.add(chunk)
            remaining = remaining.substring(splitAt)
        }
        val tail = remaining.trim()
        if (tail.isNotEmpty()) result.add(tail)
        return result
    }

    private fun trimLeadingWhitespace(buffer: StringBuilder) {
        var index = 0
        while (index < buffer.length && buffer[index].isWhitespace()) index++
        if (index > 0) buffer.delete(0, index)
    }

    private fun sentenceBoundary(buffer: StringBuilder): Cut? {
        val terminators = setOf('.', '!', '?', '…')
        val closers = setOf('"', '\'', '”', '’', ')', ']', '»')
        var index = 0
        while (index < buffer.length) {
            val character = buffer[index]
            if (character == '\n') {
                val next = skipWhitespace(buffer, index + 1)
                return Cut(index, next)
            }
            if (terminators.contains(character)) {
                var cursor = index + 1
                while (cursor < buffer.length && closers.contains(buffer[cursor])) cursor++
                if (cursor < buffer.length && buffer[cursor].isWhitespace()) {
                    val next = skipWhitespace(buffer, cursor)
                    return Cut(cursor, next)
                }
            }
            index++
        }
        return null
    }

    private fun firstChunkFallback(buffer: StringBuilder): Cut? {
        val clauseSeparators = setOf(',', ';', ':', '—', '–')
        var cursor = buffer.length - 1
        while (cursor >= 0) {
            val character = buffer[cursor]
            if (clauseSeparators.contains(character)) {
                val prefix = buffer.substring(0, cursor)
                val after = cursor + 1
                val atBoundary = after == buffer.length || buffer[after].isWhitespace()
                if (atBoundary) {
                    val words = wordCount(prefix)
                    if (words >= FIRST_CLAUSE_MINIMUM_WORDS ||
                        prefix.length >= FIRST_CLAUSE_MINIMUM_CHARACTERS
                    ) {
                        return Cut(after, skipWhitespace(buffer, after))
                    }
                    break
                }
            }
            cursor--
        }

        val words = wordCount(buffer.toString())
        if (words >= FIRST_FALLBACK_WORDS || buffer.length >= FIRST_FALLBACK_MAX_CHARACTERS) {
            val limit = minOf(buffer.length, FIRST_FALLBACK_MAX_CHARACTERS)
            return safeCut(buffer, limit)
        }
        return null
    }

    private fun safeCut(buffer: StringBuilder, limit: Int): Cut {
        val hardEnd = minOf(limit, buffer.length)
        var cursor = hardEnd
        while (cursor > 0) {
            val before = cursor - 1
            if (buffer[before].isWhitespace()) {
                val next = skipWhitespace(buffer, before + 1)
                return Cut(before, next)
            }
            cursor--
        }
        val next = skipWhitespace(buffer, hardEnd)
        return Cut(hardEnd, next)
    }

    private fun skipWhitespace(buffer: StringBuilder, start: Int): Int {
        var cursor = start
        while (cursor < buffer.length && buffer[cursor].isWhitespace()) cursor++
        return cursor
    }

    private fun wordCount(text: String): Int =
        text.split(Regex("\\s+")).count { it.isNotEmpty() }
}

// MARK: - Streaming-safe text filter

/**
 * Strips Markdown, links, images, citations, URLs, HTML tags and code from a
 * token stream before it reaches the chunker. Mirrors Apple's
 * `StreamingSpeechTextFilter`.
 */
class StreamingSpeechTextFilter {
    private enum class InlineState {
        NORMAL,
        BANG,
        INLINE_CODE,
        LINK_TEXT,
        LINK_AFTER_TEXT,
        LINK_URL,
        HTML_TAG,
    }

    private var state = InlineState.NORMAL
    private val word = StringBuilder()
    private val linkText = StringBuilder()
    private var linkIsImage = false
    private val inlineCode = StringBuilder()
    private val html = StringBuilder()

    private var insideFence = false
    private var pendingFenceClose = false
    private var skipRestOfLine = false
    private var atLineStart = true
    private val linePrefix = StringBuilder()

    private val output = StringBuilder()
    private var pendingSeparator = ""

    /** Feeds a raw assistant delta and returns any newly speakable text. */
    fun append(delta: String): String {
        output.setLength(0)
        for (character in delta) consume(character)
        if (pendingSeparator.isNotEmpty()) {
            output.append(pendingSeparator)
            pendingSeparator = ""
        }
        val result = output.toString()
        output.setLength(0)
        return result
    }

    /** Flushes pending prose, dropping unclosed code/tags/links. */
    fun finish(): String {
        output.setLength(0)
        if (atLineStart && linePrefix.isNotEmpty() && !insideFence) {
            val prefix = linePrefix.toString()
            linePrefix.setLength(0)
            atLineStart = false
            for (character in prefix) consumeProse(character)
        }
        when (state) {
            InlineState.NORMAL -> flushWord()
            InlineState.BANG -> {
                word.append('!')
                flushWord()
            }
            InlineState.LINK_AFTER_TEXT, InlineState.LINK_TEXT -> {
                val text = linkText.toString()
                if (!linkIsImage && !isCitation(text)) emitWords(text)
                linkText.setLength(0)
                state = InlineState.NORMAL
            }
            InlineState.INLINE_CODE, InlineState.LINK_URL, InlineState.HTML_TAG -> Unit
        }
        if (pendingSeparator.isNotEmpty()) {
            output.append(pendingSeparator)
            pendingSeparator = ""
        }
        val result = output.toString()
        output.setLength(0)
        resetTransient()
        pendingSeparator = ""
        insideFence = false
        pendingFenceClose = false
        skipRestOfLine = false
        atLineStart = true
        linePrefix.setLength(0)
        return result
    }

    private fun resetTransient() {
        state = InlineState.NORMAL
        word.setLength(0)
        linkText.setLength(0)
        linkIsImage = false
        inlineCode.setLength(0)
        html.setLength(0)
    }

    private fun consume(character: Char) {
        if (insideFence) {
            consumeInsideFence(character)
            return
        }
        if (skipRestOfLine) {
            if (character == '\n') {
                skipRestOfLine = false
                insideFence = true
                atLineStart = true
                linePrefix.setLength(0)
            }
            return
        }
        if (atLineStart) {
            consumeAtLineStart(character)
            return
        }
        consumeProse(character)
        if (character == '\n') {
            atLineStart = true
            linePrefix.setLength(0)
        }
    }

    private fun consumeInsideFence(character: Char) {
        if (skipRestOfLine) {
            if (character == '\n') {
                skipRestOfLine = false
                atLineStart = true
                linePrefix.setLength(0)
                if (pendingFenceClose) {
                    pendingFenceClose = false
                    insideFence = false
                }
            }
            return
        }
        if (!atLineStart) return
        if (character == '\n') {
            linePrefix.setLength(0)
            return
        }
        val trimmed = linePrefix.toString().trim()
        if (trimmed.isEmpty()) {
            if (character == ' ' || character == '\t' || character == '\r') {
                linePrefix.append(character)
                return
            }
            if (character == '`' || character == '~') {
                linePrefix.append(character)
                return
            }
            skipRestOfLine = true
            atLineStart = false
            return
        }
        if (character == trimmed.first()) {
            linePrefix.append(character)
            if (linePrefix.count { !it.isWhitespace() } >= 3) {
                skipRestOfLine = true
                pendingFenceClose = true
                atLineStart = false
            }
            return
        }
        skipRestOfLine = true
        atLineStart = false
    }

    private fun consumeAtLineStart(character: Char) {
        val trimmed = linePrefix.toString().trim()
        if (trimmed.isEmpty()) {
            if (character == ' ' || character == '\t' || character == '\r') {
                linePrefix.append(character)
                return
            }
            if (character == '`' || character == '~') {
                linePrefix.append(character)
                return
            }
            if (character == '\n') {
                linePrefix.setLength(0)
                return
            }
            val prefix = linePrefix.toString()
            linePrefix.setLength(0)
            atLineStart = false
            for (c in prefix) consumeProse(c)
            consumeProse(character)
            return
        }
        if (character == trimmed.first()) {
            linePrefix.append(character)
            if (linePrefix.count { !it.isWhitespace() } >= 3) {
                skipRestOfLine = true
                atLineStart = false
                linePrefix.setLength(0)
            }
            return
        }
        if (character == '\n') {
            val prefix = linePrefix.toString()
            linePrefix.setLength(0)
            atLineStart = false
            for (c in prefix) consumeProse(c)
            consumeProse(character)
            atLineStart = true
            linePrefix.setLength(0)
            return
        }
        val prefix = linePrefix.toString()
        linePrefix.setLength(0)
        atLineStart = false
        for (c in prefix) consumeProse(c)
        consumeProse(character)
    }

    private fun consumeProse(character: Char) {
        when (state) {
            InlineState.NORMAL -> consumeNormal(character)
            InlineState.BANG -> {
                if (character == '[') {
                    linkText.setLength(0)
                    linkIsImage = true
                    state = InlineState.LINK_TEXT
                } else {
                    word.append('!')
                    state = InlineState.NORMAL
                    consumeNormal(character)
                }
            }
            InlineState.INLINE_CODE -> {
                when (character) {
                    '`' -> {
                        val code = inlineCode.toString()
                        inlineCode.setLength(0)
                        state = InlineState.NORMAL
                        emitWords(code)
                    }
                    '\n' -> {
                        inlineCode.setLength(0)
                        state = InlineState.NORMAL
                        handleNewline()
                    }
                    else -> inlineCode.append(character)
                }
            }
            InlineState.LINK_TEXT -> {
                if (character == '\n') {
                    linkText.setLength(0)
                    linkIsImage = false
                    state = InlineState.NORMAL
                    handleNewline()
                } else {
                    linkText.append(character)
                    if (character == ']') state = InlineState.LINK_AFTER_TEXT
                }
            }
            InlineState.LINK_AFTER_TEXT -> {
                if (character == '(') {
                    state = InlineState.LINK_URL
                } else {
                    val text = linkText.toString()
                    if (!linkIsImage && !isCitation(text)) emitWords(text)
                    linkText.setLength(0)
                    linkIsImage = false
                    state = InlineState.NORMAL
                    consumeNormal(character)
                }
            }
            InlineState.LINK_URL -> {
                if (character == ')') {
                    val text = linkText.toString()
                    if (!linkIsImage && !isCitation(text)) emitWords(text)
                    linkText.setLength(0)
                    linkIsImage = false
                    state = InlineState.NORMAL
                } else if (character == '\n') {
                    linkText.setLength(0)
                    linkIsImage = false
                    state = InlineState.NORMAL
                    handleNewline()
                }
            }
            InlineState.HTML_TAG -> {
                if (character == '>') {
                    html.setLength(0)
                    state = InlineState.NORMAL
                } else if (character == '\n') {
                    html.setLength(0)
                    state = InlineState.NORMAL
                    handleNewline()
                } else {
                    html.append(character)
                }
            }
        }
    }

    private fun consumeNormal(character: Char) {
        when {
            character == '`' -> {
                flushWord()
                inlineCode.setLength(0)
                state = InlineState.INLINE_CODE
            }
            character == '[' -> {
                flushWord()
                linkText.setLength(0)
                linkIsImage = false
                state = InlineState.LINK_TEXT
            }
            character == '!' && word.isEmpty() -> state = InlineState.BANG
            character == '<' -> {
                flushWord()
                html.setLength(0)
                state = InlineState.HTML_TAG
            }
            character.isWhitespace() -> {
                flushWord()
                if (character == '\n') {
                    handleNewline()
                } else if (pendingSeparator.isEmpty()) {
                    pendingSeparator = " "
                }
            }
            else -> word.append(character)
        }
    }

    private fun handleNewline() {
        pendingSeparator = "\n"
    }

    private fun flushWord() {
        val token = word.toString()
        word.setLength(0)
        if (token.isEmpty()) return
        var cleaned = token
        if (cleaned.startsWith("#")) {
            cleaned = cleaned.dropWhile { it == '#' }
        }
        cleaned = cleaned.filter { it !in "*_~>|" }
        val urlIndex = listOf(cleaned.indexOf("http://"), cleaned.indexOf("https://"))
            .filter { it >= 0 }
            .minOrNull()
        if (urlIndex != null) cleaned = cleaned.substring(0, urlIndex)
        if (cleaned.isEmpty()) return
        appendToken(cleaned)
    }

    private fun appendToken(token: String) {
        if (token.isEmpty()) return
        val punctuationOnly = token.all { it in ".,;:!?%)]}" }
        if (output.isEmpty()) {
            if (punctuationOnly && pendingSeparator == " ") pendingSeparator = ""
            output.append(pendingSeparator)
            pendingSeparator = ""
            output.append(token)
            return
        }
        if (pendingSeparator.isEmpty() && !punctuationOnly && !output.last().isWhitespace()) {
            pendingSeparator = " "
        }
        if (punctuationOnly && pendingSeparator == " ") pendingSeparator = ""
        output.append(pendingSeparator)
        pendingSeparator = ""
        output.append(token)
    }

    private fun emitWords(text: String) {
        val parts = text.split(Regex("\\s+")).filter { it.isNotEmpty() }
        parts.forEachIndexed { index, part ->
            if (index > 0 && pendingSeparator.isEmpty()) pendingSeparator = " "
            var cleaned = part.filter { it !in "*_~>|`" }
            val urlIndex = listOf(cleaned.indexOf("http://"), cleaned.indexOf("https://"))
                .filter { it >= 0 }
                .minOrNull()
            if (urlIndex != null) cleaned = cleaned.substring(0, urlIndex)
            if (cleaned.isNotEmpty()) appendToken(cleaned)
        }
    }

    private fun isCitation(text: String): Boolean {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return false
        if (trimmed.startsWith("^")) return trimmed.drop(1).all { it.isDigit() }
        return trimmed.all { it.isDigit() }
    }
}

// MARK: - Streaming speech pipeline

/**
 * Consumes assistant text deltas (and Open WebUI content replacements) and
 * emits speakable TTS chunks. Mirrors Apple's `StreamingSpeechPipeline`.
 */
class StreamingSpeechPipeline {
    private val acceptedText = StringBuilder()
    private val filter = StreamingSpeechTextFilter()
    private val buffer = StringBuilder()
    private var hasEmittedChunk = false
    private var finished = false

    fun append(delta: String): List<String> {
        if (finished || delta.isEmpty()) return emptyList()
        acceptedText.append(delta)
        val sanitized = filter.append(delta)
        return ingest(sanitized, flush = false)
    }

    fun replace(fullText: String): List<String> {
        if (finished) return emptyList()
        val current = acceptedText.toString()
        if (fullText == current) return emptyList()
        if (current.isEmpty()) return append(fullText)
        if (fullText.startsWith(current)) {
            return append(fullText.substring(current.length))
        }
        // Retraction or divergent rewrite: never repeat already-spoken text.
        return emptyList()
    }

    fun finish(): List<String> {
        if (finished) return emptyList()
        finished = true
        val tail = filter.finish()
        return ingest(tail, flush = true)
    }

    private fun ingest(sanitized: String, flush: Boolean): List<String> {
        buffer.append(sanitized)
        val chunks = StreamingSpeechChunker.drain(
            buffer = buffer,
            isFirst = !hasEmittedChunk,
            flush = flush,
        )
        val nonEmpty = chunks.filter { it.isNotBlank() }
        if (nonEmpty.isNotEmpty()) hasEmittedChunk = true
        return nonEmpty
    }
}
