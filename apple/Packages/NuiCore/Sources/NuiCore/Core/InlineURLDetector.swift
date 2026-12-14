import Foundation

/// Finds bare web URLs in plain Markdown text so assistant replies can render
/// them as tappable links even when the model does not emit `[label](url)`.
public enum InlineURLDetector {
    public struct Match: Equatable, Sendable {
        public let range: NSRange
        public let url: URL

        public init(range: NSRange, url: URL) {
            self.range = range
            self.url = url
        }
    }

    /// `http(s)://` and `www.` links, stopping at whitespace, quotes, angle
    /// brackets, and backticks. Sentence punctuation and unbalanced closing
    /// brackets are trimmed separately below.
    private static let regex = try! NSRegularExpression(
        pattern: #"(?i)\b(?:https?://|www\.)[^\s<>"'`]+"#
    )

    private static let trailingPunctuation = CharacterSet(
        charactersIn: ".,;:!?…"
    )

    private static let closingBrackets: [Character: Character] = [
        ")": "(",
        "]": "[",
        "}": "{",
    ]

    public static func matches(in text: String) -> [Match] {
        guard text.contains("://")
            || text.range(of: "www.", options: .caseInsensitive) != nil
        else { return [] }

        let source = text as NSString
        let fullRange = NSRange(location: 0, length: source.length)
        var matches: [Match] = []

        for match in regex.matches(in: text, range: fullRange) {
            let range = trimmedRange(match.range, in: source)
            guard range.length > 0 else { continue }
            guard let url = url(for: source.substring(with: range)) else {
                continue
            }
            matches.append(Match(range: range, url: url))
        }
        return matches
    }

    private static func url(for candidate: String) -> URL? {
        let destination = candidate.lowercased().hasPrefix("www.")
            ? "https://\(candidate)"
            : candidate
        guard let url = URL(string: destination),
              let host = url.host,
              !host.isEmpty
        else { return nil }
        return url
    }

    private static func trimmedRange(
        _ range: NSRange,
        in source: NSString
    ) -> NSRange {
        var range = range
        while range.length > 0 {
            let candidate = source.substring(with: range)
            guard let last = candidate.last else { break }

            if isTrailingPunctuation(last) {
                range.length -= last.utf16.count
                continue
            }
            if let opener = closingBrackets[last],
               candidate.filter({ $0 == last }).count
                    > candidate.filter({ $0 == opener }).count {
                range.length -= last.utf16.count
                continue
            }
            break
        }
        return range
    }

    private static func isTrailingPunctuation(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy(trailingPunctuation.contains)
    }
}
