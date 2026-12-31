import ShinL10n
#if canImport(UIKit)
import ShinDesign
import ShinModels
import UIKit

@MainActor
public final class JumpHostEditorViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate {
    private let theme: ShinTheme
    let initial: JumpHostDraft
    private let isEditingExisting: Bool
    private let onSave: (JumpHostDraft) -> Void
    public let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private var nameField: ShinTextField!
    private var hostField: ShinTextField!
    private var portField: ShinTextField!
    private var usernameField: ShinTextField!
    private var identityField: ShinTextField!
    private var passwordField: ShinTextField!
    private var activeTextField: UITextField?
    private var keyboardAvoider: ShinKeyboardAvoider?

    private enum Row: CaseIterable {
        case name, host, port, username, identity, password
    }

    /// `editing`: the jump host is already in the chain (the title says so).
    public init(theme: ShinTheme, draft: JumpHostDraft, editing: Bool = false, onSave: @escaping (JumpHostDraft) -> Void) {
        self.theme = theme
        initial = draft
        isEditingExisting = editing
        self.onSave = onSave
        super.init(nibName: nil, bundle: nil)
        title = editing ? L10n.Server.jumpEditTitle : L10n.Server.jumpTitle
    }

    required init?(coder: NSCoder) { fatalError() }

    private func field(_ label: String, identifier: String, text: String, secure: Bool = false, keyboard: UIKeyboardType = .default) -> ShinTextField {
        let field = ShinTextField(theme: theme, label: label, text: text, isSecureTextEntry: secure)
        ServerDesign.applyFieldStyle(field, theme: theme)
        field.accessibilityIdentifier = identifier
        field.textField.accessibilityIdentifier = identifier
        field.textField.keyboardType = keyboard
        field.textField.autocorrectionType = .no
        field.textField.smartQuotesType = .no
        field.textField.smartDashesType = .no
        field.textField.addTarget(self, action: #selector(editingChanged), for: .editingChanged)
        field.textField.addTarget(self, action: #selector(fieldDidBeginEditing(_:)), for: .editingDidBegin)
        field.textField.addTarget(self, action: #selector(fieldDidEndEditing(_:)), for: .editingDidEnd)
        field.textField.delegate = self
        field.textField.returnKeyType = .next
        if secure { HostCredentialAutoFill.optOut(field.textField) }
        return field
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

    override public func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.shinNeverMinimizeBar() // R7f: the bar holds this page's Save/Done/Cancel (iOS 27 minimization)
        view.backgroundColor = theme.groupedListBackground.uiColor
        navigationItem.largeTitleDisplayMode = .never
        let cancel = UIBarButtonItem(title: L10n.Common.cancel, style: .plain, target: self, action: #selector(cancelTapped))
        cancel.accessibilityIdentifier = "jump.cancel"
        let save = UIBarButtonItem(title: L10n.Common.save, style: .done, target: self, action: #selector(saveTapped))
        save.accessibilityIdentifier = "jump.save"
        navigationItem.leftBarButtonItem = cancel
        navigationItem.rightBarButtonItem = save

        ServerDesign.configureGroupedTable(tableView, theme: theme, id: "jump.table", separators: false)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "jump.cell")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "jump.header")
        view.addSubview(tableView)
        ServerDesign.pinGroupedTable(tableView, in: self, theme: theme)

        let jump = initial.jump
        nameField = field(L10n.Server.jumpName, identifier: "jump.name", text: jump.name ?? "")
        hostField = field(L10n.Server.jumpHost, identifier: "jump.host", text: jump.host)
        portField = field(L10n.Server.jumpPort, identifier: "jump.port", text: "\(jump.port)", keyboard: .numberPad)
        usernameField = field(L10n.Server.jumpUsername, identifier: "jump.username", text: jump.username ?? "")
        HostCredentialAutoFill.optOutUser(usernameField.textField) // R8: no username-looking field next to the secret
        identityField = field(L10n.Server.remoteIdentityFile, identifier: "jump.identity", text: jump.identityFile ?? "")
        passwordField = field(L10n.Server.jumpPassword, identifier: "jump.password", text: initial.password, secure: true)
        passwordField.textField.returnKeyType = .done
        ServerDesign.addSecretToggle(
            to: passwordField, theme: theme, id: "jump.password-toggle",
            showLabel: L10n.Server.showPassword, hideLabel: L10n.Server.hidePassword)
        editingChanged()
        keyboardAvoider = ShinKeyboardAvoider(scrollView: tableView) { [weak self] in // R7d: shared avoider
            guard let self, let textField = activeTextField ?? EditorKeyboardAvoidance.firstResponderTextField(in: view) else { return nil }
            return EditorKeyboardAvoidance.fieldContainer(for: textField)
        }
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func cancelTapped() {
        if let navigationController, navigationController.viewControllers.first !== self {
            navigationController.popViewController(animated: true)
        } else if presentingViewController != nil {
            dismiss(animated: true)
        }
    }

    @objc private func saveTapped() { save() }

    override public func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory, isViewLoaded {
            tableView.reloadData()
        }
    }

    @objc private func fieldDidBeginEditing(_ textField: UITextField) {
        activeTextField = textField
        let container = EditorKeyboardAvoidance.fieldContainer(for: textField).superview
        if let container {
            let rect = container.convert(container.bounds, to: tableView)
            tableView.scrollRectToVisible(rect.insetBy(dx: 0, dy: -CGFloat(EditorKeyboardAvoidance.fieldGap)), animated: false)
        }
    }

    @objc private func fieldDidEndEditing(_ textField: UITextField) {
        if activeTextField === textField { activeTextField = nil }
    }

    public func textFieldDidBeginEditing(_ textField: UITextField) { activeTextField = textField }
    public func textFieldDidEndEditing(_ textField: UITextField) {
        if activeTextField === textField { activeTextField = nil }
    }

    public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        let fields: [ShinTextField?] = [nameField, hostField, portField, usernameField, identityField, passwordField]
        if let index = fields.firstIndex(where: { $0?.textField === textField }) {
            for candidate in fields[(index + 1)...] where candidate != nil && EditorKeyboardAvoidance.isEffectivelyVisible(candidate!) && candidate!.textField.isEnabled {
                candidate!.textField.becomeFirstResponder()
                return false
            }
        }
        textField.resignFirstResponder()
        return true
    }

    @objc private func editingChanged() {
        let port = Int((portField?.textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        let validHost = !(hostField?.textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        navigationItem.rightBarButtonItem?.isEnabled = validHost && port != nil && (1...65535).contains(port ?? 0)
    }

    private func save() {
        let port = Int((portField.textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 22
        let jump = initial.jump.copying(
            name: .some(blankToNil(nameField.textField.text)),
            host: hostField.textField.text,
            port: port,
            username: .some(blankToNil(usernameField.textField.text)),
            identityFile: .some(blankToNil(identityField.textField.text)),
            allowSecretFallback: .some(false)
        )
        finish(with: JumpHostDraft(jump: jump, password: passwordField.textField.text ?? ""))
    }

    func finish(with draft: JumpHostDraft) { onSave(draft) }

    private func blankToNil(_ text: String?) -> String? {
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func numberOfSections(in tableView: UITableView) -> Int { 1 }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        Row.allCases.count
    }


    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: "jump.header") else { return nil }
        let label = ServerDesign.groupedHeaderFooterLabel(in: header, theme: theme, id: "jump.section-header")
        label.text = L10n.Server.jumpHost
        return header
    }

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        nil
    }

    private func field(for row: Row) -> ShinTextField {
        switch row {
        case .name: return nameField
        case .host: return hostField
        case .port: return portField
        case .username: return usernameField
        case .identity: return identityField
        case .password: return passwordField
        }
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = Row.allCases[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "jump.cell", for: indexPath)
        ServerDesign.configureCell(
            cell, theme: theme, id: "jump.cell.\(indexPath.row)",
            position: GroupedCellPosition.at(row: indexPath.row, count: Row.allCases.count))
        let field = field(for: row)
        field.removeFromSuperview()
        cell.contentView.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            field.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            field.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            field.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
        ])
        return cell
    }
}
#endif
