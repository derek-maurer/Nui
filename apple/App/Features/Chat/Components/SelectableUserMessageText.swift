#if os(iOS)
import SwiftUI
import UIKit

/// Native range selection laid over a sent user bubble after choosing Select
/// from its long-press menu. The bubble's SwiftUI `Text` still owns the layout,
/// so starting selection never changes the row's height; the text view selects
/// the whole message and presents the system edit menu (Copy, Look Up,
/// Translate, Share) until the reader taps elsewhere.
struct SelectableUserMessageText: UIViewRepresentable {
    let text: String
    let font: UIFont
    let textColor: UIColor
    let onEndSelection: () -> Void

    func makeUIView(context: Context) -> SelectableUserMessageTextView {
        let view = SelectableUserMessageTextView()
        view.onEndSelection = onEndSelection
        view.configure(text: text, font: font, textColor: textColor)
        return view
    }

    func updateUIView(_ view: SelectableUserMessageTextView, context: Context) {
        view.onEndSelection = onEndSelection
        view.configure(text: text, font: font, textColor: textColor)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: SelectableUserMessageTextView,
        context: Context
    ) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else {
            return nil
        }
        if let height = proposal.height, height.isFinite {
            return CGSize(width: width, height: height)
        }
        let measured = uiView.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)
        )
        return CGSize(width: width, height: ceil(measured.height))
    }
}

final class SelectableUserMessageTextView: UITextView,
    UITextViewDelegate,
    UIGestureRecognizerDelegate {
    var onEndSelection: () -> Void = {}

    private var configuredText: String?
    private var configuredFont: UIFont?
    private var configuredColor: UIColor?
    private var hasActivated = false
    private var isActivatingSelection = false
    private var hasAdjustedSelection = false
    private var isEndingSelection = false
    private var activatedAt: CFTimeInterval = 0
    private weak var outsideTapRecognizer: UITapGestureRecognizer?

    init() {
        super.init(frame: .zero, textContainer: nil)
        isEditable = false
        isSelectable = true
        isScrollEnabled = false
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        backgroundColor = .clear
        clipsToBounds = false
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        textContainer.widthTracksTextView = true
        textContainer.heightTracksTextView = false
        contentInset = .zero
        delegate = self
        accessibilityIdentifier = "chat.userMessage.selection"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        tearDownWindowRecognizers()
    }

    func configure(text: String, font: UIFont, textColor: UIColor) {
        guard configuredText != text
            || configuredFont != font
            || configuredColor != textColor
        else { return }
        let previousRange = selectedRange
        configuredText = text
        configuredFont = font
        configuredColor = textColor

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 0
        isActivatingSelection = true
        attributedText = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .paragraphStyle: paragraph,
                .foregroundColor: textColor
            ]
        )
        let length = (text as NSString).length
        if hasActivated, previousRange.length > 0,
           previousRange.location + previousRange.length <= length {
            selectedRange = previousRange
        }
        isActivatingSelection = false
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        textContainer.size = CGSize(
            width: bounds.width,
            height: .greatestFiniteMagnitude
        )
        if window != nil, !hasActivated {
            activateSelection()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            installOutsideTapRecognizer()
            if bounds.width > 0, !hasActivated {
                activateSelection()
            }
        } else {
            tearDownWindowRecognizers()
            if hasActivated, !isEndingSelection {
                endSelection()
            }
        }
    }

    override var canBecomeFirstResponder: Bool {
        true
    }

    private func activateSelection() {
        guard !hasActivated, !isEndingSelection, window != nil else { return }
        hasActivated = true
        activatedAt = CACurrentMediaTime()
        // Let the hosted view finish entering the hierarchy before asking for
        // responder status; otherwise UIKit drops the selection.
        DispatchQueue.main.async { [weak self] in
            self?.applyFullSelection(presentMenu: false)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { [weak self] in
            guard let self, !self.isEndingSelection, self.window != nil,
                  !self.hasAdjustedSelection
            else { return }
            self.applyFullSelection(presentMenu: true)
        }
    }

    private func applyFullSelection(presentMenu: Bool) {
        guard !isEndingSelection, window != nil else { return }
        let length = ((text ?? "") as NSString).length
        guard length > 0 else { return }
        isActivatingSelection = true
        if !isFirstResponder {
            _ = becomeFirstResponder()
        }
        if presentMenu {
            selectedRange = NSRange(location: 0, length: 0)
            selectAll(self)
        }
        selectedRange = NSRange(location: 0, length: length)
        accessibilityLabel = text
        accessibilityValue = text
        isActivatingSelection = false
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !isActivatingSelection, !isEndingSelection else { return }
        let length = ((textView.text ?? "") as NSString).length
        let fullRange = NSRange(location: 0, length: length)
        if textView.selectedRange.length == 0 {
            if CACurrentMediaTime() - activatedAt < 0.45, !hasAdjustedSelection {
                isActivatingSelection = true
                textView.selectedRange = fullRange
                isActivatingSelection = false
            } else {
                endSelection()
            }
        } else if textView.selectedRange != fullRange {
            hasAdjustedSelection = true
        }
    }

    private func endSelection() {
        guard !isEndingSelection else { return }
        isEndingSelection = true
        tearDownWindowRecognizers()
        if isFirstResponder {
            _ = resignFirstResponder()
        }
        onEndSelection()
    }

    private func installOutsideTapRecognizer() {
        guard outsideTapRecognizer == nil, let window else { return }
        let recognizer = UITapGestureRecognizer(
            target: self,
            action: #selector(outsideTapped)
        )
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = self
        window.addGestureRecognizer(recognizer)
        outsideTapRecognizer = recognizer
    }

    private func tearDownWindowRecognizers() {
        if let recognizer = outsideTapRecognizer {
            recognizer.view?.removeGestureRecognizer(recognizer)
            outsideTapRecognizer = nil
        }
    }

    @objc private func outsideTapped() {
        endSelection()
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldReceive touch: UITouch
    ) -> Bool {
        guard let touched = touch.view else { return true }
        return !touched.isDescendant(of: self)
    }
}
#endif
