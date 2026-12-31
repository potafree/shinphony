#if canImport(UIKit)
import ShinDesign
import ShinL10n
import ShinModels
import UIKit

/// Customize the terminal key bar (U14/U15): an inset-grouped table in editing mode with native drag reordering
/// inside Pinned Right (max 3), inside Active keys, and across Pinned Right <-> Active keys (auto-spilling a 4th
/// pinned item to the top of Active keys), plus insert/delete controls, Available keys, Custom actions and Reset.
@MainActor
public final class KeyBarSettingsViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    public enum Section: Int, CaseIterable {
        case pinned, active, available, custom, reset

        public var title: String {
            switch self {
            case .pinned: return L10n.Terminal.pinnedRight
            case .active: return L10n.Terminal.activeKeys
            case .available: return L10n.Terminal.availableKeys
            case .custom: return L10n.Terminal.customActions
            case .reset: return L10n.Common.reset
            }
        }
    }

    public let theme: ShinTheme
    public let model: KeyBarSettingsModel
    public let tableView = UITableView(frame: .zero, style: .insetGrouped)
    /// Notification fired after a successful save and dismissal. Dismissal is owned once by this controller.
    public var onDone: (() -> Void)?
    /// Test seam overriding navigation pop / modal dismiss.
    var dismissSelf: (() -> Void)?
    private var isSavingDone = false

    public init(theme: ShinTheme, model: KeyBarSettingsModel) {
        self.theme = theme
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.shinNeverMinimizeBar() // R7f: the bar holds this page's Save/Done/Cancel (iOS 27 minimization)
        title = L10n.Terminal.keyBar
        // Rows take their fonts from this page's size category (F4 round 2: they read the process-wide one and
        // stayed at the standard size under a per-view category).
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.tableView.reloadData()
        }
        navigationItem.largeTitleDisplayMode = .always
        // F4 (B5): a grouped page; in Light, canvas and raised are the same white and the cards disappeared.
        view.backgroundColor = theme.groupedListBackground.uiColor
        tableView.backgroundColor = theme.groupedListBackground.uiColor
        tableView.register(ShinGroupedHeaderView.self, forHeaderFooterViewReuseIdentifier: ShinGroupedHeaderView.reuseIdentifier)
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = 40
        tableView.sectionFooterHeight = UITableView.automaticDimension
        tableView.estimatedSectionFooterHeight = 32
        tableView.tintColor = theme.accent.uiColor
        tableView.dataSource = self
        tableView.delegate = self
        tableView.isEditing = true
        tableView.allowsSelectionDuringEditing = true
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 44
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
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: L10n.Common.done, style: .done, target: self, action: #selector(doneTapped))
        let add = UIBarButtonItem(barButtonSystemItem: .add, target: self, action: #selector(addCustomTapped))
        add.accessibilityLabel = L10n.Terminal.addCustomAction
        navigationItem.rightBarButtonItems = [navigationItem.rightBarButtonItem!, add]
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.reloadData()
    }

    @objc private func doneTapped() {
        guard !isSavingDone else { return }
        isSavingDone = true
        Task { @MainActor in
            defer { self.isSavingDone = false }
            let saved = await model.save()
            guard saved else {
                tableView.reloadData()
                return
            }
            if let dismissSelf {
                dismissSelf()
            } else if let navigationController, navigationController.viewControllers.count > 1 {
                navigationController.popViewController(animated: true)
            } else {
                dismiss(animated: true)
            }
            onDone?()
        }
    }

    func triggerDoneForTesting() {
        doneTapped()
    }

    @objc private func addCustomTapped() {
        navigationController?.pushViewController(
            CustomActionEditorViewController(theme: theme, model: model, existing: nil), animated: true)
    }

    private func cell(in tableView: UITableView, subtitle: Bool = false) -> UITableViewCell {
        let reuseID = subtitle ? "keybar-custom-cell" : "keybar-cell"
        let cell = tableView.dequeueReusableCell(withIdentifier: reuseID)
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: reuseID)
        cell.backgroundColor = .clear
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = theme.raised.uiColor
        cell.backgroundConfiguration = background
        cell.textLabel?.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        cell.textLabel?.textColor = theme.text.uiColor
        cell.textLabel?.numberOfLines = 0
        cell.textLabel?.lineBreakMode = .byWordWrapping
        cell.textLabel?.adjustsFontForContentSizeCategory = true
        cell.detailTextLabel?.font = ShinTypography.font(for: .subheadline, category: traitCollection.preferredContentSizeCategory)
        cell.detailTextLabel?.textColor = theme.textSecondary.uiColor
        cell.detailTextLabel?.numberOfLines = 0
        cell.detailTextLabel?.adjustsFontForContentSizeCategory = true
        cell.accessoryType = .none
        cell.editingAccessoryType = .none
        return cell
    }

    public func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .pinned: return model.pinnedActions.count
        case .active: return model.activeActions.count
        case .available: return model.availableActions.count
        case .custom: return model.customActions.count
        case .reset: return 1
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

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard let text = footerTitle(forSection: section) else { return nil }
        let footer = tableView.dequeueReusableHeaderFooterView(withIdentifier: "keybar.footer")
            ?? UITableViewHeaderFooterView(reuseIdentifier: "keybar.footer")
        var content = UIListContentConfiguration.groupedFooter()
        content.text = text
        content.textProperties.color = theme.textSecondary.uiColor
        content.textProperties.font = ShinTypography.font(for: .footnote, category: traitCollection.preferredContentSizeCategory)
        footer.contentConfiguration = content
        return footer
    }

    // Not `titleForHeaderInSection`: UIKit would also fill its own label and draw the text twice.
    private func headerTitle(forSection section: Int) -> String? {
        Section(rawValue: section)?.title
    }

    // Not `titleForFooterInSection`: UIKit would also fill its own label and draw the text twice.
    private func footerTitle(forSection section: Int) -> String? {
        switch Section(rawValue: section) {
        case .pinned:
            return L10n.Terminal.pinnedRightFooter
        case .active:
            return L10n.Terminal.toolbarItems(model.totalItemCount, TerminalAccessoryAction.maxActiveItems)
        case .custom where model.customActions.isEmpty:
            return L10n.Terminal.customNoneYet
        default: return nil
        }
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = cell(in: tableView, subtitle: Section(rawValue: indexPath.section) == .custom)
        switch Section(rawValue: indexPath.section) {
        case .pinned:
            let action = model.pinnedActions[indexPath.row]
            cell.textLabel?.text = action.label
            cell.detailTextLabel?.text = TerminalAccessoryAction.requiredDefaultActions.contains(action)
                ? L10n.Terminal.required : nil
            cell.accessibilityLabel = action.label
        case .active:
            let action = model.activeActions[indexPath.row]
            cell.textLabel?.text = action.label
            cell.detailTextLabel?.text = TerminalAccessoryAction.requiredDefaultActions.contains(action)
                ? L10n.Terminal.required : nil
            cell.accessibilityLabel = action.label
        case .available:
            let action = model.availableActions[indexPath.row]
            cell.textLabel?.text = action.label
            cell.detailTextLabel?.text = nil
            cell.accessibilityLabel = action.label
        case .custom:
            let action = model.customActions[indexPath.row]
            cell.textLabel?.text = action.label
            cell.detailTextLabel?.text = action.detail
            cell.accessoryType = .disclosureIndicator
            cell.editingAccessoryType = .disclosureIndicator
            cell.accessibilityLabel = "\(action.label), \(action.detail)"
        case .reset:
            cell.textLabel?.text = L10n.Terminal.resetToolbar
            cell.textLabel?.textColor = theme.danger.uiColor
            cell.detailTextLabel?.text = nil
            cell.accessibilityLabel = L10n.Terminal.resetToolbar
        case nil:
            break
        }
        return cell
    }

    public func tableView(
        _ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath
    ) -> UITableViewCell.EditingStyle {
        switch Section(rawValue: indexPath.section) {
        case .pinned:
            let action = model.pinnedActions[indexPath.row]
            return TerminalAccessoryAction.requiredDefaultActions.contains(action) ? .none : .delete
        case .active:
            let action = model.activeActions[indexPath.row]
            return TerminalAccessoryAction.requiredDefaultActions.contains(action) ? .none : .delete
        case .available:
            return model.canAddMore ? .insert : .none
        case .custom:
            return .delete
        case .reset, nil:
            return .none
        }
    }

    public func tableView(
        _ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath
    ) -> Bool { Section(rawValue: indexPath.section) != .reset }

    public func tableView(
        _ tableView: UITableView, canMoveRowAt indexPath: IndexPath
    ) -> Bool {
        switch Section(rawValue: indexPath.section) {
        case .pinned, .active, .custom: return true
        default: return false
        }
    }

    public func tableView(
        _ tableView: UITableView,
        targetIndexPathForMoveFromRowAt sourceIndexPath: IndexPath,
        toProposedIndexPath proposedDestinationIndexPath: IndexPath
    ) -> IndexPath {
        guard let sourceSection = Section(rawValue: sourceIndexPath.section) else {
            return sourceIndexPath
        }
        switch sourceSection {
        case .pinned, .active:
            switch Section(rawValue: proposedDestinationIndexPath.section) {
            case .pinned:
                if sourceSection == .active && model.pinnedActions.count >= TerminalAccessoryAction.maxPinnedItems {
                    let row = max(0, min(proposedDestinationIndexPath.row, TerminalAccessoryAction.maxPinnedItems - 1))
                    return IndexPath(row: row, section: Section.pinned.rawValue)
                }
                return proposedDestinationIndexPath
            case .active:
                return proposedDestinationIndexPath
            default:
                let lastRow = max(0, model.activeActions.count - (sourceSection == .active ? 1 : 0))
                return IndexPath(row: lastRow, section: Section.active.rawValue)
            }
        case .custom:
            let maxRow = max(0, model.customActions.count - 1)
            if proposedDestinationIndexPath.section < Section.custom.rawValue {
                return IndexPath(row: 0, section: Section.custom.rawValue)
            }
            if proposedDestinationIndexPath.section > Section.custom.rawValue {
                return IndexPath(row: maxRow, section: Section.custom.rawValue)
            }
            return IndexPath(row: max(0, min(proposedDestinationIndexPath.row, maxRow)), section: Section.custom.rawValue)
        default:
            return sourceIndexPath
        }
    }

    public func tableView(
        _ tableView: UITableView, moveRowAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath
    ) {
        guard let src = Section(rawValue: sourceIndexPath.section),
              let dst = Section(rawValue: destinationIndexPath.section) else { return }
        switch (src, dst) {
        case (.pinned, .pinned):
            _ = model.movePinned(from: sourceIndexPath.row, to: destinationIndexPath.row)
        case (.active, .active):
            _ = model.moveActive(from: sourceIndexPath.row, to: destinationIndexPath.row)
        case (.pinned, .active):
            _ = model.moveBetweenPinnedAndActive(
                fromSection: .pinned, fromIndex: sourceIndexPath.row,
                toSection: .active, toIndex: destinationIndexPath.row)
            reloadAfterCrossSectionMove()
        case (.active, .pinned):
            _ = model.moveBetweenPinnedAndActive(
                fromSection: .active, fromIndex: sourceIndexPath.row,
                toSection: .pinned, toIndex: destinationIndexPath.row)
            reloadAfterCrossSectionMove()
        case (.custom, .custom):
            _ = model.moveCustom(from: sourceIndexPath.row, to: destinationIndexPath.row)
        default:
            reloadAfterCrossSectionMove()
        }
    }

    private func reloadAfterCrossSectionMove() {
        if tableView.window == nil {
            tableView.reloadData()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.tableView.reloadData()
            }
        }
    }

    public func tableView(
        _ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath
    ) {
        switch (Section(rawValue: indexPath.section), editingStyle) {
        case (.pinned, .delete):
            _ = model.removePinned(at: indexPath.row)
            tableView.reloadData()
        case (.active, .delete):
            _ = model.removeActive(model.activeActions[indexPath.row])
            tableView.reloadData()
        case (.available, .insert):
            _ = model.addAvailable(model.availableActions[indexPath.row])
            tableView.reloadData()
        case (.custom, .delete):
            _ = model.deleteCustom(id: model.customActions[indexPath.row].id)
            tableView.reloadData()
        default:
            break
        }
    }

    public func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        switch Section(rawValue: indexPath.section) {
        case .custom, .reset: return indexPath
        default: return nil
        }
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch Section(rawValue: indexPath.section) {
        case .custom:
            navigationController?.pushViewController(
                CustomActionEditorViewController(
                    theme: theme, model: model, existing: model.customActions[indexPath.row]),
                animated: true)
        case .reset:
            model.reset()
            tableView.reloadData()
        default:
            break
        }
    }
}
#endif
