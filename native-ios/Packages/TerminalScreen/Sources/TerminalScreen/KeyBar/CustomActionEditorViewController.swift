import ShinL10n
#if canImport(UIKit)
import ShinDesign
import ShinModels
import UIKit

/// Add or edit one custom action (U15): a text macro, a shortcut (key + modifiers), or paste from the
/// clipboard. Labels sit above their fields; Save stays put with an inline reason when the action is invalid.
@MainActor
public final class CustomActionEditorViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private enum Section: Int, CaseIterable {
        case name, kind, details, reason
    }

    private enum ModifierRow: Int, CaseIterable {
        case control, alt, shift, meta

        var title: String {
            switch self {
            case .control: return "Ctrl"
            case .alt: return "Alt"
            case .shift: return "Shift"
            case .meta: return "Cmd"
            }
        }
    }

    public let theme: ShinTheme
    public let model: KeyBarSettingsModel
    public let existing: TerminalCustomAction?
    public let tableView = UITableView(frame: .zero, style: .insetGrouped)
    public let nameField: UITextField = ShinContextTextField(inputContext: .searchAndNaming)
    public let textField: UITextField = ShinContextTextField(inputContext: .terminalShell)
    public let kindSegmented = UISegmentedControl(items: TerminalCustomActionKind.allCases.map(\.label))
    public let reasonLabel = UILabel()
    public var onSaved: (() -> Void)?
    /// Test seam for closing an editor that was presented on its own (a host test has no window).
    var dismissSelf: (() -> Void)?

    private var kind: TerminalCustomActionKind
    private var shortcutKey: TerminalShortcutKey
    private var controlOn: Bool
    private var altOn: Bool
    private var shiftOn: Bool
    private var metaOn: Bool
    private var appendEnterOn: Bool
    private var keyButton: UIButton?

    public init(theme: ShinTheme, model: KeyBarSettingsModel, existing: TerminalCustomAction?) {
        self.theme = theme
        self.model = model
        self.existing = existing
        kind = existing?.kind ?? .text
        shortcutKey = existing?.shortcutKey ?? .r
        controlOn = existing?.shortcutModifiers.control ?? true
        altOn = existing?.shortcutModifiers.alt ?? false
        shiftOn = existing?.shortcutModifiers.shift ?? false
        metaOn = existing?.shortcutModifiers.meta ?? false
        appendEnterOn = existing?.appendEnter ?? false
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = existing == nil ? L10n.Terminal.newCustomAction : L10n.Terminal.editCustomAction
        navigationItem.shinNeverMinimizeBar() // the bar holds Cancel and Save
        // F4 (B5): a grouped page; in Light, canvas and raised are the same white and the cards disappeared.
        view.backgroundColor = theme.groupedListBackground.uiColor
        tableView.backgroundColor = theme.groupedListBackground.uiColor
        tableView.register(ShinGroupedHeaderView.self, forHeaderFooterViewReuseIdentifier: ShinGroupedHeaderView.reuseIdentifier)
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = 40
        tableView.tintColor = theme.accent.uiColor
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 56
        nameField.text = existing?.label
        nameField.attributedPlaceholder = NSAttributedString(
            string: L10n.Common.name, attributes: [
                .font: ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory), .foregroundColor: theme.textSecondary.uiColor])
        nameField.accessibilityLabel = L10n.Common.name
        textField.text = existing?.text
        textField.attributedPlaceholder = NSAttributedString(
            string: L10n.Terminal.textToSend, attributes: [
                .font: ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory), .foregroundColor: theme.textSecondary.uiColor])
        textField.accessibilityLabel = L10n.Terminal.textToSend
        kindSegmented.selectedSegmentIndex = TerminalCustomActionKind.allCases.firstIndex(of: kind) ?? 0
        kindSegmented.apportionsSegmentWidthsByContent = true
        // Theme roles, so the unselected titles stay readable in the dark theme under a light system appearance.
        kindSegmented.selectedSegmentTintColor = theme.surfaceRaised.uiColor
        kindSegmented.backgroundColor = theme.groupedListBackground.uiColor // the track; the cell behind it is raised
        applySegmentFont()
        kindSegmented.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        kindSegmented.addTarget(self, action: #selector(kindChanged), for: .valueChanged)
        kindSegmented.accessibilityLabel = L10n.Terminal.actionType
        reasonLabel.numberOfLines = 0
        reasonLabel.textColor = theme.error.uiColor
        reasonLabel.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            // The inset-grouped margins are the only side inset (an extra 16 pt doubled it on the phone).
            tableView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor),
            tableView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            tableView.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
            // Fill the width up to 640 (NR-98d): inequalities alone left the width ambiguous, and the simulator laid
            // the key bar editor out with no width at all.
            { let fill = tableView.widthAnchor.constraint(equalTo: view.widthAnchor); fill.priority = .defaultHigh; return fill }(),
        ])
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: L10n.Common.cancel, style: .plain, target: self, action: #selector(cancelTapped))
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: L10n.Common.save, style: .done, target: self, action: #selector(saveTapped))
        nameField.addTarget(self, action: #selector(fieldsChanged), for: .editingChanged)
        textField.addTarget(self, action: #selector(fieldsChanged), for: .editingChanged)
        refreshSaveEnabled()
    }

    @objc private func cancelTapped() {
        if let navigationController, navigationController.viewControllers.count > 1 {
            navigationController.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func fieldsChanged() { refreshSaveEnabled() }

    public func fieldsChangedForTesting() { refreshSaveEnabled() }

    public var isSaveEnabled: Bool {
        navigationItem.rightBarButtonItem?.isEnabled ?? false
    }

    private func refreshSaveEnabled() {
        let draft = TerminalCustomAction(
            id: existing?.id, label: nameField.text ?? "", kind: kind, text: textField.text ?? "",
            appendEnter: appendEnterOn, shortcutKey: shortcutKey,
            shortcutModifiers: TerminalShortcutModifiers(
                control: controlOn, alt: altOn, shift: shiftOn, meta: metaOn))
        let reason = existing == nil
            ? model.addValidationReason(draft)
            : KeyBarSettingsModel.validationReason(
                for: draft, existingCount: model.customActions.count,
                totalCount: model.totalItemCount, isNew: false)
        navigationItem.rightBarButtonItem?.isEnabled = reason == nil
    }

    @objc private func kindChanged() {
        kind = TerminalCustomActionKind.allCases[kindSegmented.selectedSegmentIndex]
        refreshSaveEnabled()
        tableView.reloadData()
    }

    public var saveButtonTitle: String { existing == nil ? L10n.Common.add : L10n.Common.save }

    @objc public func saveTapped() {
        let action = TerminalCustomAction(
            id: existing?.id,
            label: nameField.text ?? "",
            kind: kind,
            text: textField.text ?? "",
            appendEnter: appendEnterOn,
            shortcutKey: shortcutKey,
            shortcutModifiers: TerminalShortcutModifiers(
                control: controlOn, alt: altOn, shift: shiftOn, meta: metaOn))
        let reason = existing == nil ? model.addCustom(action) : model.updateCustom(action)
        guard reason == nil else {
            reasonLabel.text = reason
            tableView.reloadSections([Section.reason.rawValue], with: .none)
            return
        }
        reasonLabel.text = nil
        Task { @MainActor in await model.save() }
        if let navigationController, navigationController.viewControllers.count > 1 {
            navigationController.popViewController(animated: true)
        } else if let dismissSelf {
            dismissSelf()
        } else {
            // Presented on its own: Save closes it, like Cancel does.
            dismiss(animated: true)
        }
        onSaved?()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applySegmentFont()
    }

    private var segmentFontKey: String?

    /// Segment titles follow Dynamic Type up to XXXL (as bar controls do), stepping down to the largest size at
    /// which all three titles fit the control, so none is truncated on a narrow phone (F4 round 2).
    private func applySegmentFont() {
        let steps: [UIContentSizeCategory] = [
            .extraExtraExtraLarge, .extraExtraLarge, .extraLarge, .large,
        ]
        let category = traitCollection.preferredContentSizeCategory
        let width = kindSegmented.bounds.width
        let titles = (0 ..< kindSegmented.numberOfSegments).compactMap { kindSegmented.titleForSegment(at: $0) }
        var font = ShinTypography.font(for: .subheadline, category: category > .large ? .large : category)
        for step in steps where step <= category {
            let candidate = ShinTypography.font(for: .subheadline, category: step)
            let needed = titles.reduce(CGFloat(0)) {
                $0 + ceil(($1 as NSString).size(withAttributes: [.font: candidate]).width) + 24
            }
            if width <= 0 || needed <= width {
                font = candidate
                break
            }
        }
        let key = "\(font.pointSize)"
        guard key != segmentFontKey else { return }
        segmentFontKey = key
        kindSegmented.setTitleTextAttributes([.foregroundColor: theme.textSecondary.uiColor, .font: font], for: .normal)
        kindSegmented.setTitleTextAttributes([.foregroundColor: theme.text.uiColor, .font: font], for: .selected)
    }

    private func prepareCell(_ cell: UITableViewCell) {
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
        cell.backgroundColor = .clear
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = theme.raised.uiColor
        cell.backgroundConfiguration = background
        cell.textLabel?.textColor = theme.text.uiColor
        cell.textLabel?.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        cell.detailTextLabel?.textColor = theme.textSecondary.uiColor
        cell.detailTextLabel?.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
    }

    private func fieldCell(in tableView: UITableView, id: String, label: String, field: UITextField) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: id)
            ?? UITableViewCell(style: .default, reuseIdentifier: id)
        prepareCell(cell)
        field.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        field.textColor = theme.text.uiColor
        field.translatesAutoresizingMaskIntoConstraints = false
        field.accessibilityLabel = label
        let stack = UIStackView(arrangedSubviews: [field])
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -10)
        ])
        return cell
    }

    private func switchCell(
        in tableView: UITableView, id: String, title: String, isOn: Bool, onChange: @escaping (Bool) -> Void
    ) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: id)
            ?? UITableViewCell(style: .default, reuseIdentifier: id)
        prepareCell(cell)
        let row = ShinSwitchRow(theme: theme, title: title, isOn: isOn, onToggle: onChange)
        row.setContentSizeCategory(traitCollection.preferredContentSizeCategory)
        row.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor,
                                        constant: traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? -8 : 0),
            row.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -6)
        ])
        cell.accessibilityLabel = title
        return cell
    }

    public func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .name, .kind: return 1
        // No row (and so no blank card) while there is nothing to say.
        case .reason: return reasonLabel.text == nil ? 0 : 1
        case .details:
            switch kind {
            case .text: return 2
            case .shortcut: return 1 + ModifierRow.allCases.count
            case .paste: return 1
            }
        case nil: return 0
        }
    }

    // Header and footer text in the theme's secondary colour: the system views follow the system appearance,
    // not the app theme, and were dark on dark.
    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let text = headerTitle(forSection: section) else { return nil }
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: ShinGroupedHeaderView.reuseIdentifier)
            as? ShinGroupedHeaderView ?? ShinGroupedHeaderView(reuseIdentifier: ShinGroupedHeaderView.reuseIdentifier)
        header.configure(text: text, theme: theme, category: traitCollection.preferredContentSizeCategory)
        return header
    }

    // Not `titleForHeaderInSection`: UIKit would also fill its own label and draw the text twice.
    private func headerTitle(forSection section: Int) -> String? {
        switch Section(rawValue: section) {
        case .name: return L10n.Common.name
        case .kind: return L10n.Terminal.typeLabel
        case .details: return kind == .text ? L10n.Terminal.typeText : (kind == .shortcut ? L10n.Terminal.typeShortcut : L10n.Common.paste)
        case .reason: return reasonLabel.text == nil ? nil : L10n.Terminal.checkThis
        case nil: return nil
        }
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch Section(rawValue: indexPath.section) {
        case .name:
            return fieldCell(in: tableView, id: "custom-name", label: L10n.Common.name, field: nameField)
        case .kind:
            let cell = tableView.dequeueReusableCell(withIdentifier: "custom-kind")
                ?? UITableViewCell(style: .default, reuseIdentifier: "custom-kind")
            prepareCell(cell)
            kindSegmented.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(kindSegmented)
            NSLayoutConstraint.activate([
                kindSegmented.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
                kindSegmented.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
                kindSegmented.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 10),
                kindSegmented.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -10)
            ])
            return cell
        case .details:
            switch kind {
            case .text where indexPath.row == 0:
                return fieldCell(in: tableView, id: "custom-text", label: L10n.Terminal.textToSend, field: textField)
            case .text:
                return switchCell(in: tableView, id: "custom-enter", title: L10n.Terminal.appendReturn,
                                  isOn: appendEnterOn) { [weak self] on in self?.appendEnterOn = on }
            case .shortcut where indexPath.row == 0:
                let cell = tableView.dequeueReusableCell(withIdentifier: "custom-key")
                    ?? UITableViewCell(style: .value1, reuseIdentifier: "custom-key")
                prepareCell(cell)
                cell.textLabel?.text = L10n.Terminal.key
                let button = UIButton(type: .system)
                button.setTitle(shortcutKey.label, for: .normal)
                button.titleLabel?.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
                button.tintColor = theme.accent.uiColor
                button.accessibilityLabel = L10n.Terminal.shortcutKeyLabel(shortcutKey.label)
                button.menu = UIMenu(children: TerminalShortcutKey.allCases.map { key in
                    UIAction(title: key.label, state: key == shortcutKey ? .on : .off) { [weak self] _ in
                        self?.shortcutKey = key
                        button.setTitle(key.label, for: .normal)
                    }
                })
                button.showsMenuAsPrimaryAction = true
                button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
                button.sizeToFit()
                keyButton = button
                cell.accessoryView = button
                return cell
            case .shortcut:
                let row = ModifierRow.allCases[indexPath.row - 1]
                return switchCell(in: tableView, id: "custom-mod-\(row.rawValue)", title: row.title,
                                  isOn: modifierOn(row)) { [weak self] on in
                    self?.setModifier(row, on: on)
                }
            case .paste:
                let cell = tableView.dequeueReusableCell(withIdentifier: "custom-paste")
                    ?? UITableViewCell(style: .default, reuseIdentifier: "custom-paste")
                prepareCell(cell)
                cell.textLabel?.text = L10n.Terminal.pasteWhenPressed
                cell.textLabel?.numberOfLines = 0
                return cell
            }
        case .reason:
            let cell = tableView.dequeueReusableCell(withIdentifier: "custom-reason")
                ?? UITableViewCell(style: .default, reuseIdentifier: "custom-reason")
            prepareCell(cell)
            reasonLabel.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(reasonLabel)
            NSLayoutConstraint.activate([
                reasonLabel.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
                reasonLabel.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
                reasonLabel.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 10),
                reasonLabel.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -10)
            ])
            cell.isHidden = reasonLabel.text == nil
            return cell
        case nil:
            let cell = tableView.dequeueReusableCell(withIdentifier: "custom-empty")
                ?? UITableViewCell(style: .default, reuseIdentifier: "custom-empty")
            prepareCell(cell)
            return cell
        }
    }

    private func modifierOn(_ row: ModifierRow) -> Bool {
        switch row {
        case .control: return controlOn
        case .alt: return altOn
        case .shift: return shiftOn
        case .meta: return metaOn
        }
    }

    private func setModifier(_ row: ModifierRow, on: Bool) {
        switch row {
        case .control: controlOn = on
        case .alt: altOn = on
        case .shift: shiftOn = on
        case .meta: metaOn = on
        }
    }
}
#endif
