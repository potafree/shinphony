import ShinL10n
#if canImport(UIKit)
import ShinConnect
import ShinDesign
import ShinKit
import UIKit

@MainActor
func applyReadableContinueStyle(_ button: ShinGlassButton, enabled: Bool, theme: ShinTheme) {
    // #776: the button itself owns the disabled surface and label (`ShinGlassButton.refreshEnabledAppearance`),
    // including the iOS 26 glass configuration; this only swaps the title attributes so the row reads on both the
    // opaque fallback and system glass.
    button.isEnabled = enabled
    button.alpha = 1
    guard var configuration = button.configuration else { return }
    if enabled {
        configuration.titleTextAttributesTransformer = nil
    } else {
        var attributes = AttributeContainer()
        attributes.foregroundColor = theme.disabledLabel.uiColor
        attributes.font = button.buttonFont()
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { _ in attributes }
    }
    button.configuration = configuration
    button.invalidateIntrinsicContentSize()
    button.setNeedsLayout()
}

@MainActor
public final class PasswordEntryViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate {
    public let theme: ShinTheme
    public let model: PasswordEntryModel
    public let targetLabel: String
    public let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private var keyboardAvoider: ShinKeyboardAvoider?
    private let onSubmit: (String, Bool) -> Void
    private let onCancel: () -> Void
    private let onRetry: () -> Void
    private let onSetJumpPassword: () -> Void

    private var passwordField: ShinTextField!
    private var continueButton: ShinGlassButton!
    private var retryButton: ShinGlassButton?
    private var setJumpButton: ShinGlassButton?
    private var saveRow: ShinSwitchRow!
    private var feedback: PasswordFeedback?
    private var feedbackState = PasswordFeedbackState()
    private var saveOnDevice = false
    private var submitted = false
    private var hideKeyboardItem: UIBarButtonItem!

    public init(
        theme: ShinTheme,
        model: PasswordEntryModel,
        targetLabel: String,
        onSubmit: @escaping (String, Bool) -> Void,
        onCancel: @escaping () -> Void,
        onRetry: @escaping () -> Void = {},
        onSetJumpPassword: @escaping () -> Void = {}
    ) {
        self.theme = theme
        self.model = model
        self.targetLabel = targetLabel
        self.onSubmit = onSubmit
        self.onCancel = onCancel
        self.onRetry = onRetry
        self.onSetJumpPassword = onSetJumpPassword
        super.init(nibName: nil, bundle: nil)
        title = model.title
        navigationItem.title = model.title
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError() }

    private var feedbackIsVisible: Bool { feedback != nil }

    private enum Row {
        case target
        case error
        case retry
        case setJump
        case input
        case save
    }

    private var rows: [Row] {
        var result: [Row] = [.target]
        if let feedback {
            result.append(.error)
            if feedback.offersRetry { result.append(.retry) }
            if feedback.offersSettingJumpPassword { result.append(.setJump) }
        }
        result.append(.input)
        return result
    }

    override public func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        HostCredentialAutoFill.pageWillDisappear(self)
    }

    // R7e: Cancel / Save live in the bar; keep it (SheetBarPin).
    override public func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        pinSheetNavigationBar()
    }

    private var measuredRowsFor: CGSize = .zero

    /// The rows are measured once more when the table has its final width: the first pass measures a self-sizing
    /// row before the inset margins apply, and the save row's subtitle lost its last lines at AX3 on a 320 pt
    /// phone (F5a round 2).
    override public func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = CGSize(width: tableView.bounds.width, height: saveRow?.bounds.width ?? 0)
        guard size != measuredRowsFor, size.width > 0 else { return }
        measuredRowsFor = size
        UIView.performWithoutAnimation {
            tableView.beginUpdates()
            tableView.endUpdates()
        }
    }

    override public func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.shinNeverMinimizeBar() // R7f: the bar holds this page's Save/Done/Cancel (iOS 27 minimization)
        keyboardAvoider = ShinKeyboardAvoider(scrollView: tableView) // R7d: focused field stays above the keyboard
        view.backgroundColor = theme.groupedListBackground.uiColor
        let cancel = UIBarButtonItem(title: L10n.Common.cancel, style: .plain, target: self, action: #selector(cancelTapped))
        cancel.accessibilityIdentifier = "password-page.cancel"
        let hide = UIBarButtonItem(title: L10n.Server.hideKeyboard, style: .plain, target: self, action: #selector(hideKeyboard))
        hide.accessibilityIdentifier = "password-page.hide-keyboard"
        hideKeyboardItem = hide
        navigationItem.leftBarButtonItem = cancel
        navigationItem.rightBarButtonItem = hide

        ServerDesign.configureGroupedTable(tableView, theme: theme, id: "password-page.table", separators: false)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "password-page.cell")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "password-page.header")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "password-page.footer")
        view.addSubview(tableView)

        passwordField = ShinTextField(
            theme: theme, label: L10n.Server.serverPassword, placeholder: L10n.Server.enterPassword, isSecureTextEntry: true)
        ServerDesign.applyFieldStyle(passwordField, theme: theme)
        passwordField.accessibilityIdentifier = "password-page.input"
        passwordField.textField.accessibilityIdentifier = "password-page.input"
        passwordField.textField.autocorrectionType = .no
        passwordField.textField.smartQuotesType = .no
        passwordField.textField.smartDashesType = .no
        passwordField.textField.returnKeyType = .done
        HostCredentialAutoFill.optOut(passwordField.textField)
        passwordField.textField.delegate = self
        passwordField.textField.addTarget(self, action: #selector(editingChanged), for: .editingChanged)

        saveRow = ShinSwitchRow(
            theme: theme, title: L10n.Server.savePasswordOnDevice,
            // Off by default (#723). The subtitle says what off costs (user decision 2026-12-18).
            subtitle: L10n.Server.savePasswordFooter,
            isOn: false
        ) { [weak self] on in
            self?.saveOnDevice = on
        }
        saveRow.accessibilityIdentifier = "password-page.save"
        saveRow.translatesAutoresizingMaskIntoConstraints = false

        continueButton = ServerDesign.primaryButton(
            theme: theme, title: model.actionLabel, id: "password-page.continue"
        ) { [weak self] in self?.submit() }
        view.addSubview(continueButton)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            continueButton.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            continueButton.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            continueButton.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            continueButton.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(ShinLayout.readableWidth) - 2 * CGFloat(ShinSpacing.lg)),
            continueButton.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -CGFloat(ShinSpacing.md)),
        ])
        let fillWidth = continueButton.widthAnchor.constraint(equalTo: guide.widthAnchor, constant: -2 * CGFloat(ShinSpacing.lg))
        fillWidth.priority = UILayoutPriority(750)
        fillWidth.isActive = true
        ServerDesign.pinGroupedTable(tableView, in: self, theme: theme, bottom: continueButton.topAnchor)

        let tap = UITapGestureRecognizer(target: self, action: #selector(hideKeyboard))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        refreshContinue()
        refreshHideKeyboardItem()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.tableView.reloadData()
            self.refreshContinue()
        }
    }

    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        passwordField?.textField.text = ""
        refreshContinue()
    }

    @objc private func editingChanged() { refreshContinue() }

    private func refreshContinue() {
        guard let continueButton else { return }
        applyReadableContinueStyle(
            continueButton, enabled: model.canSubmit(passwordField?.textField.text ?? ""), theme: theme)
    }

    private func refreshHideKeyboardItem() {
        hideKeyboardItem?.isHidden = !(passwordField?.textField.isFirstResponder ?? false)
    }

    private func submit() {
        guard !submitted else { return }
        let text = passwordField?.textField.text ?? ""
        guard model.canSubmit(text) else { return }
        submitted = true
        hideKeyboard()
        // R7b: empty before the sheet leaves, so iOS has no password to offer to save (the text is passed on below).
        HostCredentialAutoFill.clearSecrets(in: view)
        onSubmit(text, model.protectOnly || saveOnDevice)
        passwordField?.textField.text = ""
        submitted = false
        refreshContinue()
    }

    private func cancel() {
        hideKeyboard()
        passwordField?.textField.text = ""
        refreshContinue()
        onCancel()
    }

    @objc private func cancelTapped() { cancel() }

    public func cancelForTesting() { cancel() }

    @objc private func hideKeyboard() {
        passwordField?.textField.resignFirstResponder()
        refreshHideKeyboardItem()
    }

    public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        refreshHideKeyboardItem()
        return true
    }

    public func textFieldDidBeginEditing(_ textField: UITextField) {
        refreshHideKeyboardItem()
    }

    public func textFieldDidEndEditing(_ textField: UITextField) {
        refreshHideKeyboardItem()
    }

    public func passwordFieldShouldReturn(_ textField: UITextField) -> Bool {
        textFieldShouldReturn(textField)
    }

    public func passwordTextChangedForTesting() {
        editingChanged()
    }

    public func showFeedback(_ feedback: PasswordFeedback) {
        feedbackState.markFailed(feedback)
        self.feedback = feedback
        guard isViewLoaded else { return }
        tableView.reloadData()
        tableView.layoutIfNeeded()
    }

    public func clearFeedback() {
        feedbackState.markSucceeded()
        feedback = nil
        guard isViewLoaded else { return }
        tableView.reloadData()
        tableView.layoutIfNeeded()
    }

    public func clearFeedbackForTesting() {
        clearFeedback()
    }

    public func numberOfSections(in tableView: UITableView) -> Int { 2 }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 0 { return rows.count }
        return model.showsSaveToggle ? 1 : 0
    }

    /// The themed header on the rows' leading edge (the system header sat 4 pt further in and did not scale).
    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard section == 0,
              let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: "password-page.header") else { return nil }
        let label = ServerDesign.groupedHeaderFooterLabel(in: header, theme: theme, id: "password-page.header")
        label.text = L10n.Server.methodPassword
        label.accessibilityTraits.insert(.header)
        return header
    }

    /// What protects a saved password, under the card: it used to be a "Require biometrics" caption inside the
    /// card, which read as a second setting. Face ID is a Settings choice (default off, #723).
    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard section == 1, model.showsSaveToggle,
              let footer = tableView.dequeueReusableHeaderFooterView(withIdentifier: "password-page.footer") else { return nil }
        let label = ServerDesign.groupedHeaderFooterLabel(in: footer, theme: theme, id: "password-page.save-footer")
        label.text = L10n.Server.savedPasswordFooter
        return footer
    }

    public func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        section == 0 ? UITableView.automaticDimension : CGFloat(ShinSpacing.sm)
    }

    public func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        section == 1 && model.showsSaveToggle ? UITableView.automaticDimension : .leastNormalMagnitude
    }

    private func row(at indexPath: IndexPath) -> Row {
        indexPath.section == 0 ? rows[indexPath.row] : .save
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "password-page.cell", for: indexPath)
        let row = row(at: indexPath)
        let count = self.tableView(tableView, numberOfRowsInSection: indexPath.section)
        let position = GroupedCellPosition.at(row: indexPath.row, count: count)
        ServerDesign.configureCell(
            cell, theme: theme, id: "password-page.cell.\(indexPath.section).\(indexPath.row)", position: position)
        switch row {
        case .target:
            let label = ServerDesign.label(
                targetLabel, role: .monoMeta, color: theme.text, id: "password-page.host")
            embed(label, in: cell)
        case .error:
            let label = ServerDesign.label(
                feedback?.message ?? "", role: .subheadline, color: theme.error, id: "password-page.error")
            embed(label, in: cell)
        case .retry:
            let button = retryButton ?? ServerDesign.primaryButton(
                theme: theme, title: L10n.Common.retry, id: "password-page.retry"
            ) { [weak self] in self?.onRetry() }
            retryButton = button
            embed(button, in: cell)
        case .setJump:
            let button = setJumpButton ?? ServerDesign.secondaryButton(
                theme: theme, title: L10n.Server.actionSetJumpPassword, id: "password-page.set-jump-password"
            ) { [weak self] in self?.onSetJumpPassword() }
            setJumpButton = button
            embed(button, in: cell)
        case .input:
            passwordField.removeFromSuperview()
            embed(passwordField, in: cell)
        case .save:
            saveRow.removeFromSuperview()
            saveRow.setContentSizeCategory(traitCollection.preferredContentSizeCategory)
            embed(saveRow, in: cell)
        }
        return cell
    }

    private func embed(_ view: UIView, in cell: UITableViewCell) {
        view.removeFromSuperview()
        // A plain label still has its autoresizing mask: with it the row collapsed to its 16 pt of padding and
        // the text had no size (the "user@host" row was not shown; F5a round 2).
        view.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            view.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            view.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            view.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
        ])
    }
}

@MainActor
public final class KeyboardInteractiveViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate {
    public let theme: ShinTheme
    public let targetLabel: String
    public let drafts: [KeyboardInteractiveFieldDraft]
    public let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private var keyboardAvoider: ShinKeyboardAvoider?
    private let onSubmit: ([String]) -> Void
    private let onCancel: () -> Void
    private var fields: [ShinTextField] = []
    private var continueButton: ShinGlassButton!

    public init(
        theme: ShinTheme,
        targetLabel: String,
        drafts: [KeyboardInteractiveFieldDraft],
        onSubmit: @escaping ([String]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.theme = theme
        self.targetLabel = targetLabel
        self.drafts = drafts
        self.onSubmit = onSubmit
        self.onCancel = onCancel
        super.init(nibName: nil, bundle: nil)
        title = L10n.Server.signIn
        navigationItem.title = L10n.Server.signIn
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        HostCredentialAutoFill.pageWillDisappear(self)
    }

    // R7e: Cancel / Save live in the bar; keep it (SheetBarPin).
    override public func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        pinSheetNavigationBar()
    }

    override public func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.shinNeverMinimizeBar() // R7f: the bar holds this page's Save/Done/Cancel (iOS 27 minimization)
        keyboardAvoider = ShinKeyboardAvoider(scrollView: tableView) // R7d: focused field stays above the keyboard
        view.backgroundColor = theme.groupedListBackground.uiColor
        let cancel = UIBarButtonItem(title: L10n.Common.cancel, style: .plain, target: self, action: #selector(cancelTapped))
        cancel.accessibilityIdentifier = "keyboard-page.cancel"
        navigationItem.leftBarButtonItem = cancel

        ServerDesign.configureGroupedTable(tableView, theme: theme, id: "keyboard-page.table", separators: false)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "keyboard-page.cell")
        view.addSubview(tableView)

        for (index, draft) in drafts.enumerated() {
            let field = ShinTextField(theme: theme, label: draft.label, isSecureTextEntry: draft.isSecret)
            ServerDesign.applyFieldStyle(field, theme: theme)
            field.accessibilityIdentifier = "keyboard-page.field-\(index)"
            field.textField.accessibilityIdentifier = "keyboard-page.field-\(index)"
            field.textField.autocorrectionType = .no
            field.textField.smartQuotesType = .no
            field.textField.smartDashesType = .no
            field.textField.returnKeyType = .done
            if draft.isSecret {
                HostCredentialAutoFill.optOut(field.textField)
            } else {
                HostCredentialAutoFill.optOutUser(field.textField) // R8: non-secret prompts (user-name) opt out too
            }
            field.textField.delegate = self
            field.textField.addTarget(self, action: #selector(editingChanged), for: .editingChanged)
            fields.append(field)
        }

        continueButton = ServerDesign.primaryButton(
            theme: theme, title: L10n.Common.continueAction, id: "keyboard-page.continue"
        ) { [weak self] in self?.submit() }
        view.addSubview(continueButton)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            continueButton.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            continueButton.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            continueButton.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            continueButton.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(ShinLayout.readableWidth) - 2 * CGFloat(ShinSpacing.lg)),
            continueButton.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -CGFloat(ShinSpacing.md)),
        ])
        let fillWidth = continueButton.widthAnchor.constraint(equalTo: guide.widthAnchor, constant: -2 * CGFloat(ShinSpacing.lg))
        fillWidth.priority = UILayoutPriority(750)
        fillWidth.isActive = true
        ServerDesign.pinGroupedTable(tableView, in: self, theme: theme, bottom: continueButton.topAnchor)

        let tap = UITapGestureRecognizer(target: self, action: #selector(hideKeyboard))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        refreshContinue()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.tableView.reloadData()
            self.refreshContinue()
        }
    }

    @objc private func cancelTapped() { onCancel() }

    @objc private func editingChanged() { refreshContinue() }

    private func refreshContinue() {
        guard let continueButton else { return }
        applyReadableContinueStyle(
            continueButton,
            enabled: fields.allSatisfy { !($0.textField.text ?? "").isEmpty },
            theme: theme)
    }

    private func submit() {
        let texts = fields.map { $0.textField.text ?? "" }
        guard texts.allSatisfy({ !$0.isEmpty }) else { return }
        hideKeyboard()
        HostCredentialAutoFill.clearSecrets(in: view)
        onSubmit(KeyboardInteractiveDrafts.answers(texts))
    }

    @objc private func hideKeyboard() {
        for field in fields { field.textField.resignFirstResponder() }
    }

    public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    public func keyboardTextChangedForTesting() {
        editingChanged()
    }

    public func numberOfSections(in tableView: UITableView) -> Int { 2 }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? 1 : fields.count
    }

    public func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? nil : L10n.Server.signIn
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "keyboard-page.cell", for: indexPath)
        let count = self.tableView(tableView, numberOfRowsInSection: indexPath.section)
        ServerDesign.configureCell(
            cell, theme: theme, id: "keyboard-page.cell.\(indexPath.section).\(indexPath.row)",
            position: GroupedCellPosition.at(row: indexPath.row, count: count))
        if indexPath.section == 0 {
            let label = ServerDesign.label(targetLabel, role: .monoMeta, color: theme.text)
            embed(label, in: cell)
        } else {
            let field = fields[indexPath.row]
            embed(field, in: cell)
        }
        return cell
    }

    private func embed(_ view: UIView, in cell: UITableViewCell) {
        view.removeFromSuperview()
        // A plain label still has its autoresizing mask: with it the row collapsed to its 16 pt of padding and
        // the text had no size (the "user@host" row was not shown; F5a round 2).
        view.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            view.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            view.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            view.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
        ])
    }
}
#endif
