import ShinL10n
#if canImport(UIKit)
import ShinDesign
import ShinModels
import UIKit

@MainActor
public final class ServerEditorViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate {
    public let theme: ShinTheme
    public private(set) var draft: ServerEditorDraft
    public var onDelete: (() -> Void)?
    public let tableView = UITableView(frame: .zero, style: .insetGrouped)

    private let storedKeys: [StoredSshKey]
    private let onSave: (ServerEditorSave) -> Void
    private let onCancel: () -> Void
    private(set) var nameField: ShinTextField!
    private(set) var hostField: ShinTextField!
    private(set) var usernameField: ShinTextField!
    private(set) var portField: ShinTextField!
    private var identityField: ShinTextField!
    private var workspaceField: ShinTextField!
    private var tmuxPrefixField: ShinTextField!
    private var tmuxControlField: ShinTextField!
    private var passwordField: ShinTextField!
    private var passwordToggle: UIButton!
    private var passwordVisible = false
    private var authSegmented: ServerSegmentedControl!
    private var authHost: ServerSegmentedScrollHost!
    static var lastHopCaption: String { L10n.Server.signInWithKeysFrom }
    private var lastHopControl: ServerSegmentedControl!
    private var lastHopHost: ServerSegmentedScrollHost!
    private var storedKeyButton: ServerMenuRowButton!
    private var colourButton: ServerMenuRowButton!
    /// Presents the jump host editor (tests replace it).
    var presentSheet: ((UIViewController) -> Void)?
    private var addJumpButton: ShinGlassButton!
    private var removeButton: ShinDestructiveTextButton!
    private var activeTextField: UITextField?
    private var keyboardAvoider: ShinKeyboardAvoider?
    private var saveFailureMessage: String?

    private enum Section: Int, CaseIterable {
        case connection
        case authentication
        case jumpHosts
        case advanced
        case colour
        case remove

        var title: String? {
            switch self {
            case .connection: return L10n.Server.sectionComputer
            case .authentication: return L10n.Server.sectionAuthentication
            case .jumpHosts: return L10n.Server.sectionJumpHosts
            case .advanced: return L10n.Server.sectionAdvanced
            case .colour: return L10n.Server.colour
            case .remove: return nil
            }
        }
    }

    private enum Row: Equatable {
        case saveFailure
        case name, host, port, username
        case auth, password, storedKey, identity
        case jump(Int), addJump, lastHopMode
        case workspace, tmuxPrefix, tmuxControl, color
        case remove
    }

    public init(
        theme: ShinTheme,
        original: ServerProfile?,
        storedKeys: [StoredSshKey],
        defaultUsername: String,
        savedPassword: String,
        onSave: @escaping (ServerEditorSave) -> Void,
        onCancel: @escaping () -> Void,
        onDelete: (() -> Void)? = nil
    ) {
        self.theme = theme
        self.storedKeys = storedKeys
        draft = ServerEditorDraft(original: original, storedKeyIDs: storedKeys.map(\.id), defaultUsername: defaultUsername)
        draft.savedPassword = savedPassword
        self.onSave = onSave
        self.onCancel = onCancel
        self.onDelete = onDelete
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func field(
        _ label: String, identifier: String, text: String, secure: Bool = false,
        keyboard: UIKeyboardType = .default, error: String? = nil, placeholder: String? = nil,
        context: ShinTextInputContext = .technicalIdentifier
    ) -> ShinTextField {
        let field = ShinTextField(
            theme: theme, label: label, text: text, placeholder: placeholder,
            errorText: error, isSecureTextEntry: secure, inputContext: secure ? nil : context)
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

    private var sections: [Section] {
        var result: [Section] = [.connection, .authentication, .jumpHosts, .advanced, .colour]
        if draft.original != nil { result.append(.remove) }
        return result
    }

    private func rows(in section: Section) -> [Row] {
        switch section {
        case .connection:
            var rows: [Row] = saveFailureMessage == nil ? [] : [.saveFailure]
            rows.append(contentsOf: [.name, .host, .port, .username])
            return rows
        case .authentication:
            guard !draft.remoteSshLastHop else { return [.auth] }
            return draft.authMethod == .sshKey ? [.auth, .storedKey, .identity] : [.auth, .password]
        case .jumpHosts:
            var rows = draft.jumpDrafts.indices.map { Row.jump($0) }
            rows.append(.addJump)
            if !draft.jumpDrafts.isEmpty { rows.append(.lastHopMode) }
            return rows
        case .advanced:
            return [.workspace, .tmuxPrefix, .tmuxControl]
        case .colour:
            return [.color]
        case .remove:
            return [.remove]
        }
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
        title = draft.isNew ? L10n.Server.addComputerTitle : L10n.Server.editComputerTitle
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.titleView = ServerDesign.label(
            draft.isNew ? L10n.Server.addComputerTitle : L10n.Server.editComputerTitle,
            role: .headline, color: theme.text, id: "server-editor.title", alignment: .center)
        let cancel = UIBarButtonItem(title: L10n.Common.cancel, style: .plain, target: self, action: #selector(cancelTapped))
        cancel.accessibilityIdentifier = "server-editor.cancel"
        let save = UIBarButtonItem(title: L10n.Common.save, style: .done, target: self, action: #selector(saveTapped))
        save.accessibilityIdentifier = "server-editor.save"
        navigationItem.leftBarButtonItem = cancel
        navigationItem.rightBarButtonItem = save

        ServerDesign.configureGroupedTable(tableView, theme: theme, id: "server-editor.table", separators: false)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "server-editor.cell")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "server-editor.header")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "server-editor.footer")
        view.addSubview(tableView)
        ServerDesign.pinGroupedTable(tableView, in: self, theme: theme)

        nameField = field(L10n.Common.name, identifier: "server-editor.name", text: draft.name, context: .searchAndNaming)
        hostField = field(L10n.Server.fieldAddress, identifier: "server-editor.host", text: draft.host, keyboard: .URL)
        portField = field(
            L10n.Server.fieldPort, identifier: "server-editor.port", text: draft.portText,
            keyboard: .numberPad, error: draft.portErrorText)
        usernameField = field(L10n.Server.fieldUser, identifier: "server-editor.username", text: draft.username)
        HostCredentialAutoFill.optOutUser(usernameField.textField) // R8: no username-looking field next to the secret
        identityField = field(L10n.Server.fieldIdentityFile, identifier: "server-editor.identity", text: draft.identityFile)
        workspaceField = field(L10n.Server.fieldWorkspacePath, identifier: "server-editor.workspace", text: draft.workspacePath)
        tmuxPrefixField = field(L10n.Server.tmuxPrefix, identifier: "server-editor.tmux-prefix", text: draft.tmuxPrefix)
        tmuxControlField = field(
            L10n.Server.fieldNestedTmux, identifier: "server-editor.tmux-control", text: draft.tmuxControlCommand)
        tmuxControlField.textField.returnKeyType = .done
        passwordField = field(
            draft.authMethod == .password ? L10n.Server.methodPassword : L10n.Server.fieldKeyPassphrase,
            identifier: "server-editor.password", text: "", secure: true,
            placeholder: draft.savedPassword.isEmpty ? nil : L10n.Server.savedLeaveEmpty)
        passwordToggle = UIButton(type: .custom)
        passwordToggle.accessibilityIdentifier = "server-editor.password-toggle"
        passwordToggle.accessibilityLabel = L10n.Server.showPassword
        passwordToggle.isAccessibilityElement = true
        passwordToggle.setImage(UIImage(systemName: "eye"), for: .normal)
        passwordToggle.tintColor = theme.textSecondary.uiColor
        passwordToggle.translatesAutoresizingMaskIntoConstraints = false
        passwordToggle.addAction(UIAction { [weak self] _ in self?.togglePasswordVisibility() }, for: .touchUpInside)
        passwordField.addSubview(passwordToggle)
        NSLayoutConstraint.activate([
            passwordToggle.trailingAnchor.constraint(equalTo: passwordField.trailingAnchor),
            passwordToggle.centerYAnchor.constraint(equalTo: passwordField.textField.centerYAnchor),
            passwordToggle.widthAnchor.constraint(equalToConstant: 44),
            passwordToggle.heightAnchor.constraint(equalToConstant: 44),
        ])

        authHost = ServerSegmentedScrollHost(
            theme: theme, items: [L10n.Server.methodPassword, L10n.Server.methodSshKey],
            selectedIndex: draft.authMethod == .sshKey ? 1 : 0,
            id: "server-editor.auth-segmented", label: L10n.Server.authMethod)
        authSegmented = authHost.control
        authSegmented.addAction(UIAction { [weak self] _ in self?.authChanged() }, for: .valueChanged)

        lastHopHost = ServerSegmentedScrollHost(
            // Short segment titles: "Using jump host's SSH keys" was cut to "Using jump h…" on a phone (F5b
            // round 2). The caption carries the rest of the sentence.
            theme: theme, items: [L10n.Server.thisDevice, L10n.Server.authTheJumpHost],
            selectedIndex: draft.lastHopMode == .remoteSsh ? 1 : 0,
            id: "server-editor.last-hop", label: Self.lastHopCaption)
        lastHopControl = lastHopHost.control
        lastHopControl.addAction(UIAction { [weak self] _ in self?.lastHopChanged() }, for: .valueChanged)

        storedKeyButton = ServerMenuRowButton(theme: theme, title: L10n.Server.storedKey, id: "server-editor.stored-key")
        refreshStoredKeyTitle()

        addJumpButton = ServerDesign.secondaryButton(
            theme: theme, title: L10n.Server.addJumpHost, id: "server-editor.add-jump", systemImage: "plus"
        ) { [weak self] in self?.addJumpHost() }

        removeButton = ShinDestructiveTextButton(theme: theme, title: L10n.Server.removeComputer) { [weak self] in
            self?.onDelete?()
        }
        removeButton.accessibilityIdentifier = "server-editor.remove-computer"
        removeButton.translatesAutoresizingMaskIntoConstraints = false

        colourButton = ServerMenuRowButton(theme: theme, title: L10n.Server.colour, id: "server-editor.color")
        refreshColourRow()
        refreshConditionalAuthLabels()
        refreshSaveState()
        // R7d: the shared ShinDesign avoider (also used by the password, keyboard-interactive, Settings and pairing
        // forms); the editor's own focus record wins, else the avoider's.
        keyboardAvoider = ShinKeyboardAvoider(scrollView: tableView) { [weak self] in self?.focusedFieldContainer() }
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    override public func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory, isViewLoaded {
            tableView.reloadData()
        }
    }

    @objc private func cancelTapped() { onCancel() }
    @objc private func saveTapped() { save() }

    @objc private func authChanged() {
        draft.authMethod = authSegmented.selectedSegmentIndex == 1 ? .sshKey : .password
        refreshConditionalAuthLabels()
        tableView.reloadData()
        refreshSaveState()
    }

    @objc private func lastHopChanged() {
        draft.lastHopMode = lastHopControl.selectedSegmentIndex == 1 ? .remoteSsh : .proxyJump
        draft.lastHopTouched = true
        refreshConditionalAuthLabels()
        tableView.reloadData()
        refreshSaveState()
    }

    private func refreshConditionalAuthLabels() {
        guard passwordField != nil else { return }
        passwordField.labelView.text = draft.authMethod == .password ? L10n.Server.methodPassword : L10n.Server.fieldKeyPassphrase
        passwordField.textField.placeholder = draft.savedPassword.isEmpty
            ? nil
            : (traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? L10n.Server.savedShort : L10n.Server.savedLeaveEmpty)
    }

    private func refreshStoredKeyTitle() {
        guard storedKeyButton != nil else { return }
        let current = draft.identityKeyId
        storedKeyButton.setValue(storedKeys.first { $0.id == current }?.name ?? L10n.Common.none)
        let choices: [(String, String?)] = [(L10n.Common.none, nil)] + storedKeys.map { ($0.name, $0.id as String?) }
        storedKeyButton.menu = UIMenu(children: choices.map { name, id in
            UIAction(title: name, state: id == current ? .on : .off) { [weak self] _ in self?.selectStoredKey(id) }
        })
    }

    /// The Stored key menu's choice; nil is None.
    func selectStoredKey(_ id: String?) {
        draft.identityKeyId = id
        refreshStoredKeyTitle()
        refreshSaveState()
        tableView.reloadData()
    }

    private func refreshColourRow() {
        guard colourButton != nil else { return }
        let current = draft.colorTag
        colourButton.setValue(
            current.rawValue.capitalized, swatch: ShinTheme.automaticIdentityColor(seed: current.rawValue).uiColor)
        colourButton.menu = UIMenu(children: ServerColorTag.allCases.map { tag in
            let swatch = UIImage(systemName: "circle.fill")?
                .withTintColor(ShinTheme.automaticIdentityColor(seed: tag.rawValue).uiColor, renderingMode: .alwaysOriginal)
            return UIAction(title: tag.rawValue.capitalized, image: swatch, state: tag == current ? .on : .off) {
                [weak self] _ in self?.selectColour(tag)
            }
        })
    }

    /// The Colour menu's choice.
    func selectColour(_ tag: ServerColorTag) {
        draft.colorTag = tag
        refreshColourRow()
        refreshSaveState()
    }

    private func togglePasswordVisibility() {
        passwordVisible.toggle()
        passwordField.textField.isSecureTextEntry = !passwordVisible
        passwordToggle.setImage(UIImage(systemName: passwordVisible ? "eye.slash" : "eye"), for: .normal)
        passwordToggle.accessibilityLabel = passwordVisible ? L10n.Server.hidePassword : L10n.Server.showPassword
    }

    private func focusedFieldContainer() -> UIView? {
        let textField = activeTextField ?? EditorKeyboardAvoidance.firstResponderTextField(in: view)
        guard let textField else { return nil }
        return EditorKeyboardAvoidance.fieldContainer(for: textField)
    }

    @objc private func fieldDidBeginEditing(_ textField: UITextField) {
        activeTextField = textField
        if let container = EditorKeyboardAvoidance.fieldContainer(for: textField).superview {
            let rect = container.convert(container.bounds, to: tableView)
            tableView.scrollRectToVisible(rect.insetBy(dx: 0, dy: -CGFloat(EditorKeyboardAvoidance.fieldGap)), animated: false)
        }
    }

    @objc private func fieldDidEndEditing(_ textField: UITextField) {
        if activeTextField === textField { activeTextField = nil }
    }

    public func textFieldDidBeginEditing(_ textField: UITextField) {
        activeTextField = textField
    }

    public func textFieldDidEndEditing(_ textField: UITextField) {
        if activeTextField === textField { activeTextField = nil }
    }

    public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        let fields = [nameField, hostField, portField, usernameField, passwordField, identityField, workspaceField, tmuxPrefixField, tmuxControlField]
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
        syncDraftFromFields()
        refreshSaveState()
    }

    private func syncDraftFromFields() {
        draft.name = nameField.textField.text ?? ""
        draft.host = hostField.textField.text ?? ""
        draft.username = usernameField.textField.text ?? ""
        draft.portText = portField.textField.text ?? ""
        draft.identityFile = identityField.textField.text ?? ""
        draft.workspacePath = workspaceField.textField.text ?? ""
        draft.tmuxPrefix = tmuxPrefixField.textField.text ?? ""
        draft.tmuxControlCommand = tmuxControlField.textField.text ?? ""
        draft.password = passwordField.textField.text ?? ""
        draft.applyDefaultLastHopMode()
    }

    private func refreshSaveState() {
        navigationItem.rightBarButtonItem?.isEnabled = draft.canSave
    }

    public func showSaveFailure(_ message: String?) {
        saveFailureMessage = message
        if message != nil, passwordField != nil, (passwordField.textField.text ?? "").isEmpty {
            passwordField.textField.text = draft.password
        }
        guard isViewLoaded else { return }
        tableView.reloadData()
        tableView.layoutIfNeeded()
        guard let message else { return }
        tableView.setContentOffset(CGPoint(x: 0, y: -tableView.adjustedContentInset.top), animated: true)
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    private func save() {
        showSaveFailure(nil)
        syncDraftFromFields()
        guard let outcome = draft.saveOutcome() else { return }
        // R7b: iOS reads the form for "Save Password?" when the dismissal starts, before viewWillDisappear; the
        // secret leaves the field now (the draft keeps it, and a failed save puts it back).
        HostCredentialAutoFill.clearSecrets(in: view)
        passwordField?.textField.text = ""
        onSave(outcome)
    }

    public func saveForTesting() { save() }

    private func addJumpHost() {
        let editor = JumpHostEditorViewController(theme: theme, draft: JumpHostDraft(jump: SshJumpHost(host: ""))) { [weak self] newDraft in
            self?.draft.addJumpDraft(newDraft)
            self?.tableView.reloadData()
            self?.refreshSaveState()
            self?.dismiss(animated: true)
        }
        show(sheet: UINavigationController(rootViewController: editor))
    }

    /// Opens a jump host that is already in the chain; saving replaces it in place (#755: only Remove existed).
    private func editJumpHost(at index: Int) {
        guard draft.jumpDrafts.indices.contains(index) else { return }
        let editor = JumpHostEditorViewController(theme: theme, draft: draft.jumpDrafts[index], editing: true) {
            [weak self] newDraft in
            self?.draft.replaceJumpDraft(at: index, with: newDraft)
            self?.tableView.reloadData()
            self?.refreshSaveState()
            self?.dismiss(animated: true)
        }
        show(sheet: UINavigationController(rootViewController: editor))
    }

    private func show(sheet: UIViewController) {
        if let presentSheet { return presentSheet(sheet) }
        present(sheet, animated: true)
    }

    public func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows(in: sections[section]).count
    }


    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let title = sections[section].title else { return nil }
        guard let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: "server-editor.header") else { return nil }
        let label = ServerDesign.groupedHeaderFooterLabel(in: header, theme: theme, id: "server-editor.section-header")
        label.text = title
        return header
    }

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard sections[section] == .authentication,
              draft.authMethod == .sshKey,
              let error = draft.storedKeyErrorText else { return nil }
        guard let footer = tableView.dequeueReusableHeaderFooterView(withIdentifier: "server-editor.footer") else { return nil }
        let label = ServerDesign.groupedHeaderFooterLabel(
            in: footer, theme: theme, id: "server-editor.stored-key-error", color: theme.error)
        label.text = error
        return footer
    }

    private func embed(_ field: ShinTextField, in cell: UITableViewCell) {
        field.removeFromSuperview()
        cell.contentView.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            field.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            field.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            field.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
        ])
    }

    private func embedControl(_ control: UIView, in cell: UITableViewCell, verticalPadding: CGFloat = CGFloat(ShinSpacing.sm)) {
        control.removeFromSuperview()
        cell.contentView.addSubview(control)
        NSLayoutConstraint.activate([
            control.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            control.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            control.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: verticalPadding),
            control.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -verticalPadding),
        ])
    }

    private func cellIdentifier(for row: Row) -> String {
        switch row {
        case .saveFailure: return "server-editor.save-failure-cell"
        case .name: return "server-editor.name-cell"
        case .host: return "server-editor.host-cell"
        case .port: return "server-editor.port-cell"
        case .username: return "server-editor.username-cell"
        case .auth: return "server-editor.auth-cell"
        case .password: return "server-editor.password-cell"
        case .storedKey: return "server-editor.stored-key-cell"
        case .identity: return "server-editor.identity-cell"
        case let .jump(index): return "server-editor.jump-cell-\(index)"
        case .addJump: return "server-editor.add-jump-cell"
        case .lastHopMode: return "server-editor.last-hop-cell"
        case .workspace: return "server-editor.workspace-cell"
        case .tmuxPrefix: return "server-editor.tmux-prefix-cell"
        case .tmuxControl: return "server-editor.tmux-control-cell"
        case .color: return "server-editor.color-cell"
        case .remove: return "server-editor.remove-cell"
        }
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let section = sections[indexPath.section]
        let sectionRows = rows(in: section)
        let row = sectionRows[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "server-editor.cell", for: indexPath)
        let position = GroupedCellPosition.at(row: indexPath.row, count: sectionRows.count)
        ServerDesign.configureCell(
            cell, theme: theme, id: cellIdentifier(for: row), position: position,
            selection: row == .remove || isJump(row) ? .default : .none)
        cell.accessoryType = isJump(row) ? .disclosureIndicator : .none
        switch row {
        case .saveFailure:
            if let message = saveFailureMessage {
                let error = ShinErrorMessage(theme: theme, message: message)
                error.accessibilityIdentifier = "server-editor.save-failure"
                embedControl(error, in: cell)
            }
        case .name: embed(nameField, in: cell)
        case .host: embed(hostField, in: cell)
        case .port: embed(portField, in: cell)
        case .username: embed(usernameField, in: cell)
        case .auth:
            authSegmented.selectedSegmentIndex = draft.authMethod == .sshKey ? 1 : 0
            authHost.syncSelection()
            embedControl(authHost, in: cell)
        case .password: embed(passwordField, in: cell)
        case .storedKey:
            embedControl(storedKeyButton, in: cell, verticalPadding: 0)
        case .identity: embed(identityField, in: cell)
        case let .jump(index):
            let jumpDraft = draft.jumpDrafts[index]
            let jump = jumpDraft.builtJump
            // Name over address: side by side they wrapped mid-word next to Remove and the chevron (#755).
            let name = ServerLabel(
                jump.name ?? jump.displayAddress, role: .body, color: theme.text, id: "server-editor.jump-label-\(index)")
            let label = UIStackView(arrangedSubviews: [name])
            label.axis = .vertical
            label.spacing = 2
            if jump.name != nil {
                let address = ServerLabel(
                    jump.displayAddress, role: .footnote, color: theme.textSecondary,
                    id: "server-editor.jump-address-\(index)")
                address.lineBreakMode = .byTruncatingMiddle
                address.numberOfLines = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 0 : 1
                label.addArrangedSubview(address)
            }
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let remove = ShinDestructiveTextButton(theme: theme, title: L10n.Common.remove) { [weak self] in
                self?.draft.removeJumpDraft(at: index)
                self?.tableView.reloadData()
                self?.refreshSaveState()
            }
            remove.accessibilityIdentifier = "server-editor.remove-jump-\(index)"
            remove.setContentHuggingPriority(.required, for: .horizontal)
            remove.setContentCompressionResistancePriority(.required, for: .horizontal)
            remove.translatesAutoresizingMaskIntoConstraints = false
            let rowStack = UIStackView(arrangedSubviews: [label, remove])
            rowStack.translatesAutoresizingMaskIntoConstraints = false
            rowStack.spacing = CGFloat(ShinSpacing.sm)
            rowStack.alignment = .center
            rowStack.axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
            cell.contentView.addSubview(rowStack)
            NSLayoutConstraint.activate([
                rowStack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
                rowStack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
                rowStack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
                rowStack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
            ])
        case .addJump:
            embedControl(addJumpButton, in: cell)
        case .lastHopMode:
            lastHopControl.selectedSegmentIndex = draft.lastHopMode == .remoteSsh ? 1 : 0
            lastHopHost.syncSelection()
            let caption = ServerDesign.label(Self.lastHopCaption, role: .footnote, color: theme.textSecondary, id: "server-editor.last-hop-caption")
            let stack = UIStackView(arrangedSubviews: [caption, lastHopHost])
            stack.axis = .vertical
            stack.spacing = CGFloat(ShinSpacing.xs)
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
                stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
                stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
                stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
            ])
        case .workspace: embed(workspaceField, in: cell)
        case .tmuxPrefix: embed(tmuxPrefixField, in: cell)
        case .tmuxControl: embed(tmuxControlField, in: cell)
        case .color: embedControl(colourButton, in: cell, verticalPadding: 0)
        case .remove:
            cell.selectionStyle = .default
            removeButton.removeFromSuperview()
            cell.contentView.addSubview(removeButton)
            NSLayoutConstraint.activate([
                removeButton.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
                removeButton.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
                removeButton.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
                removeButton.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
            ])
        }
        return cell
    }

    private func isJump(_ row: Row) -> Bool {
        if case .jump = row { return true }
        return false
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard sections.indices.contains(indexPath.section) else { return }
        let sectionRows = rows(in: sections[indexPath.section])
        guard sectionRows.indices.contains(indexPath.row), case let .jump(index) = sectionRows[indexPath.row] else { return }
        editJumpHost(at: index)
    }
}
#endif
