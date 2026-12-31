import ShinL10n
#if canImport(UIKit)
import Foundation
import ShinDesign
import ShinFiles
import UIKit

@MainActor
public final class FilePreviewEditorViewController: UIViewController, UITextViewDelegate {
    public let model: FilePreviewModel
    public let theme: ShinTheme

    public var onDone: (() -> Void)?
    public var onShare: ((RemoteEntry) -> Void)?
    public var onOpenInTerminal: ((RemoteEntry) -> Void)?
    public var glassEnvironment: ShinGlassEnvironment?

    /// #906: code and config files keep the code keyboard memory (`.codeEditor`).
    let editorTextView: UITextView = ShinContextTextView(inputContext: .codeEditor)
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let doneButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var previousOnChange: (() -> Void)?
    private var keyboardBottomConstraint: NSLayoutConstraint?

    private(set) var actionBar: UIVisualEffectView!
    private let actionStack = UIStackView()
    // F4 (B10): plain text actions inside the one glass bar (glass does not sit on glass, D2).
    var shareButton: ShinTextAction!
    var openTerminalButton: ShinTextAction!
    var saveButton: ShinTextAction!
    /// Test seam for the "discard changes?" alert (a host test has no window to present in).
    var presentDiscardConfirmation: ((UIAlertController) -> Void)?
    private var lastActionStacked: Bool?

    public init(model: FilePreviewModel, theme: ShinTheme) {
        self.model = model
        self.theme = theme
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.canvas.uiColor
        view.layoutMargins = UIEdgeInsets(
            top: 0, left: ShinSpacing.lg, bottom: 0, right: ShinSpacing.lg)
        build()
        observeModel()
        reload()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.reload()
            self.updateActionLayout(force: true)
        }
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateActionLayout()
    }

    public func stopObserving() {
        if let previousOnChange {
            model.onChange = previousOnChange
            self.previousOnChange = nil
        }
    }

    public func reload() {
        guard isViewLoaded else { return }
        let category = traitCollection.preferredContentSizeCategory
        let name = model.current?.name ?? L10n.Files.editorTitle
        titleLabel.text = model.isDirty ? L10n.Files.editedSuffix(name) : name
        titleLabel.font = ShinTypography.font(for: .headline, category: category)
        doneButton.titleLabel?.font = ShinTypography.font(for: .body, category: category)
        statusLabel.font = ShinTypography.font(for: .footnote, category: category)
        if model.isSaving {
            statusLabel.text = L10n.Files.savingProgress
            statusLabel.textColor = theme.textSecondary.uiColor
        } else if let error = model.errorMessage {
            statusLabel.text = error
            statusLabel.textColor = theme.error.uiColor
        } else {
            statusLabel.text = nil
        }
        statusLabel.isHidden = statusLabel.text == nil
        saveButton?.isEnabled = model.canSave
        shareButton?.isEnabled = model.current != nil
        openTerminalButton?.isEnabled = model.current != nil
        spinner.isHidden = !model.isSaving
        if model.isSaving { spinner.startAnimating() } else { spinner.stopAnimating() }

        editorTextView.isEditable = model.isEditable
        if editorTextView.text != model.draft {
            editorTextView.text = model.draft
        }
        editorTextView.font = ShinTypography.font(for: .monoMeta, category: category)
        editorTextView.textColor = theme.text.uiColor
        editorTextView.accessibilityValue = model.isDirty ? L10n.Files.statusEdited : L10n.Files.statusSaved
    }

    /// Relabels the editor for an in-app language switch (#906); the text being edited is left alone.
    public func applyLanguage() {
        guard isViewLoaded else { return }
        doneButton.setTitle(L10n.Common.done, for: .normal)
        doneButton.accessibilityLabel = L10n.Common.done
        saveButton?.setTitleText(L10n.Common.save)
        shareButton?.setTitleText(L10n.Common.share)
        openTerminalButton?.setTitleText(L10n.Files.openInTerminal)
        editorTextView.accessibilityLabel = L10n.Files.fileContents
        reload()
    }

    private func build() {
        titleLabel.font = ShinTypography.font(for: .headline)
        titleLabel.textColor = theme.text.uiColor
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.accessibilityIdentifier = "editor.title"
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(titleLabel)

        doneButton.setTitle(L10n.Common.done, for: .normal)
        doneButton.setTitleColor(theme.text.uiColor, for: .normal)
        doneButton.titleLabel?.font = ShinTypography.font(for: .body)
        doneButton.titleLabel?.numberOfLines = 0
        doneButton.titleLabel?.lineBreakMode = .byWordWrapping
        doneButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        doneButton.setContentCompressionResistancePriority(.required, for: .vertical)
        doneButton.accessibilityIdentifier = "editor.done"
        doneButton.accessibilityLabel = L10n.Common.done
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        doneButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(doneButton)

        statusLabel.font = ShinTypography.font(for: .footnote)
        statusLabel.textColor = theme.textSecondary.uiColor
        statusLabel.numberOfLines = 0
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.accessibilityIdentifier = "editor.status"
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)

        spinner.color = theme.textSecondary.uiColor
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)

        editorTextView.backgroundColor = theme.raised.uiColor
        editorTextView.textContainerInset = UIEdgeInsets(
            top: ShinSpacing.md, left: ShinSpacing.md,
            bottom: ShinSpacing.md, right: ShinSpacing.md)
        editorTextView.layer.cornerRadius = ShinRadius.cardContinuous
        editorTextView.layer.cornerCurve = .continuous
        editorTextView.layer.borderWidth = 0.5
        editorTextView.layer.borderColor = theme.cardBorder.uiColor.cgColor
        editorTextView.delegate = self
        // F4 (B10): code and config files; the keyboard must not "correct" them or swap quotes and dashes.
        editorTextView.autocorrectionType = .no
        editorTextView.autocapitalizationType = .none
        editorTextView.smartQuotesType = .no
        editorTextView.smartDashesType = .no
        editorTextView.smartInsertDeleteType = .no
        editorTextView.spellCheckingType = .no
        editorTextView.keyboardDismissMode = .interactive
        editorTextView.accessibilityIdentifier = "editor.text"
        editorTextView.accessibilityLabel = L10n.Files.fileContents
        editorTextView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(editorTextView)

        buildActionBar()

        let guide = view.layoutMarginsGuide
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: ShinSpacing.sm),
            titleLabel.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: doneButton.leadingAnchor, constant: -ShinSpacing.sm),
            doneButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            doneButton.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            doneButton.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            doneButton.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            statusLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            statusLabel.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: spinner.leadingAnchor, constant: -ShinSpacing.sm),
            spinner.centerYAnchor.constraint(equalTo: statusLabel.centerYAnchor),
            spinner.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            editorTextView.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: ShinSpacing.md),
            editorTextView.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            editorTextView.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            editorTextView.bottomAnchor.constraint(equalTo: actionBar.topAnchor, constant: -ShinSpacing.md),
        ])
    }

    private func buildActionBar() {
        let env = glassEnvironment
        actionBar = ShinGlass.makeGlassView(
            style: .regular, theme: theme, radius: 20, shape: .capsuleMax(20), environment: env)
        actionBar.accessibilityIdentifier = "editor.actionBar"
        view.addSubview(actionBar)

        shareButton = ShinTextAction(theme: theme, title: L10n.Common.share) { [weak self] in self?.shareTapped() }
        shareButton.accessibilityIdentifier = "editor.share"

        openTerminalButton = ShinTextAction(theme: theme, title: L10n.Files.openInTerminal) { [weak self] in
            self?.openTerminalTapped()
        }
        openTerminalButton.accessibilityIdentifier = "editor.openTerminal"

        saveButton = ShinTextAction(theme: theme, title: L10n.Common.save, confirm: true) { [weak self] in self?.saveTapped() }
        saveButton.accessibilityIdentifier = "editor.save"
        for button in [shareButton!, openTerminalButton!, saveButton!] {
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        }

        actionStack.axis = .horizontal
        actionStack.alignment = .fill
        actionStack.distribution = .fillProportionally
        actionStack.spacing = CGFloat(ShinSpacing.sm)
        actionStack.translatesAutoresizingMaskIntoConstraints = false
        for button in [shareButton!, openTerminalButton!, saveButton!] {
            button.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            button.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            actionStack.addArrangedSubview(button)
        }
        actionBar.contentView.addSubview(actionStack)
        let pad = CGFloat(ShinSpacing.sm)
        NSLayoutConstraint.activate([
            actionStack.topAnchor.constraint(equalTo: actionBar.contentView.topAnchor, constant: pad),
            actionStack.bottomAnchor.constraint(equalTo: actionBar.contentView.bottomAnchor, constant: -pad),
            actionStack.leadingAnchor.constraint(equalTo: actionBar.contentView.leadingAnchor, constant: pad),
            actionStack.trailingAnchor.constraint(equalTo: actionBar.contentView.trailingAnchor, constant: -pad),
            actionBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: ShinSpacing.lg),
            actionBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -ShinSpacing.lg),
        ])
        let safeBottom = actionBar.bottomAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -ShinSpacing.sm)
        safeBottom.priority = UILayoutPriority(750)
        safeBottom.isActive = true
        let keyboardBottom = actionBar.bottomAnchor.constraint(
            equalTo: view.keyboardLayoutGuide.topAnchor, constant: -ShinSpacing.sm)
        keyboardBottom.priority = UILayoutPriority(999)
        keyboardBottomConstraint = keyboardBottom
        updateActionLayout(force: true)
    }

    private func updateActionLayout(force: Bool = false) {
        guard isViewLoaded, actionStack.arrangedSubviews.count > 0 else { return }
        let category = traitCollection.preferredContentSizeCategory
        let narrow = view.bounds.width > 0 && view.bounds.width < 370
        let scaledBody = ShinTypography.font(for: .body, category: category).pointSize
        let stacked = category.isAccessibilityCategory || narrow || scaledBody > 21
        if !force, lastActionStacked == stacked { return }
        lastActionStacked = stacked
        actionStack.axis = stacked ? .vertical : .horizontal
        actionStack.alignment = .fill
        actionStack.distribution = stacked ? .fill : .fillProportionally
        if stacked {
            for button in [shareButton!, openTerminalButton!, saveButton!] {
                button.setContentHuggingPriority(.defaultLow, for: .horizontal)
                button.setContentCompressionResistancePriority(.required, for: .horizontal)
            }
        } else {
            for button in [shareButton!, openTerminalButton!, saveButton!] {
                button.setContentHuggingPriority(.defaultHigh, for: .horizontal)
                button.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            }
        }
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        keyboardBottomConstraint?.isActive = true
        placeCursorAtLineTarget()
    }

    /// #958: Edit from a link preview starts at the link's line.
    func placeCursorAtLineTarget() {
        guard let target = model.lineTarget, let range = target.utf16Range(in: editorTextView.text ?? "") else { return }
        editorTextView.selectedRange = NSRange(location: range.location, length: 0)
        editorTextView.scrollRangeToVisible(range)
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        keyboardBottomConstraint?.isActive = false
    }

    private func observeModel() {
        previousOnChange = model.onChange
        let previous = previousOnChange
        model.onChange = { [weak self] in
            self?.reload()
            previous?()
        }
    }

    @objc func saveTapped() {
        Task { [weak self] in await self?.model.save() }
    }

    /// Done leaves at once when nothing is unsaved; with unsaved edits it asks first (it used to drop them).
    @objc func doneTapped() {
        guard model.isDirty else {
            onDone?()
            return
        }
        let alert = UIAlertController(
            title: L10n.Files.discardChangesQuestion, message: L10n.Files.discardChangesBody, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Files.discardChanges, style: .destructive) { [weak self] _ in
            self?.discardChanges()
        })
        alert.addAction(UIAlertAction(title: L10n.Files.keepEditing, style: .cancel))
        if let presentDiscardConfirmation {
            presentDiscardConfirmation(alert)
        } else {
            present(alert, animated: true)
        }
    }

    /// Puts the saved text back and leaves.
    func discardChanges() {
        model.setDraft(model.savedText)
        editorTextView.text = model.savedText
        onDone?()
    }

    private func shareTapped() {
        guard let entry = model.current else { return }
        if let onShare {
            onShare(entry)
            return
        }
        guard presentedViewController == nil, view.window != nil else { return }
        let sheet = UIActivityViewController(activityItems: [model.draft], applicationActivities: nil)
        present(sheet, animated: true)
    }

    private func openTerminalTapped() {
        guard let entry = model.current else { return }
        onOpenInTerminal?(entry)
    }

    public func textViewDidChange(_ textView: UITextView) {
        model.setDraft(textView.text)
    }
}
#endif
