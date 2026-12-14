import Markdown
import NuiCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct NuiMarkdownView: View {
    private let blocks: [BlockMarkup]
    private let citations: [Citation]
    private let rendersCitations: Bool
    private let horizontalBleed: CGFloat
    @Environment(\.openBrowser) private var openBrowser

    init(
        _ source: String,
        citations: [Citation] = [],
        rendersCitations: Bool = false,
        horizontalBleed: CGFloat = NuiSpacing.lg
    ) {
        let normalized = NuiMarkdownText.normalizingBlockBreaks(source)
        let trimmed = normalized.trimmingCharacters(in: CharacterSet.newlines)
        blocks = Markdown.Document(parsing: trimmed).children.compactMap { $0 as? BlockMarkup }
        self.citations = citations
        self.rendersCitations = rendersCitations
        self.horizontalBleed = horizontalBleed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NuiSpacing.sm) {
            MarkdownBlocksView(
                blocks: blocks,
                citations: citations,
                rendersCitations: rendersCitations
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.nuiMarkdownHorizontalBleed, horizontalBleed)
        // Route web links through the app's browser sheet, matching citations
        // and sources. Leave mailto:/tel: and other schemes to the system.
        .environment(\.openURL, OpenURLAction { url in
            guard let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https"
            else { return .systemAction }
            openBrowser(url)
            return .handled
        })
    }
}

private struct MarkdownHorizontalBleedKey: EnvironmentKey {
    static let defaultValue: CGFloat = NuiSpacing.lg
}

private extension EnvironmentValues {
    var nuiMarkdownHorizontalBleed: CGFloat {
        get { self[MarkdownHorizontalBleedKey.self] }
        set { self[MarkdownHorizontalBleedKey.self] = newValue }
    }
}

/// The transcript insets prose by `NuiSpacing.lg` on each side. On compact
/// widths, horizontally scrollable blocks give the trailing inset back so
/// their viewport reaches the display edge; the content still lines up with
/// prose at rest. Wider layouts keep the scrollable content in the text column.
private struct FullBleedHorizontalScroll: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.nuiMarkdownHorizontalBleed) private var horizontalBleed

    func body(content: Content) -> some View {
        content.padding(
            .trailing,
            horizontalSizeClass == .compact ? -horizontalBleed : 0
        )
    }
}

private extension View {
    func fullBleedHorizontalScroll() -> some View {
        modifier(FullBleedHorizontalScroll())
    }
}

private struct MarkdownBlocksView: View {
    let blocks: [BlockMarkup]
    var citations: [Citation] = []
    var rendersCitations = false
    @Environment(\.nuiChatTextScale) private var chatTextScale

    var body: some View {
        ForEach(Array(renderItems.enumerated()), id: \.offset) { _, item in
            switch item {
            case .flow(let flow):
                MarkdownFlowView(
                    blocks: flow,
                    citations: citations,
                    rendersCitations: rendersCitations,
                    textScale: chatTextScale
                )
            case .block(let block):
                MarkdownBlockView(
                    block: block,
                    citations: citations,
                    rendersCitations: rendersCitations
                )
            }
        }
    }

    /// Adjacent prose blocks share one native text view, so drag selection
    /// spans paragraph and list boundaries instead of stopping at each
    /// SwiftUI `Text`. Code blocks, tables, quotes, and rules stay separate.
    private var renderItems: [MarkdownRenderItem] {
        var items: [MarkdownRenderItem] = []
        var flow: [BlockMarkup] = []
        for block in blocks {
            if isFlowBlock(block) {
                flow.append(block)
            } else {
                if !flow.isEmpty {
                    items.append(.flow(flow))
                    flow.removeAll()
                }
                items.append(.block(block))
            }
        }
        if !flow.isEmpty {
            items.append(.flow(flow))
        }
        return items
    }

    private func isFlowBlock(_ block: BlockMarkup) -> Bool {
        block is Paragraph
            || block is Heading
            || block is UnorderedList
            || block is OrderedList
    }
}

private enum MarkdownRenderItem {
    case flow([BlockMarkup])
    case block(BlockMarkup)
}

private struct MarkdownFlowView: View {
    let citations: [Citation]
    let rendersCitations: Bool
    let textScale: CGFloat
    private let attributed: NSAttributedString

    init(
        blocks: [BlockMarkup],
        citations: [Citation],
        rendersCitations: Bool,
        textScale: CGFloat
    ) {
        self.citations = citations
        self.rendersCitations = rendersCitations
        self.textScale = textScale
        self.attributed = CitationTextBuilder.buildFlow(
            blocks: blocks,
            textScale: textScale,
            rendersCitations: rendersCitations
        )
    }

    var body: some View {
        CitationTextView(
            attributed: attributed,
            citations: rendersCitations ? citations : [],
            textScale: textScale,
            linkPreviews: true
        )
    }
}

private struct MarkdownBlockView: View {
    let block: BlockMarkup
    var citations: [Citation] = []
    var rendersCitations = false
    @Environment(\.nuiChatTextScale) private var chatTextScale

    private var codeFont: Font {
        NuiChatTypography.mono(chatTextScale)
    }

    var body: some View {
        if let paragraph = block as? Paragraph {
            let nodes = Array(paragraph.children)
            if rendersCitations, hasCitationMarker(paragraph.children) {
                CitationTextView(
                    nodes: nodes,
                    citations: citations,
                    textScale: chatTextScale,
                    linkPreviews: true
                )
            } else if containsLink(nodes) {
                CitationTextView(
                    nodes: nodes,
                    citations: [],
                    style: .body,
                    textScale: chatTextScale,
                    rendersCitationBadges: false,
                    linkPreviews: true
                )
            } else {
                Text(attributed(nodes: paragraph.children, codeFont: codeFont))
                    .font(NuiChatTypography.body(chatTextScale))
                    .foregroundStyle(NuiColors.text)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if let heading = block as? Heading {
            let nodes = Array(heading.children)
            if rendersCitations, hasCitationMarker(heading.children) {
                CitationTextView(
                    nodes: nodes,
                    citations: citations,
                    style: .heading(heading.level),
                    textScale: chatTextScale,
                    linkPreviews: true
                )
                .padding(.top, heading.level <= 2 ? NuiSpacing.xs : 0)
            } else if containsLink(nodes) {
                CitationTextView(
                    nodes: nodes,
                    citations: [],
                    style: .heading(heading.level),
                    textScale: chatTextScale,
                    rendersCitationBadges: false,
                    linkPreviews: true
                )
                .padding(.top, heading.level <= 2 ? NuiSpacing.xs : 0)
            } else {
                Text(attributed(nodes: heading.children, codeFont: codeFont))
                    .font(NuiChatTypography.heading(heading.level, scale: chatTextScale))
                    .foregroundStyle(NuiColors.text)
                    .textSelection(.enabled)
                    .padding(.top, heading.level <= 2 ? NuiSpacing.xs : 0)
            }
        } else if let code = block as? CodeBlock {
            CodeBlockView(code: code.code, language: code.language)
        } else if let quote = block as? BlockQuote {
            HStack(alignment: .top, spacing: NuiSpacing.sm) {
                Capsule()
                    .fill(NuiColors.accent.opacity(0.55))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: NuiSpacing.sm) {
                    MarkdownBlocksView(
                        blocks: Array(quote.children.compactMap { $0 as? BlockMarkup }),
                        citations: citations,
                        rendersCitations: rendersCitations
                    )
                }
            }
            .padding(.vertical, 2)
        } else if let list = block as? UnorderedList {
            MarkdownListView(
                items: Array(list.children.compactMap { $0 as? ListItem }),
                ordered: false,
                citations: citations,
                rendersCitations: rendersCitations
            )
        } else if let list = block as? OrderedList {
            MarkdownListView(
                items: Array(list.children.compactMap { $0 as? ListItem }),
                ordered: true,
                start: Int(list.startIndex),
                citations: citations,
                rendersCitations: rendersCitations
            )
        } else if let table = block as? Markdown.Table {
            MarkdownTableView(table: table)
        } else if block is ThematicBreak {
            Divider().overlay(NuiColors.border)
        } else if let html = block as? HTMLBlock {
            Text(html.rawHTML)
                .font(codeFont)
                .textSelection(.enabled)
        } else if let inline = block as? any InlineContainer {
            if rendersCitations, hasCitationMarker(inline.children) {
                CitationTextView(
                    nodes: Array(inline.children),
                    citations: citations,
                    textScale: chatTextScale,
                    linkPreviews: true
                )
            } else if containsLink(inline.children) {
                CitationTextView(
                    nodes: Array(inline.children),
                    citations: [],
                    style: .body,
                    textScale: chatTextScale,
                    rendersCitationBadges: false,
                    linkPreviews: true
                )
            } else {
                Text(attributed(nodes: inline.children, codeFont: codeFont))
                    .font(NuiChatTypography.body(chatTextScale))
                    .foregroundStyle(NuiColors.text)
                    .textSelection(.enabled)
            }
        }
    }

    private func containsLink<S: Sequence>(_ nodes: S) -> Bool where S.Element == Markup {
        for node in nodes {
            if node is Markdown.Link { return true }
            if let text = node as? Markdown.Text,
               !InlineURLDetector.matches(in: text.string).isEmpty {
                return true
            }
            if let container = node as? any InlineContainer,
               containsLink(container.children) {
                return true
            }
        }
        return false
    }

    private func hasCitationMarker<S: Sequence>(_ nodes: S) -> Bool where S.Element == Markup {
        let text = String(
            attributed(nodes: nodes, codeFont: codeFont).characters
        )
        return text.range(of: #"\[\d+\]"#, options: .regularExpression) != nil
    }
}

private struct MarkdownListView: View {
    let items: [ListItem]
    let ordered: Bool
    var start: Int = 1
    var citations: [Citation] = []
    var rendersCitations = false
    @Environment(\.nuiChatTextScale) private var chatTextScale

    var body: some View {
        VStack(alignment: .leading, spacing: NuiSpacing.xs) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .top, spacing: NuiSpacing.xs) {
                    marker(index: index)
                        .frame(width: 22, alignment: .trailing)
                    VStack(alignment: .leading, spacing: NuiSpacing.xs) {
                        MarkdownBlocksView(
                            blocks: Array(item.children.compactMap { $0 as? BlockMarkup }),
                            citations: citations,
                            rendersCitations: rendersCitations
                        )
                    }
                }
            }
        }
        .padding(.leading, 2)
    }

    @ViewBuilder
    private func marker(index: Int) -> some View {
        if let checkbox = items[index].checkbox {
            Image(systemName: checkbox == .checked ? "checkmark.square.fill" : "square")
                .foregroundStyle(checkbox == .checked ? NuiColors.accentText : NuiColors.textFaint)
                .accessibilityLabel(checkbox == .checked ? "Completed" : "Not completed")
        } else {
            Text(ordered ? "\(start + index)." : "•")
                .font(NuiChatTypography.body(chatTextScale))
                .foregroundStyle(NuiColors.textMuted)
        }
    }
}

private struct MarkdownTableView: View {
    let table: Markdown.Table
    @Environment(\.nuiChatTextScale) private var chatTextScale
    /// Measured width of the message column plus the trailing gutter. Tables
    /// fill it when they fit and scroll horizontally once their minimum column
    /// widths exceed it.
    @State private var availableWidth: CGFloat = 0

    var body: some View {
        let rows = Array(table.body.rows)

        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                tableRow(table.head.cells, isHeader: true)
                Divider().overlay(NuiColors.borderStrong)
                ForEach(Array(rows.enumerated()), id: \.offset) { index, tableBodyRow in
                    tableRow(tableBodyRow.cells, isHeader: false)
                    if index < rows.count - 1 {
                        Divider().overlay(NuiColors.border)
                    }
                }
            }
            .frame(minWidth: availableWidth, alignment: .leading)
            .background(NuiColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: NuiRadius.md))
            .overlay {
                RoundedRectangle(cornerRadius: NuiRadius.md)
                    .stroke(NuiColors.border, lineWidth: 1)
            }
        }
        .frame(maxWidth: .infinity)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: MarkdownTableWidthKey.self,
                    value: proxy.size.width
                )
            }
        }
        .onPreferenceChange(MarkdownTableWidthKey.self) { width in
            if width > 0 { availableWidth = width }
        }
        .fullBleedHorizontalScroll()
    }

    /// Tab-separated rows paste cleanly into spreadsheets, notes, and email.
    private var copyText: String {
        let header = table.head.cells.map(cellText).joined(separator: "\t")
        let body = table.body.rows.map { row in
            row.cells.map(cellText).joined(separator: "\t")
        }
        return ([header] + body).joined(separator: "\n")
    }

    private func cellText(_ cell: Markdown.Table.Cell) -> String {
        String(
            attributed(
                nodes: cell.children.compactMap { $0 as? InlineMarkup },
                codeFont: NuiChatTypography.mono(chatTextScale)
            )
            .characters
        )
    }

    private static let copyColumnWidth: CGFloat = 32

    private func tableRow<C: Sequence>(_ cells: C, isHeader: Bool) -> some View where C.Element == Markdown.Table.Cell {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                if cell.colspan > 0 {
                    Text(
                        attributed(
                            nodes: cell.children.compactMap { $0 as? InlineMarkup },
                            codeFont: NuiChatTypography.mono(chatTextScale)
                        )
                    )
                        .font(
                            isHeader
                                ? NuiChatTypography.caption(chatTextScale).weight(.semibold)
                                : NuiChatTypography.callout(chatTextScale)
                        )
                        .foregroundStyle(NuiColors.text)
                        .textSelection(.enabled)
                        .frame(minWidth: 100, maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, NuiSpacing.sm)
                        .padding(.vertical, NuiSpacing.xs)
                }
            }
            if isHeader {
                NuiCopyButton(
                    text: copyText,
                    accessibilityLabel: "Copy table",
                    iconSize: 12,
                    frameSize: 28,
                    tint: NuiColors.textMuted
                )
                .frame(width: Self.copyColumnWidth)
                .accessibilityIdentifier("markdown.copyTable")
            } else {
                Color.clear
                    .frame(width: Self.copyColumnWidth, height: 1)
            }
        }
        .frame(maxWidth: .infinity)
        .background(isHeader ? NuiColors.surfaceMuted : Color.clear)
    }
}

private struct MarkdownTableWidthKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct CodeBlockView: View {
    let code: String
    let language: String?
    @Environment(\.nuiChatTextScale) private var chatTextScale
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(language?.uppercased() ?? "CODE")
                    .font(NuiChatTypography.caption(chatTextScale).weight(.semibold))
                    .foregroundStyle(NuiColors.textMuted)
                Spacer()
                Button {
                    copyCode()
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(NuiChatTypography.caption(chatTextScale))
                }
                .buttonStyle(.plain)
                .foregroundStyle(NuiColors.accentText)
                .accessibilityLabel(copied ? "Code copied" : "Copy code")
                .accessibilityIdentifier("markdown.copyCode")
            }
            .padding(.horizontal, NuiSpacing.sm)
            .padding(.vertical, NuiSpacing.xs)
            .background(NuiColors.surfaceMuted)

            ScrollView(.horizontal) {
                Text(code)
                    .font(NuiChatTypography.mono(chatTextScale))
                    .foregroundStyle(NuiColors.text)
                    .textSelection(.enabled)
                    .padding(NuiSpacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity)
        .background(NuiColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: NuiRadius.md))
        .overlay {
            RoundedRectangle(cornerRadius: NuiRadius.md)
                .stroke(NuiColors.border, lineWidth: 1)
        }
        .fullBleedHorizontalScroll()
    }

    private func copyCode() {
        NuiPasteboard.copy(code)
        NuiToastCenter.shared.show(NuiToastCenter.copiedMessage)
        copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

private func attributed(
    nodes: some Sequence<Markup>,
    codeFont: Font,
    detectsLinks: Bool = true
) -> AttributedString {
    var result = AttributedString()
    for node in nodes {
        if let text = node as? Markdown.Text {
            if detectsLinks {
                result += linkified(text.string)
            } else {
                result += AttributedString(text.string)
            }
        } else if let emphasis = node as? Emphasis {
            var chunk = attributed(
                nodes: emphasis.children,
                codeFont: codeFont,
                detectsLinks: detectsLinks
            )
            chunk.inlinePresentationIntent = .emphasized
            result += chunk
        } else if let strong = node as? Strong {
            var chunk = attributed(
                nodes: strong.children,
                codeFont: codeFont,
                detectsLinks: detectsLinks
            )
            chunk.inlinePresentationIntent = .stronglyEmphasized
            result += chunk
        } else if let strike = node as? Strikethrough {
            var chunk = attributed(
                nodes: strike.children,
                codeFont: codeFont,
                detectsLinks: detectsLinks
            )
            chunk.inlinePresentationIntent = .strikethrough
            result += chunk
        } else if let code = node as? InlineCode {
            var chunk = AttributedString(code.code)
            chunk.font = codeFont
            chunk.backgroundColor = NuiColors.surfaceMuted
            result += chunk
        } else if let link = node as? Markdown.Link {
            var chunk = attributed(
                nodes: link.children,
                codeFont: codeFont,
                detectsLinks: false
            )
            if let destination = link.destination, let url = URL(string: destination) {
                chunk.link = url
            }
            chunk.foregroundColor = NuiColors.accentText
            result += chunk
        } else if let image = node as? Markdown.Image {
            result += attributed(
                nodes: image.children,
                codeFont: codeFont,
                detectsLinks: false
            )
        } else if node is SoftBreak {
            result += AttributedString(" ")
        } else if node is LineBreak {
            result += AttributedString("\n")
        } else if let container = node as? any InlineContainer {
            result += attributed(
                nodes: container.children,
                codeFont: codeFont,
                detectsLinks: detectsLinks
            )
        }
    }
    return result
}

/// Splits a plain-text run into link and non-link runs so bare URLs are
/// tappable without requiring Markdown link syntax.
private func linkified(_ text: String) -> AttributedString {
    let matches = InlineURLDetector.matches(in: text)
    guard !matches.isEmpty else { return AttributedString(text) }

    let source = text as NSString
    var result = AttributedString()
    var cursor = 0
    for match in matches {
        if match.range.location > cursor {
            let plainRange = NSRange(
                location: cursor,
                length: match.range.location - cursor
            )
            result += AttributedString(source.substring(with: plainRange))
        }
        var chunk = AttributedString(source.substring(with: match.range))
        chunk.link = match.url
        chunk.foregroundColor = NuiColors.accentText
        result += chunk
        cursor = NSMaxRange(match.range)
    }
    if cursor < source.length {
        result += AttributedString(source.substring(from: cursor))
    }
    return result
}
