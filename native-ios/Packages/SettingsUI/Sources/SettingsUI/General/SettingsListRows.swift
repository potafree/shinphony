import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// F2 (#752): the row kinds the grouped Help, Support diagnostics and Server info pages share. Every row is a
/// `UIListContentConfiguration` on the Settings grouped card, so titles share one leading edge, text wraps at
/// accessibility sizes, and nothing is a bare button on the page background.
extension SettingsListViewController {
    /// What sits at a row's trailing edge.
    enum RowAccessory {
        case none
        case disclosure
        /// A small monochrome symbol: opens outside the app, copies, shares.
        case symbol(String, identifier: String)
        /// A short confirmation in the row that was tapped ("Copied").
        case status(String)
    }

    private static let rowReuseIdentifier = "settings.listRow"

    /// A cleared cell on the grouped card. Rows with embedded views are rebuilt each time, so reuse is safe.
    func rowCell(in tableView: UITableView, identifier: String) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.rowReuseIdentifier)
            ?? UITableViewCell(style: .default, reuseIdentifier: Self.rowReuseIdentifier)
        SecurityPageStyle.configureCell(cell, theme: theme, identifier: identifier)
        cell.accessibilityLabel = nil
        cell.accessibilityValue = nil
        cell.accessibilityTraits = []
        cell.isAccessibilityElement = false
        return cell
    }

    func applyGroupedCard(to cell: UITableViewCell) {
        cell.backgroundColor = .clear
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = theme.raised.uiColor
        background.strokeColor = .clear
        background.strokeWidth = 0
        cell.backgroundConfiguration = background
    }

    func setAccessory(_ accessory: RowAccessory, on cell: UITableViewCell) {
        cell.accessoryType = .none
        cell.accessoryView = nil
        switch accessory {
        case .none:
            break
        case .disclosure:
            cell.accessoryType = .disclosureIndicator
        case .symbol(let name, let identifier):
            let font = ShinTypography.font(for: .subheadline, category: traitCollection.preferredContentSizeCategory)
            let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(font: font, scale: .medium))
            let view = UIImageView(image: image)
            view.tintColor = theme.textTertiary.uiColor
            view.accessibilityIdentifier = identifier
            view.isAccessibilityElement = false
            view.sizeToFit()
            cell.accessoryView = view
        case .status(let text):
            let label = UILabel()
            label.text = text
            label.font = ShinTypography.font(for: .subheadline, category: traitCollection.preferredContentSizeCategory)
            label.textColor = theme.textSecondary.uiColor
            label.isAccessibilityElement = false
            label.sizeToFit()
            cell.accessoryView = label
        }
    }

    /// A row that does something when tapped. `note` is a second line under the title (a failure, a hint).
    func actionRow(
        in tableView: UITableView, identifier: String, title: String, note: String? = nil,
        noteIsError: Bool = false, accessory: RowAccessory = .none, destructive: Bool = false, enabled: Bool = true
    ) -> UITableViewCell {
        let cell = rowCell(in: tableView, identifier: identifier)
        let color = !enabled ? theme.textTertiary : (destructive ? theme.danger : theme.text)
        cell.contentConfiguration = SecurityPageStyle.textConfig(
            theme: theme, traitCollection: traitCollection, title, color: color.uiColor, secondary: note,
            secondaryColor: noteIsError ? theme.danger.uiColor : nil)
        setAccessory(accessory, on: cell)
        cell.selectionStyle = enabled ? .default : .none
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = title
        cell.accessibilityTraits = enabled ? [.button] : [.button, .notEnabled]
        var value: [String] = []
        if let note { value.append(note) }
        if case .status(let text) = accessory { value.append(text) }
        cell.accessibilityValue = value.isEmpty ? nil : value.joined(separator: ", ")
        return cell
    }

    /// A read-only "name — value" row. `copied` swaps the copy symbol for the confirmation.
    func valueRow(
        in tableView: UITableView, identifier: String, title: String, value: String, monospaced: Bool = false,
        charWrapping: Bool = false, copyable: Bool = false, copied: Bool = false
    ) -> UITableViewCell {
        let cell = rowCell(in: tableView, identifier: identifier)
        var config = SecurityPageStyle.valueConfig(theme: theme, traitCollection: traitCollection, title, secondary: value)
        if monospaced {
            config.secondaryTextProperties.font = ShinTypography.font(
                for: .monoMeta, category: traitCollection.preferredContentSizeCategory)
        }
        if charWrapping { config.secondaryTextProperties.lineBreakMode = .byCharWrapping }
        cell.contentConfiguration = config
        if copyable {
            setAccessory(copied ? .status(L10n.Common.copied) : .symbol("doc.on.doc", identifier: "settings.copy"), on: cell)
            cell.selectionStyle = .default
        }
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = "\(title), \(value)"
        cell.accessibilityTraits = copyable ? [.button] : [.staticText]
        cell.accessibilityHint = copyable ? L10n.Settings.copiesValue : nil
        cell.accessibilityValue = copyable && copied ? L10n.Common.copied : nil
        return cell
    }

    /// A plain text row: a headline with an optional second line.
    func textRow(
        in tableView: UITableView, identifier: String, text: String, secondary: String? = nil,
        color: ShinColor? = nil
    ) -> UITableViewCell {
        let cell = rowCell(in: tableView, identifier: identifier)
        cell.contentConfiguration = SecurityPageStyle.textConfig(
            theme: theme, traitCollection: traitCollection, text, color: (color ?? theme.text).uiColor,
            secondary: secondary)
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = secondary.map { "\(text), \($0)" } ?? text
        cell.accessibilityTraits = [.staticText]
        return cell
    }

    /// Sentence-case section header in the theme's secondary colour.
    func groupedHeader(in tableView: UITableView, slug: String, text: String) -> UIView {
        let view = SecurityPageStyle.headerView(
            theme: theme, in: tableView, reuseIdentifier: "\(slug).header", text: text, traitCollection: traitCollection,
            accessibilityIdentifier: "\(slug).header")
        view.accessibilityTraits = .header
        return view
    }

    func groupedFooter(in tableView: UITableView, slug: String, section: Int, text: String) -> UIView {
        let view = SecurityPageStyle.footnoteView(
            theme: theme, in: tableView, reuseIdentifier: "\(slug).footer", text: text, traitCollection: traitCollection,
            accessibilityIdentifier: "\(slug).footer.\(section)")
        return view
    }

    /// Modal root (first in its navigation stack): a Done button that stays on screen (M126). Pushed pages keep
    /// the system Back button and get nothing.
    func installDoneIfModalRoot(identifier: String, action: @escaping () -> Void) {
        guard let navigationController, navigationController.viewControllers.first === self else { return }
        guard navigationItem.rightBarButtonItem == nil else { return }
        let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { _ in action() })
        done.accessibilityIdentifier = identifier
        navigationItem.rightBarButtonItem = done
        navigationItem.shinNeverMinimizeBar()
    }
}
#endif

#if canImport(UIKit)
/// A Settings page that can change theme while it is open.
@MainActor
public protocol SettingsThemeApplying: AnyObject {
    func apply(theme: ShinTheme)
}

/// F2b (#752): pushes a new theme into an open Settings stack. Settings ▸ Appearance changes the theme while
/// Settings is open; every page in the stack (and a sheet it presented) takes it, so going back shows no old colours.
@MainActor
public enum SettingsThemeRefresh {
    public static func apply(_ theme: ShinTheme, to navigation: UINavigationController) {
        for page in navigation.viewControllers {
            (page as? SettingsThemeApplying)?.apply(theme: theme)
        }
        if let presented = navigation.presentedViewController as? UINavigationController {
            apply(theme, to: presented)
        } else {
            (navigation.presentedViewController as? SettingsThemeApplying)?.apply(theme: theme)
        }
    }
}
#endif
