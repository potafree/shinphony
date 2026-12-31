import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// Settings ▸ Notifications ▸ Notification preview: Full / Title / None, the
/// choice the notification extension reads. A tap persists at once.
@MainActor
public final class NotificationPreviewPickerViewController: SettingsListViewController {
    private let model: NotificationPreviewSettingsModel

    public init(theme: ShinTheme, model: NotificationPreviewSettingsModel) {
        self.model = model
        super.init(theme: theme)
    }

    public override func languageDidChange() {
        title = L10n.Settings.notificationPreview
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.notificationPreview
        tableView.accessibilityIdentifier = "notifications.preview.table"
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceIdiom.self]) { (self: Self, _: UITraitCollection) in
            self.tableView.reloadData()
        }
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        NotificationPreviewLevel.allCases.count
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        L10n.Settings.previewFooter(SettingsDeviceCopy.deviceName(for: traitCollection))
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let level = NotificationPreviewLevel.allCases[indexPath.row]
        let selected = level == model.current
        let cell = configuredCell(in: tableView, indexPath: indexPath)
        cell.contentConfiguration = SecurityPageStyle.textConfig(
            theme: theme, traitCollection: traitCollection, level.label,
            color: theme.text.uiColor, secondary: level.detail)
        cell.accessoryType = selected ? .checkmark : .none
        cell.accessibilityIdentifier = "notifications.preview.\(level.rawValue)"
        cell.accessibilityLabel = selected ? L10n.Common.itemSelected(level.label) : level.label
        cell.accessibilityTraits = selected ? [.button, .selected] : [.button]
        return cell
    }

    public func selectRow(at row: Int) {
        guard NotificationPreviewLevel.allCases.indices.contains(row) else { return }
        model.select(NotificationPreviewLevel.allCases[row])
        tableView.reloadData()
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        selectRow(at: indexPath.row)
    }
}
#endif
