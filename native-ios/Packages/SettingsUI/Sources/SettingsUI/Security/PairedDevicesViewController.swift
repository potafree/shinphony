import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import ShinPairing
import UIKit

/// Paired devices (NR-70): the other phones paired with one computer,
/// from NR-57's `HostPairingsSheetModel`. Removal is per-row
/// swipe-to-delete (or Edit mode), behind the model's confirmation; an
/// empty list explains the next step without asking for any permission.
/// `nil` model = no others.
@MainActor
public final class PairedDevicesViewController: SettingsListViewController {
    public let sheet: HostPairingsSheetModel?
    private let onClose: () -> Void

    public static var emptyText: String { L10n.Settings.Security.noOtherPairings }
    public init(theme: ShinTheme, model: HostPairingsSheetModel?, onClose: @escaping () -> Void) {
        sheet = model
        self.onClose = onClose
        super.init(theme: theme)
        title = model?.title ?? L10n.Settings.Security.pairedDevices
        navigationItem.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override func viewDidLoad() {
        super.viewDidLoad()
        tableView.accessibilityIdentifier = "pairings.table"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "pairings.cell")
        SecurityPageStyle.installHeaderFooter(tableView, slug: "pairings")
        if sheet != nil {
            // Back stays the system button and keeps every pairing (it was replaced by "Keep all", F2b).
            navigationItem.rightBarButtonItem = UIBarButtonItem(
                title: L10n.Common.edit, style: .plain, target: self, action: #selector(editTapped))
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.tableView.reloadData()
        }
    }

    @objc private func editTapped() {
        let editing = !tableView.isEditing
        tableView.setEditing(editing, animated: true)
        navigationItem.rightBarButtonItem?.title = editing ? L10n.Common.done : L10n.Common.edit
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Leaving with Back keeps all pairings. `onClose` pops the page, so it is not called here.
        if navigationController?.viewControllers.contains(self) != true, sheet?.isClosed == false {
            sheet?.keepAll()
        }
    }

    private var rowCount: Int {
        guard let sheet else { return 1 }
        return sheet.rows.count
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rowCount
    }

    private var footerText: String? {
        sheet.map { $0.message.replacingOccurrences(of: "Tap to choose which to remove.", with: "Swipe a pairing to remove it.") }
    }

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard let footerText else { return nil }
        return SecurityPageStyle.footnoteView(theme: theme, in: tableView, reuseIdentifier: "pairings.footer",
                                              text: footerText, traitCollection: traitCollection,
                                              accessibilityIdentifier: "pairings.footer")
    }


    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "pairings.cell", for: indexPath)
        guard let sheet else {
            SecurityPageStyle.configureCell(cell, theme: theme, identifier: "pairings.empty")
            cell.accessibilityLabel = Self.emptyText
            cell.contentConfiguration = SecurityPageStyle.textConfig(
                theme: theme, traitCollection: traitCollection, Self.emptyText,
                color: theme.textSecondary.uiColor)
            return cell
        }
        let row = sheet.rows[indexPath.row]
        SecurityPageStyle.configureCell(cell, theme: theme, identifier: "pairings.row.\(row.profile)")
        cell.selectionStyle = .none
        cell.accessibilityLabel = "\(row.title), \(row.subtitle)"
        cell.contentConfiguration = SecurityPageStyle.textConfig(
            theme: theme, traitCollection: traitCollection, row.title,
            color: theme.text.uiColor, secondary: row.subtitle)
        return cell
    }

    private func presentRemoveConfirmation() {
        guard let sheet, let confirmation = sheet.confirmation else { return }
        let alert = UIAlertController(title: confirmation.title, message: confirmation.message,
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel) { [weak self] _ in
            self?.sheet?.cancelRemove()
            self?.tableView.reloadData()
        })
        alert.addAction(UIAlertAction(title: L10n.Common.remove, style: .destructive) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                await self.sheet?.confirmRemove()
                if self.sheet?.isClosed == true {
                    self.onClose()
                } else {
                    self.tableView.reloadData()
                }
            }
        })
        present(alert, animated: true)
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
    }

    public func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        sheet == nil ? .none : .delete
    }

    private func prepareRemove(profile: String) {
        guard let sheet else { return }
        for row in sheet.rows where row.profile != profile && sheet.isSelected(row.profile) {
            sheet.toggle(row.profile)
        }
        if !sheet.isSelected(profile) { sheet.toggle(profile) }
        sheet.requestRemove()
        presentRemoveConfirmation()
    }

    /// Swipe to remove. (`editActionsForRowAt` returning contextual actions is not a UIKit delegate method, so
    /// the custom "Remove" never showed.)
    public func tableView(
        _ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard let sheet, sheet.rows.indices.contains(indexPath.row) else { return nil }
        let profile = sheet.rows[indexPath.row].profile
        let remove = UIContextualAction(style: .destructive, title: L10n.Common.remove) { [weak self] _, _, completion in
            self?.prepareRemove(profile: profile)
            completion(true)
        }
        let configuration = UISwipeActionsConfiguration(actions: [remove])
        configuration.performsFirstActionWithFullSwipe = false
        return configuration
    }

    public func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete, let sheet, sheet.rows.indices.contains(indexPath.row) else { return }
        prepareRemove(profile: sheet.rows[indexPath.row].profile)
    }
}

/// Phone settings (NR-70): read-only by construction — no registration
/// or permission request exists here; the permission row opens system
/// settings and a host row navigates to that exact host.
@MainActor
public final class PhoneSettingsViewController: SettingsListViewController {
    public let model: PhoneSettingsModel

    public init(theme: ShinTheme, model: PhoneSettingsModel) {
        self.model = model
        super.init(theme: theme)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    static func title(for traits: UITraitCollection) -> String {
        traits.userInterfaceIdiom == .pad ? L10n.Settings.Security.pad : L10n.Settings.Security.phone
    }

    public override func languageDidChange() {
        title = Self.title(for: traitCollection)
        navigationItem.title = title
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = Self.title(for: traitCollection)
        navigationItem.title = title
        tableView.accessibilityIdentifier = "phone.table"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "phone.cell")
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.tableView.reloadData()
        }
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        model.isEmpty ? 2 : 1 + model.hosts.count
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "phone.cell", for: indexPath)
        if indexPath.row == 0 {
            SecurityPageStyle.configureCell(cell, theme: theme, identifier: "phone.permission")
            cell.selectionStyle = .default
            cell.accessibilityTraits = [.button]
            cell.accessibilityLabel = L10n.Settings.Security.notificationsValue(model.permissionText)
            cell.contentConfiguration = SecurityPageStyle.valueConfig(
                theme: theme, traitCollection: traitCollection, L10n.Settings.Security.notifications,
                secondary: model.permissionText)
        } else if model.isEmpty {
            SecurityPageStyle.configureCell(cell, theme: theme, identifier: "phone.empty")
            cell.accessibilityLabel = model.emptyText
            cell.contentConfiguration = SecurityPageStyle.textConfig(
                theme: theme, traitCollection: traitCollection, model.emptyText,
                color: theme.textSecondary.uiColor)
        } else {
            let host = model.hosts[indexPath.row - 1]
            SecurityPageStyle.configureCell(cell, theme: theme, identifier: "phone.host.\(host.id)")
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            cell.accessibilityLabel = host.name
            cell.contentConfiguration = SecurityPageStyle.textConfig(
                theme: theme, traitCollection: traitCollection, host.name, color: theme.text.uiColor)
        }
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.row == 0 {
            model.tapPermission()
        } else if !model.isEmpty, model.hosts.indices.contains(indexPath.row - 1) {
            model.tapHost(id: model.hosts[indexPath.row - 1].id)
        }
    }
}
#endif
