import NuiCore
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Multiline composer field that turns pasted files and images into
/// attachments instead of inserting their names or ignoring the paste.
struct ComposerTextView: View {
    @Binding var text: String
    @Binding var isFocused: Bool
    let placeholder: String
    let fontSize: CGFloat
    var maxLines = 8
    let accessibilityIdentifier: String
    var onSubmit: (() -> Void)?
    let onPasteAttachments: ([ChatAttachment]) -> Void
    let onPasteError: (String) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder)
                    .font(.system(size: fontSize))
                    .foregroundStyle(NuiColors.textFaint)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            #if os(iOS)
            ComposerUITextView(
                text: $text,
                isFocused: $isFocused,
                fontSize: fontSize,
                maxLines: maxLines,
                accessibilityIdentifier: accessibilityIdentifier,
                accessibilityLabel: placeholder,
                onPasteAttachments: onPasteAttachments,
                onPasteError: onPasteError
            )
            #elseif os(macOS)
            ComposerNSTextView(
                text: $text,
                isFocused: $isFocused,
                fontSize: fontSize,
                maxLines: maxLines,
                accessibilityIdentifier: accessibilityIdentifier,
                accessibilityLabel: placeholder,
                onSubmit: onSubmit,
                onPasteAttachments: onPasteAttachments,
                onPasteError: onPasteError
            )
            #endif
        }
        // UIKit text views can leave stale glyphs or autocorrect/prediction
        // decorations outside their bounds while the keyboard animates away.
        .clipped()
    }
}

#if os(iOS)
private struct ComposerUITextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let fontSize: CGFloat
    let maxLines: Int
    let accessibilityIdentifier: String
    let accessibilityLabel: String
    let onPasteAttachments: ([ChatAttachment]) -> Void
    let onPasteError: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> ComposerUITextViewImpl {
        let view = ComposerUITextViewImpl()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.font = .systemFont(ofSize: fontSize)
        view.textColor = UIColor(NuiColors.text)
        view.tintColor = UIColor(NuiColors.accent)
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.textContainer.lineBreakMode = .byWordWrapping
        view.textContainer.widthTracksTextView = true
        view.contentInset = .zero
        view.scrollIndicatorInsets = .zero
        view.contentInsetAdjustmentBehavior = .never
        view.isScrollEnabled = true
        view.showsVerticalScrollIndicator = false
        view.alwaysBounceVertical = false
        view.isEditable = true
        view.isSelectable = true
        view.dataDetectorTypes = []
        view.text = text
        view.accessibilityIdentifier = accessibilityIdentifier
        view.accessibilityLabel = accessibilityLabel
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.onPasteAttachments = onPasteAttachments
        view.onPasteError = onPasteError
        view.wantsFocus = isFocused
        return view
    }

    func updateUIView(_ uiView: ComposerUITextViewImpl, context: Context) {
        context.coordinator.parent = self
        uiView.onPasteAttachments = onPasteAttachments
        uiView.onPasteError = onPasteError
        uiView.accessibilityIdentifier = accessibilityIdentifier
        uiView.accessibilityLabel = accessibilityLabel
        uiView.wantsFocus = isFocused

        if uiView.font?.pointSize != fontSize {
            uiView.font = .systemFont(ofSize: fontSize)
        }
        if uiView.text != text {
            let selection = uiView.selectedRange
            uiView.text = text
            let length = (text as NSString).length
            uiView.selectedRange = NSRange(
                location: min(selection.location, length),
                length: 0
            )
        }

        if isFocused {
            if !uiView.isFirstResponder {
                uiView.becomeFirstResponder()
            }
        } else if uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: ComposerUITextViewImpl,
        context: Context
    ) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else {
            return nil
        }
        let font = uiView.font ?? .systemFont(ofSize: fontSize)
        let currentText = uiView.text ?? ""
        var measured = currentText.isEmpty ? " " : currentText
        if measured.hasSuffix("\n") { measured += " " }
        let rect = (measured as NSString).boundingRect(
            with: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        let lineHeight = ceil(font.lineHeight)
        let height = min(
            lineHeight * CGFloat(maxLines),
            max(lineHeight, ceil(rect.height))
        )
        return CGSize(width: width, height: height)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerUITextView

        init(_ parent: ComposerUITextView) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            guard parent.text != textView.text else { return }
            parent.text = textView.text
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            if !parent.isFocused { parent.isFocused = true }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.isFocused { parent.isFocused = false }
        }
    }
}

private final class ComposerUITextViewImpl: UITextView {
    var onPasteAttachments: (([ChatAttachment]) -> Void)?
    var onPasteError: ((String) -> Void)?
    var wantsFocus = false

    override func canPerformAction(
        _ action: Selector,
        withSender sender: Any?
    ) -> Bool {
        if action == #selector(paste(_:)), ComposerPasteboard.hasAttachments() {
            return true
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        if ComposerPasteboard.hasAttachments() {
            let result = ComposerPasteboard.readAttachments()
            if !result.attachments.isEmpty {
                onPasteAttachments?(result.attachments)
            }
            if let error = result.error {
                onPasteError?(error)
            }
            if !result.attachments.isEmpty || result.error != nil {
                return
            }
        }
        super.paste(sender)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if wantsFocus, window != nil, !isFirstResponder {
            becomeFirstResponder()
        }
    }
}
#elseif os(macOS)
private struct ComposerNSTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let fontSize: CGFloat
    let maxLines: Int
    let accessibilityIdentifier: String
    let accessibilityLabel: String
    let onSubmit: (() -> Void)?
    let onPasteAttachments: ([ChatAttachment]) -> Void
    let onPasteError: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay

        let textView = ComposerNSTextViewImpl()
        textView.isRichText = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: fontSize)
        textView.textColor = NSColor(NuiColors.text)
        textView.insertionPointColor = NSColor(NuiColors.accent)
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        let font = textView.font ?? NSFont.systemFont(ofSize: fontSize)
        let initialHeight = ceil(font.ascender - font.descender + font.leading)
        textView.frame = NSRect(
            x: 0,
            y: 0,
            width: 1,
            height: initialHeight
        )
        textView.minSize = NSSize(width: 0, height: initialHeight)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(
            width: 0,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.delegate = context.coordinator
        textView.focusRingType = .none
        textView.allowsUndo = true
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.string = text
        textView.setAccessibilityIdentifier(accessibilityIdentifier)
        textView.setAccessibilityLabel(accessibilityLabel)
        textView.onSubmit = onSubmit
        textView.onPasteAttachments = onPasteAttachments
        textView.onPasteError = onPasteError
        textView.wantsFocus = isFocused
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = nsView.documentView as? ComposerNSTextViewImpl
        else { return }
        textView.onSubmit = onSubmit
        textView.onPasteAttachments = onPasteAttachments
        textView.onPasteError = onPasteError
        textView.wantsFocus = isFocused
        textView.setAccessibilityIdentifier(accessibilityIdentifier)
        textView.setAccessibilityLabel(accessibilityLabel)

        if textView.font?.pointSize != fontSize {
            textView.font = .systemFont(ofSize: fontSize)
        }
        if textView.string != text {
            let selection = textView.selectedRanges
            textView.string = text
            if let first = selection.first {
                let length = (text as NSString).length
                let location = min(first.rangeValue.location, length)
                textView.setSelectedRange(
                    NSRange(location: location, length: 0)
                )
            }
        }

        let font = textView.font ?? NSFont.systemFont(ofSize: fontSize)
        let width = nsView.contentSize.width
        let minimumHeight = max(
            nsView.contentSize.height,
            ceil(font.ascender - font.descender + font.leading)
        )
        var frame = textView.frame
        if width > 0, abs(frame.width - width) > 0.5 {
            frame.size.width = width
        }
        if frame.height < minimumHeight {
            frame.size.height = minimumHeight
        }
        if frame != textView.frame {
            textView.frame = frame
        }
        textView.minSize = NSSize(
            width: 0,
            height: minimumHeight
        )

        if isFocused {
            if nsView.window?.firstResponder !== textView {
                nsView.window?.makeFirstResponder(textView)
            }
        } else if nsView.window?.firstResponder === textView {
            nsView.window?.makeFirstResponder(nil)
        }
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: NSScrollView,
        context: Context
    ) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0,
              let textView = nsView.documentView as? ComposerNSTextViewImpl
        else { return nil }
        let font = textView.font ?? .systemFont(ofSize: fontSize)
        var measured = textView.string.isEmpty ? " " : textView.string
        if measured.hasSuffix("\n") { measured += " " }
        let rect = (measured as NSString).boundingRect(
            with: NSSize(width: width, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let height = min(
            lineHeight * CGFloat(maxLines),
            max(lineHeight, ceil(rect.height))
        )
        return CGSize(width: width, height: height)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerNSTextView

        init(_ parent: ComposerNSTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else {
                return
            }
            guard parent.text != textView.string else { return }
            parent.text = textView.string
        }

        func textDidBeginEditing(_ notification: Notification) {
            if !parent.isFocused { parent.isFocused = true }
        }

        func textDidEndEditing(_ notification: Notification) {
            if parent.isFocused { parent.isFocused = false }
        }

        func textView(
            _ textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            guard commandSelector == #selector(NSResponder.insertNewline(_:))
            else { return false }
            let modifiers = NSApp.currentEvent?.modifierFlags ?? []
            if modifiers.contains(.shift)
                || modifiers.contains(.command)
                || modifiers.contains(.option)
                || modifiers.contains(.control) {
                return false
            }
            parent.onSubmit?()
            return true
        }
    }
}

private final class ComposerNSTextViewImpl: NSTextView {
    var onSubmit: (() -> Void)?
    var onPasteAttachments: (([ChatAttachment]) -> Void)?
    var onPasteError: ((String) -> Void)?
    var wantsFocus = false

    /// Only text drags belong in the composer; file drags fall through to the
    /// composer's attachment drop target.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        [.string]
    }

    override func validateUserInterfaceItem(
        _ item: NSValidatedUserInterfaceItem
    ) -> Bool {
        if item.action == #selector(paste(_:)),
           ComposerPasteboard.hasAttachments() {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }

    override func paste(_ sender: Any?) {
        if ComposerPasteboard.hasAttachments() {
            let result = ComposerPasteboard.readAttachments()
            if !result.attachments.isEmpty {
                onPasteAttachments?(result.attachments)
            }
            if let error = result.error {
                onPasteError?(error)
            }
            if !result.attachments.isEmpty || result.error != nil {
                return
            }
        }
        super.paste(sender)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if wantsFocus, let window, window.firstResponder !== self {
            window.makeFirstResponder(self)
        }
    }
}
#endif
