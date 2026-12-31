import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit
import UniformTypeIdentifiers

final class PrivateKeyTextView: UITextView {
    override var accessibilityValue: String? {
        get { nil }
        set {}
    }
}

@MainActor
public final class KeyImportViewController: UIViewController, UITextViewDelegate, UITextFieldDelegate, UIDocumentPickerDelegate {
    public let theme: ShinTheme
    public let model: KeyImportModel
    private let onImported: (ImportedKey) -> Void
    private let onCancel: () -> Void

    private var keyInput: PrivateKeyTextView!
    private var keyPlaceholder: UILabel!
    private var passphraseField: ShinTextField!
    private var passphraseErrorLabel: UILabel!
    private var errorLabel: UILabel!
    private var continueButton: ShinGlassButton!
    private var submitted = false
    private var scroll: UIScrollView?
    private var buttonBottom: NSLayoutConstraint?
    private var restingBottom: NSLayoutConstraint?
    private var simulatedKeyboard: NSLayoutConstraint?
    private var hideKeyboardItem: UIBarButtonItem?

    public init(
        theme: ShinTheme,
        model: KeyImportModel,
        onImported: @escaping (ImportedKey) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.theme = theme
        self.model = model
        self.onImported = onImported
        self.onCancel = onCancel
        super.init(nibName: nil, bundle: nil)
        title = L10n.Server.importKeyTitle
        navigationItem.title = L10n.Server.importKeyTitle
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        HostCredentialAutoFill.pageWillDisappear(self)
    }

    override public func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.shinNeverMinimizeBar() // R7f: the bar holds this page's Save/Done/Cancel (iOS 27 minimization)
        view.backgroundColor = theme.groupedListBackground.uiColor
        let cancel = UIBarButtonItem(title: L10n.Common.cancel, style: .plain, target: self, action: #selector(cancelTapped))
        cancel.accessibilityIdentifier = "key-import-page.cancel"
        let hide = UIBarButtonItem(title: L10n.Server.hideKeyboard, style: .plain, target: self, action: #selector(hideKeyboardAction))
        hide.accessibilityIdentifier = "key-import-page.hide-keyboard"
        hide.isHidden = true
        hideKeyboardItem = hide
        navigationItem.leftBarButtonItem = cancel
        navigationItem.rightBarButtonItem = hide

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.accessibilityIdentifier = "key-import-page.scroll"
        scroll.keyboardDismissMode = .onDrag
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.alwaysBounceVertical = true
        self.scroll = scroll
        view.addSubview(scroll)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = CGFloat(ShinSpacing.md)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        let intro = ServerDesign.label(
            L10n.Server.importPrivateKey, role: .title3, color: theme.text, id: "key-import-page.intro")
        stack.addArrangedSubview(intro)

        let explanation = ServerDesign.label(
            L10n.Server.importKeyBody,
            role: .subheadline, color: theme.textSecondary, id: "key-import-page.explanation")
        stack.addArrangedSubview(explanation)

        errorLabel = ServerDesign.label(
            "", role: .subheadline, color: theme.error, id: "key-import-page.error")
        errorLabel.isHidden = true
        stack.addArrangedSubview(errorLabel)

        let keyLabel = ServerDesign.label(
            L10n.Server.privateKey, role: .footnote, color: theme.textSecondary, id: "key-import-page.key-label")
        stack.addArrangedSubview(keyLabel)

        let keyCard = ServerDesign.groupedCardView(theme: theme, id: "key-import-page.key-card")
        keyInput = PrivateKeyTextView()
        keyInput.translatesAutoresizingMaskIntoConstraints = false
        keyInput.accessibilityIdentifier = "key-import-page.key-input"
        keyInput.accessibilityLabel = L10n.Server.privateKey
        keyInput.font = keyFont()
        keyInput.textColor = theme.text.uiColor
        keyInput.tintColor = theme.accent.uiColor
        keyInput.backgroundColor = .clear
        keyInput.autocorrectionType = .no
        keyInput.smartQuotesType = .no
        keyInput.smartDashesType = .no
        keyInput.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        keyInput.delegate = self
        keyInput.returnKeyType = .next
        keyInput.heightAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
        keyCard.addSubview(keyInput)
        NSLayoutConstraint.activate([
            keyInput.topAnchor.constraint(equalTo: keyCard.topAnchor, constant: 4),
            keyInput.bottomAnchor.constraint(equalTo: keyCard.bottomAnchor, constant: -4),
            keyInput.leadingAnchor.constraint(equalTo: keyCard.leadingAnchor, constant: 8),
            keyInput.trailingAnchor.constraint(equalTo: keyCard.trailingAnchor, constant: -8),
        ])
        stack.addArrangedSubview(keyCard)

        keyPlaceholder = UILabel()
        keyPlaceholder.text = "-----BEGIN OPENSSH PRIVATE KEY-----"
        keyPlaceholder.font = keyFont()
        keyPlaceholder.textColor = theme.textSecondary.uiColor
        keyPlaceholder.numberOfLines = 0
        keyPlaceholder.isAccessibilityElement = false
        keyPlaceholder.accessibilityIdentifier = "key-import-page.key-placeholder"
        keyPlaceholder.translatesAutoresizingMaskIntoConstraints = false
        keyInput.addSubview(keyPlaceholder)
        NSLayoutConstraint.activate([
            // The frame guide: a text view's own anchors are its scrolling content, which has no width limit, so
            // the placeholder ran past the card at large sizes ("OPENS…", F5b round 2).
            keyPlaceholder.topAnchor.constraint(equalTo: keyInput.contentLayoutGuide.topAnchor, constant: 10),
            keyPlaceholder.leadingAnchor.constraint(equalTo: keyInput.frameLayoutGuide.leadingAnchor, constant: 13),
            keyPlaceholder.trailingAnchor.constraint(lessThanOrEqualTo: keyInput.frameLayoutGuide.trailingAnchor, constant: -12),
        ])

        let chooseFile = ServerDesign.secondaryButton(
            theme: theme, title: L10n.Server.chooseFromFiles, id: "key-import-page.choose-file", systemImage: "folder"
        ) { [weak self] in self?.chooseFile() }
        stack.addArrangedSubview(chooseFile)

        passphraseField = ShinTextField(
            theme: theme, label: L10n.Server.passphraseIfEncrypted, placeholder: L10n.Server.enterPassphrase, isSecureTextEntry: true)
        ServerDesign.applyFieldStyle(passphraseField, theme: theme)
        passphraseField.accessibilityIdentifier = "key-import-page.passphrase"
        passphraseField.textField.accessibilityIdentifier = "key-import-page.passphrase"
        passphraseField.textField.autocorrectionType = .no
        passphraseField.textField.smartQuotesType = .no
        passphraseField.textField.smartDashesType = .no
        passphraseField.textField.returnKeyType = .go
        HostCredentialAutoFill.optOut(passphraseField.textField)
        passphraseField.textField.delegate = self
        ServerDesign.addSecretToggle(
            to: passphraseField, theme: theme, id: "key-import-page.passphrase-toggle",
            showLabel: L10n.Server.showPassphrase, hideLabel: L10n.Server.hidePassphrase)
        stack.addArrangedSubview(passphraseField)

        passphraseErrorLabel = ServerDesign.label(
            "", role: .subheadline, color: theme.error, id: "key-import-page.passphrase-error")
        passphraseErrorLabel.isHidden = true
        stack.addArrangedSubview(passphraseErrorLabel)

        continueButton = ServerDesign.primaryButton(
            theme: theme, title: L10n.Server.importKey, id: "key-import-page.continue"
        ) { [weak self] in self?.submit() }
        // The form scrolls under the pinned button; a page-coloured band keeps a long form (AX3) from showing
        // through the disabled button (F5b round 2).
        let band = UIView()
        band.backgroundColor = theme.groupedListBackground.uiColor
        band.accessibilityIdentifier = "key-import-page.button-band"
        band.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(band)
        view.addSubview(continueButton)
        NSLayoutConstraint.activate([
            band.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            band.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            band.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            band.topAnchor.constraint(equalTo: continueButton.topAnchor, constant: -CGFloat(ShinSpacing.md)),
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(hideKeyboard))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)

        let guide = view.safeAreaLayoutGuide
        let buttonBottom = continueButton.bottomAnchor.constraint(
            equalTo: view.keyboardLayoutGuide.topAnchor, constant: -CGFloat(ShinSpacing.md))
        buttonBottom.priority = UILayoutPriority(rawValue: 999)
        self.buttonBottom = buttonBottom
        // Without a window the keyboard guide has no place (a host render drew the button at the top, over the
        // title). The page then keeps the button at the bottom safe area; in a window the keyboard guide rules.
        let restingBottom = continueButton.bottomAnchor.constraint(
            equalTo: guide.bottomAnchor, constant: -CGFloat(ShinSpacing.md))
        restingBottom.priority = UILayoutPriority(rawValue: 998)
        self.restingBottom = restingBottom
        continueButton.topAnchor.constraint(greaterThanOrEqualTo: guide.topAnchor).isActive = true
        let fillWidth = continueButton.widthAnchor.constraint(equalTo: guide.widthAnchor, constant: -40)
        fillWidth.priority = UILayoutPriority(750)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: guide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            continueButton.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: 20),
            continueButton.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -20),
            continueButton.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            continueButton.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(ShinLayout.readableWidth) - 40),
            fillWidth,
            buttonBottom,
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: CGFloat(ShinSpacing.lg)),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -CGFloat(ShinSpacing.lg)),
        ])
        // The grouped pages' 20 pt margin, up to the readable width on iPad (the two edges were required, so the
        // 640 pt cap lost and the form ran the full width).
        let margin: CGFloat = 20
        let fillLeading = stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: margin)
        let fillTrailing = stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -margin)
        fillLeading.priority = UILayoutPriority(999)
        fillTrailing.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([fillLeading, fillTrailing])
        let center = stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor)
        center.isActive = true
        stack.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(ShinLayout.readableWidth) - 2 * margin).isActive = true
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshKeyFont()
        }
        refreshContinue()
    }

    /// The key text follows the text size (#755: it was built once at the default size).
    private func keyFont() -> UIFont {
        ShinTypography.font(for: .monoMeta, category: traitCollection.preferredContentSizeCategory)
    }

    private func refreshKeyFont() {
        let font = keyFont()
        guard keyInput?.font?.pointSize != font.pointSize else { return }
        keyInput?.font = font
        keyPlaceholder?.font = font
    }

    override public func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        refreshKeyFont()
        if simulatedKeyboard == nil {
            // Both stay active; without a window the resting constraint (998) outranks the keyboard one.
            let wanted = UILayoutPriority(rawValue: view.window != nil ? 999 : 997)
            if buttonBottom?.priority != wanted { buttonBottom?.priority = wanted }
            if restingBottom?.isActive != true { restingBottom?.isActive = true }
        }
    }

    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        keyInput?.text = ""
        passphraseField?.textField.text = ""
        refreshPlaceholder()
        refreshContinue()
    }

    public func textViewDidChange(_ textView: UITextView) {
        refreshPlaceholder()
        refreshContinue()
    }

    public func textViewDidBeginEditing(_ textView: UITextView) {
        setKeyboardVisible(true)
        reveal(textView, animated: true)
    }

    public func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard textView === keyInput, text == "\n" else { return true }
        if passphraseField?.textField.becomeFirstResponder() != true {
            if let field = passphraseField { reveal(field, animated: true) }
        }
        return false
    }

    override public func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let scroll, let continueButton else { return }
        let covered = max(0, scroll.frame.maxY - (continueButton.frame.minY - CGFloat(ShinSpacing.md)))
        guard abs(scroll.contentInset.bottom - covered) > 0.5 else { return }
        scroll.contentInset.bottom = covered
        scroll.verticalScrollIndicatorInsets.bottom = covered
        if passphraseField?.textField.isFirstResponder == true, let field = passphraseField {
            reveal(field, animated: false)
        } else if keyInput?.isFirstResponder == true, let keyInput {
            reveal(keyInput, animated: false)
        }
    }

    private func reveal(_ field: UIView, animated: Bool) {
        guard let scroll else { return }
        view.layoutIfNeeded()
        let rect = field.convert(field.bounds, to: scroll).insetBy(dx: 0, dy: -CGFloat(ShinSpacing.sm))
        let visible = scroll.bounds.height - scroll.contentInset.top - scroll.contentInset.bottom
        let maxY = max(0, scroll.contentSize.height + scroll.contentInset.bottom - scroll.bounds.height)
        var y = scroll.contentOffset.y
        if rect.maxY > y + scroll.contentInset.top + visible { y = rect.maxY - visible - scroll.contentInset.top }
        if rect.minY < y + scroll.contentInset.top { y = rect.minY - scroll.contentInset.top }
        y = min(max(y, -scroll.contentInset.top), maxY)
        guard abs(y - scroll.contentOffset.y) > 0.5 else { return }
        let offset = CGPoint(x: scroll.contentOffset.x, y: y)
        if animated {
            UIView.animate(withDuration: 0.25) { scroll.contentOffset = offset }
        } else {
            scroll.contentOffset = offset
        }
    }

    public func simulateKeyboardForTesting(height: CGFloat) {
        loadViewIfNeeded()
        buttonBottom?.isActive = false
        restingBottom?.isActive = false
        simulatedKeyboard?.isActive = false
        simulatedKeyboard = continueButton.bottomAnchor.constraint(
            equalTo: view.bottomAnchor, constant: -CGFloat(ShinSpacing.md) - height)
        simulatedKeyboard?.isActive = true
        view.layoutIfNeeded()
    }

    public func textViewDidEndEditing(_ textView: UITextView) {
        refreshKeyboardVisibilityFromFirstResponder()
    }

    public func textFieldDidBeginEditing(_ textField: UITextField) {
        setKeyboardVisible(true)
        if textField === passphraseField?.textField, let field = passphraseField { reveal(field, animated: true) }
    }

    public func textFieldDidEndEditing(_ textField: UITextField) {
        refreshKeyboardVisibilityFromFirstResponder()
    }

    public func setKeyboardVisibleForTesting(_ visible: Bool) {
        setKeyboardVisible(visible)
    }

    private func setKeyboardVisible(_ visible: Bool) {
        hideKeyboardItem?.isHidden = !visible
    }

    private func refreshKeyboardVisibilityFromFirstResponder() {
        let anyFirstResponder = keyInput?.isFirstResponder == true || passphraseField?.textField.isFirstResponder == true
        setKeyboardVisible(anyFirstResponder)
    }

    private func refreshPlaceholder() {
        guard let keyPlaceholder, let keyInput else { return }
        keyPlaceholder.isHidden = !keyInput.text.isEmpty
    }

    public func keyTextChangedForTesting() {
        textViewDidChange(keyInput)
    }

    public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        let hasKey = !(keyInput?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        if textField === passphraseField?.textField, hasKey {
            submit()
        } else {
            textField.resignFirstResponder()
        }
        return false
    }

    @objc private func cancelTapped() { cancel() }

    @objc private func hideKeyboardAction() { hideKeyboard() }

    @objc private func hideKeyboard() {
        keyInput?.resignFirstResponder()
        passphraseField?.textField.resignFirstResponder()
    }

    private func refreshContinue() {
        guard let continueButton else { return }
        let hasText = !(keyInput?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        applyReadableContinueStyle(continueButton, enabled: hasText, theme: theme)
    }

    private func submit() {
        guard !submitted else { return }
        let text = keyInput?.text ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        submitted = true
        hideKeyboard()
        handle(model.attempt(text: text, passphrase: passphraseField?.textField.text))
        submitted = false
    }

    private func chooseFile() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.data], asCopy: true)
        picker.delegate = self
        picker.modalPresentationStyle = .fullScreen
        present(picker, animated: true)
    }

    public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        guard let data = try? Data(contentsOf: url) else {
            showFailure(.notAKey)
            return
        }
        hideKeyboard()
        handle(model.attempt(fileData: data, passphrase: passphraseField?.textField.text))
    }

    private func handle(_ outcome: KeyImportOutcome) {
        switch outcome {
        case let .imported(key):
            errorLabel.isHidden = true
            passphraseErrorLabel.isHidden = true
            keyInput.text = ""
            passphraseField.textField.text = ""
            refreshPlaceholder()
            refreshContinue()
            onImported(key)
        case let .failure(failure):
            showFailure(failure)
            if failure.kind == .passphraseRequired {
                passphraseField?.textField.becomeFirstResponder()
            }
        }
    }

    private func showFailure(_ failure: KeyImportFailure) {
        if failure.kind == .wrongPassphrase || failure.kind == .passphraseRequired {
            errorLabel.isHidden = true
            passphraseErrorLabel.text = failure.message
            passphraseErrorLabel.isHidden = false
        } else {
            passphraseErrorLabel.isHidden = true
            errorLabel.text = failure.message
            errorLabel.isHidden = false
        }
    }

    private func cancel() {
        hideKeyboard()
        keyInput?.text = ""
        passphraseField?.textField.text = ""
        refreshPlaceholder()
        refreshContinue()
        onCancel()
    }
}
#endif
