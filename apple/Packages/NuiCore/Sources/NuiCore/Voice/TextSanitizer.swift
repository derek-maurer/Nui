import Foundation

/// Strips reasoning/code/URLs/citations/Markdown/HTML before text is spoken.
public enum VoiceTextSanitizer {
    public static func sanitize(_ text: String) -> String {
        var value = text
        value = replace(value, pattern: "```[\\s\\S]*?```", with: " ")
        value = replace(value, pattern: "~~~[\\s\\S]*?~~~", with: " ")
        value = replace(value, pattern: "`([^`]+)`", with: "$1")
        value = replace(value, pattern: "!\\[[^\\]]*\\]\\([^\\)]*\\)", with: " ")
        value = replace(value, pattern: "\\[([^\\]]+)\\]\\([^\\)]*\\)", with: "$1")
        value = replace(value, pattern: "\\[\\^?\\d+\\]", with: " ")
        value = replace(value, pattern: "https?://\\S+", with: " ")
        value = replace(value, pattern: "<[^>]+>", with: " ")
        value = replace(value, pattern: "(?m)^#{1,6}\\s*", with: "")
        value = replace(value, pattern: "[*_~>|]", with: " ")
        value = replace(value, pattern: "[\\u{1F300}-\\u{1FAFF}\\u{2600}-\\u{27BF}]", with: " ")
        return value
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static func replace(_ value: String, pattern: String, with template: String) -> String {
        value.replacingOccurrences(
            of: pattern,
            with: template,
            options: .regularExpression
        )
    }
}

/// Splits sanitized text into TTS chunks without dropping or reordering text.
public enum VoiceTextChunker {
    public static let maxChunkCharacters = 1_000
    public static let streamingFlushCharacters = 500

    /// Full-text chunking at sentence boundaries where possible.
    public static func chunks(
        _ text: String,
        maxCharacters: Int = maxChunkCharacters
    ) -> [String] {
        guard !text.isEmpty, maxCharacters > 0 else { return [] }
        var result: [String] = []
        var remaining = Substring(text)
        while remaining.count > maxCharacters {
            let window = remaining.prefix(maxCharacters)
            let splitIndex = window.lastIndex(where: { $0 == "." || $0 == "!" || $0 == "?" || $0 == "\n" })
                .map { remaining.index(after: $0) }
                ?? window.lastIndex(where: \.isWhitespace).map { remaining.index(after: $0) }
                ?? remaining.index(remaining.startIndex, offsetBy: maxCharacters)
            result.append(String(remaining[..<splitIndex]))
            remaining = remaining[splitIndex...]
        }
        if !remaining.isEmpty {
            result.append(String(remaining))
        }
        return result
    }

    /// Streaming chunk extraction: emits complete sentences, plus a forced flush
    /// once the pending buffer reaches the streaming threshold.
    public static func drain(
        buffer: inout String,
        flush: Bool
    ) -> [String] {
        var chunks: [String] = []
        while let boundary = buffer.firstIndex(where: {
            $0 == "." || $0 == "!" || $0 == "?" || $0 == "\n"
        }) {
            let end = buffer.index(after: boundary)
            chunks.append(String(buffer[..<end]))
            buffer = String(buffer[end...])
        }
        while buffer.count >= maxChunkCharacters {
            let end = buffer.index(buffer.startIndex, offsetBy: maxChunkCharacters)
            chunks.append(String(buffer[..<end]))
            buffer = String(buffer[end...])
        }
        if !flush, buffer.count >= streamingFlushCharacters {
            let end = buffer.index(buffer.startIndex, offsetBy: streamingFlushCharacters)
            chunks.append(String(buffer[..<end]))
            buffer = String(buffer[end...])
        }
        if flush, !buffer.isEmpty {
            chunks.append(buffer)
            buffer = ""
        }
        return chunks
    }
}
