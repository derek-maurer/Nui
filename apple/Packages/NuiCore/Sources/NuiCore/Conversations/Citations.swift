import Foundation

/// One cited page shown under an assistant message.
public struct Citation: Equatable, Sendable {
    public let url: String
    public let title: String

    public init(url: String, title: String) {
        self.url = url
        self.title = title
    }

    public var domain: String {
        CitationParser.domain(for: url)
    }

    public var faviconURL: URL? {
        CitationParser.faviconURL(for: url)
    }
}

/// Flattens Open WebUI's nested source bundles into citations.
///
/// The model writes `[N]` against the flat concatenation of
/// `sources[i].metadata[]`, so bundles without per-doc URLs fall back to the
/// bundle-level `source.urls[j]`. Entries without any usable URL are dropped.
public enum CitationParser {
    public static func flatten(_ sources: JSONValue?) -> [Citation] {
        guard let bundles = sources?.arrayValue else { return [] }

        var citations: [Citation] = []
        for bundle in bundles {
            guard let object = bundle.objectValue else { continue }
            let documents = object["document"]?.arrayValue?.compactMap(\.stringValue) ?? []
            let metadata = object["metadata"]?.arrayValue?.compactMap(\.objectValue) ?? []
            let fallbackURLs = object["source"]?
                .objectValue?["urls"]?
                .arrayValue?.compactMap(\.stringValue) ?? []

            let count = max(documents.count, metadata.count)
            for index in 0..<count {
                let meta = index < metadata.count ? metadata[index] : nil
                let url = meta?["source"]?.stringValue
                    ?? (index < fallbackURLs.count ? fallbackURLs[index] : nil)
                guard let url, !url.isEmpty else { continue }

                let title = meta?["title"]?.stringValue
                    ?? meta?["name"]?.stringValue
                    ?? (index < documents.count ? documents[index] : nil)
                    ?? url
                citations.append(Citation(url: url, title: title))
            }
        }
        return citations
    }

    public static func domain(for url: String) -> String {
        guard let host = URL(string: url)?.host, !host.isEmpty else { return url }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    public static func faviconURL(for url: String, size: Int = 64) -> URL? {
        let domain = domain(for: url)
        var components = URLComponents(string: "https://www.google.com/s2/favicons")
        components?.queryItems = [
            URLQueryItem(name: "domain", value: domain),
            URLQueryItem(name: "sz", value: String(size))
        ]
        return components?.url
    }
}
