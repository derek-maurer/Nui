import Foundation

/// Turns raw tool identifiers in live status rows into short, human labels.
///
/// Open WebUI and MCP describe progress with names like `search_web`,
/// `get_current_timestamp`, or `mcp_1a2b3c4d_read_file`. Those read like
/// implementation details next to an answer, so the status row prefers
/// "Exploring web search, current time" instead.
public enum NuiToolStatusText {
    private static let labels: [String: String] = [
        "search_web": "web search",
        "web_search": "web search",
        "get_current_timestamp": "current time",
        "get_current_time": "current time",
        "current_timestamp": "current time",
        "fetch_url": "web page",
        "open_url": "web page",
        "read_url": "web page",
        "scrape_url": "web page",
        "web_scrape": "web page",
        "web_fetch": "web page",
        "python": "code",
        "code_interpreter": "code",
        "execute_code": "code",
        "run_code": "code",
        "search_files": "file search",
        "file_search": "file search",
        "list_files": "files",
        "read_file": "read file",
        "write_file": "write file",
        "create_file": "create file",
        "generate_image": "image generation",
        "image_generation": "image generation",
        "create_image": "image generation",
        "knowledge_search": "knowledge search",
        "search_knowledge": "knowledge search",
        "query_knowledge_bases": "knowledge search",
        "calculator": "calculator",
        "search_memory": "memory",
        "get_weather": "weather"
    ]

    private static let mcpPrefix = #"\bmcp_[0-9a-fA-F]{8}_"#
    private static let snakeToken = #"\b[A-Za-z][A-Za-z0-9]*(?:_[A-Za-z0-9]+)+\b"#
    private static let knownLabels = labels.keys
        .sorted { $0.count > $1.count }
        .map(NSRegularExpression.escapedPattern(for:))
        .joined(separator: "|")

    /// Returns `text` with tool identifiers replaced by friendly labels.
    /// Text without tool names is returned unchanged, so the conversion is
    /// safe to apply more than once.
    public static func friendly(_ text: String) -> String {
        guard !text.isEmpty else { return text }

        var result = replacingMatches(
            in: text,
            pattern: mcpPrefix
        ) { _ in "" }
        result = replacingMatches(
            in: result,
            pattern: #"\b(?:"# + knownLabels + #")\b"#,
            options: [.caseInsensitive]
        ) { match in
            labels[match.lowercased()] ?? match
        }
        result = replacingMatches(
            in: result,
            pattern: snakeToken
        ) { humanize($0) }
        return capitalizingFirst(result)
    }

    /// A live progress row for a tool call the model just started or finished.
    /// Open WebUI's native function-calling path streams the call itself
    /// instead of emitting a `status` event, so the client derives the label.
    public static func progressLabel(for name: String, done: Bool) -> String {
        let lower = normalizedName(name)
        switch lower {
        case "search_web", "web_search":
            return done ? "Searched the web" : "Searching the web"
        case "fetch_url", "open_url", "read_url", "scrape_url", "web_scrape",
             "web_fetch":
            return done ? "Read the web page" : "Reading the web page"
        case "get_current_timestamp", "get_current_time", "current_timestamp":
            return done ? "Checked the current time" : "Checking the current time"
        case "knowledge_search", "search_knowledge", "query_knowledge_bases":
            return done ? "Searched knowledge" : "Searching knowledge"
        case "generate_image", "image_generation", "create_image":
            return done ? "Generated an image" : "Generating an image"
        case "python", "code_interpreter", "execute_code", "run_code":
            return done ? "Ran code" : "Running code"
        case "read_file":
            return done ? "Read a file" : "Reading a file"
        case "search_files", "file_search":
            return done ? "Searched files" : "Searching files"
        default:
            let label = friendly(name)
            let lowercased = label.prefix(1).lowercased()
                + String(label.dropFirst())
            return done ? "Ran \(lowercased)" : "Running \(lowercased)"
        }
    }

    /// The icon/action family for a tool name, used by the inline status row.
    public static func action(for name: String) -> String {
        let lower = normalizedName(name)
        switch lower {
        case "search_web", "web_search", "fetch_url", "open_url", "read_url",
             "scrape_url", "web_scrape", "web_fetch":
            return "web_search"
        case "knowledge_search", "search_knowledge", "query_knowledge_bases":
            return "knowledge_search"
        default:
            return "tool"
        }
    }

    private static func normalizedName(_ name: String) -> String {
        let cleaned = name
            .replacingOccurrences(
                of: mcpPrefix,
                with: "",
                options: .regularExpression
            )
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Some providers namespace functions (`builtin.fetch_url`).
        let token = cleaned
            .split(whereSeparator: { $0 == "." || $0 == ":" })
            .last
            .map(String.init) ?? cleaned
        return token.lowercased()
    }

    private static func humanize(_ token: String) -> String {
        let lower = token.lowercased()
        if let label = labels[lower] { return label }
        let words = lower.split(separator: "_").map(String.init)
        guard !words.isEmpty else { return token }
        return words.joined(separator: " ")
    }

    private static func capitalizingFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }

    private static func replacingMatches(
        in text: String,
        pattern: String,
        options: NSRegularExpression.Options = [],
        transform: (String) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: pattern,
            options: options
        ) else { return text }
        let matches = regex.matches(
            in: text,
            range: NSRange(text.startIndex..., in: text)
        )
        guard !matches.isEmpty else { return text }

        var result = ""
        var cursor = text.startIndex
        for match in matches {
            guard let range = Range(match.range, in: text) else { continue }
            result += text[cursor..<range.lowerBound]
            result += transform(String(text[range]))
            cursor = range.upperBound
        }
        result += text[cursor...]
        return result
    }
}
