import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// One computer's notification setup (NR-68 round 2): its status and
/// actions live here, pushed from the computers list. The failure reason
/// is the status section's footer; turning notifications off for this
/// computer is a destructive row in its own section, behind a confirmation.
@MainActor
public final class NotificationHostViewController: SettingsListViewController {
    /// "Copy pairing code" confirms in its row (it gave no feedback, F2b).
    private var copiedPairingCode = false
    public let model: NotificationSettingsModel
    public let hostId: String

    private var pollTimer: Timer?
    private var observerToken: UUID?

    private enum Section: CaseIterable {
        case status
        case destructive
    }

    private enum Row {
        case statusValue(NotificationHostStatus)
        case backgroundNotice
        case progressDetail(text: String)
        case viewProgress
        case install(title: String)
        case check
        case otherPairings(count: Int)
        case pair
        case copyPair
        case turnOff
    }

    // UITableView may request cells after the visible model subscription has ended.
    // Keep section counts, row identities and footers from the same reload.
    private var tableSnapshot: [(section: Section, rows: [Row], footer: String?)] = []

    private var sections: [Section] {
        var result: [Section] = [.status]
        if model.allowed && model.configured { result.append(.destructive) }
        return result
    }

    public init(theme: ShinTheme, model: NotificationSettingsModel, hostId: String) {
        self.model = model
        self.hostId = hostId
        super.init(theme: theme)
        title = model.hosts.first(where: { $0.id == hostId })?.name ?? hostId
        navigationItem.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override func viewDidLoad() {
        super.viewDidLoad()
        tableView.accessibilityIdentifier = "notifications.host-page.table"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "notifications.host-page.cell")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "notifications.host-page.footer")
        tableView.sectionFooterHeight = UITableView.automaticDimension
        tableView.estimatedSectionFooterHeight = ShinHitSize.touch
        reloadTable()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.reloadTable()
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(appDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(appWillEnterForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if observerToken == nil {
            observerToken = model.addChangeObserver { [weak self] in
                guard let self else { return }
                self.reloadTable()
                self.startPollingIfNeeded()
            }
        }
        reloadTable()
        model.isForeground = true
        startPollingIfNeeded()
    }

    public override func languageDidChange() {
        rebuildSnapshot()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let observerToken {
            model.removeChangeObserver(observerToken)
            self.observerToken = nil
        }
        stopPolling()
    }

    @objc private func appDidEnterBackground() {
        model.isForeground = false
        stopPolling()
    }

    @objc private func appWillEnterForeground() {
        model.isForeground = true
        startPollingIfNeeded()
        Task { @MainActor [weak self] in await self?.pollOnce() }
    }

    private var needsPolling: Bool {
        switch model.status(for: hostId) {
        case .queued, .running: return true
        case .notSetUp, .ready, .readyWithNote, .failed: return false
        }
    }

    private func startPollingIfNeeded() {
        guard pollTimer == nil, needsPolling else { return }
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.pollOnce() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func pollOnce() async {
        await model.refreshHostProgress(hostId: hostId)
        reloadTable()
        if !needsPolling { stopPolling() }
    }

    /// The Set up / Retry row was tapped.
    public func activateSetup() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await self.model.requestSetup(hostId: self.hostId)
            switch outcome {
            case .needsConsent:
                self.presentConsent()
            case .helperSetup, .started, .buyPrompt, .ignored:
                self.reloadTable()
            }
        }
    }

    private func presentConsent() {
        guard let host = model.hosts.first(where: { $0.id == hostId }) else { return }
        let alert = UIAlertController(
            title: NotificationSettingsModel.setupConsentTitle(hostName: host.name),
            message: NotificationSettingsModel.setupConsentMessage,
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel) { [weak self] _ in
            guard let self else { return }
            self.model.cancelConsent(hostId: self.hostId)
            self.reloadTable()
        })
        alert.addAction(UIAlertAction(title: L10n.Settings.setUp, style: .default) { [weak self, model, hostId] _ in
            Task { @MainActor [weak self] in
                await model.confirmSetup(hostId: hostId)
                guard let self else { return }
                self.reloadTable()
                if self.observerToken != nil { self.startPollingIfNeeded() }
            }
        })
        present(alert, animated: true)
    }

    private func presentTurnOffConfirmation() {
        let alert = UIAlertController(
            title: L10n.Settings.turnOffTitle,
            message: L10n.Settings.turnOffMessage(SettingsDeviceCopy.deviceName(for: traitCollection)),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: L10n.Settings.turnOff, style: .destructive) { [weak self, model, hostId] _ in
            Task { @MainActor [weak self] in
                await model.revoke(hostId: hostId)
                guard let self, self.navigationController?.topViewController === self else { return }
                self.reloadTable()
                self.navigationController?.popViewController(animated: true)
            }
        })
        present(alert, animated: true)
    }

    private func rows(in section: Section) -> [Row] {
        switch section {
        case .destructive:
            return [.turnOff]
        case .status:
            let status = model.status(for: hostId)
            var rows: [Row] = [.statusValue(status)]
            let activeBackgroundSetup: Bool = {
                if model.setupTask.isRunning(hostId: hostId) { return true }
                switch status {
                case .running, .queued: return true
                case .notSetUp, .ready, .readyWithNote, .failed: return false
                }
            }()
            if activeBackgroundSetup {
                rows.append(.backgroundNotice)
                if let detail = status.detail, !detail.isEmpty {
                    rows.append(.progressDetail(text: detail))
                }
                rows.append(.viewProgress)
            } else {
                if case .readyWithNote(let detail) = status, !detail.isEmpty {
                    rows.append(.progressDetail(text: detail))
                }
                if model.canSetup(hostId: hostId) {
                    let title: String
                    switch status {
                    case .failed: title = L10n.Settings.retrySetup
                    default: title = L10n.Settings.setUp
                    }
                    rows.append(.install(title: title))
                }
            }
            if model.allowed && model.configured && status != .notSetUp {
                rows.append(.check)
            }
            if model.otherPairingsCount(for: hostId) > 0 {
                rows.append(.otherPairings(count: model.otherPairingsCount(for: hostId)))
            }
            if model.canPair(hostId: hostId) {
                rows.append(.pair)
                if model.canCopyPairingCode(hostId: hostId) { rows.append(.copyPair) }
            }
            return rows
        }
    }

    private func rebuildSnapshot() {
        let failureDetail: String?
        if case .failed(let detail) = model.status(for: hostId) {
            failureDetail = detail
        } else {
            failureDetail = nil
        }
        tableSnapshot = sections.map { section in
            (section, rows(in: section), section == .status ? failureDetail : nil)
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
        tableSnapshot.count
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard tableSnapshot.indices.contains(section) else { return 0 }
        return tableSnapshot[section].rows.count
    }

    private func footerText(for section: Int) -> String? {
        guard tableSnapshot.indices.contains(section) else { return nil }
        return tableSnapshot[section].footer
    }

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard let text = footerText(for: section) else { return nil }
        return SecurityPageStyle.footnoteView(theme: theme, in: tableView, reuseIdentifier: "notifications.host-page.footer",
                                              text: text, traitCollection: traitCollection,
                                              accessibilityIdentifier: "notifications.host-page.footer.label")
    }
    private func configureCell(_ cell: UITableViewCell, identifier: String) {
        applyGroupedCard(to: cell)
        cell.accessibilityIdentifier = identifier
        cell.accessoryType = .none
        cell.accessoryView = nil
        cell.selectionStyle = .none
        // #856: a recycled cell may hold a `UIListContentConfiguration`; clear it before removing subviews so its
        // content view is discarded rather than detached.
        cell.contentConfiguration = nil
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
    }

    /// Action rows use body text like every other Settings row (they were 15pt, F2b).
    private var actionFont: UIFont {
        ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
    }

    private func textConfig(_ text: String, color: UIColor, font: UIFont? = nil, secondary: String? = nil) -> UIListContentConfiguration {
        var config = secondary == nil ? UIListContentConfiguration.cell() : UIListContentConfiguration.subtitleCell()
        config.text = text
        config.textProperties.font = font ?? ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        config.textProperties.color = color
        config.textProperties.lineBreakMode = .byWordWrapping
        if let secondary {
            config.secondaryText = secondary
            config.secondaryTextProperties.font = ShinTypography.font(for: .subheadline, category: traitCollection.preferredContentSizeCategory)
            config.secondaryTextProperties.color = theme.textSecondary.uiColor
            config.secondaryTextProperties.lineBreakMode = .byWordWrapping
        }
        return config
    }

    private func valueConfig(_ text: String, secondary: String?) -> UIListContentConfiguration {
        var config = UIListContentConfiguration.valueCell()
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
            config.prefersSideBySideTextAndSecondaryText = false
        }
        config.text = text
        config.textProperties.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        config.textProperties.color = theme.text.uiColor
        config.textProperties.lineBreakMode = .byWordWrapping
        config.secondaryText = secondary
        config.secondaryTextProperties.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        config.secondaryTextProperties.color = theme.textSecondary.uiColor
        config.secondaryTextProperties.lineBreakMode = .byWordWrapping
        return config
    }

    private func backgroundNoticeConfig() -> UIListContentConfiguration {
        let font = ShinTypography.font(for: .subheadline, category: traitCollection.preferredContentSizeCategory)
        var config = UIListContentConfiguration.cell()
        config.text = L10n.Settings.backgroundSetupNotice
        config.textProperties.font = font
        config.textProperties.color = theme.textSecondary.uiColor
        config.textProperties.lineBreakMode = .byWordWrapping
        config.textProperties.numberOfLines = 0
        config.image = UIImage(
            systemName: "info.circle",
            withConfiguration: UIImage.SymbolConfiguration(font: font, scale: .medium))
        config.imageProperties.tintColor = theme.textSecondary.uiColor
        return config
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let row = row(at: indexPath) else { return UITableViewCell() }
        let cell = tableView.dequeueReusableCell(withIdentifier: "notifications.host-page.cell", for: indexPath)
        switch row {
        case .statusValue(let status):
            configureCell(cell, identifier: "notifications.host.\(hostId).status")
            cell.accessibilityLabel = L10n.Settings.statusValue(status.headline)
            cell.contentConfiguration = valueConfig(L10n.Settings.status, secondary: status.headline)
        case .backgroundNotice:
            configureCell(cell, identifier: "notifications.background-notice")
            cell.accessibilityTraits = [.staticText]
            cell.accessibilityLabel = L10n.Settings.backgroundSetupNotice
            cell.contentConfiguration = backgroundNoticeConfig()
        case .progressDetail(let text):
            configureCell(cell, identifier: "notifications.host.\(hostId).progress-detail")
            cell.accessibilityLabel = text
            cell.contentConfiguration = textConfig(text, color: theme.textSecondary.uiColor, font: ShinTypography.font(for: .subheadline, category: traitCollection.preferredContentSizeCategory))
        case .viewProgress:
            configureCell(cell, identifier: "notifications.progress.\(hostId)")
            cell.selectionStyle = .default
            cell.accessibilityTraits = [.button]
            cell.accessibilityLabel = L10n.Settings.viewProgress
            cell.contentConfiguration = textConfig(L10n.Settings.viewProgress, color: theme.accent.uiColor, font: actionFont)
        case .install(let title):
            configureCell(cell, identifier: "notifications.install.\(hostId)")
            cell.selectionStyle = .default
            cell.accessibilityTraits = [.button]
            cell.accessibilityLabel = title
            cell.contentConfiguration = textConfig(title, color: theme.accent.uiColor, font: actionFont)
        case .check:
            configureCell(cell, identifier: "notifications.check.\(hostId)")
            cell.selectionStyle = .default
            cell.accessibilityTraits = [.button]
            cell.accessibilityLabel = L10n.Settings.checkStatus
            cell.contentConfiguration = textConfig(L10n.Settings.checkStatus, color: theme.accent.uiColor, font: actionFont)
        case .otherPairings(let count):
            configureCell(cell, identifier: "notifications.other-pairings.\(hostId)")
            cell.selectionStyle = .default
            cell.accessibilityTraits = [.button]
            cell.accessibilityLabel = L10n.Settings.otherPairingsCount(count)
            cell.contentConfiguration = valueConfig(L10n.Settings.otherPairings, secondary: "\(count)")
            cell.accessoryType = .disclosureIndicator
        case .pair:
            configureCell(cell, identifier: "notifications.pair.\(hostId)")
            cell.selectionStyle = .default
            cell.accessibilityTraits = [.button]
            cell.accessibilityLabel = L10n.Settings.generateCode
            cell.contentConfiguration = textConfig(L10n.Settings.generateCode, color: theme.accent.uiColor, font: actionFont)
        case .copyPair:
            configureCell(cell, identifier: "notifications.copy-pair.\(hostId)")
            cell.selectionStyle = .default
            cell.accessibilityTraits = [.button]
            cell.accessibilityLabel = L10n.Settings.copyCode
            cell.contentConfiguration = textConfig(L10n.Settings.copyCode, color: theme.text.uiColor, font: actionFont)
            setAccessory(copiedPairingCode ? .status(L10n.Common.copied) : .symbol("doc.on.doc", identifier: "settings.copy"), on: cell)
        case .turnOff:
            configureCell(cell, identifier: "notifications.revoke.\(hostId)")
            cell.selectionStyle = .default
            cell.accessibilityTraits = [.button]
            cell.accessibilityLabel = L10n.Settings.turnOffForComputer
            cell.contentConfiguration = textConfig(L10n.Settings.turnOffForComputer, color: theme.error.uiColor, font: actionFont)
        }
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard let row = row(at: indexPath) else { return }
        tableView.deselectRow(at: indexPath, animated: true)
        switch row {
        case .install:
            activateSetup()
        case .viewProgress:
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.model.refreshHostProgress(hostId: self.hostId)
                self.reloadTable()
            }
        case .check:
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.model.checkHostStatus(hostId: self.hostId)
                self.reloadTable()
            }
        case .otherPairings:
            model.activateOtherPairings(hostId: hostId)
        case .pair:
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.model.pair(hostId: self.hostId)
                self.reloadTable()
            }
        case .copyPair:
            model.copyPairingCode(hostId: hostId)
            copiedPairingCode = true
            reloadTable()
            UIAccessibility.post(notification: .announcement, argument: L10n.Common.copied)
        case .turnOff:
            presentTurnOffConfirmation()
        case .statusValue, .backgroundNotice, .progressDetail:
            break
        }
    }
}
#endif
