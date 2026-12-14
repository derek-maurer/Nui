import Foundation

/// Light "Polished" pass over dictation transcripts, modelled on Hex's default
/// style: drop fillers, collapse a word repeated back-to-back, fix the spacing
/// around punctuation, capitalise sentences, and end with punctuation.
public enum DictationPolish {
    private static let fillers: Set<String> = [
        "um", "umm", "uh", "uhh", "er", "erm", "ah", "hmm", "mm"
    ]

    public static func apply(_ transcript: String) -> String {
        var text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }

        // 1. Drop fillers that stand alone (surrounded by spaces or punctuation).
        text = removeFillers(text)

        // 2. Collapse a word repeated immediately ("the the" → "the").
        text = collapseRepeats(text)

        // 3. Tidy spacing before punctuation and after commas.
        text = text
            .replacingOccurrences(
                of: #",\s*,"#,
                with: ",",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #"\s+([,.;:!?])"#,
                with: "$1",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #"([,;:])(?=\S)"#,
                with: "$1 ",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #"\s{2,}"#,
                with: " ",
                options: .regularExpression
            )
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 4. Capitalise the first letter and sentence starts, and "I".
        text = capitaliseSentences(text)

        // 5. End with punctuation when the sentence has none.
        if let last = text.last, !".!?…:;".contains(last) {
            text += "."
        }
        return text
    }

    private static func removeFillers(_ text: String) -> String {
        let pattern = #"(?i)(^|[\s,;:])(um|umm|uh|uhh|er|erm|ah|hmm|mm)(?=$|[\s,;:.!?])"#
        var result = text
        // Repeat because removals can join new boundaries.
        for _ in 0..<3 {
            let next = result.replacingOccurrences(
                of: pattern,
                with: "$1",
                options: .regularExpression
            )
            if next == result { break }
            result = next
        }
        return result
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,;:"))
    }

    private static func collapseRepeats(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"\b(\w+)(\s+\1\b)+"#,
            with: "$1",
            options: [.regularExpression, .caseInsensitive]
        )
    }

    private static func capitaliseSentences(_ text: String) -> String {
        var result = ""
        var capitaliseNext = true
        for character in text {
            if capitaliseNext, character.isLetter {
                result.append(Character(character.uppercased()))
                capitaliseNext = false
            } else {
                result.append(character)
                if ".!?…".contains(character) {
                    capitaliseNext = true
                }
            }
        }
        // Standalone "i" and its contractions.
        result = result.replacingOccurrences(
            of: #"\bi\b"#,
            with: "I",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"\bi('|’)(m|ve|ll|d)\b"#,
            with: "I$1$2",
            options: [.regularExpression, .caseInsensitive]
        )
        return result
    }
}
