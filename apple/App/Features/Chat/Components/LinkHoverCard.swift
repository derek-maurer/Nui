#if os(macOS)
import SwiftUI

/// Metadata shown in the desktop link hover card.
struct LinkHoverMetadata: Sendable, Equatable {
    var title: String
    var description: String?
    var host: String
    var iconURL: URL?
    var imageURL: URL?
}

/// Main-actor cache so repeated hovers do not re-fetch the same page.
@MainActor
final class LinkHoverMetadataCache {
    static let shared = LinkHoverMetadataCache()
    private var values: [URL: LinkHoverMetadata] = [:]

    func metadata(for url: URL) -> LinkHoverMetadata? {
        values[url]
    }

    func store(_ metadata: LinkHoverMetadata, for url: URL) {
        values[url] = metadata
    }
}

@MainActor
final class LinkHoverMetadataLoader: ObservableObject {
    @Published private(set) var metadata: LinkHoverMetadata?

    func load(url: URL) async {
        if let cached = LinkHoverMetadataCache.shared.metadata(for: url) {
            metadata = cached
            return
        }
        let fetched = await LinkHoverMetadataFetcher.fetch(url: url)
        let resolved = fetched ?? LinkHoverMetadata(
            title: url.host ?? url.absoluteString,
            description: nil,
            host: url.host ?? "",
            iconURL: nil,
            imageURL: nil
        )
        LinkHoverMetadataCache.shared.store(resolved, for: url)
        metadata = resolved
    }
}

enum LinkHoverMetadataFetcher {
    static func fetch(url: URL) async -> LinkHoverMetadata? {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue(
            "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            forHTTPHeaderField: "Accept"
        )

        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let html = String(decoding: data.prefix(600_000), as: UTF8.self)
            return parse(html, baseURL: url)
        } catch {
            return nil
        }
    }

    private static func parse(_ html: String, baseURL: URL) -> LinkHoverMetadata {
        let metas = metaTags(in: html)
        let title = decode(
            firstCapture(
                pattern: #"<title[^>]*>(.*?)</title>"#,
                in: html,
                options: [.caseInsensitive, .dotMatchesLineSeparators]
            ) ?? ""
        )
        let description = decode(
            metas["og:description"]
                ?? metas["description"]
                ?? metas["twitter:description"]
                ?? ""
        )
        let image = resolve(
            metas["og:image"] ?? metas["twitter:image"],
            against: baseURL
        )
        let icon = linkIcon(in: html, baseURL: baseURL)
            ?? URL(string: "/favicon.ico", relativeTo: baseURL)?.absoluteURL

        let host = baseURL.host ?? baseURL.absoluteString
        return LinkHoverMetadata(
            title: title.isEmpty ? host : title,
            description: description.isEmpty ? nil : description,
            host: host.replacingOccurrences(of: "www.", with: ""),
            iconURL: icon,
            imageURL: image
        )
    }

    private static func metaTags(in html: String) -> [String: String] {
        let regex = try! NSRegularExpression(
            pattern: #"<meta\b[^>]*>"#,
            options: [.caseInsensitive]
        )
        let source = html as NSString
        var result: [String: String] = [:]
        for match in regex.matches(
            in: html,
            range: NSRange(location: 0, length: source.length)
        ) {
            let tag = source.substring(with: match.range)
            let attributes = attributes(in: tag)
            guard let key = (attributes["property"] ?? attributes["name"])?
                .lowercased(),
                  let content = attributes["content"],
                  !content.isEmpty
            else { continue }
            if result[key] == nil {
                result[key] = content
            }
        }
        return result
    }

    private static func linkIcon(in html: String, baseURL: URL) -> URL? {
        let regex = try! NSRegularExpression(
            pattern: #"<link\b[^>]*>"#,
            options: [.caseInsensitive]
        )
        let source = html as NSString
        for match in regex.matches(
            in: html,
            range: NSRange(location: 0, length: source.length)
        ) {
            let tag = source.substring(with: match.range)
            let attributes = attributes(in: tag)
            guard let rel = attributes["rel"]?.lowercased(),
                  rel.contains("icon"),
                  let href = attributes["href"]
            else { continue }
            if let icon = resolve(href, against: baseURL) {
                return icon
            }
        }
        return nil
    }

    private static func attributes(in tag: String) -> [String: String] {
        let regex = try! NSRegularExpression(
            pattern: #"([A-Za-z_:][A-Za-z0-9_:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))"#
        )
        let source = tag as NSString
        var result: [String: String] = [:]
        for match in regex.matches(
            in: tag,
            range: NSRange(location: 0, length: source.length)
        ) {
            guard let keyRange = Range(match.range(at: 1), in: tag) else {
                continue
            }
            let key = String(tag[keyRange]).lowercased()
            for group in 2...4 where match.range(at: group).location != NSNotFound {
                if let valueRange = Range(match.range(at: group), in: tag) {
                    result[key] = String(tag[valueRange])
                    break
                }
            }
        }
        return result
    }

    private static func firstCapture(
        pattern: String,
        in string: String,
        options: NSRegularExpression.Options
    ) -> String? {
        let regex = try! NSRegularExpression(pattern: pattern, options: options)
        let source = string as NSString
        guard let match = regex.firstMatch(
            in: string,
            range: NSRange(location: 0, length: source.length)
        ),
              match.range(at: 1).location != NSNotFound
        else { return nil }
        return source.substring(with: match.range(at: 1))
    }

    private static func resolve(_ value: String?, against baseURL: URL) -> URL? {
        guard let value, !value.isEmpty else { return nil }
        return URL(string: value, relativeTo: baseURL)?.absoluteURL
    }

    private static func decode(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let attributed = try? NSAttributedString(
                  data: data,
                  options: [
                      .documentType: NSAttributedString.DocumentType.html,
                      .characterEncoding: String.Encoding.utf8.rawValue,
                  ],
                  documentAttributes: nil
              )
        else { return trimmed }
        return attributed.string.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct LinkHoverCard: View {
    let url: URL
    @StateObject private var loader = LinkHoverMetadataLoader()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let metadata = loader.metadata {
                HStack(alignment: .top, spacing: 10) {
                    favicon(metadata.iconURL)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(metadata.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(NuiColors.text)
                            .lineLimit(2)
                        Text(metadata.host)
                            .font(.system(size: 11))
                            .foregroundStyle(NuiColors.textMuted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }

                if let description = metadata.description {
                    Text(description)
                        .font(.system(size: 11))
                        .foregroundStyle(NuiColors.textMuted)
                        .lineLimit(4)
                }

                if let imageURL = metadata.imageURL {
                    AsyncImage(url: imageURL) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                        default:
                            NuiColors.surfaceMuted
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 120)
                    .clipShape(
                        RoundedRectangle(
                            cornerRadius: NuiRadius.sm,
                            style: .continuous
                        )
                    )
                    .overlay {
                        RoundedRectangle(
                            cornerRadius: NuiRadius.sm,
                            style: .continuous
                        )
                        .stroke(NuiColors.border, lineWidth: 1)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(url.host ?? url.absoluteString)
                        .font(.system(size: 12))
                        .foregroundStyle(NuiColors.textMuted)
                        .lineLimit(1)
                }
            }

            Divider().overlay(NuiColors.border)

            HStack(spacing: 8) {
                Text(url.absoluteString)
                    .font(.system(size: 10))
                    .foregroundStyle(NuiColors.textFaint)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("Click to open")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(NuiColors.accentText)
            }
        }
        .padding(12)
        .frame(width: 380, alignment: .leading)
        .background(NuiColors.surface)
        .task(id: url) {
            await loader.load(url: url)
        }
    }

    private func favicon(_ iconURL: URL?) -> some View {
        AsyncImage(url: iconURL) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            default:
                ZStack {
                    Circle().fill(NuiColors.surfaceMuted)
                    Image(systemName: "globe")
                        .font(.system(size: 9))
                        .foregroundStyle(NuiColors.textMuted)
                }
            }
        }
        .frame(width: 22, height: 22)
        .clipShape(Circle())
        .overlay {
            Circle().stroke(NuiColors.border, lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}
#endif
