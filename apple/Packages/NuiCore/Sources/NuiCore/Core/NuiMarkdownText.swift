import Foundation

/// Repairs block boundaries that Open WebUI's tool-pause streaming can glue
/// onto the previous sentence. Markdown block markers only work at the start of
/// a line, so without this the same text renders as literal prose while it
/// streams and as a heading/list once the canonical final content arrives.
public enum NuiMarkdownText {
    private static let blockBreakPattern =
        #"([.!?…:]["')\]]?)(#{1,6}[ \t]|```|>[ \t]|[-*+][ \t])"#

    private static let blockBreakRegex = try! NSRegularExpression(
        pattern: blockBreakPattern
    )

    /// Inserts the missing line break before a block marker that immediately
    /// follows sentence-ending punctuation. Content that already has the break
    /// is returned unchanged, so this is safe to apply on every render. Fenced
    /// code blocks are left byte-for-byte alone.
    public static func normalizingBlockBreaks(_ source: String) -> String {
        var output: [String] = []
        output.reserveCapacity(64)
        var inFence = false

        for line in source.split(
            separator: "\n",
            omittingEmptySubsequences: false
        ) {
            let text = String(line)
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            let isFence = trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")
            if isFence {
                inFence.toggle()
                output.append(text)
                continue
            }
            if inFence {
                output.append(text)
                continue
            }
            output.append(normalizeLine(text))
        }
        return output.joined(separator: "\n")
    }

    private static func normalizeLine(_ line: String) -> String {
        guard line.contains(where: { ".!?…:".contains($0) }) else {
            return line
        }
        let range = NSRange(line.startIndex..., in: line)
        guard blockBreakRegex.firstMatch(in: line, range: range) != nil else {
            return line
        }
        return blockBreakRegex.stringByReplacingMatches(
            in: line,
            range: range,
            withTemplate: "$1\n\n$2"
        )
    }
}
