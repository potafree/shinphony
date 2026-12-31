import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

@MainActor
public final class DeviceKeyListViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    public let theme: ShinTheme
    public private(set) var storedKeys: [DeviceKeyDetail]
    public let tableView: UITableView
    private let onSelect: (DeviceKeyDetail) -> Void
    private let onAdd: () -> Void
    private let onDelete: (DeviceKeyDetail) -> Void
    private let confirmDelete: ((DeviceKeyDetail) -> Bool)?
    private var emptyStack: UIStackView!
    private var emptyMessageLabel: UILabel!
    private var editButton: UIBarButtonItem!

    public init(
        theme: ShinTheme,
        keys: [DeviceKeyDetail],
        onSelect: @escaping (DeviceKeyDetail) -> Void,
        onAdd: @escaping () -> Void,
        onDelete: @escaping (DeviceKeyDetail) -> Void,
        confirmDelete: ((DeviceKeyDetail) -> Bool)? = nil
    ) {
        self.theme = theme
        storedKeys = keys
        tableView = UITableView(frame: .zero, style: .insetGrouped)
        self.onSelect = onSelect
        self.onAdd = onAdd
        self.onDelete = onDelete
        self.confirmDelete = confirmDelete
        super.init(nibName: nil, bundle: nil)
        title = L10n.Server.keysTitle
        navigationItem.title = L10n.Server.keysTitle
        navigationItem.largeTitleDisplayMode = .always
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.groupedListBackground.uiColor

        ServerDesign.configureGroupedTable(tableView, theme: theme, id: "device-key-list.table")
        tableView.dataSource = self
        tableView.delegate = self
        view.addSubview(tableView)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = CGFloat(ShinSpacing.md)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.accessibilityIdentifier = "device-key-list.empty"
        emptyStack = stack
        view.addSubview(stack)

        let icon = ServerDesign.symbolView("key", color: theme.textSecondary, id: "device-key-list.empty-icon", pointSize: 40)
        stack.addArrangedSubview(icon)

        let emptyTitle = ServerDesign.label(
            L10n.Server.noKeysYet, role: .title2, color: theme.text, id: "device-key-list.empty-title", alignment: .center)
        stack.addArrangedSubview(emptyTitle)

        let message = ServerDesign.label(
            L10n.Server.keysStoredBody(ServerDeviceCopy.deviceName(for: traitCollection)),
            role: .body, color: theme.textSecondary, id: "device-key-list.empty-message", alignment: .center)
        emptyMessageLabel = message
        stack.addArrangedSubview(message)

        let importButton = ServerDesign.primaryButton(
            theme: theme, title: L10n.Server.importKey, id: "device-key-list.add", systemImage: "plus"
        ) { [weak self] in
            self?.onAdd()
        }
        importButton.translatesAutoresizingMaskIntoConstraints = false
        importButton.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        stack.addArrangedSubview(importButton)

        editButton = UIBarButtonItem(title: L10n.Common.edit, style: .plain, target: self, action: #selector(editTapped))
        editButton.accessibilityIdentifier = "device-key-list.edit"

        let addButton = UIBarButtonItem(barButtonSystemItem: .add, target: self, action: #selector(addTapped))
        addButton.accessibilityIdentifier = "device-key-list.add-nav"
        // Edit sits beside + on the right so a pushed list keeps its Back button (NR-99 B5).
        navigationItem.rightBarButtonItems = [addButton, editButton]

        let guide = view.safeAreaLayoutGuide
        // Capped at the readable width and centred on iPad, like the other ServerUI lists (#755).
        ServerDesign.pinGroupedTable(tableView, in: self, theme: theme)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: guide.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            importButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
            emptyTitle.widthAnchor.constraint(equalTo: stack.widthAnchor),
            message.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        refreshEmptyState()
        registerForTraitChanges([UITraitUserInterfaceIdiom.self]) { (self: Self, _: UITraitCollection) in
            self.refreshIdiomCopy()
        }
    }

    override public func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        refreshIdiomCopy()
    }

    private func refreshIdiomCopy() {
        emptyMessageLabel?.text = L10n.Server.keysStoredBody(ServerDeviceCopy.deviceName(for: traitCollection))
    }

    @objc private func editTapped() {
        setEditing(!isEditing, animated: true)
    }

    @objc private func addTapped() {
        onAdd()
    }

    override public func setEditing(_ editing: Bool, animated: Bool) {
        super.setEditing(editing, animated: animated)
        tableView.setEditing(editing, animated: animated)
        editButton?.title = editing ? L10n.Common.done : L10n.Common.edit
    }

    private func refreshEmptyState() {
        let isEmpty = storedKeys.isEmpty
        tableView.isHidden = isEmpty
        emptyStack.isHidden = !isEmpty
        editButton?.isEnabled = !isEmpty
    }

    public func numberOfSections(in tableView: UITableView) -> Int { 1 }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        storedKeys.count
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let key = storedKeys[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "device-key-cell")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "device-key-cell")
        ServerDesign.configureCell(
            cell, theme: theme, id: "device-key-row.\(key.id)",
            position: GroupedCellPosition.at(row: indexPath.row, count: storedKeys.count))
        cell.accessoryType = .disclosureIndicator
        cell.textLabel?.text = key.name
        cell.textLabel?.backgroundColor = .clear
        cell.textLabel?.font = ShinTypography.font(for: .headline, category: traitCollection.preferredContentSizeCategory)
        cell.textLabel?.textColor = theme.text.uiColor
        cell.textLabel?.numberOfLines = 0
        cell.detailTextLabel?.text = key.listRowSubtitle
        cell.detailTextLabel?.backgroundColor = .clear
        cell.detailTextLabel?.font = ShinTypography.font(for: .subheadline, category: traitCollection.preferredContentSizeCategory)
        cell.detailTextLabel?.textColor = key.needsReimport ? theme.error.uiColor : theme.textSecondary.uiColor
        cell.detailTextLabel?.numberOfLines = 0
        cell.accessibilityLabel = "\(key.name), \(key.listRowSubtitle)"
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        onSelect(storedKeys[indexPath.row])
    }

    public func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool { true }

    public func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        .delete
    }

    public func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete else { return }
        requestDelete(at: indexPath)
    }

    public func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let delete = UIContextualAction(style: .destructive, title: L10n.Common.delete) { [weak self] _, _, completion in
            guard let self else { completion(false); return }
            completion(self.requestDelete(at: indexPath))
        }
        delete.accessibilityLabel = L10n.Common.delete
        return UISwipeActionsConfiguration(actions: [delete])
    }

    @discardableResult
    private func requestDelete(at indexPath: IndexPath) -> Bool {
        let key = storedKeys[indexPath.row]
        if let confirmDelete {
            guard confirmDelete(key) else { return false }
            performDelete(key, at: indexPath)
            return true
        }
        let alert = UIAlertController(
            title: L10n.Server.deleteThisKey,
            message: L10n.Server.deleteKeyBody(ServerDeviceCopy.deviceName(for: traitCollection)),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: L10n.Server.deleteKey, style: .destructive) { [weak self] _ in
            self?.performDelete(key, at: indexPath)
        })
        present(alert, animated: true)
        return false
    }

    private func performDelete(_ key: DeviceKeyDetail, at indexPath: IndexPath) {
        storedKeys.removeAll { $0.id == key.id }
        onDelete(key)
        if indexPath.row < tableView.numberOfRows(inSection: 0) {
            tableView.deleteRows(at: [indexPath], with: .automatic)
        } else {
            tableView.reloadData()
        }
        refreshEmptyState()
    }
}
#endif
