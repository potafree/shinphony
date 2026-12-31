import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import ShinModels
import UIKit

/// Settings ▸ Background Keepalive (U16): which sessions are kept alive while
/// the app is backgrounded (scope), what happens to their output, and the two
/// switches. The grace-limit footnote is the one place the iOS background
/// window is explained. Every choice persists through
/// `BackgroundKeepAliveSettingsModel`.
@MainActor
public final class BackgroundKeepAliveViewController: SettingsListViewController {
    public enum Section: Int, CaseIterable {
        case scope
        case output
        case options
    }

    private let model: BackgroundKeepAliveSettingsModel

    public init(theme: ShinTheme, model: BackgroundKeepAliveSettingsModel) {
        self.model = model
        super.init(theme: theme)
        model.observe { [weak self] _ in self?.reloadRows() }
    }

    public override func languageDidChange() {
        title = L10n.Settings.backgroundKeepalive
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.backgroundKeepalive
        tableView.accessibilityIdentifier = "settings.keepalive.table"
        tableView.sectionFooterHeight = UITableView.automaticDimension
        tableView.estimatedSectionFooterHeight = ShinHitSize.touch
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.tableView.reloadData()
        }
    }

    private func reloadRows() {
        guard isViewLoaded else { return }
        tableView.reloadData()
    }

    public override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .scope: return BackgroundKeepAliveScope.allCases.count
        case .output: return BackgroundTerminalStrategy.allCases.count
        case .options: return 2
        case nil: return 0
        }
    }

    public override func headerTitle(forSection section: Int) -> String? {
        switch Section(rawValue: section) {
        case .scope: return L10n.Settings.keepaliveScope
        case .output: return L10n.Settings.keepaliveOutput
        case .options: return L10n.Settings.keepaliveOptions
        case nil: return nil
        }
    }

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard let text = footerText(for: section) else { return nil }
        return SecurityPageStyle.footnoteView(
            theme: theme, in: tableView, reuseIdentifier: "settings.keepalive.footer",
            text: text, traitCollection: traitCollection,
            accessibilityIdentifier: "settings.keepalive.footer.\(section)")
    }

    private func footerText(for section: Int) -> String? {
        switch Section(rawValue: section) {
        case .scope:
            return L10n.Settings.keepaliveFooter
        case .output, .options, nil: return nil
        }
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch (Section(rawValue: indexPath.section), indexPath.row) {
        case (.scope, let row):
            return configuredChoiceCell(
                in: tableView, indexPath: indexPath,
                identifier: "settings.keepalive.scope.\(BackgroundKeepAliveScope.allCases[row].rawValue)",
                title: BackgroundKeepAliveScope.allCases[row].label,
                detail: BackgroundKeepAliveScope.allCases[row].detail,
                selected: BackgroundKeepAliveScope.allCases[row] == model.current.scope)
        case (.output, let row):
            return configuredChoiceCell(
                in: tableView, indexPath: indexPath,
                identifier: "settings.keepalive.strategy.\(BackgroundTerminalStrategy.allCases[row].rawValue)",
                title: BackgroundTerminalStrategy.allCases[row].label,
                detail: BackgroundTerminalStrategy.allCases[row].detail,
                selected: BackgroundTerminalStrategy.allCases[row] == model.current.strategy)
        case (.options, 0):
            let cell = configuredCell(in: tableView, indexPath: indexPath)
            // #856: the shared reuse identifier also carries `UIListContentConfiguration` choice cells, so clear any
            // previous list content before removing subviews (a detached content view would blank the row).
            cell.contentConfiguration = nil
            cell.contentView.subviews.forEach { $0.removeFromSuperview() }
            cell.accessibilityIdentifier = "settings.keepalive.notifications"
            SecurityPageStyle.embedSwitchRow(
                in: cell, theme: theme, traitCollection: traitCollection,
                title: L10n.Settings.expiryWarning,
                subtitle: L10n.Settings.expiryWarningDetail,
                isOn: model.current.notificationsEnabled,
                switchAccessibilityIdentifier: "settings.keepalive.notifications.switch") { [weak self] on in
                    self?.model.setNotificationsEnabled(on)
                }
            return cell
        case (.options, _):
            let cell = configuredCell(in: tableView, indexPath: indexPath)
            // #856: same as the expiry-warning switch row above.
            cell.contentConfiguration = nil
            cell.contentView.subviews.forEach { $0.removeFromSuperview() }
            cell.accessibilityIdentifier = "settings.keepalive.reconnect"
            SecurityPageStyle.embedSwitchRow(
                in: cell, theme: theme, traitCollection: traitCollection,
                title: L10n.Settings.reconnectOnReturn,
                subtitle: L10n.Settings.reconnectOnReturnDetail,
                isOn: model.current.reconnectOnReturn,
                switchAccessibilityIdentifier: "settings.keepalive.reconnect.switch") { [weak self] on in
                    self?.model.setReconnectOnReturn(on)
                }
            return cell
        case (nil, _):
            return configuredCell(in: tableView, indexPath: indexPath)
        }
    }

    private func configuredChoiceCell(
        in tableView: UITableView, indexPath: IndexPath,
        identifier: String, title: String, detail: String, selected: Bool
    ) -> UITableViewCell {
        let cell = configuredCell(in: tableView, indexPath: indexPath)
        cell.contentConfiguration = SecurityPageStyle.textConfig(
            theme: theme, traitCollection: traitCollection, title,
            color: theme.text.uiColor, secondary: detail)
        cell.accessoryType = selected ? .checkmark : .none
        cell.accessibilityIdentifier = identifier
        cell.accessibilityLabel = selected ? L10n.Common.itemSelected(title) : title
        cell.accessibilityTraits = selected ? [.button, .selected] : [.button]
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch (Section(rawValue: indexPath.section), indexPath.row) {
        case (.scope, let row):
            model.setScope(BackgroundKeepAliveScope.allCases[row])
        case (.output, let row):
            model.setStrategy(BackgroundTerminalStrategy.allCases[row])
        default:
            break
        }
    }
}
#endif
