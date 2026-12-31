import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// Settings ▸ Terminal ▸ Frame rate: Auto / 60 / 120 / 30. A tap persists at
/// once; the App reads the model to apply it to open terminals.
@MainActor
public final class TerminalFrameRatePickerViewController: SettingsListViewController {
    private let model: TerminalFrameRateSettingsModel

    public init(theme: ShinTheme, model: TerminalFrameRateSettingsModel) {
        self.model = model
        super.init(theme: theme)
    }

    public override func languageDidChange() {
        title = L10n.Settings.frameRate
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.frameRate
        tableView.accessibilityIdentifier = "settings.terminal.frameRate.table"
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.tableView.reloadData()
        }
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        TerminalFrameRateSetting.allCases.count
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        L10n.Settings.frameRateFooter
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let setting = TerminalFrameRateSetting.allCases[indexPath.row]
        let selected = setting == model.current
        let cell = configuredCell(in: tableView, indexPath: indexPath)
        cell.contentConfiguration = SecurityPageStyle.textConfig(
            theme: theme, traitCollection: traitCollection, setting.label,
            color: theme.text.uiColor, secondary: setting.detail)
        cell.accessoryType = selected ? .checkmark : .none
        cell.accessibilityIdentifier = "settings.terminal.frameRate.\(setting.rawValue)"
        cell.accessibilityLabel = selected ? L10n.Common.itemSelected(setting.label) : setting.label
        cell.accessibilityTraits = selected ? [.button, .selected] : [.button]
        return cell
    }

    public func selectRow(at row: Int) {
        guard TerminalFrameRateSetting.allCases.indices.contains(row) else { return }
        model.select(TerminalFrameRateSetting.allCases[row])
        tableView.reloadData()
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        selectRow(at: indexPath.row)
    }
}
#endif
