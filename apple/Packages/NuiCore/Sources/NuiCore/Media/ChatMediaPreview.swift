import Foundation

/// A piece of rich media found in an assistant reply: a direct image or a
/// YouTube video. The transcript renders these as native cards instead of
/// leaving the URL as plain text.
public struct ChatMediaPreview: Identifiable, Sendable, Equatable, Hashable {
    public enum Kind: String, Sendable, Hashable {
        case image
        case youTube
    }

    /// Stable dedupe key: `image:<url>` or `youtube:<videoID>`.
    public let id: String
    public let kind: Kind
    /// What a tap opens.
    public let url: URL
    /// The image to show: the image itself, or a YouTube thumbnail.
    public let imageURL: URL?
    /// Link label or image alt text, when the markdown supplied one.
    public let title: String?

    public init(
        id: String,
        kind: Kind,
        url: URL,
        imageURL: URL?,
        title: String?
    ) {
        self.id = id
        self.kind = kind
        self.url = url
        self.imageURL = imageURL
        self.title = title
    }
}

/// Finds image and YouTube links in assistant Markdown. Bare URLs and
/// `[label](url)` destinations are both considered; URLs inside fenced or
/// inline code are ignored. Results keep their order of appearance and are
/// de-duplicated by canonical URL/video id.
public enum ChatMediaExtractor {
    public static func previews(
        in content: String,
        limit: Int = 4
    ) -> [ChatMediaPreview] {
        guard limit > 0, !content.isEmpty else { return [] }
        guard content.contains("://")
            || content.range(of: "www.", options: .caseInsensitive) != nil
            || content.contains("![")
        else { return [] }

        let source = blankCode(in: content)
        let sourceString = source as NSString
        let fullRange = NSRange(location: 0, length: sourceString.length)
        let scan = NSMutableString(string: source)
        var found: [(location: Int, preview: ChatMediaPreview)] = []
        var seen = Set<String>()

        func add(_ preview: ChatMediaPreview?, at location: Int) {
            guard let preview, seen.insert(preview.id).inserted else { return }
            found.append((location, preview))
        }

        for match in imagePattern.matches(in: source, range: fullRange) {
            let alt = sourceString.substring(with: match.range(at: 1))
            let destination = sourceString.substring(with: match.range(at: 2))
            add(
                classify(
                    destination,
                    title: cleanedTitle(alt),
                    explicitImage: true
                ),
                at: match.range.location
            )
            blank(match.range, in: scan)
        }

        for match in linkPattern.matches(in: source, range: fullRange) {
            let label = sourceString.substring(with: match.range(at: 1))
            let destination = sourceString.substring(with: match.range(at: 2))
            add(
                classify(
                    destination,
                    title: cleanedTitle(label),
                    explicitImage: false
                ),
                at: match.range.location
            )
            blank(match.range, in: scan)
        }

        for match in InlineURLDetector.matches(in: scan as String) {
            add(
                classify(
                    match.url.absoluteString,
                    title: nil,
                    explicitImage: false
                ),
                at: match.range.location
            )
        }

        return found
            .sorted { $0.location < $1.location }
            .prefix(limit)
            .map(\.preview)
    }

    // MARK: - Classification

    private static func classify(
        _ destination: String,
        title: String?,
        explicitImage: Bool
    ) -> ChatMediaPreview? {
        guard let url = webURL(destination) else { return nil }
        if let videoID = youTubeID(in: url) {
            guard let thumbnail = URL(
                string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg"
            ) else { return nil }
            return ChatMediaPreview(
                id: "youtube:\(videoID)",
                kind: .youTube,
                url: url,
                imageURL: thumbnail,
                title: title
            )
        }
        if explicitImage || isImageURL(url) {
            return ChatMediaPreview(
                id: "image:\(url.absoluteString)",
                kind: .image,
                url: url,
                imageURL: url,
                title: title
            )
        }
        return nil
    }

    private static func webURL(_ raw: String) -> URL? {
        var candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.lowercased().hasPrefix("www.") {
            candidate = "https://\(candidate)"
        }
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty
        else { return nil }
        return url
    }

    private static func youTubeID(in url: URL) -> String? {
        guard var host = url.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") {
            host.removeFirst(4)
        }
        let components = url.pathComponents.filter { $0 != "/" }
        var candidate: String?

        if host == "youtu.be" {
            candidate = components.first
        } else if host == "youtube.com"
            || host == "m.youtube.com"
            || host == "music.youtube.com"
            || host == "youtube-nocookie.com" {
            if let value = URLComponents(
                url: url,
                resolvingAgainstBaseURL: false
            )?.queryItems?.first(where: { $0.name == "v" })?.value {
                candidate = value
            } else if let first = components.first,
                      ["shorts", "embed", "live", "v"].contains(first) {
                candidate = components.dropFirst().first
            }
        }

        guard let candidate,
              candidate.range(
                of: #"^[A-Za-z0-9_-]{11}$"#,
                options: .regularExpression
              ) != nil
        else { return nil }
        return candidate
    }

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "avif", "bmp",
    ]

    /// Hosts that serve images without an extension in the path.
    private static let imageHosts: Set<String> = [
        "i.imgur.com",
        "pbs.twimg.com",
        "images.unsplash.com",
        "cdn.pixabay.com",
        "media.giphy.com",
        "i.giphy.com",
        "camo.githubusercontent.com",
        "avatars.githubusercontent.com",
        "upload.wikimedia.org",
        "media.licdn.com",
        "oaidalleapiprodscus.blob.core.windows.net",
    ]

    private static func isImageURL(_ url: URL) -> Bool {
        let pathExtension = url.pathExtension.lowercased()
        if pathExtension == "svg" { return false }
        if imageExtensions.contains(pathExtension) { return true }
        guard var host = url.host?.lowercased() else { return false }
        if host.hasPrefix("www.") {
            host.removeFirst(4)
        }
        return imageHosts.contains(host)
            || host.hasSuffix(".giphy.com")
    }

    // MARK: - Markdown cleanup

    private static func cleanedTitle(_ raw: String) -> String? {
        let stripped = raw.replacingOccurrences(
            of: #"[*_`]"#,
            with: "",
            options: .regularExpression
        )
        let trimmed = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.lowercased().hasPrefix("http")
        else { return nil }
        return String(trimmed.prefix(140))
    }

    /// Replaces fenced and inline code with spaces so URLs inside them are
    /// never promoted to media cards. Length is preserved so match ranges stay
    /// aligned with the original content.
    private static func blankCode(in content: String) -> String {
        let mutable = NSMutableString(string: content)
        for regex in [fencedCodePattern, inlineCodePattern] {
            let range = NSRange(location: 0, length: mutable.length)
            for match in regex.matches(in: mutable as String, range: range)
                .reversed() {
                blank(match.range, in: mutable)
            }
        }
        return mutable as String
    }

    private static func blank(_ range: NSRange, in string: NSMutableString) {
        guard range.length > 0 else { return }
        string.replaceCharacters(
            in: range,
            with: String(repeating: " ", count: range.length)
        )
    }

    // MARK: - Patterns

    private static let imagePattern = try! NSRegularExpression(
        pattern: #"!\[([^\]]*)\]\(\s*<?([^)\s>]+)>?(?:\s+(?:"[^"]*"|'[^']*'))?\s*\)"#
    )

    private static let linkPattern = try! NSRegularExpression(
        pattern: #"(?<!!)\[([^\]]*)\]\(\s*<?([^)\s>]+)>?(?:\s+(?:"[^"]*"|'[^']*'))?\s*\)"#
    )

    private static let fencedCodePattern = try! NSRegularExpression(
        pattern: #"```[\s\S]*?```"#
    )

    private static let inlineCodePattern = try! NSRegularExpression(
        pattern: #"`[^`\n]*`"#
    )
}
