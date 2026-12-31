#if canImport(UIKit)
import Foundation
import ShinDesign
import ShinL10n
import UIKit

/// Server info (F2 #752): a standard grouped Settings page. Status and address, the host's numbers, then Live
/// Activity. The navigation bar owns the title and Done; the address, host name and working directory copy on tap.
@MainActor
public final class ServerInfoViewController: SettingsListViewController {
    public let model: ServerInfoModel
    public let liveModel: LiveTaskStatusModel?
    public var onClose: (() -> Void)?
    public let refreshControl = UIRefreshControl()
    public var scrollView: UIScrollView { tableView }

    enum Row: Equatable {
        case status, address, loading, error(String), retry
        case metric(id: String, title: String, value: String, mono: Bool, copyable: Bool)
        case liveOther, liveSwitch, liveMessage, liveError(String), liveAuto, liveToggle(String)
    }

    private enum Group: Equatable { case status, host, live }

    // Keep section counts, row identities, headers and footers from the same reload.
    private var tableSnapshot: [(group: Group, rows: [Row], header: String?, footer: String?)] = []

    private let copyText: (String) -> Void
    /// The row whose value was copied last; it shows "Copied" until another is.
    private var copiedRow: String?
    private var serverObserverToken: UUID?
    private var liveObserverToken: UUID?
    private var livePollTimer: Timer?
    private var pollTicks = 0

    public init(
        theme: ShinTheme,
        model: ServerInfoModel,
        liveModel: LiveTaskStatusModel? = nil,
        copyText: @escaping (String) -> Void = { UIPasteboard.general.string = $0 },
        onClose: (() -> Void)? = nil
    ) {
        self.model = model
        self.liveModel = liveModel
        self.copyText = copyText
        self.onClose = onClose
        super.init(theme: theme)
    }

    public override func languageDidChange() {
        title = L10n.Settings.ServerInfo.title
        rebuildSnapshot()
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.ServerInfo.title
        navigationItem.largeTitleDisplayMode = .never
        view.accessibilityIdentifier = "serverInfo.page"
        tableView.accessibilityIdentifier = "serverInfo.scroll"
        SecurityPageStyle.installHeaderFooter(tableView, slug: "serverInfo")

        refreshControl.tintColor = theme.textSecondary.uiColor
        refreshControl.accessibilityIdentifier = "serverInfo.refresh"
        refreshControl.addAction(UIAction { [weak self] _ in
            self?.handleRefresh()
        }, for: .valueChanged)
        tableView.refreshControl = refreshControl

        reloadTable()
        serverObserverToken = model.addChangeObserver { [weak self] in
            self?.reloadTable()
        }
        if let liveModel {
            liveObserverToken = liveModel.addChangeObserver { [weak self] in
                self?.reloadTable()
                self?.updateLivePolling()
            }
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.reloadTable()
        }
        updateLivePolling()
        installDoneIfModalRoot(identifier: "serverInfo.done") { [weak self] in self?.close() }
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadTable()
        installDoneIfModalRoot(identifier: "serverInfo.done") { [weak self] in self?.close() }
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if model.status.kind == .unknown {
            let model = model
            Task { @MainActor in await model.refresh(silent: true) }
        }
    }

    isolated deinit {
        livePollTimer?.invalidate()
        if let serverObserverToken { model.removeChangeObserver(serverObserverToken) }
        if let liveObserverToken, let liveModel {
            liveModel.removeChangeObserver(liveObserverToken)
        }
    }

    // MARK: rows

    private var statusRows: [Row] {
        var rows: [Row] = [.status, .address]
        if model.status.kind == .checking { rows.append(.loading) }
        if let message = model.status.message { rows += [.error(message), .retry] }
        return rows
    }

    private var hostRows: [Row] {
        guard let snapshot = model.status.snapshot else { return [] }
        func blank(_ value: String) -> String {
            value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "-" : value
        }
        var rows: [Row] = [
            .metric(id: "host", title: L10n.Settings.ServerInfo.host, value: snapshot.hostname, mono: true, copyable: true),
            .metric(id: "os", title: L10n.Settings.ServerInfo.os, value: snapshot.osInfo, mono: false, copyable: false),
            .metric(id: "uptime", title: L10n.Settings.ServerInfo.uptime, value: snapshot.uptime, mono: false, copyable: false),
            .metric(id: "cpu", title: L10n.Settings.ServerInfo.cpuLoad, value: blank(snapshot.loadAverage), mono: true, copyable: false),
            .metric(id: "memory", title: L10n.Settings.ServerInfo.memory, value: blank(snapshot.memoryUsage), mono: true, copyable: false),
            .metric(id: "disk", title: L10n.Settings.ServerInfo.disk, value: blank(snapshot.diskUsage), mono: true, copyable: false),
        ]
        if !snapshot.workingDirectory.isEmpty {
            rows.append(.metric(
                id: "workdir", title: L10n.Settings.ServerInfo.workingDir, value: snapshot.workingDirectory, mono: true, copyable: true))
        }
        return rows
    }

    private var liveRows: [Row] {
        guard let liveModel, liveModel.isVisible else { return [] }
        if liveModel.isFollowingOther { return [.liveOther, .liveSwitch] }
        var rows: [Row] = [.liveMessage]
        if let error = liveModel.error { rows.append(.liveError(error)) }
        if liveModel.showsAutoSwitch { rows.append(.liveAuto) }
        if let title = liveModel.toggleTitle { rows.append(.liveToggle(title)) }
        return rows
    }

    private var groups: [(group: Group, rows: [Row])] {
        [(Group.status, statusRows), (Group.host, hostRows), (Group.live, liveRows)].filter { !$0.1.isEmpty }
            .map { (group: $0.0, rows: $0.1) }
    }

    private var statusColor: ShinColor {
        switch model.status.kind {
        case .online: return theme.success
        case .failed: return theme.danger
        case .unverified: return theme.warning
        case .checking: return theme.textSecondary
        case .unknown: return theme.textSecondary
        }
    }

    private func rebuildSnapshot() {
        tableSnapshot = groups.map { entry in
            let header: String?
            switch entry.group {
            case .status: header = nil
            case .host: header = L10n.Settings.ServerInfo.host
            case .live: header = L10n.Settings.ServerInfo.liveActivity
            }
            let footer: String? = (entry.group == .status && model.status.kind == .unknown && model.status.message == nil)
                ? L10n.Settings.ServerInfo.pullToRefresh
                : nil
            return (entry.group, entry.rows, header, footer)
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

    public override func numberOfSections(in tableView: UITableView) -> Int { tableSnapshot.count }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard tableSnapshot.indices.contains(section) else { return 0 }
        return tableSnapshot[section].rows.count
    }

    public override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard tableSnapshot.indices.contains(section),
              let text = tableSnapshot[section].header else { return nil }
        return groupedHeader(in: tableView, slug: "serverInfo", text: text)
    }

    public func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        guard tableSnapshot.indices.contains(section) else { return UITableView.automaticDimension }
        return tableSnapshot[section].group == .status ? CGFloat(ShinSpacing.sm) : UITableView.automaticDimension
    }

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard tableSnapshot.indices.contains(section),
              let text = tableSnapshot[section].footer else { return nil }
        return groupedFooter(in: tableView, slug: "serverInfo", section: section, text: text)
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let row = row(at: indexPath) else { return UITableViewCell() }
        switch row {
        case .status:
            let cell = rowCell(in: tableView, identifier: "serverInfo.statusCell")
            var config = SecurityPageStyle.valueConfig(
                theme: theme, traitCollection: traitCollection, model.target.name, secondary: model.status.statusText)
            config.textProperties.font = ShinTypography.font(
                for: .headline, category: traitCollection.preferredContentSizeCategory)
            config.secondaryTextProperties.color = statusColor.uiColor
            cell.contentConfiguration = config
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = "\(model.target.name), \(model.status.statusText)"
            cell.accessibilityTraits = [.staticText]
            return cell
        case .address:
            return valueRow(
                in: tableView, identifier: "serverInfo.address", title: L10n.Settings.ServerInfo.address, value: model.target.address,
                monospaced: true, charWrapping: true, copyable: true, copied: copiedRow == "serverInfo.address")
        case .loading:
            let cell = textRow(
                in: tableView, identifier: "serverInfo.loading", text: L10n.Settings.ServerInfo.refreshing,
                color: theme.textSecondary)
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.color = theme.textSecondary.uiColor
            spinner.startAnimating()
            cell.accessoryView = spinner
            return cell
        case .error(let message):
            return textRow(in: tableView, identifier: "serverInfo.error", text: message, color: theme.danger)
        case .retry:
            return actionRow(
                in: tableView, identifier: "serverInfo.retry", title: L10n.Common.tryAgain,
                accessory: .symbol("arrow.clockwise", identifier: "serverInfo.retry.symbol"))
        case .metric(let id, let title, let value, let mono, let copyable):
            let identifier = "serverInfo.metric.\(id)"
            return valueRow(
                in: tableView, identifier: identifier, title: title, value: value, monospaced: mono,
                charWrapping: id == "workdir", copyable: copyable, copied: copiedRow == identifier)
        case .liveOther:
            return textRow(
                in: tableView, identifier: "serverInfo.live.other", text: L10n.Settings.ServerInfo.liveActivity,
                secondary: liveModel?.otherHostText)
        case .liveSwitch:
            return actionRow(
                in: tableView, identifier: "serverInfo.live.switch", title: liveModel?.switchActionTitle ?? L10n.Settings.ServerInfo.switchAction,
                enabled: liveModel?.busy != true)
        case .liveMessage:
            let following = liveModel?.isFollowing == true
            return textRow(
                in: tableView, identifier: "serverInfo.live.message",
                text: following ? (liveModel?.titleText ?? "") : (liveModel?.messageText ?? ""),
                secondary: following ? liveModel?.messageText : nil,
                color: following ? theme.text : theme.textSecondary)
        case .liveError(let message):
            return textRow(in: tableView, identifier: "serverInfo.live.error", text: message, color: theme.danger)
        case .liveAuto:
            let cell = rowCell(in: tableView, identifier: "serverInfo.live.autoCell")
            SecurityPageStyle.embedSwitchRow(
                in: cell, theme: theme, traitCollection: traitCollection, title: L10n.Settings.ServerInfo.showAutomatically,
                subtitle: liveModel?.autoSubtitle, isOn: liveModel?.autoOn ?? false,
                switchAccessibilityIdentifier: "serverInfo.live.auto",
                onToggle: { [weak self] on in
                    guard let live = self?.liveModel else { return }
                    Task { @MainActor in await live.setAuto(on) }
                })
            return cell
        case .liveToggle(let title):
            return actionRow(
                in: tableView, identifier: "serverInfo.live.toggle", title: title, enabled: liveModel?.busy != true)
        }
    }

    public func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        guard let row = row(at: indexPath) else { return false }
        switch row {
        case .address, .retry: return true
        case .metric(_, _, _, _, let copyable): return copyable
        case .liveSwitch, .liveToggle: return liveModel?.busy != true
        default: return false
        }
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let row = row(at: indexPath) else { return }
        switch row {
        case .address:
            copy(model.target.address, row: "serverInfo.address")
        case .metric(let id, _, let value, _, true):
            copy(value, row: "serverInfo.metric.\(id)")
        case .retry:
            triggerExplicitRefresh()
        case .liveSwitch, .liveToggle:
            guard let liveModel, !liveModel.busy else { return }
            Task { @MainActor [weak liveModel] in await liveModel?.change() }
        default:
            break
        }
    }

    private func copy(_ value: String, row: String) {
        copyText(value)
        copiedRow = row
        reloadTable()
        UIAccessibility.post(notification: .announcement, argument: L10n.Common.copied)
    }

    private func handleRefresh() {
        let model = model
        let live = liveModel
        Task { @MainActor [weak self] in
            await model.refresh(silent: false)
            if let live { await live.refresh() }
            self?.refreshControl.endRefreshing()
            self?.updateLivePolling()
        }
    }

    public func refresh(silent: Bool) async {
        await model.refresh(silent: silent)
        if let liveModel { await liveModel.refresh() }
        updateLivePolling()
    }

    private func triggerExplicitRefresh() {
        let model = model
        let live = liveModel
        Task { @MainActor [weak self] in
            await model.refresh(silent: false)
            if let live { await live.refresh() }
            self?.refreshControl.endRefreshing()
            self?.updateLivePolling()
        }
    }

    private func updateLivePolling() {
        guard let liveModel, liveModel.needsStartingPoll else {
            stopLivePolling()
            return
        }
        guard livePollTimer == nil else { return }
        pollTicks = 0
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleLivePollTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        livePollTimer = timer
    }

    private func handleLivePollTick() {
        pollTicks += 1
        if pollTicks > 20 {
            stopLivePolling()
            return
        }
        guard let liveModel else { return }
        Task { @MainActor [weak self] in
            await liveModel.refresh()
            self?.updateLivePolling()
        }
    }

    private func stopLivePolling() {
        livePollTimer?.invalidate()
        livePollTimer = nil
        pollTicks = 0
    }

    public func close() {
        let handled = onClose != nil
        onClose?()
        if let navigationController, navigationController.viewControllers.first !== self {
            navigationController.popViewController(animated: false)
        } else if !handled, presentingViewController != nil {
            dismiss(animated: true)
        }
    }
}
#endif
