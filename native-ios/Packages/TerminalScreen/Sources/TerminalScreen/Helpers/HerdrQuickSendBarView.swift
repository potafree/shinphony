#if canImport(UIKit)
import Sessions
import ShinDesign
import ShinL10n
import UIKit

/// Quick Send (#913 §4.2 B): one inline message field docked above the keyboard, taking the action bar's place while
/// the reader composes. A `blocked` refusal shows a prompt with `Open Terminal` (respond properly) and
/// `Send Anyway` (the same text with `force: true`).
@MainActor
public final class HerdrQuickSendBarView: UIView, UITextFieldDelegate {
    public let inputField: ShinTextField
    public let sendButton: ShinGlassButton
    public let cancelButton: ShinIconButton
    public let openTerminalButton: ShinGlassButton
    public let sendAnywayButton: ShinGlassButton
    public let blockedPrompt = UIStackView()
    public let blockedLabel = UILabel()

    /// Text to send (never empty, trimmed of nothing: sent as typed) and whether to override the blocked guard.
    public var onSubmit: ((String, Bool) -> Void)?
    public var onOpenTerminal: (() -> Void)?
    public var onCancel: (() -> Void)?

    public static var blockedMessage: String { L10n.Terminal.quickSendWaiting }

    private let theme: ShinTheme
    private let rootStack = UIStackView()
    private let row = UIStackView()
    private let promptButtons = UIStackView()
    private var category: UIContentSizeCategory = .large

    /// Re-reads the field label, placeholder and button titles after an in-app language switch.
    func applyLanguage() {
        inputField.setLabelText(L10n.Terminal.message, placeholder: L10n.Terminal.messageThisHelper)
        sendButton.setTitleText(L10n.Common.send)
        cancelButton.accessibilityLabel = L10n.Terminal.cancelMessage
        openTerminalButton.setTitleText(L10n.Terminal.openTerminal)
        sendAnywayButton.setTitleText(L10n.Terminal.sendAnyway)
    }

    init(theme: ShinTheme, glassEnvironment: ShinGlassEnvironment?) {
        self.theme = theme
        inputField = ShinTextField(theme: theme, label: L10n.Terminal.message, placeholder: L10n.Terminal.messageThisHelper,
                                   inputContext: .agentPrompt)
        sendButton = ShinGlassButton(theme: theme, title: L10n.Common.send, systemImage: "arrow.up", prominent: true,
                                     environment: glassEnvironment)
        cancelButton = ShinIconButton(theme: theme, systemImage: "xmark", label: L10n.Terminal.cancelMessage)
        openTerminalButton = ShinGlassButton(theme: theme, title: L10n.Terminal.openTerminal, systemImage: "arrow.up.forward.app",
                                             prominent: true, environment: glassEnvironment)
        sendAnywayButton = ShinGlassButton(theme: theme, title: L10n.Terminal.sendAnyway, systemImage: nil, prominent: false,
                                           environment: glassEnvironment)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "helpers-quick-send"
        isHidden = true

        inputField.textField.returnKeyType = .send
        inputField.textField.enablesReturnKeyAutomatically = true
        inputField.textField.autocorrectionType = .default
        // Commands and flags: `--force` must not become an em-dash, `"` must stay straight.
        inputField.textField.smartQuotesType = .no
        inputField.textField.smartDashesType = .no
        inputField.textField.smartInsertDeleteType = .no
        inputField.textField.delegate = self
        inputField.textField.accessibilityIdentifier = "helpers-quick-send-field"
        sendButton.accessibilityIdentifier = "helpers-quick-send-submit"
        cancelButton.accessibilityIdentifier = "helpers-quick-send-cancel"
        openTerminalButton.accessibilityIdentifier = "helpers-quick-send-open-terminal"
        sendAnywayButton.accessibilityIdentifier = "helpers-quick-send-anyway"
        sendButton.onTap = { [weak self] in self?.submit(force: false) }
        sendAnywayButton.onTap = { [weak self] in self?.submit(force: true) }
        openTerminalButton.onTap = { [weak self] in self?.onOpenTerminal?() }
        cancelButton.onTap = { [weak self] in self?.cancel() }
        inputField.textField.addTarget(self, action: #selector(textChanged), for: .editingChanged)

        row.axis = .horizontal
        row.alignment = .bottom
        row.spacing = CGFloat(ShinSpacing.sm)
        inputField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for view in [sendButton, cancelButton] as [UIView] {
            view.setContentHuggingPriority(.required, for: .horizontal)
            view.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        [cancelButton, inputField, sendButton].forEach(row.addArrangedSubview)

        blockedLabel.numberOfLines = 0
        blockedLabel.text = Self.blockedMessage
        blockedLabel.accessibilityIdentifier = "helpers-quick-send-blocked"
        promptButtons.axis = .horizontal
        promptButtons.spacing = CGFloat(ShinSpacing.sm)
        promptButtons.distribution = .fillEqually
        [openTerminalButton, sendAnywayButton].forEach(promptButtons.addArrangedSubview)
        blockedPrompt.axis = .vertical
        blockedPrompt.spacing = CGFloat(ShinSpacing.sm)
        blockedPrompt.isHidden = true
        blockedPrompt.accessibilityIdentifier = "helpers-quick-send-blocked-prompt"
        [blockedLabel, promptButtons].forEach(blockedPrompt.addArrangedSubview)

        rootStack.axis = .vertical
        rootStack.spacing = CGFloat(ShinSpacing.sm)
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        [blockedPrompt, row].forEach(rootStack.addArrangedSubview)
        addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rootStack.topAnchor.constraint(equalTo: topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        applyCategory(category, force: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public var text: String { inputField.textField.text ?? "" }

    /// Shows the bar and puts the cursor in the field.
    func present() {
        isHidden = false
        hideBlockedPrompt()
        inputField.textField.becomeFirstResponder()
    }

    /// Hides the bar, drops the keyboard and forgets the text.
    func dismiss(clearing: Bool = true) {
        inputField.textField.resignFirstResponder()
        if clearing { inputField.textField.text = "" }
        hideBlockedPrompt()
        isHidden = true
        setBusy(false)
    }

    func showBlockedPrompt() {
        setBusy(false)
        blockedPrompt.isHidden = false
        UIAccessibility.post(notification: .layoutChanged, argument: blockedLabel)
    }

    func hideBlockedPrompt() { blockedPrompt.isHidden = true }

    /// A send is in flight: the controls stop taking taps so a double tap cannot send twice.
    func setBusy(_ busy: Bool) {
        sendButton.isEnabled = !busy
        sendAnywayButton.isEnabled = !busy
        openTerminalButton.isEnabled = !busy
    }

    func showError(_ message: String) {
        setBusy(false)
        inputField.textField.accessibilityHint = message
    }

    func setContentSizeCategory(_ category: UIContentSizeCategory) {
        applyCategory(category, force: false)
    }

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func submit(force: Bool) {
        guard hasText else { return }
        setBusy(true)
        onSubmit?(text, force)
    }

    private func cancel() {
        onCancel?()
    }

    @objc private func textChanged() {
        hideBlockedPrompt()
    }

    public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        submit(force: false)
        return false
    }

    private func applyCategory(_ category: UIContentSizeCategory, force: Bool) {
        guard force || category != self.category else { return }
        self.category = category
        blockedLabel.font = ShinTypography.font(for: .footnote, category: category)
        blockedLabel.textColor = theme.textSecondary.uiColor
        sendButton.setContentSizeCategory(category)
        cancelButton.setContentSizeCategory(category)
        openTerminalButton.setContentSizeCategory(category)
        sendAnywayButton.setContentSizeCategory(category)
        promptButtons.axis = category.isAccessibilityCategory ? .vertical : .horizontal
        promptButtons.distribution = category.isAccessibilityCategory ? .fill : .fillEqually
        row.axis = category.isAccessibilityCategory ? .vertical : .horizontal
        row.alignment = category.isAccessibilityCategory ? .fill : .bottom
    }
}
#endif
