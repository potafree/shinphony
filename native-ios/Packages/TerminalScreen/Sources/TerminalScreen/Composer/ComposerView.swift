#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

/// The composer editor bar: one Messages-style row laid out as the bottom
/// row of the terminal page so it sits directly above the keyboard (the
/// page's keyboard layout guide owns the dock). The multiline editor grows
/// from one line to five, then scrolls; Send trails bottom-aligned to the
/// field as a compact button, and a small chevron hides the keyboard. Long-
/// pressing Send offers "Send with Return", which toggles whether a tap on
/// Send appends Return. Nothing is written to the session while typing:
/// text changes only update the local draft, and an unfinished IME
/// candidate (marked text) cannot be sent. Smart quotes, dashes and
/// insert-delete are off and the editor inserts literal text, because
/// drafts hold commands and code.
@MainActor
public final class ComposerView: UIView, UITextViewDelegate, UIContextMenuInteractionDelegate {
    public let componentTheme: ShinTheme
    /// #906: the prompt keyboard memory (`.agentPrompt`), apart from the terminal's.
    public let textView: UITextView = ShinContextTextView(inputContext: .agentPrompt)
    public let placeholderLabel = UILabel()
    public let sendButton = UIButton(type: .system)
    public let errorLabel = UILabel()
    public let dismissButton = UIButton(type: .system)
    /// The composer's own attach entry (TF237 PR-B): the key bar is hidden
    /// while composing, so the terminal attach button is not enough.
    public let attachButton = UIButton(type: .system)
    /// The horizontally scrolling staged-attachment tray, shown only when it
    /// holds chips.
    public let attachmentTrayScrollView = UIScrollView()
    public let attachmentTrayStack = UIStackView()

    /// Runs when Send is pressed; the page owns the session send.
    public var onSendRequested: (() -> Void)?
    /// Every local text change (including unfinished candidates).
    public var onTextChanged: ((String) -> Void)?
    /// Runs when the attach button is tapped; the host runs the picker + upload.
    public var onAttachRequested: (() -> Void)? {
        didSet { attachButton.isHidden = onAttachRequested == nil }
    }
    /// A staged chip's body was tapped: open the local preview.
    public var onPreviewAttachment: ((ComposerStagedAttachment) -> Void)?
    /// A staged chip's × was tapped: cancel/remove that attachment.
    public var onRemoveAttachment: ((String) -> Void)?

    /// The tray is one row tall; the editor gives up this much of its maximum
    /// height while the tray is visible so AX3 + keyboard still fit.
    static let attachmentTrayHeight: CGFloat = 56

    private let mainStack = UIStackView()
    private let outerStack = UIStackView()
    private var textHeightConstraint: NSLayoutConstraint?
    private var textMaximumConstraint: NSLayoutConstraint?
    private var sizeCategory: UIContentSizeCategory?

    /// Five lines of the editor font plus its vertical insets; three at accessibility sizes, where D1 body is up to
    /// 53pt and five lines left no room for the page header on a phone (the editor scrolls instead).
    private var maximumEditorHeight: CGFloat {
        let category = sizeCategory ?? traitCollection.preferredContentSizeCategory
        let lines: CGFloat = category.isAccessibilityCategory ? 3 : 5
        let full = (textView.font?.lineHeight ?? 20) * lines
            + textView.textContainerInset.top + textView.textContainerInset.bottom
        // The tray takes a row above the editor; at non-accessibility sizes let
        // the editor give up that row instead of squeezing the terminal off a
        // short screen. At accessibility sizes the editor is already capped at
        // three lines, and shrinking it further would clip the text.
        guard !attachmentTrayScrollView.isHidden, !category.isAccessibilityCategory else { return full }
        return max(minimumEditorHeight, full - Self.attachmentTrayHeight)
    }

    private var minimumEditorHeight: CGFloat {
        (textView.font?.lineHeight ?? 20)
            + textView.textContainerInset.top + textView.textContainerInset.bottom
    }

    public var text: String {
        get { textView.text ?? "" }
        set { setText(newValue) }
    }

    /// Whether the IME has an unfinished candidate.
    public var hasMarkedText: Bool { textView.markedTextRange != nil }

    /// Whether tapping Send appends Return. Toggled from Send's context menu.
    public var appendReturn = false

    public init(theme: ShinTheme) {
        componentTheme = theme
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = theme.frame.uiColor
        accessibilityIdentifier = "terminal-composer"

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.accessibilityIdentifier = "terminal.composer.text"
        textView.accessibilityLabel = L10n.Terminal.compose
        textView.font = ShinTypography.font(for: .body)
        textView.textColor = theme.text.uiColor
        textView.backgroundColor = theme.canvas.uiColor
        textView.layer.cornerRadius = CGFloat(ShinRadius.control)
        textView.layer.borderWidth = 1
        textView.layer.borderColor = theme.textSecondary.withAlpha(0.35).uiColor.cgColor
        textView.textContainerInset = UIEdgeInsets(
            top: CGFloat(ShinSpacing.sm), left: CGFloat(ShinSpacing.sm),
            bottom: CGFloat(ShinSpacing.sm), right: CGFloat(ShinSpacing.sm))
        textView.keyboardType = .default
        textView.returnKeyType = .default
        textView.autocorrectionType = .no
        textView.spellCheckingType = .no
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.smartInsertDeleteType = .no
        textView.delegate = self
        textView.isScrollEnabled = true

        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.text = L10n.Terminal.composerPlaceholder
        placeholderLabel.font = ShinTypography.font(for: .body)
        placeholderLabel.textColor = theme.textSecondary.uiColor
        placeholderLabel.isUserInteractionEnabled = false
        // Wraps at large text sizes instead of being cut; the empty editor grows to hold it.
        placeholderLabel.numberOfLines = 0

        var sendConfig = UIButton.Configuration.plain()
        sendConfig.title = L10n.Common.send
        sendConfig.baseForegroundColor = theme.accent.uiColor
        sendConfig.contentInsets = NSDirectionalEdgeInsets(
            top: CGFloat(ShinSpacing.xs), leading: CGFloat(ShinSpacing.sm),
            bottom: CGFloat(ShinSpacing.xs), trailing: CGFloat(ShinSpacing.sm))
        sendButton.configuration = sendConfig
        sendButton.tintColor = theme.accent.uiColor
        sendButton.accessibilityIdentifier = "terminal.composer.send"
        sendButton.accessibilityLabel = L10n.Common.send
        sendButton.translatesAutoresizingMaskIntoConstraints = false
        sendButton.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        sendButton.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        sendButton.addAction(UIAction { [weak self] _ in self?.onSendRequested?() }, for: .touchUpInside)
        sendButton.addInteraction(UIContextMenuInteraction(delegate: self))
        sendButton.setContentHuggingPriority(.required, for: .horizontal)
        sendButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        var dismissConfig = UIButton.Configuration.plain()
        dismissConfig.image = UIImage(systemName: "chevron.down")
        dismissConfig.baseForegroundColor = theme.textSecondary.uiColor
        dismissButton.configuration = dismissConfig
        dismissButton.tintColor = theme.textSecondary.uiColor
        dismissButton.accessibilityIdentifier = "terminal.composer.dismiss"
        dismissButton.accessibilityLabel = L10n.Terminal.hideKeyboard
        dismissButton.translatesAutoresizingMaskIntoConstraints = false
        dismissButton.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        dismissButton.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        dismissButton.setContentHuggingPriority(.required, for: .horizontal)

        var attachConfig = UIButton.Configuration.plain()
        attachConfig.image = UIImage(systemName: "paperclip")
        attachConfig.baseForegroundColor = theme.accent.uiColor
        attachButton.configuration = attachConfig
        attachButton.tintColor = theme.accent.uiColor
        attachButton.accessibilityIdentifier = "composer.attach"
        attachButton.accessibilityLabel = L10n.Terminal.composerAttach
        attachButton.translatesAutoresizingMaskIntoConstraints = false
        attachButton.isHidden = true
        attachButton.addAction(UIAction { [weak self] _ in self?.onAttachRequested?() }, for: .touchUpInside)
        attachButton.setContentHuggingPriority(.required, for: .horizontal)
        attachButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        attachmentTrayStack.axis = .horizontal
        attachmentTrayStack.alignment = .center
        attachmentTrayStack.spacing = CGFloat(ShinSpacing.sm)
        attachmentTrayStack.translatesAutoresizingMaskIntoConstraints = false
        attachmentTrayScrollView.translatesAutoresizingMaskIntoConstraints = false
        attachmentTrayScrollView.showsHorizontalScrollIndicator = false
        attachmentTrayScrollView.alwaysBounceHorizontal = false
        attachmentTrayScrollView.delaysContentTouches = false
        attachmentTrayScrollView.isHidden = true
        attachmentTrayScrollView.addSubview(attachmentTrayStack)
        let trayHeight = attachmentTrayScrollView.heightAnchor.constraint(
            equalToConstant: Self.attachmentTrayHeight)
        trayHeight.priority = UILayoutPriority(999)
        trayHeight.isActive = true
        NSLayoutConstraint.activate([
            attachmentTrayStack.leadingAnchor.constraint(
                equalTo: attachmentTrayScrollView.contentLayoutGuide.leadingAnchor),
            attachmentTrayStack.trailingAnchor.constraint(
                equalTo: attachmentTrayScrollView.contentLayoutGuide.trailingAnchor),
            attachmentTrayStack.topAnchor.constraint(
                equalTo: attachmentTrayScrollView.contentLayoutGuide.topAnchor),
            attachmentTrayStack.bottomAnchor.constraint(
                equalTo: attachmentTrayScrollView.contentLayoutGuide.bottomAnchor),
            attachmentTrayStack.heightAnchor.constraint(
                equalTo: attachmentTrayScrollView.frameLayoutGuide.heightAnchor)
        ])

        mainStack.axis = .horizontal
        mainStack.spacing = CGFloat(ShinSpacing.sm)
        mainStack.alignment = .bottom
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.addArrangedSubview(attachButton)
        mainStack.addArrangedSubview(textView)
        mainStack.addArrangedSubview(dismissButton)
        mainStack.addArrangedSubview(sendButton)
        textView.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        errorLabel.font = ShinTypography.font(for: .caption)
        errorLabel.textColor = theme.error.uiColor
        errorLabel.numberOfLines = 0
        errorLabel.isHidden = true
        errorLabel.accessibilityIdentifier = "terminal.composer.error"

        outerStack.axis = .vertical
        outerStack.spacing = CGFloat(ShinSpacing.xs)
        outerStack.translatesAutoresizingMaskIntoConstraints = false
        outerStack.addArrangedSubview(attachmentTrayScrollView)
        outerStack.addArrangedSubview(mainStack)
        outerStack.addArrangedSubview(errorLabel)
        addSubview(outerStack)
        // Above the editor: the editor's background is opaque, so a placeholder below it was never seen (F1, #751).
        addSubview(placeholderLabel)

        let hairline = UIView()
        hairline.translatesAutoresizingMaskIntoConstraints = false
        hairline.backgroundColor = theme.textSecondary.withAlpha(0.25).uiColor
        hairline.accessibilityElementsHidden = true
        addSubview(hairline)

        textHeightConstraint = textView.heightAnchor.constraint(greaterThanOrEqualToConstant: minimumEditorHeight)
        textHeightConstraint?.isActive = true
        NSLayoutConstraint.activate([
            hairline.topAnchor.constraint(equalTo: topAnchor),
            hairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            outerStack.topAnchor.constraint(equalTo: topAnchor, constant: CGFloat(ShinSpacing.sm)),
            outerStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(ShinSpacing.md)),
            outerStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -CGFloat(ShinSpacing.md)),
            outerStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
            attachButton.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            attachButton.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            sendButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
            sendButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            dismissButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
            dismissButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 32),
        ])
        textMaximumConstraint = textView.heightAnchor.constraint(lessThanOrEqualToConstant: maximumEditorHeight)
        textMaximumConstraint?.isActive = true
        NSLayoutConstraint.activate([
            placeholderLabel.topAnchor.constraint(equalTo: textView.topAnchor, constant: textView.textContainerInset.top),
            placeholderLabel.leadingAnchor.constraint(
                equalTo: textView.leadingAnchor, constant: textView.textContainerInset.left + textView.textContainer.lineFragmentPadding),
            // Never drawn outside the editor, even where the editor's height limit is smaller than the text.
            placeholderLabel.bottomAnchor.constraint(
                lessThanOrEqualTo: textView.bottomAnchor, constant: -textView.textContainerInset.bottom),
            // The label spans the editor's text width, so where it wraps does not depend on an earlier layout pass.
            placeholderLabel.trailingAnchor.constraint(
                equalTo: textView.trailingAnchor,
                constant: -textView.textContainerInset.right - textView.textContainer.lineFragmentPadding),
        ])
        updatePlaceholder()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public func setContentSizeCategory(_ category: UIContentSizeCategory) {
        sizeCategory = category
        textView.font = ShinTypography.font(for: .body, category: category)
        placeholderLabel.font = ShinTypography.font(for: .body, category: category)
        updateEditorHeight()
    }

    /// Re-reads the placeholder, Send and the button labels after an in-app language switch; the draft and
    /// staged attachments stay.
    public func applyLanguage() {
        textView.accessibilityLabel = L10n.Terminal.compose
        placeholderLabel.text = L10n.Terminal.composerPlaceholder
        if var configuration = sendButton.configuration {
            configuration.title = L10n.Common.send
            sendButton.configuration = configuration
        }
        sendButton.accessibilityLabel = L10n.Common.send
        dismissButton.accessibilityLabel = L10n.Terminal.hideKeyboard
        attachButton.accessibilityLabel = L10n.Terminal.composerAttach
        updateEditorHeight()
    }

    public func setText(_ newText: String) {
        textView.text = newText
        updatePlaceholder()
        updateEditorHeight()
    }

    /// Rebuilds the staged tray from the model. A chip taps back through
    /// `onPreviewAttachment` / `onRemoveAttachment`, read live so the host can
    /// wire them after the tray is populated.
    public func applyStagedAttachments(_ attachments: [ComposerStagedAttachment]) {
        for view in attachmentTrayStack.arrangedSubviews {
            attachmentTrayStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for attachment in attachments {
            let chip = ComposerAttachmentChipView(theme: componentTheme, attachment: attachment)
            chip.onPreview = { [weak self] in self?.onPreviewAttachment?(attachment) }
            chip.onRemove = { [weak self] in self?.onRemoveAttachment?(attachment.id) }
            attachmentTrayStack.addArrangedSubview(chip)
        }
        attachmentTrayScrollView.isHidden = attachments.isEmpty
        updateEditorHeight()
        setNeedsLayout()
    }

    public func clearError() {
        errorLabel.text = nil
        errorLabel.isHidden = true
    }

    public func showError(_ message: String) {
        errorLabel.text = message
        errorLabel.isHidden = false
    }

    @discardableResult
    public func focusEditor() -> Bool {
        textView.becomeFirstResponder()
    }

    public func resignEditor() {
        textView.resignFirstResponder()
    }

    private func updatePlaceholder() {
        placeholderLabel.isHidden = !(textView.text ?? "").isEmpty
    }

    private func updateEditorHeight() {
        let fitting = textView.sizeThatFits(
            CGSize(width: max(textView.bounds.width, 48), height: .greatestFiniteMagnitude))
        var wanted = max(fitting.height, minimumEditorHeight)
        if !placeholderLabel.isHidden {
            let inset = textView.textContainerInset
            let width = textView.bounds.width - inset.left - inset.right - 2 * textView.textContainer.lineFragmentPadding
            if width > 0 {
                let placeholder = placeholderLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
                wanted = max(wanted, ceil(placeholder.height) + inset.top + inset.bottom)
            }
        }
        let height = min(wanted, maximumEditorHeight)
        textMaximumConstraint?.constant = maximumEditorHeight
        textHeightConstraint?.constant = height
        textView.isScrollEnabled = fitting.height > maximumEditorHeight + 0.5
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        updateEditorHeight()
    }

    public func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let send = UIAction(title: L10n.Common.send, image: UIImage(systemName: "paperplane")) { [weak self] _ in
                self?.onSendRequested?()
            }
            let sendWithReturn = UIAction(
                title: L10n.Terminal.sendWithReturn, image: UIImage(systemName: "return.left"),
                state: (self?.appendReturn ?? false) ? .on : .off) { [weak self] _ in
                guard let self else { return }
                appendReturn.toggle()
            }
            return UIMenu(title: L10n.Common.send, children: [send, sendWithReturn])
        }
    }

    public func textViewDidChange(_ textView: UITextView) {
        updatePlaceholder()
        updateEditorHeight()
        clearError()
        onTextChanged?(textView.text ?? "")
    }

}
#endif
