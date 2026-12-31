import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import ShinPairing
import UIKit

/// The per-computer Hook page (NR-70): helper status and its one action
/// (check / install / update / continue), the failure caption as the
/// section footer, and the cleanup (security) status — reachable without
/// biometrics and bound to this computer's target. All behaviour lives in
/// `HookSetupModel`; a failed read-only check clears its claims and never
/// installs, and a pending install cannot be duplicated.
@MainActor
public final class HookHostViewController: SettingsListViewController {
    public let model: HookSetupModel
    public let summary: TargetBoundSecuritySummary
    public let hostName: String

    private let onNotifications: () -> Void
    private let onSecureLogin: () -> Void
    private let onContinue: (() -> Void)?

    private enum Section: CaseIterable {
        case helper
        case computer
    }

    private enum Row {
        case status(shortLabel: String)
        case progress(String)
        case action(title: String)
        case continueRow
        case notifications
        case cleanup
    }

    // Keep section counts, row identities, headers and footers consistent across
    // async Hook status checks and installs.
    private var tableSnapshot: [(section: Section, rows: [Row], header: String?, footer: String?)] = []

    public init(
        theme: ShinTheme,
        model: HookSetupModel,
        summary: TargetBoundSecuritySummary,
        hostName: String = L10n.Settings.Security.hook,
        onNotifications: @escaping () -> Void,
        onSecureLogin: @escaping () -> Void,
        onContinue: (() -> Void)? = nil
    ) {
        self.model = model
        self.summary = summary
        self.hostName = hostName
        self.onNotifications = onNotifications
        self.onSecureLogin = onSecureLogin
        self.onContinue = onContinue
        super.init(theme: theme)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override func languageDidChange() {
        rebuildSnapshot()
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = hostName
        navigationItem.title = hostName
        tableView.accessibilityIdentifier = "hook.table"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "hook.cell")
        SecurityPageStyle.installHeaderFooter(tableView, slug: "hook")
        reloadTable()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.reloadTable()
        }
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadTable()
    }

    private func rows(in section: Section) -> [Row] {
        switch section {
        case .computer:
            return [.notifications, .cleanup]
        case .helper:
            var rows: [Row] = [.status(shortLabel: model.status.shortLabel)]
            if let progress = model.progress { rows.append(.progress(progress)) }
            if model.offersContinue {
                rows.append(.continueRow)
            } else if let action = model.primaryAction {
                let title: String
                switch action {
                case .install: title = L10n.Settings.Security.installHook
                case .update: title = L10n.Settings.Security.updateHook
                case .retry: title = L10n.Settings.Security.checkHook
                }
                rows.append(.action(title: title))
            }
            return rows
        }
    }

    private func footerText(for section: Section) -> String? {
        guard section == .helper else { return nil }
        if let text = model.notReadyAfterInstall ?? model.caption {
            return text
        }
        if let errorMessage = model.errorMessage {
            if errorMessage == HookSetupModel.message(for: HookInstallError("local_network_denied")) {
                return "\(L10n.Wiring.localNetworkOff)\n\(L10n.Wiring.localNetworkNextStep)"
            }
            return errorMessage
        }
        if model.status.state == .unknown, !model.status.usable {
            return L10n.Settings.Security.hookCheckFailed
        }
        return nil
    }

    private func rebuildSnapshot() {
        tableSnapshot = Section.allCases.map { section in
            let header = section == .helper ? L10n.Settings.Security.hook : nil
            return (section, rows(in: section), header, footerText(for: section))
        }
    }

    private func reloadTable() {
        rebuildSnapshot()
        tableView.reloadData()
    }

    private func row(at indexPath: IndexPath) -> Row? {
        guard tableSnapshot.indices.contains(indexPath.section) else { return nil }
        let rows = tableSnapshot[indexPath.section].rows
        guard rows.indices.contains(indexPath.row) else { return nil }
        return rows[indexPath.row]
    }

    public override func numberOfSections(in tableView: UITableView) -> Int {
        rebuildSnapshot()
        return tableSnapshot.count
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard tableSnapshot.indices.contains(section) else { return 0 }
        return tableSnapshot[section].rows.count
    }

    public override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard tableSnapshot.indices.contains(section),
              let header = tableSnapshot[section].header else { return nil }
        return SecurityPageStyle.headerView(theme: theme, in: tableView, reuseIdentifier: "hook.header",
                                              text: header, traitCollection: traitCollection,
                                              accessibilityIdentifier: "hook.header.\(section)")
    }

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard tableSnapshot.indices.contains(section),
              let text = tableSnapshot[section].footer else { return nil }
        return SecurityPageStyle.footnoteView(theme: theme, in: tableView, reuseIdentifier: "hook.footer",
                                              text: text, traitCollection: traitCollection,
                                              accessibilityIdentifier: "hook.footer.\(section)")
    }


    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let row = row(at: indexPath) else { return UITableViewCell() }
        let cell = tableView.dequeueReusableCell(withIdentifier: "hook.cell", for: indexPath)
        switch row {
        case .status(let shortLabel):
            SecurityPageStyle.configureCell(cell, theme: theme, identifier: "hook.status")
            cell.accessibilityLabel = L10n.Settings.Security.hookValue(shortLabel)
            cell.contentConfiguration = SecurityPageStyle.valueConfig(
                theme: theme, traitCollection: traitCollection, L10n.Settings.Security.hook,
                secondary: shortLabel)
        case .progress(let text):
            SecurityPageStyle.configureCell(cell, theme: theme, identifier: "hook.progress")
            cell.accessibilityLabel = text
            cell.contentConfiguration = SecurityPageStyle.textConfig(
                theme: theme, traitCollection: traitCollection, text,
                color: theme.textSecondary.uiColor)
        case .action(let title):
            SecurityPageStyle.configureCell(cell, theme: theme, identifier: "hook.action")
            cell.selectionStyle = model.busy ? .none : .default
            cell.accessibilityTraits = model.busy ? [.button, .notEnabled] : [.button]
            cell.accessibilityLabel = title
            cell.contentConfiguration = SecurityPageStyle.textConfig(
                theme: theme, traitCollection: traitCollection, title,
                color: theme.accent.uiColor)
        case .continueRow:
            SecurityPageStyle.configureCell(cell, theme: theme, identifier: "hook.continue")
            cell.selectionStyle = .default
            cell.accessibilityTraits = [.button]
            cell.accessibilityLabel = L10n.Common.continueAction
            cell.contentConfiguration = SecurityPageStyle.textConfig(
                theme: theme, traitCollection: traitCollection, L10n.Common.continueAction,
                color: theme.accent.uiColor)
        case .notifications:
            SecurityPageStyle.configureCell(cell, theme: theme, identifier: "hook.notifications")
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            cell.accessibilityLabel = L10n.Settings.Security.taskNotifications
            cell.contentConfiguration = SecurityPageStyle.textConfig(
                theme: theme, traitCollection: traitCollection, L10n.Settings.Security.taskNotifications,
                color: theme.text.uiColor)
        case .cleanup:
            SecurityPageStyle.configureCell(cell, theme: theme, identifier: "hook.cleanup")
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            let title = summary.summary?.title ?? L10n.Settings.Security.sshLogin
            let status = summary.summary?.status ?? L10n.Settings.Security.notSetUp
            cell.accessibilityLabel = "\(title), \(status)"
            cell.contentConfiguration = SecurityPageStyle.textConfig(
                theme: theme, traitCollection: traitCollection, title,
                color: theme.text.uiColor, secondary: status)
        }
        return cell
    }

    private func presentInstallConfirmation() {
        let alert = UIAlertController(
            title: L10n.Settings.Security.installOn(hostName),
            message: obsHookInstallMessage,
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel) { [weak self] _ in
            self?.model.cancelInstall()
        })
        alert.addAction(UIAlertAction(title: L10n.Settings.Security.install, style: .default) { [weak self, model] _ in
            Task { @MainActor [weak self] in
                await model.confirmInstall()
                self?.reloadTable()
            }
        })
        present(alert, animated: true)
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let row = row(at: indexPath) else { return }
        switch row {
        case .action:
            guard !model.busy else { return }
            switch model.primaryAction {
            case .retry:
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    await self.model.retry()
                    self.reloadTable()
                }
            case .install, .update:
                model.requestInstall()
                if model.confirmingInstall { presentInstallConfirmation() }
            case nil:
                break
            }
        case .continueRow:
            if let onContinue {
                onContinue()
            } else {
                navigationController?.popViewController(animated: true)
            }
        case .notifications:
            onNotifications()
        case .cleanup:
            onSecureLogin()
        case .status, .progress:
            break
        }
    }
}

public var obsHookInstallMessage: String { L10n.Settings.Security.hookInstalled }
#endif
