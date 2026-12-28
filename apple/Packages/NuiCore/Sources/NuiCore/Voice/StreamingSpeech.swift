import Foundation

// MARK: - Dictation gesture contract

/// The destination engaged by a press-and-hold dictation gesture.
public enum DictationGestureTarget: String, Sendable, Equatable {
    case send
    case sendAndSpeak
}

/// Pure geometry for the composer mic's press-and-hold radial menu.
///
/// Press starts capture immediately; the UI delays its radial bloom separately
/// so a quick tap falls through to the existing toggle bar. A drag engages a
/// target once it leaves the mic by `engageDistance` inside the target's cone,
/// and stays engaged until it falls back inside `disengageDistance`.
public enum DictationGesture {
    public static let tapMaxDurationMilliseconds = 240
    public static let tapMaxMovement = 8.0
    public static let engageDistance = 54.0
    public static let disengageDistance = 42.0
    public static let coneHalfAngleDegrees = 34.0
    public static let sendAngleDegrees = -90.0
    public static let sendAndSpeakAngleDegrees = -135.0
    public static let sendTargetOffsetX = 0.0
    public static let sendTargetOffsetY = -182.0
    public static let sendAndSpeakTargetOffsetX = 0.0
    public static let sendAndSpeakTargetOffsetY = -108.0
    /// Radius of the floating hold buttons' hover hit area, in points/dp.
    public static let targetHitRadius = 34.0

    /// Resolves the finger position (relative to the mic centre) against the
    /// floating action buttons positioned above the composer.
    public static func buttonTarget(
        dx: Double,
        dy: Double,
        previous: DictationGestureTarget?
    ) -> DictationGestureTarget? {
        let targets: [(target: DictationGestureTarget, x: Double, y: Double)] = [
            (.send, sendTargetOffsetX, sendTargetOffsetY),
            (.sendAndSpeak, sendAndSpeakTargetOffsetX, sendAndSpeakTargetOffsetY)
        ]
        var best: (target: DictationGestureTarget, distance: Double)?
        for candidate in targets {
            let offsetX = dx - candidate.x
            let offsetY = dy - candidate.y
            let distance = (offsetX * offsetX + offsetY * offsetY).squareRoot()
            let radius = previous == candidate.target ? targetHitRadius + 10 : targetHitRadius
            guard distance <= radius else { continue }
            if best == nil || distance < best!.distance {
                best = (candidate.target, distance)
            }
        }
        return best?.target
    }

    public static func isTap(durationMilliseconds: Int, movement: Double) -> Bool {
        durationMilliseconds < tapMaxDurationMilliseconds && movement < tapMaxMovement
    }

    /// Resolves the drag vector (in points from the mic centre) to a target.
    /// `previous` supplies hysteresis while a target is already engaged.
    public static func classify(
        dx: Double,
        dy: Double,
        previous: DictationGestureTarget?
    ) -> DictationGestureTarget? {
        let distance = (dx * dx + dy * dy).squareRoot()
        let threshold = previous == nil ? engageDistance : disengageDistance
        guard distance >= threshold else { return nil }
        let angle = atan2(dy, dx) * 180 / .pi
        let sendDelta = abs(angleDelta(angle, sendAngleDegrees))
        let speakDelta = abs(angleDelta(angle, sendAndSpeakAngleDegrees))
        if sendDelta <= coneHalfAngleDegrees && sendDelta <= speakDelta {
            return .send
        }
        if speakDelta <= coneHalfAngleDegrees {
            return .sendAndSpeak
        }
        return nil
    }

    private static func angleDelta(_ angle: Double, _ center: Double) -> Double {
        var delta = (angle - center).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        return delta
    }
}

// MARK: - Streaming speech chunker

/// Splits streaming sanitized text into TTS chunks. The first chunk is emitted
/// as early as is safe to sound natural: at the first sentence boundary, or
/// at a clause / ~14-word fallback when the first sentence runs long. Later
/// chunks wait for a sentence boundary or the 500-character streaming flush.
public enum StreamingSpeechChunker {
    public static let firstClauseMinimumWords = 8
    public static let firstClauseMinimumCharacters = 48
    public static let firstFallbackWords = 14
    public static let firstFallbackMaxCharacters = 120
    public static let streamingFlushCharacters = 500
    public static let maxChunkCharacters = 1_000

    public static func drain(
        buffer: inout String,
        isFirst: Bool,
        flush: Bool
    ) -> [String] {
        var chunks: [String] = []
        var firstPending = isFirst

        while true {
            trimLeadingWhitespace(&buffer)
            if buffer.isEmpty { break }

            if let boundary = sentenceBoundary(in: buffer) {
                let chunk = String(buffer[..<boundary.end])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                buffer = String(buffer[boundary.next...])
                if !chunk.isEmpty {
                    chunks.append(chunk)
                    firstPending = false
                }
                continue
            }

            if firstPending, let cut = firstChunkFallback(in: buffer) {
                let chunk = String(buffer[..<cut.end])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                buffer = String(buffer[cut.next...])
                if !chunk.isEmpty {
                    chunks.append(chunk)
                    firstPending = false
                }
                continue
            }

            if !firstPending, buffer.count >= streamingFlushCharacters {
                let limit = min(buffer.count, streamingFlushCharacters)
                let cut = safeCut(in: buffer, limit: limit)
                let chunk = String(buffer[..<cut.end])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                buffer = String(buffer[cut.next...])
                if !chunk.isEmpty {
                    chunks.append(chunk)
                }
                continue
            }

            break
        }

        if flush {
            trimLeadingWhitespace(&buffer)
            let remainder = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = ""
            if !remainder.isEmpty {
                if remainder.count > maxChunkCharacters {
                    chunks.append(
                        contentsOf: VoiceTextChunker.chunks(
                            remainder,
                            maxCharacters: maxChunkCharacters
                        )
                    )
                } else {
                    chunks.append(remainder)
                }
            }
        }
        return chunks
    }

    private struct Cut {
        let end: String.Index
        let next: String.Index
    }

    private static func trimLeadingWhitespace(_ buffer: inout String) {
        let first = buffer.firstIndex(where: { !$0.isWhitespace })
        if let first {
            if first != buffer.startIndex { buffer.removeSubrange(..<first) }
        } else {
            buffer = ""
        }
    }

    private static func sentenceBoundary(in buffer: String) -> Cut? {
        let terminators: Set<Character> = [".", "!", "?", "…"]
        let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]", "»"]
        var index = buffer.startIndex
        while index < buffer.endIndex {
            let character = buffer[index]
            if character == "\n" {
                let next = skipWhitespace(in: buffer, from: buffer.index(after: index))
                return Cut(end: index, next: next)
            }
            if terminators.contains(character) {
                var cursor = buffer.index(after: index)
                while cursor < buffer.endIndex, closers.contains(buffer[cursor]) {
                    cursor = buffer.index(after: cursor)
                }
                if cursor < buffer.endIndex, buffer[cursor].isWhitespace {
                    let next = skipWhitespace(in: buffer, from: cursor)
                    return Cut(end: cursor, next: next)
                }
            }
            index = buffer.index(after: index)
        }
        return nil
    }

    private static func firstChunkFallback(in buffer: String) -> Cut? {
        // Clause boundary: comma / semicolon / colon / dash once the prefix is
        // long enough to be worth speaking on its own.
        let clauseSeparators: Set<Character> = [",", ";", ":", "—", "–"]
        var cursor = buffer.endIndex
        while cursor > buffer.startIndex {
            cursor = buffer.index(before: cursor)
            let character = buffer[cursor]
            guard clauseSeparators.contains(character) else { continue }
            let prefix = String(buffer[..<cursor])
            let after = buffer.index(after: cursor)
            let atBoundary = after == buffer.endIndex || buffer[after].isWhitespace
            guard atBoundary else { continue }
            let words = wordCount(prefix)
            if words >= firstClauseMinimumWords
                || prefix.count >= firstClauseMinimumCharacters {
                // Include the separator in the spoken chunk.
                let end = after
                let next = skipWhitespace(in: buffer, from: after)
                return Cut(end: end, next: next)
            }
            break
        }

        // Word-count / length fallback so a long unpunctuated first sentence
        // still starts speaking.
        let words = wordCount(buffer)
        if words >= firstFallbackWords || buffer.count >= firstFallbackMaxCharacters {
            let limit = min(buffer.count, firstFallbackMaxCharacters)
            return safeCut(in: buffer, limit: limit)
        }
        return nil
    }

    private static func safeCut(in buffer: String, limit: Int) -> Cut {
        let hardEnd = buffer.index(buffer.startIndex, offsetBy: min(limit, buffer.count))
        var cursor = hardEnd
        while cursor > buffer.startIndex {
            let before = buffer.index(before: cursor)
            if buffer[before].isWhitespace {
                let next = skipWhitespace(in: buffer, from: buffer.index(after: before))
                return Cut(end: before, next: next)
            }
            cursor = before
        }
        // No whitespace to split on: cut at the limit, consuming any whitespace.
        let next = skipWhitespace(in: buffer, from: hardEnd)
        return Cut(end: hardEnd, next: next)
    }

    private static func skipWhitespace(
        in buffer: String,
        from start: String.Index
    ) -> String.Index {
        var cursor = start
        while cursor < buffer.endIndex, buffer[cursor].isWhitespace {
            cursor = buffer.index(after: cursor)
        }
        return cursor
    }

    private static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }
}

// MARK: - Streaming-safe text filter

/// Strips Markdown, links, images, citations, URLs, HTML tags and code from a
/// token stream before it reaches the chunker. Unlike the whole-text
/// sanitizer, it remembers open fences / inline code / link constructs across
/// deltas so partial syntax is never read aloud.
public struct StreamingSpeechTextFilter {
    private enum InlineState {
        case normal
        case bang
        case inlineCode
        case linkText
        case linkAfterText
        case linkURL
        case htmlTag
    }

    private var state: InlineState = .normal
    private var word = ""
    private var linkText = ""
    private var linkIsImage = false
    private var inlineCode = ""
    private var html = ""

    // Fenced code tracking.
    private var insideFence = false
    private var pendingFenceClose = false
    private var skipRestOfLine = false
    private var atLineStart = true
    private var linePrefix = ""

    private var output = ""
    private var pendingSeparator = ""

    public init() {}

    /// Feeds a raw assistant delta and returns any newly speakable text.
    public mutating func append(_ delta: String) -> String {
        output = ""
        for character in delta {
            consume(character)
        }
        if !pendingSeparator.isEmpty {
            output += pendingSeparator
            pendingSeparator = ""
        }
        let result = output
        output = ""
        return result
    }

    /// Flushes pending prose. Unclosed code fences, inline code, tags and
    /// links are dropped rather than spoken half-written.
    public mutating func finish() -> String {
        output = ""
        if atLineStart, !linePrefix.isEmpty, !insideFence {
            let prefix = linePrefix
            linePrefix = ""
            atLineStart = false
            for character in prefix { consumeProse(character) }
        }
        switch state {
        case .normal:
            flushWord()
        case .bang:
            word += "!"
            flushWord()
        case .linkAfterText, .linkText:
            if !linkIsImage, !isCitation(linkText) {
                emitWords(linkText)
            }
            linkText = ""
            state = .normal
        case .inlineCode, .linkURL, .htmlTag:
            break
        }
        if !pendingSeparator.isEmpty {
            output += pendingSeparator
            pendingSeparator = ""
        }
        let result = output
        output = ""
        resetTransient()
        insideFence = false
        pendingFenceClose = false
        skipRestOfLine = false
        atLineStart = true
        linePrefix = ""
        return result
    }

    private mutating func resetTransient() {
        state = .normal
        word = ""
        linkText = ""
        linkIsImage = false
        inlineCode = ""
        html = ""
    }

    // MARK: Line/fence state

    private mutating func consume(_ character: Character) {
        if insideFence {
            consumeInsideFence(character)
            return
        }
        if skipRestOfLine {
            // Opening fence marker was seen; ignore the rest of its line.
            if character == "\n" {
                skipRestOfLine = false
                insideFence = true
                atLineStart = true
                linePrefix = ""
            }
            return
        }
        if atLineStart {
            consumeAtLineStart(character)
            return
        }
        consumeProse(character)
        if character == "\n" {
            atLineStart = true
            linePrefix = ""
        }
    }

    private mutating func consumeInsideFence(_ character: Character) {
        if skipRestOfLine {
            if character == "\n" {
                skipRestOfLine = false
                atLineStart = true
                linePrefix = ""
                if pendingFenceClose {
                    pendingFenceClose = false
                    insideFence = false
                }
            }
            return
        }
        if atLineStart {
            if character == "\n" {
                linePrefix = ""
                return
            }
            let trimmed = linePrefix.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if character == " " || character == "\t" || character == "\r" {
                    linePrefix.append(character)
                    return
                }
                if character == "`" || character == "~" {
                    linePrefix.append(character)
                    return
                }
                // Non-fence line inside the block: drop it.
                skipRestOfLine = true
                atLineStart = false
                return
            }
            if character == trimmed.first {
                linePrefix.append(character)
                if linePrefix.filter({ !$0.isWhitespace }).count >= 3 {
                    skipRestOfLine = true
                    pendingFenceClose = true
                    atLineStart = false
                }
                return
            }
            // Content line inside the block: drop it.
            skipRestOfLine = true
            atLineStart = false
        }
    }

    private mutating func consumeAtLineStart(_ character: Character) {
        let trimmed = linePrefix.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            if character == " " || character == "\t" || character == "\r" {
                linePrefix.append(character)
                return
            }
            if character == "`" || character == "~" {
                linePrefix.append(character)
                return
            }
            if character == "\n" {
                linePrefix = ""
                return
            }
            // Prose line.
            let prefix = linePrefix
            linePrefix = ""
            atLineStart = false
            for c in prefix { consumeProse(c) }
            consumeProse(character)
            return
        }
        // Prefix holds one or two fence-like markers.
        if character == trimmed.first {
            linePrefix.append(character)
            let markerCount = linePrefix.filter({ !$0.isWhitespace }).count
            if markerCount >= 3 {
                // Opening fence: ignore the rest of this line, then suppress
                // until a matching closing fence line.
                skipRestOfLine = true
                atLineStart = false
                linePrefix = ""
            }
            // Under three markers: keep deciding (e.g. "`" then another "`").
            return
        }
        if character == "\n" {
            // One or two markers at end of line are prose.
            let prefix = linePrefix
            linePrefix = ""
            atLineStart = false
            for c in prefix { consumeProse(c) }
            consumeProse(character)
            atLineStart = true
            linePrefix = ""
            return
        }
        // Not a fence: flush prefix (e.g. inline code at line start) and
        // continue with this character as prose.
        let prefix = linePrefix
        linePrefix = ""
        atLineStart = false
        for c in prefix { consumeProse(c) }
        consumeProse(character)
    }

    // MARK: Inline markdown state

    private mutating func consumeProse(_ character: Character) {
        switch state {
        case .normal:
            consumeNormal(character)
        case .bang:
            if character == "[" {
                linkText = ""
                linkIsImage = true
                state = .linkText
            } else {
                word += "!"
                state = .normal
                consumeNormal(character)
            }
        case .inlineCode:
            if character == "`" {
                let code = inlineCode
                inlineCode = ""
                state = .normal
                emitWords(code)
            } else if character == "\n" {
                inlineCode = ""
                state = .normal
                handleNewline()
            } else {
                inlineCode.append(character)
            }
        case .linkText:
            if character == "\n" {
                linkText = ""
                linkIsImage = false
                state = .normal
                handleNewline()
            } else {
                linkText.append(character)
                if character == "]" {
                    state = .linkAfterText
                }
            }
        case .linkAfterText:
            if character == "(" {
                state = .linkURL
            } else {
                if !linkIsImage, !isCitation(linkText) {
                    emitWords(linkText)
                } else if !linkIsImage, isCitation(linkText) {
                    // drop citation
                }
                linkText = ""
                linkIsImage = false
                state = .normal
                consumeNormal(character)
            }
        case .linkURL:
            if character == ")" {
                if !linkIsImage, !isCitation(linkText) {
                    emitWords(linkText)
                }
                linkText = ""
                linkIsImage = false
                state = .normal
            } else if character == "\n" {
                linkText = ""
                linkIsImage = false
                state = .normal
                handleNewline()
            }
        case .htmlTag:
            if character == ">" {
                html = ""
                state = .normal
            } else if character == "\n" {
                html = ""
                state = .normal
                handleNewline()
            } else {
                html.append(character)
            }
        }
    }

    private mutating func consumeNormal(_ character: Character) {
        if character == "`" {
            flushWord()
            inlineCode = ""
            state = .inlineCode
            return
        }
        if character == "[" {
            flushWord()
            linkText = ""
            linkIsImage = false
            state = .linkText
            return
        }
        if character == "!" && word.isEmpty {
            state = .bang
            return
        }
        if character == "<" {
            flushWord()
            html = ""
            state = .htmlTag
            return
        }
        if character.isWhitespace {
            flushWord()
            if character == "\n" {
                handleNewline()
            } else if pendingSeparator.isEmpty {
                pendingSeparator = " "
            }
            return
        }
        word.append(character)
    }

    private mutating func handleNewline() {
        pendingSeparator = "\n"
    }

    private mutating func flushWord() {
        let token = word
        word = ""
        guard !token.isEmpty else { return }
        var cleaned = token
        // Headings and list bullets.
        if cleaned.hasPrefix("#") {
            cleaned = String(cleaned.drop(while: { $0 == "#" }))
        }
        cleaned = cleaned.filter { !"*_~>|".contains($0) }
        if let range = cleaned.range(of: "http://") ?? cleaned.range(of: "https://") {
            cleaned = String(cleaned[..<range.lowerBound])
        }
        guard !cleaned.isEmpty else { return }
        appendToken(cleaned)
    }

    private mutating func appendToken(_ token: String) {
        guard !token.isEmpty else { return }
        let isPunctuationOnly = token.allSatisfy { ".,;:!?%)]}".contains($0) }
        if output.isEmpty {
            if isPunctuationOnly && pendingSeparator == " " {
                pendingSeparator = ""
            }
            output += pendingSeparator
            pendingSeparator = ""
            output += token
            return
        }
        if pendingSeparator.isEmpty,
           !isPunctuationOnly,
           let last = output.last,
           !last.isWhitespace {
            pendingSeparator = " "
        }
        if isPunctuationOnly && pendingSeparator == " " {
            pendingSeparator = ""
        }
        output += pendingSeparator
        pendingSeparator = ""
        output += token
    }

    private mutating func emitWords(_ text: String) {
        let parts = text.split(whereSeparator: \.isWhitespace)
        for (index, part) in parts.enumerated() {
            let token = String(part)
            guard !token.isEmpty else { continue }
            if index > 0, pendingSeparator.isEmpty {
                pendingSeparator = " "
            }
            var cleaned = token.filter { !"*_~>|`".contains($0) }
            if let range = cleaned.range(of: "http://") ?? cleaned.range(of: "https://") {
                cleaned = String(cleaned[..<range.lowerBound])
            }
            if !cleaned.isEmpty { appendToken(cleaned) }
        }
    }

    private func isCitation(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        if trimmed.hasPrefix("^") {
            return trimmed.dropFirst().allSatisfy(\.isNumber)
        }
        return trimmed.allSatisfy(\.isNumber)
    }
}

// MARK: - Streaming speech pipeline

/// Consumes assistant text deltas (and Open WebUI content replacements) and
/// emits speakable TTS chunks as soon as natural boundaries arrive.
public struct StreamingSpeechPipeline {
    private var acceptedText = ""
    private var filter = StreamingSpeechTextFilter()
    private var buffer = ""
    private var hasEmittedChunk = false
    private var finished = false

    public init() {}

    /// Appends a raw assistant delta and returns newly speakable chunks.
    public mutating func append(_ delta: String) -> [String] {
        guard !finished, !delta.isEmpty else { return [] }
        acceptedText += delta
        let sanitized = filter.append(delta)
        return ingest(sanitized, flush: false)
    }

    /// Handles an Open WebUI `.replace` carrying the full content so far.
    /// Extensions are spoken as suffix only; retractions and divergent
    /// rewrites are ignored so already-spoken text is never repeated.
    public mutating func replace(_ fullText: String) -> [String] {
        guard !finished else { return [] }
        if fullText == acceptedText { return [] }
        if acceptedText.isEmpty {
            return append(fullText)
        }
        if fullText.hasPrefix(acceptedText) {
            let suffix = String(fullText.dropFirst(acceptedText.count))
            return append(suffix)
        }
        if acceptedText.hasPrefix(fullText) {
            return []
        }
        return []
    }

    /// Flushes the remainder. Call once the assistant turn ends.
    public mutating func finish() -> [String] {
        guard !finished else { return [] }
        finished = true
        let tail = filter.finish()
        return ingest(tail, flush: true)
    }

    private mutating func ingest(_ sanitized: String, flush: Bool) -> [String] {
        buffer += sanitized
        let chunks = StreamingSpeechChunker.drain(
            buffer: &buffer,
            isFirst: !hasEmittedChunk,
            flush: flush
        )
        let nonEmpty = chunks.filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if !nonEmpty.isEmpty {
            hasEmittedChunk = true
        }
        return nonEmpty
    }
}
