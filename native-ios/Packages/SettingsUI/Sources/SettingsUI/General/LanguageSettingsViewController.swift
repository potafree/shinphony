import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// Settings › General › Language (#906 §3.2, #952): Follow System first (the detected language's own name beneath),
/// then one row per language, named in its own script with the name in the current UI language beneath when that
/// differs. A pick relabels the open Settings stack at once; terminals and remote shells stay connected.
@MainActor
public final class LanguageSettingsViewController: SettingsListViewController {
    private let model: LanguageSettingsModel

    public init(theme: ShinTheme, model: LanguageSettingsModel) {
        self.model = model
        super.init(theme: theme)
    }

    public var footerText: String { L10n.Settings.languageFooter }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.language
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.tableView.reloadData()
        }
    }

    public override func languageDidChange() {
        title = L10n.Settings.language
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        model.options.count
    }

    /// The themed grouped footnote; the system footer label ignored the App theme and was unreadable in Dark.
    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        groupedFooter(in: tableView, slug: "settings.language", section: section, text: footerText)
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let option = model.options[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "language") ?? UITableViewCell(style: .default, reuseIdentifier: "language")
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = theme.raised.uiColor
        background.strokeColor = .clear
        background.strokeWidth = 0
        cell.backgroundConfiguration = background
        let primary: String
        let secondary: String?
        switch option {
        case .system:
            primary = L10n.Settings.followSystem
            secondary = model.systemLanguage.endonym
        case let .explicit(language):
            let exonym = L10n.Settings.languageExonym(language)
            primary = language.endonym
            secondary = exonym == language.endonym ? nil : exonym
        }
        var content = UIListContentConfiguration.subtitleCell()
        content.text = primary
        let category = traitCollection.preferredContentSizeCategory
        content.textProperties.font = ShinTypography.font(for: .body, category: category)
        content.textProperties.color = theme.text.uiColor
        content.textProperties.numberOfLines = 0
        content.textProperties.lineBreakMode = .byWordWrapping
        content.textProperties.adjustsFontForContentSizeCategory = true
        content.secondaryText = secondary
        content.secondaryTextProperties.font = ShinTypography.font(for: .footnote, category: category)
        content.secondaryTextProperties.color = theme.textSecondary.uiColor
        content.secondaryTextProperties.numberOfLines = 0
        content.secondaryTextProperties.adjustsFontForContentSizeCategory = true
        cell.contentConfiguration = content
        let isCurrent = option == model.selection
        cell.accessoryType = isCurrent ? .checkmark : .none
        cell.accessibilityIdentifier = "settings.language.\(option.storedCode)"
        cell.accessibilityTraits = isCurrent ? [.button, .selected] : [.button]
        cell.accessibilityLabel = [primary, secondary, isCurrent ? L10n.Common.selected : nil]
            .compactMap { $0 }.joined(separator: ", ")
        return cell
    }

    /// Selects a row as if tapped (also used by tests).
    public func selectRow(at row: Int) {
        guard model.options.indices.contains(row), model.select(model.options[row]) else { return }
        ShinHaptics.selection()
        if let navigationController {
            SettingsLanguageRefresh.apply(to: navigationController)
        } else {
            applyLanguage()
        }
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        selectRow(at: indexPath.row)
    }
}
#endif
