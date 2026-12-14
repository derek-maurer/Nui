import Markdown
import NuiCore
import SwiftUI

#if os(macOS)
import AppKit
private typealias PlatformFont = NSFont
private typealias PlatformColor = NSColor
private typealias PlatformImage = NSImage
#else
import UIKit
private typealias PlatformFont = UIFont
private typealias PlatformColor = UIColor
private typealias PlatformImage = UIImage
#endif

enum CitationTextStyle: Equatable {
    case body
    case heading(Int)
}

/// A selectable paragraph renderer with native inline citation circles.
///
/// Badges are attached for every `[N]` marker from the moment the marker is
/// complete, even before the source metadata arrives. The attached badge size
/// depends only on the number of digits, so a late `.sources` event updates the
/// click/hover target without changing the text layout.
struct CitationTextView: View {
    private let nodes: [Markup]
    private let citations: [Citation]
    private let style: CitationTextStyle
    private let textScale: CGFloat
    private let rendersCitationBadges: Bool
    private let linkPreviews: Bool
    private let prebuilt: NSAttributedString?

    @Environment(\.openBrowser) private var openBrowser
    @Environment(\.colorScheme) private var colorScheme

    init(
        nodes: [Markup],
        citations: [Citation],
        style: CitationTextStyle = .body,
        textScale: CGFloat = 1,
        rendersCitationBadges: Bool = true,
        linkPreviews: Bool = false
    ) {
        self.nodes = nodes
        self.citations = citations
        self.style = style
        self.textScale = textScale
        self.rendersCitationBadges = rendersCitationBadges
        self.linkPreviews = linkPreviews
        self.prebuilt = nil
    }

    /// Renders attributed content that was already built from multiple
    /// Markdown blocks, keeping selection continuous across them.
    init(
        attributed: NSAttributedString,
        citations: [Citation],
        textScale: CGFloat = 1,
        linkPreviews: Bool = false
    ) {
        self.nodes = []
        self.citations = citations
        self.style = .body
        self.textScale = textScale
        self.rendersCitationBadges = false
        self.linkPreviews = linkPreviews
        self.prebuilt = attributed
    }

    private var attributed: NSAttributedString {
        if let prebuilt {
            return prebuilt
        }
        return CitationTextBuilder.build(
            nodes: nodes,
            style: style,
            textScale: textScale,
            rendersCitationBadges: rendersCitationBadges
        )
    }

    var body: some View {
        CitationTextRepresentable(
            attributed: attributed,
            citations: citations,
            onOpenURL: { url in openBrowser(url) },
            linkPreviews: linkPreviews
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .id("\(colorScheme)-\(textScale)-\(rendersCitationBadges)-\(linkPreviews)")
    }
}

// MARK: - Attributed string

enum CitationTextBuilder {
    static func build(
        nodes: [Markup],
        style: CitationTextStyle,
        textScale: CGFloat,
        rendersCitationBadges: Bool = true
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        append(
            nodes: nodes,
            to: result,
            attributes: baseAttributes(style, textScale: textScale)
        )
        if rendersCitationBadges {
            addCitationBadges(to: result)
        }
        return result
    }

    /// Builds one attributed string for a run of prose blocks — paragraphs,
    /// headings, and lists — so native selection can span block boundaries.
    /// Code blocks and tables stay separate views.
    static func buildFlow(
        blocks: [BlockMarkup],
        textScale: CGFloat,
        rendersCitations: Bool
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (index, block) in blocks.enumerated() {
            appendFlow(
                block,
                spacingAfter: index == blocks.count - 1 ? 0 : NuiSpacing.sm,
                to: result,
                textScale: textScale
            )
        }
        if rendersCitations {
            addCitationBadges(to: result)
        }
        // The final newline belongs to the last paragraph; removing it keeps
        // the text view from reserving a blank trailing line.
        if result.length > 0, (result.string as NSString).hasSuffix("\n") {
            result.deleteCharacters(
                in: NSRange(location: result.length - 1, length: 1)
            )
        }
        return result
    }

    private static let listMarkerWidth: CGFloat = 22
    private static let listTextInset: CGFloat = 30

    private struct ListMarker {
        let text: String
        let color: Color
    }

    private static func appendFlow(
        _ block: BlockMarkup,
        spacingAfter: CGFloat,
        to result: NSMutableAttributedString,
        textScale: CGFloat
    ) {
        if let paragraph = block as? Paragraph {
            appendParagraph(
                paragraph,
                spacingAfter: spacingAfter,
                to: result,
                textScale: textScale
            )
        } else if let heading = block as? Heading {
            appendHeading(
                heading,
                spacingAfter: spacingAfter,
                to: result,
                textScale: textScale
            )
        } else if let list = block as? UnorderedList {
            appendList(
                items: Array(list.children.compactMap { $0 as? ListItem }),
                ordered: false,
                start: 1,
                indent: 0,
                spacingAfter: spacingAfter,
                to: result,
                textScale: textScale
            )
        } else if let list = block as? OrderedList {
            appendList(
                items: Array(list.children.compactMap { $0 as? ListItem }),
                ordered: true,
                start: Int(list.startIndex),
                indent: 0,
                spacingAfter: spacingAfter,
                to: result,
                textScale: textScale
            )
        }
    }

    private static func appendParagraph(
        _ paragraph: Paragraph,
        spacingAfter: CGFloat,
        to result: NSMutableAttributedString,
        textScale: CGFloat
    ) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacing = spacingAfter
        let attributes = bodyAttributes(textScale: textScale, paragraph: style)
        append(nodes: paragraph.children, to: result, attributes: attributes)
        result.append(NSAttributedString(string: "\n", attributes: attributes))
    }

    private static func appendHeading(
        _ heading: Heading,
        spacingAfter: CGFloat,
        to result: NSMutableAttributedString,
        textScale: CGFloat
    ) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 0
        style.paragraphSpacing = spacingAfter
        if heading.level <= 2 {
            style.paragraphSpacingBefore = NuiSpacing.xs
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: headingFont(level: heading.level, textScale: textScale),
            .foregroundColor: platformColor(NuiColors.text),
            .paragraphStyle: style,
        ]
        append(nodes: heading.children, to: result, attributes: attributes)
        result.append(NSAttributedString(string: "\n", attributes: attributes))
    }

    private static func appendList(
        items: [ListItem],
        ordered: Bool,
        start: Int,
        indent: CGFloat,
        spacingAfter: CGFloat,
        to result: NSMutableAttributedString,
        textScale: CGFloat
    ) {
        for (index, item) in items.enumerated() {
            appendListItem(
                item,
                marker: listMarker(
                    for: item,
                    index: index,
                    ordered: ordered,
                    start: start
                ),
                indent: indent,
                spacingAfter: index == items.count - 1
                    ? spacingAfter
                    : NuiSpacing.xs,
                to: result,
                textScale: textScale
            )
        }
    }

    private static func appendListItem(
        _ item: ListItem,
        marker: ListMarker,
        indent: CGFloat,
        spacingAfter: CGFloat,
        to result: NSMutableAttributedString,
        textScale: CGFloat
    ) {
        let blocks = Array(item.children.compactMap { $0 as? BlockMarkup })
        var leading: [BlockMarkup] = []
        var trailing: [BlockMarkup] = []
        var foundList = false
        for block in blocks {
            if block is UnorderedList || block is OrderedList {
                foundList = true
                trailing.append(block)
            } else if foundList {
                trailing.append(block)
            } else {
                leading.append(block)
            }
        }

        if leading.isEmpty {
            appendMarkerLine(
                marker: marker,
                indent: indent,
                spacingAfter: trailing.isEmpty ? spacingAfter : NuiSpacing.xs,
                to: result,
                textScale: textScale
            )
        }

        for (index, block) in leading.enumerated() {
            let isLast = index == leading.count - 1 && trailing.isEmpty
            appendListItemBlock(
                block,
                marker: index == 0 ? marker : nil,
                indent: indent,
                spacingAfter: isLast ? spacingAfter : NuiSpacing.xs,
                to: result,
                textScale: textScale
            )
        }

        for (index, block) in trailing.enumerated() {
            let isLast = index == trailing.count - 1
            let spacing = isLast ? spacingAfter : NuiSpacing.xs
            if let list = block as? UnorderedList {
                appendList(
                    items: Array(list.children.compactMap { $0 as? ListItem }),
                    ordered: false,
                    start: 1,
                    indent: indent + listTextInset,
                    spacingAfter: spacing,
                    to: result,
                    textScale: textScale
                )
            } else if let list = block as? OrderedList {
                appendList(
                    items: Array(list.children.compactMap { $0 as? ListItem }),
                    ordered: true,
                    start: Int(list.startIndex),
                    indent: indent + listTextInset,
                    spacingAfter: spacing,
                    to: result,
                    textScale: textScale
                )
            } else {
                appendListItemBlock(
                    block,
                    marker: nil,
                    indent: indent,
                    spacingAfter: spacing,
                    to: result,
                    textScale: textScale
                )
            }
        }
    }

    private static func appendMarkerLine(
        marker: ListMarker,
        indent: CGFloat,
        spacingAfter: CGFloat,
        to result: NSMutableAttributedString,
        textScale: CGFloat
    ) {
        let style = listParagraphStyle(
            marker: marker,
            indent: indent,
            spacingAfter: spacingAfter,
            textScale: textScale
        )
        let attributes = bodyAttributes(textScale: textScale, paragraph: style)
        var markerAttributes = attributes
        markerAttributes[.foregroundColor] = platformColor(marker.color)
        result.append(
            NSAttributedString(string: marker.text, attributes: markerAttributes)
        )
        result.append(NSAttributedString(string: "\n", attributes: attributes))
    }

    private static func appendListItemBlock(
        _ block: BlockMarkup,
        marker: ListMarker?,
        indent: CGFloat,
        spacingAfter: CGFloat,
        to result: NSMutableAttributedString,
        textScale: CGFloat
    ) {
        let style = listParagraphStyle(
            marker: marker,
            indent: indent,
            spacingAfter: spacingAfter,
            textScale: textScale
        )
        let attributes = bodyAttributes(textScale: textScale, paragraph: style)
        if let marker {
            var markerAttributes = attributes
            markerAttributes[.foregroundColor] = platformColor(marker.color)
            result.append(
                NSAttributedString(string: marker.text, attributes: markerAttributes)
            )
            result.append(NSAttributedString(string: "\t", attributes: attributes))
        }

        switch block {
        case let paragraph as Paragraph:
            append(nodes: paragraph.children, to: result, attributes: attributes)
        case let heading as Heading:
            var headingAttributes = attributes
            headingAttributes[.font] = headingFont(
                level: heading.level,
                textScale: textScale
            )
            append(nodes: heading.children, to: result, attributes: headingAttributes)
        case let code as CodeBlock:
            var codeAttributes = attributes
            codeAttributes[.font] = monoFont(
                from: attributes[.font] as? PlatformFont
                    ?? PlatformFont.systemFont(ofSize: 17)
            )
            result.append(
                NSAttributedString(string: code.code, attributes: codeAttributes)
            )
        default:
            break
        }
        result.append(NSAttributedString(string: "\n", attributes: attributes))
    }

    private static func listParagraphStyle(
        marker: ListMarker?,
        indent: CGFloat,
        spacingAfter: CGFloat,
        textScale: CGFloat
    ) -> NSParagraphStyle {
        let font = PlatformFont.systemFont(
            ofSize: NuiChatTypography.bodyPointSize(textScale)
        )
        let markerWidth = marker.map {
            ($0.text as NSString).size(withAttributes: [.font: font]).width
        } ?? 0
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacing = spacingAfter
        style.firstLineHeadIndent = marker == nil
            ? indent + listTextInset
            : max(indent, indent + listMarkerWidth - markerWidth)
        style.headIndent = indent + listTextInset
        if marker != nil {
            style.tabStops = [
                NSTextTab(
                    textAlignment: .left,
                    location: indent + listTextInset,
                    options: [:]
                ),
            ]
        }
        return style
    }

    private static func listMarker(
        for item: ListItem,
        index: Int,
        ordered: Bool,
        start: Int
    ) -> ListMarker {
        if let checkbox = item.checkbox {
            return checkbox == .checked
                ? ListMarker(text: "☑︎", color: NuiColors.accentText)
                : ListMarker(text: "☐", color: NuiColors.textFaint)
        }
        if ordered {
            return ListMarker(text: "\(start + index).", color: NuiColors.textMuted)
        }
        return ListMarker(text: "•", color: NuiColors.textMuted)
    }

    private static func bodyAttributes(
        textScale: CGFloat,
        paragraph: NSParagraphStyle
    ) -> [NSAttributedString.Key: Any] {
        [
            .font: PlatformFont.systemFont(
                ofSize: NuiChatTypography.bodyPointSize(textScale)
            ),
            .foregroundColor: platformColor(NuiColors.text),
            .paragraphStyle: paragraph,
        ]
    }

    private static func headingFont(
        level: Int,
        textScale: CGFloat
    ) -> PlatformFont {
        let size = NuiChatTypography.headingPointSize(
            level,
            scale: textScale
        )
        let weight: PlatformFont.Weight = level <= 2 ? .bold : .semibold
        let base = PlatformFont.systemFont(ofSize: size, weight: weight)
        guard level <= 2 else { return base }
        #if os(macOS)
        if let descriptor = base.fontDescriptor.withDesign(.rounded) {
            return NSFont(descriptor: descriptor, size: size) ?? base
        }
        #else
        if let descriptor = base.fontDescriptor.withDesign(.rounded) {
            return UIFont(descriptor: descriptor, size: size)
        }
        #endif
        return base
    }

    private static func baseAttributes(
        _ style: CitationTextStyle,
        textScale: CGFloat
    ) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        switch style {
        case .body:
            paragraph.lineSpacing = 4
        case .heading:
            paragraph.lineSpacing = 0
        }
        return [
            .font: baseFont(style, textScale: textScale),
            .foregroundColor: platformColor(NuiColors.text),
            .paragraphStyle: paragraph,
        ]
    }

    private static func baseFont(
        _ style: CitationTextStyle,
        textScale: CGFloat
    ) -> PlatformFont {
        switch style {
        case .body:
            let size = NuiChatTypography.bodyPointSize(textScale)
            return PlatformFont.systemFont(ofSize: size)
        case .heading(let level):
            return headingFont(level: level, textScale: textScale)
        }
    }

    private static func append(
        nodes: some Sequence<Markup>,
        to result: NSMutableAttributedString,
        attributes: [NSAttributedString.Key: Any],
        detectsLinks: Bool = true
    ) {
        for node in nodes {
            if let text = node as? Markdown.Text {
                if detectsLinks {
                    appendLinkified(
                        text.string,
                        to: result,
                        attributes: attributes
                    )
                } else {
                    result.append(
                        NSAttributedString(
                            string: text.string,
                            attributes: attributes
                        )
                    )
                }
            } else if let emphasis = node as? Emphasis {
                var next = attributes
                if let font = attributes[.font] as? PlatformFont {
                    next[.font] = italicFont(from: font)
                }
                append(
                    nodes: emphasis.children,
                    to: result,
                    attributes: next,
                    detectsLinks: detectsLinks
                )
            } else if let strong = node as? Strong {
                var next = attributes
                if let font = attributes[.font] as? PlatformFont {
                    next[.font] = boldFont(from: font)
                }
                append(
                    nodes: strong.children,
                    to: result,
                    attributes: next,
                    detectsLinks: detectsLinks
                )
            } else if let strike = node as? Strikethrough {
                var next = attributes
                next[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                append(
                    nodes: strike.children,
                    to: result,
                    attributes: next,
                    detectsLinks: detectsLinks
                )
            } else if let code = node as? InlineCode {
                var next = attributes
                if let font = attributes[.font] as? PlatformFont {
                    next[.font] = monoFont(from: font)
                }
                next[.backgroundColor] = platformColor(NuiColors.surfaceMuted)
                result.append(
                    NSAttributedString(string: code.code, attributes: next)
                )
            } else if let link = node as? Markdown.Link {
                var next = attributes
                next[.foregroundColor] = platformColor(NuiColors.accentText)
                if let destination = link.destination, let url = URL(string: destination) {
                    next[.link] = url
                }
                append(
                    nodes: link.children,
                    to: result,
                    attributes: next,
                    detectsLinks: false
                )
            } else if let image = node as? Markdown.Image {
                append(
                    nodes: image.children,
                    to: result,
                    attributes: attributes,
                    detectsLinks: false
                )
            } else if node is SoftBreak {
                result.append(
                    NSAttributedString(string: " ", attributes: attributes)
                )
            } else if node is LineBreak {
                result.append(
                    NSAttributedString(string: "\n", attributes: attributes)
                )
            } else if let container = node as? any InlineContainer {
                append(
                    nodes: container.children,
                    to: result,
                    attributes: attributes,
                    detectsLinks: detectsLinks
                )
            }
        }
    }

    /// Bare URLs in prose stay tappable here too; paragraphs with citation
    /// markers use this text view instead of SwiftUI `Text`.
    private static func appendLinkified(
        _ text: String,
        to result: NSMutableAttributedString,
        attributes: [NSAttributedString.Key: Any]
    ) {
        let matches = InlineURLDetector.matches(in: text)
        guard !matches.isEmpty else {
            result.append(
                NSAttributedString(string: text, attributes: attributes)
            )
            return
        }

        let source = text as NSString
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                let plainRange = NSRange(
                    location: cursor,
                    length: match.range.location - cursor
                )
                result.append(
                    NSAttributedString(
                        string: source.substring(with: plainRange),
                        attributes: attributes
                    )
                )
            }
            var linkAttributes = attributes
            linkAttributes[.foregroundColor] = platformColor(NuiColors.accentText)
            linkAttributes[.link] = match.url
            result.append(
                NSAttributedString(
                    string: source.substring(with: match.range),
                    attributes: linkAttributes
                )
            )
            cursor = NSMaxRange(match.range)
        }
        if cursor < source.length {
            result.append(
                NSAttributedString(
                    string: source.substring(from: cursor),
                    attributes: attributes
                )
            )
        }
    }

    private static func addCitationBadges(to text: NSMutableAttributedString) {
        let source = text.string
        let fullRange = NSRange(location: 0, length: (source as NSString).length)
        let matches = CitationPattern.regex.matches(in: source, range: fullRange)
        for match in matches.reversed() {
            let numberRange = match.range(at: 1)
            guard let number = Int((source as NSString).substring(with: numberRange)),
                  number > 0
            else { continue }
            let markerRange = match.range
            if text.attribute(.link, at: markerRange.location, effectiveRange: nil) != nil {
                continue
            }
            if text.attribute(.backgroundColor, at: markerRange.location, effectiveRange: nil) != nil {
                continue
            }

            let image = CitationBadge.image(for: number)
            let attachment = NSTextAttachment()
            attachment.image = image
            attachment.bounds = CGRect(
                x: 0,
                y: -3,
                width: image.size.width,
                height: image.size.height
            )
            let replacement = NSMutableAttributedString(attachment: attachment)
            var attributes: [NSAttributedString.Key: Any] = [.nuiCitation: number]
            if let paragraph = text.attribute(
                .paragraphStyle,
                at: markerRange.location,
                effectiveRange: nil
            ) {
                attributes[.paragraphStyle] = paragraph
            }
            replacement.addAttributes(
                attributes,
                range: NSRange(location: 0, length: replacement.length)
            )
            text.replaceCharacters(in: markerRange, with: replacement)
        }
    }

    private static func italicFont(from font: PlatformFont) -> PlatformFont {
        #if os(macOS)
        return NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        #else
        let traits = font.fontDescriptor.symbolicTraits.union(.traitItalic)
        let descriptor = font.fontDescriptor.withSymbolicTraits(traits) ?? font.fontDescriptor
        return UIFont(descriptor: descriptor, size: font.pointSize)
        #endif
    }

    private static func boldFont(from font: PlatformFont) -> PlatformFont {
        #if os(macOS)
        return NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        #else
        let traits = font.fontDescriptor.symbolicTraits.union(.traitBold)
        let descriptor = font.fontDescriptor.withSymbolicTraits(traits) ?? font.fontDescriptor
        return UIFont(descriptor: descriptor, size: font.pointSize)
        #endif
    }

    private static func monoFont(from font: PlatformFont) -> PlatformFont {
        #if os(macOS)
        return NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular)
        #else
        return UIFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular)
        #endif
    }

    private static func platformColor(_ color: Color) -> PlatformColor {
        #if os(macOS)
        return NSColor(color)
        #else
        return UIColor(color)
        #endif
    }
}

private enum CitationPattern {
    static let regex = try! NSRegularExpression(pattern: #"\[(\d+)\]"#)
}

private enum CitationBadge {
    static func image(for number: Int) -> PlatformImage {
        let digits = String(number).count
        let circle: CGFloat = digits > 2 ? 20 : (digits > 1 ? 18 : 16)
        let size = CGSize(width: circle + 2, height: circle + 2)
        let fontSize: CGFloat = digits > 2 ? 8 : (digits > 1 ? 9 : 10)
        let circleRect = CGRect(x: 1, y: 1, width: circle, height: circle)
        let accent = PlatformColor(
            red: 0x43 / 255,
            green: 0xCD / 255,
            blue: 0xBC / 255,
            alpha: 1
        )
        #if os(macOS)
        return NSImage(size: size, flipped: false) { _ in
            accent.setFill()
            NSBezierPath(ovalIn: circleRect).fill()
            let text = "\(number)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .bold),
                .foregroundColor: NSColor.white,
            ]
            let textSize = text.size(withAttributes: attributes)
            text.draw(
                at: NSPoint(
                    x: circleRect.midX - textSize.width / 2,
                    y: circleRect.midY - textSize.height / 2
                ),
                withAttributes: attributes
            )
            return true
        }
        #else
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            accent.setFill()
            context.cgContext.fillEllipse(in: circleRect)
            let text = "\(number)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .bold),
                .foregroundColor: UIColor.white,
            ]
            let textSize = text.size(withAttributes: attributes)
            text.draw(
                at: CGPoint(
                    x: circleRect.midX - textSize.width / 2,
                    y: circleRect.midY - textSize.height / 2
                ),
                withAttributes: attributes
            )
        }
        #endif
    }
}

private extension NSAttributedString.Key {
    static let nuiCitation = NSAttributedString.Key("NuiCitationNumber")
}

// MARK: - Platform text view

#if os(macOS)

private struct CitationTextRepresentable: NSViewRepresentable {
    let attributed: NSAttributedString
    let citations: [Citation]
    let onOpenURL: (URL) -> Void
    let linkPreviews: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(
            citations: citations,
            onOpenURL: onOpenURL,
            linkPreviews: linkPreviews
        )
    }

    func makeNSView(context: Context) -> CitationNSTextView {
        let view = CitationNSTextView(frame: .zero)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.maximumNumberOfLines = 0
        view.linkTextAttributes = [
            .foregroundColor: NSColor(NuiColors.accentText),
            .underlineStyle: 0,
        ]
        view.delegate = context.coordinator
        view.onCitationClick = { [weak coordinator = context.coordinator] number in
            coordinator?.open(number: number)
        }
        view.onCitationHover = {
            [weak coordinator = context.coordinator, weak view] number, rect in
            guard let view else { return }
            coordinator?.hover(number: number, rect: rect, in: view)
        }
        view.onLinkHover = {
            [weak coordinator = context.coordinator, weak view] url, rect in
            guard let view else { return }
            coordinator?.hoverLink(url: url, rect: rect, in: view)
        }
        view.textStorage?.setAttributedString(attributed)
        return view
    }

    func updateNSView(_ view: CitationNSTextView, context: Context) {
        context.coordinator.citations = citations
        context.coordinator.onOpenURL = onOpenURL
        context.coordinator.linkPreviews = linkPreviews
        // Keep the marker in both the streaming and final strings. Comparing
        // the string rather than attachment identity keeps a late `.sources`
        // update from resetting the text layout. A live selection inside the
        // unchanged prefix survives streaming appends.
        if view.textStorage?.string != attributed.string {
            let selection = view.selectedRange()
            view.textStorage?.setAttributedString(attributed)
            if selection.length > 0, NSMaxRange(selection) <= attributed.length {
                view.setSelectedRange(selection)
            }
        }
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView view: CitationNSTextView,
        context: Context
    ) -> CGSize? {
        guard let width = proposal.width,
              let container = view.textContainer,
              let layout = view.layoutManager
        else { return nil }
        container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let height = layout.usedRect(for: container).height
        return CGSize(width: width, height: ceil(height + 1))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, NSPopoverDelegate {
        var citations: [Citation]
        var onOpenURL: (URL) -> Void
        var linkPreviews: Bool
        private var citationPopover: NSPopover?
        private var linkPopover: NSPopover?
        private var hoveredNumber: Int?
        private var hoveredLink: URL?
        private var linkHoverTask: Task<Void, Never>?

        init(
            citations: [Citation],
            onOpenURL: @escaping (URL) -> Void,
            linkPreviews: Bool
        ) {
            self.citations = citations
            self.onOpenURL = onOpenURL
            self.linkPreviews = linkPreviews
        }

        func open(number: Int) {
            guard citations.indices.contains(number - 1),
                  let url = URL(string: citations[number - 1].url)
            else { return }
            closeAllPopovers()
            onOpenURL(url)
        }

        func hover(number: Int?, rect: NSRect, in view: NSView) {
            guard hoveredNumber != number else { return }
            hoveredNumber = number
            closeLinkPopover()
            closeCitationPopover()
            guard let number,
                  citations.indices.contains(number - 1)
            else { return }

            let popover = NSPopover()
            popover.behavior = .semitransient
            popover.delegate = self
            let host = NSHostingController(
                rootView: CitationHoverCard(
                    citation: citations[number - 1],
                    number: number
                )
            )
            host.sizingOptions = [.preferredContentSize]
            popover.contentViewController = host
            popover.show(relativeTo: rect, of: view, preferredEdge: .maxY)
            self.citationPopover = popover
        }

        func hoverLink(url: URL?, rect: NSRect, in view: NSView) {
            guard linkPreviews else { return }
            guard hoveredLink != url else { return }
            hoveredLink = url
            linkHoverTask?.cancel()
            linkHoverTask = nil
            closeLinkPopover()
            guard let url else { return }
            closeCitationPopover()

            linkHoverTask = Task { @MainActor [weak self, weak view] in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled,
                      let self,
                      let view,
                      self.hoveredLink == url
                else { return }
                self.showLinkPopover(url: url, rect: rect, in: view)
            }
        }

        private func showLinkPopover(url: URL, rect: NSRect, in view: NSView) {
            let popover = NSPopover()
            popover.behavior = .semitransient
            popover.delegate = self
            let host = NSHostingController(rootView: LinkHoverCard(url: url))
            host.sizingOptions = [.preferredContentSize]
            popover.contentViewController = host
            popover.show(relativeTo: rect, of: view, preferredEdge: .maxY)
            linkPopover = popover
        }

        func closeAllPopovers() {
            closeCitationPopover()
            closeLinkPopover()
        }

        private func closeCitationPopover() {
            citationPopover?.performClose(nil)
            citationPopover = nil
        }

        private func closeLinkPopover() {
            linkPopover?.performClose(nil)
            linkPopover = nil
        }

        func popoverDidClose(_ notification: Notification) {
            let closed = notification.object as? NSPopover
            if closed === citationPopover {
                citationPopover = nil
                hoveredNumber = nil
            }
            if closed === linkPopover {
                linkPopover = nil
            }
        }

        func textView(
            _ textView: NSTextView,
            clickedOnLink link: Any,
            at charIndex: Int
        ) -> Bool {
            if let url = link as? URL {
                hoveredLink = nil
                closeAllPopovers()
                onOpenURL(url)
                return true
            }
            if let string = link as? String, let url = URL(string: string) {
                hoveredLink = nil
                closeAllPopovers()
                onOpenURL(url)
                return true
            }
            return false
        }
    }
}

private final class CitationNSTextView: NSTextView {
    var onCitationClick: ((Int) -> Void)?
    var onCitationHover: ((Int?, NSRect) -> Void)?
    var onLinkHover: ((URL?, NSRect) -> Void)?
    private var citationTracking: NSTrackingArea?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let citationTracking {
            removeTrackingArea(citationTracking)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [
                .mouseMoved,
                .mouseEnteredAndExited,
                .activeInKeyWindow,
                .inVisibleRect,
            ],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        citationTracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        if let hit = linkHit(at: event) {
            NSCursor.pointingHand.set()
            onCitationHover?(nil, .zero)
            onLinkHover?(hit.url, hit.rect)
        } else if let hit = citationHit(at: event) {
            NSCursor.pointingHand.set()
            onLinkHover?(nil, .zero)
            onCitationHover?(hit.number, hit.rect)
        } else {
            NSCursor.iBeam.set()
            onLinkHover?(nil, .zero)
            onCitationHover?(nil, .zero)
        }
        super.mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
        onLinkHover?(nil, .zero)
        onCitationHover?(nil, .zero)
        super.mouseExited(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        if let hit = citationHit(at: event) {
            onCitationClick?(hit.number)
            return
        }
        onCitationHover?(nil, .zero)
        onLinkHover?(nil, .zero)
        super.mouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        onCitationHover?(nil, .zero)
        onLinkHover?(nil, .zero)
        super.scrollWheel(with: event)
    }

    private func linkHit(at event: NSEvent) -> (url: URL, rect: NSRect)? {
        guard let layout = layoutManager,
              let container = textContainer,
              let storage = textStorage
        else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        let origin = textContainerOrigin
        let containerPoint = NSPoint(
            x: point.x - origin.x,
            y: point.y - origin.y
        )
        let glyphIndex = layout.glyphIndex(for: containerPoint, in: container)
        let charIndex = layout.characterIndexForGlyph(at: glyphIndex)
        guard charIndex < storage.length else { return nil }

        let value = storage.attribute(.link, at: charIndex, effectiveRange: nil)
        guard let url = normalizedURL(value) else { return nil }
        let range = NSRange(location: charIndex, length: 1)
        let glyphRect = layout.boundingRect(forGlyphRange: range, in: container)
        guard glyphRect.insetBy(dx: -2, dy: -2).contains(containerPoint) else {
            return nil
        }

        return (
            url,
            glyphRect.offsetBy(dx: origin.x, dy: origin.y)
        )
    }

    private func normalizedURL(_ value: Any?) -> URL? {
        if let url = value as? URL { return url }
        if let string = value as? String { return URL(string: string) }
        return nil
    }

    private func citationHit(at event: NSEvent) -> (number: Int, rect: NSRect)? {
        guard let layout = layoutManager,
              let container = textContainer,
              let storage = textStorage
        else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        let origin = textContainerOrigin
        let containerPoint = NSPoint(
            x: point.x - origin.x,
            y: point.y - origin.y
        )
        let glyphIndex = layout.glyphIndex(for: containerPoint, in: container)
        let charIndex = layout.characterIndexForGlyph(at: glyphIndex)
        guard charIndex < storage.length else { return nil }

        let range = NSRange(location: charIndex, length: 1)
        let glyphRect = layout.boundingRect(forGlyphRange: range, in: container)
        guard glyphRect.insetBy(dx: -2, dy: -2).contains(containerPoint),
              let number = storage.attribute(
                .nuiCitation,
                at: charIndex,
                effectiveRange: nil
              ) as? Int
        else { return nil }

        return (
            number,
            glyphRect.offsetBy(dx: origin.x, dy: origin.y)
        )
    }
}

private struct CitationHoverCard: View {
    let citation: Citation
    let number: Int

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            favicon
            VStack(alignment: .leading, spacing: 4) {
                SwiftUI.Text(citation.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NuiColors.text)
                    .lineLimit(3)
                HStack(spacing: 5) {
                    SwiftUI.Text(citation.domain)
                    SwiftUI.Text("·")
                    SwiftUI.Text("Source \(number)")
                }
                .font(.system(size: 11))
                .foregroundStyle(NuiColors.textMuted)
                SwiftUI.Text(citation.url)
                    .font(.system(size: 10))
                    .foregroundStyle(NuiColors.textFaint)
                    .lineLimit(1)
                SwiftUI.Text("Click to open")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(NuiColors.accentText)
                    .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: 320, alignment: .leading)
        .background(NuiColors.surface)
    }

    private var favicon: some View {
        AsyncImage(url: citation.faviconURL) { phase in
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
        .frame(width: 20, height: 20)
        .clipShape(Circle())
        .overlay {
            Circle().stroke(NuiColors.border, lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

#else

private struct CitationTextRepresentable: UIViewRepresentable {
    let attributed: NSAttributedString
    let citations: [Citation]
    let onOpenURL: (URL) -> Void
    let linkPreviews: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(citations: citations, onOpenURL: onOpenURL)
    }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.textContainer.widthTracksTextView = true
        view.textContainer.maximumNumberOfLines = 0
        view.linkTextAttributes = [
            .foregroundColor: UIColor(NuiColors.accentText),
        ]
        view.delegate = context.coordinator
        view.accessibilityIdentifier = "chat.citationText"
        view.attributedText = attributed
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.citations = citations
        context.coordinator.onOpenURL = onOpenURL
        // Keep the streaming layout when only source metadata changes. A live
        // selection inside the unchanged prefix survives streaming appends.
        if view.attributedText?.string != attributed.string {
            let selection = view.selectedRange
            view.attributedText = attributed
            if selection.length > 0,
               NSMaxRange(selection) <= (attributed.string as NSString).length {
                view.selectedRange = selection
            }
        }
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView view: UITextView,
        context: Context
    ) -> CGSize? {
        guard let width = proposal.width else { return nil }
        let size = view.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)
        )
        return CGSize(width: width, height: ceil(size.height))
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var citations: [Citation]
        var onOpenURL: (URL) -> Void

        init(citations: [Citation], onOpenURL: @escaping (URL) -> Void) {
            self.citations = citations
            self.onOpenURL = onOpenURL
        }

        func open(number: Int) {
            guard citations.indices.contains(number - 1),
                  let url = URL(string: citations[number - 1].url)
            else { return }
            onOpenURL(url)
        }

        func textView(
            _ textView: UITextView,
            shouldInteractWith URL: URL,
            in characterRange: NSRange,
            interaction: UITextItemInteraction
        ) -> Bool {
            onOpenURL(URL)
            return false
        }

        func textView(
            _ textView: UITextView,
            shouldInteractWith textAttachment: NSTextAttachment,
            in characterRange: NSRange,
            interaction: UITextItemInteraction
        ) -> Bool {
            guard let number = textView.textStorage.attribute(
                .nuiCitation,
                at: characterRange.location,
                effectiveRange: nil
            ) as? Int
            else { return false }
            open(number: number)
            return false
        }
    }
}

#endif
