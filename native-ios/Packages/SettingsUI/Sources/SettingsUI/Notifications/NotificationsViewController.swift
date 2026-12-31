import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// The task-notifications settings page (NR-68): device registration on
/// top, one row per computer pushing its own page (`NotificationHostViewController`),
/// then preview/Live Activity options and troubleshooting. All behaviour
/// lives in `NotificationSettingsModel`; NR-99 wires its actions to
/// ShinNotify and the protected-host installer. Host progress polls only
/// while foregrounded and stops at a terminal status.
@MainActor
public final class NotificationsViewController: SettingsListViewController {
    public let model: NotificationSettingsModel
    public let initialHostId: String?
    /// The notification preview level (Full / Title / None); the row shows the
    /// current value and opens the picker when the app wires the model.
    public var previewModel: NotificationPreviewSettingsModel?

    private let onLiveActivityLinesChange: ((Bool) -> Void)?
    private var pollTimer: Timer?
    private var observerToken: UUID?
    private var didAutoStart = false

    private enum Section: CaseIterable {
        case device
        case computers
        case options
        case troubleshooting
        case deviceSettings

        var title: String? {
            switch self {
            case .device: return nil
            case .computers: return L10n.Settings.sectionComputers
            case .options: return L10n.Settings.notifications
            case .troubleshooting: return L10n.Settings.sectionTroubleshooting
            case .deviceSettings: return L10n.Settings.sectionDeviceSettings
            }
        }

        var slug: String {
            switch self {
            case .device: return "device"
            case .computers: return "computers"
            case .options: return "options"
            case .troubleshooting: return "troubleshooting"
            case .deviceSettings: return "device-settings"
            }
        }
    }

    private enum Row {
        case inviteField
        case enable
        case openSettings
        case backgroundNotice
        case deviceMessage(String)
        case hostsEmpty
        case hostRow(id: String)
        case preview
        case liveActivityLines
        case olderHook
        case reregister
        case disable
    }

    // Keep the layout and row identities together across model changes while
    // the page is covered by a pushed settings controller.
    private var tableSnapshot: [(section: Section, rows: [Row], footer: String?)] = []

    private var sections: [Section] {
        var result: [Section] = [.device, .computers, .options]
        if model.allowed && model.configured { result.append(.troubleshooting) }
        if model.canDisableDevice { result.append(.deviceSettings) }
        return result
    }

    /// - Parameters:
    ///   - initialHostId: the computer auto-start setup (if any) runs for;
    ///     defaults to the first computer.
    ///   - onLiveActivityLinesChange: persists the Live Activity lines
    ///     switch (NR-99 wires it to the private-notifications store).
    public init(
        theme: ShinTheme,
        model: NotificationSettingsModel,
        initialHostId: String? = nil,
        previewModel: NotificationPreviewSettingsModel? = nil,
        onLiveActivityLinesChange: ((Bool) -> Void)? = nil
    ) {
        self.model = model
        self.initialHostId = initialHostId ?? model.hosts.first?.id
        self.previewModel = previewModel
        self.onLiveActivityLinesChange = onLiveActivityLinesChange
        super.init(theme: theme)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override func languageDidChange() {
        title = L10n.Settings.notifications
        navigationItem.title = L10n.Settings.notifications
        rebuildSnapshot()
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.notifications
        navigationItem.title = L10n.Settings.notifications
        tableView.accessibilityIdentifier = "notifications.table"
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = ShinHitSize.touch
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "notifications.cell")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "notifications.header")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "notifications.footer")
        tableView.sectionFooterHeight = UITableView.automaticDimension
        tableView.estimatedSectionFooterHeight = ShinHitSize.touch
        reloadTable()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceIdiom.self]) { (self: Self, _: UITraitCollection) in
            self.reloadTable()
        }
        previewModel?.observe { [weak self] _ in
            guard let self, self.isViewLoaded else { return }
            self.reloadTable()
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(appDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(appWillEnterForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
        if !didAutoStart {
            didAutoStart = true
            if let initialHostId {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    await self.model.startAutoSetupIfNeeded(hostId: initialHostId)
                    self.reloadTable()
                }
            }
        }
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
        if model.permissionDenied {
            Task { @MainActor [weak self] in await self?.model.refreshPermissionDenied() }
        }
        startPollingIfNeeded()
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

    private var needsPolling: Bool {
        model.hosts.contains {
            switch model.status(for: $0.id) {
            case .queued, .running: return true
            case .notSetUp, .ready, .readyWithNote, .failed: return false
            }
        }
    }

    private func pollOnce() async {
        for host in model.hosts {
            await model.refreshHostProgress(hostId: host.id)
        }
        reloadTable()
        if !needsPolling { stopPolling() }
    }

    private func presentDisableConfirmation() {
        let alert = UIAlertController(
            title: L10n.Settings.disableTitle,
            message: L10n.Settings.disableMessage,
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: L10n.Settings.disable, style: .destructive) { [weak self, model] _ in
            Task { @MainActor [weak self] in
                await model.disableDevice()
                guard let self else { return }
                self.reloadTable()
            }
        })
        present(alert, animated: true)
    }

    private func liveLinesChanged(_ on: Bool) {
        model.liveActivityLines = on
        onLiveActivityLinesChange?(on)
    }

    @objc private func inviteEditingChanged(_ field: UITextField) {
        model.inviteText = field.text ?? ""
    }



    private func rows(in section: Section) -> [Row] {
        switch section {
        case .device:
            if model.showsPurchasePrompt { return [] }
            if model.permissionDenied { return [.openSettings] }
            if !model.configured {
                var rows: [Row] = []
                if model.showsInvitationField { rows.append(.inviteField) }
                rows.append(.enable)
                if !model.deviceMessage.isEmpty {
                    rows.append(.deviceMessage(model.deviceMessage))
                }
                return rows
            }
            var rows: [Row] = []
            if model.hasActiveBackgroundSetup {
                rows.append(.backgroundNotice)
            }
            if !model.deviceMessage.isEmpty {
                rows.append(.deviceMessage(model.deviceMessage))
            }
            return rows
        case .computers:
            if model.hosts.isEmpty { return [.hostsEmpty] }
            return model.hosts.map { .hostRow(id: $0.id) }
        case .options:
            var rows: [Row] = [.preview, .liveActivityLines]
            if model.showsOlderHookCaption { rows.append(.olderHook) }
            return rows
        case .troubleshooting:
            return [.reregister]
        case .deviceSettings:
            return [.disable]
        }
    }

    private func rebuildSnapshot() {
        tableSnapshot = sections.map { section in
            (section, rows(in: section), buildFooterText(for: section))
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

    public override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard tableSnapshot.indices.contains(section) else { return nil }
        let snapshotSection = tableSnapshot[section].section
        guard let title = snapshotSection.title else { return nil }
        guard let view = tableView.dequeueReusableHeaderFooterView(withIdentifier: "notifications.header") else { return nil }
        view.contentView.subviews.forEach { $0.removeFromSuperview() }
        let label = UILabel()
        label.text = title
        label.font = ShinTypography.font(for: .footnote, category: traitCollection.preferredContentSizeCategory)
        label.textColor = theme.textSecondary.uiColor
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        label.lineBreakMode = .byWordWrapping
        label.accessibilityIdentifier = "notifications.header.\(snapshotSection.slug)"
        label.translatesAutoresizingMaskIntoConstraints = false
        view.contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg + ShinSpacing.xs)),
            label.trailingAnchor.constraint(equalTo: view.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.xs * 0.5)),
            label.topAnchor.constraint(equalTo: view.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            label.bottomAnchor.constraint(equalTo: view.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
        ])
        return view
    }


    private func buildFooterText(for section: Section) -> String? {
        switch section {
        case .device:
            if model.permissionDenied { return notificationDeniedMessage }
            return L10n.Settings.alertsSummary
        case .options:
            return liveActivityLinesCaption
        case .computers, .troubleshooting, .deviceSettings:
            return nil
        }
    }

    private func configureCell(_ cell: UITableViewCell, identifier: String) {
        applyGroupedCard(to: cell)
        cell.accessibilityIdentifier = identifier
        cell.accessoryType = .none
        cell.accessoryView = nil
        cell.selectionStyle = .none
        // #856: this reuse identifier mixes `UIListContentConfiguration` rows with custom-subview rows. Clear the
        // previous list content first, or removing subviews detaches UIKit's content view and the row goes blank.
        cell.contentConfiguration = nil
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
    }

    private var actionFont: UIFont {
        ShinTypography.font(for: .subheadline, category: traitCollection.preferredContentSizeCategory)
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

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard tableSnapshot.indices.contains(section),
              let text = tableSnapshot[section].footer else { return nil }
        return SecurityPageStyle.footnoteView(theme: theme, in: tableView, reuseIdentifier: "notifications.footer",
                                              text: text, traitCollection: traitCollection,
                                              accessibilityIdentifier: "notifications.footer.\(tableSnapshot[section].section.slug)")
    }
    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let row = row(at: indexPath) else { return UITableViewCell() }
        let cell = tableView.dequeueReusableCell(withIdentifier: "notifications.cell", for: indexPath)
        switch row {
        case .inviteField:
            configureCell(cell, identifier: "notifications.invite-cell")
            let field = UITextField()
            field.accessibilityIdentifier = "notifications.invite.input"
            field.placeholder = L10n.Settings.developerInvitation
            field.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
            field.textColor = theme.text.uiColor
            field.isSecureTextEntry = true
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
            field.text = model.inviteText
            field.accessibilityLabel = L10n.Settings.developerInvitation
            field.addTarget(self, action: #selector(inviteEditingChanged(_:)), for: .editingChanged)
            field.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(field)
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.xl)),
                field.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.xl)),
                field.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.md)),
                field.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.md)),
                field.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
            ])
        case .enable:
            configureCell(cell, identifier: "notifications.enable")
            cell.selectionStyle = model.busy ? .none : .default
            cell.accessibilityTraits = model.busy ? [.button, .notEnabled] : [.button]
            cell.accessibilityLabel = L10n.Settings.enableNotifications
            cell.contentConfiguration = textConfig(L10n.Settings.enableNotifications, color: theme.accent.uiColor, font: actionFont)
        case .openSettings:
            configureCell(cell, identifier: "notifications.open-settings")
            cell.selectionStyle = .default
            cell.accessibilityTraits = [.button]
            cell.accessibilityLabel = L10n.Common.openSettings
            cell.contentConfiguration = textConfig(L10n.Common.openSettings, color: theme.accent.uiColor, font: actionFont)
        case .backgroundNotice:
            configureCell(cell, identifier: "notifications.background-notice")
            cell.accessibilityTraits = [.staticText]
            cell.accessibilityLabel = L10n.Settings.backgroundSetupNotice
            cell.contentConfiguration = backgroundNoticeConfig()
        case .deviceMessage(let message):
            configureCell(cell, identifier: "notifications.device-message")
            cell.accessibilityLabel = message
            cell.contentConfiguration = textConfig(message, color: theme.textSecondary.uiColor, font: ShinTypography.font(for: .subheadline, category: traitCollection.preferredContentSizeCategory))
        case .hostsEmpty:
            configureCell(cell, identifier: "notifications.hosts-empty")
            let text = L10n.Settings.addComputerFirst
            cell.accessibilityLabel = text
            cell.contentConfiguration = textConfig(text, color: theme.textSecondary.uiColor, font: ShinTypography.font(for: .subheadline, category: traitCollection.preferredContentSizeCategory))
        case .hostRow(let id):
            let host = model.hosts.first { $0.id == id }
            let status = model.status(for: id)
            configureCell(cell, identifier: "notifications.host.\(id)")
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            cell.contentConfiguration = textConfig(host?.name ?? id, color: theme.text.uiColor, secondary: status.headline)
            cell.accessibilityLabel = "\(host?.name ?? id), \(status.headline)"
        case .preview:
            let level = previewModel?.current.label ?? L10n.Settings.previewFull
            configureCell(cell, identifier: "notifications.preview")
            cell.selectionStyle = previewModel == nil ? .none : .default
            cell.accessoryType = previewModel == nil ? .none : .disclosureIndicator
            cell.accessibilityTraits = previewModel == nil ? [] : [.button]
            cell.accessibilityLabel = L10n.Settings.previewValue(level)
            cell.contentConfiguration = valueConfig(L10n.Settings.notificationPreview, secondary: level)
        case .liveActivityLines:
            configureCell(cell, identifier: "notifications.live-lines")
            cell.accessibilityLabel = L10n.Settings.liveActivityLines
            SecurityPageStyle.embedSwitchRow(
                in: cell, theme: theme, traitCollection: traitCollection,
                title: L10n.Settings.liveActivityLines,
                isOn: model.liveActivityLines,
                switchAccessibilityIdentifier: "notifications.live-lines.switch") { [weak self] on in
                    self?.liveLinesChanged(on)
                }
        case .olderHook:
            configureCell(cell, identifier: "notifications.older-hook")
            cell.accessibilityLabel = olderHookE2ECaption
            cell.contentConfiguration = textConfig(olderHookE2ECaption, color: theme.warning.uiColor, font: ShinTypography.font(for: .subheadline, category: traitCollection.preferredContentSizeCategory))
        case .reregister:
            configureCell(cell, identifier: "notifications.reregister")
            cell.selectionStyle = model.busy ? .none : .default
            cell.accessibilityTraits = model.busy ? [.button, .notEnabled] : [.button]
            let reregisterTitle = L10n.Settings.reregister(SettingsDeviceCopy.deviceName(for: traitCollection))
            cell.accessibilityLabel = reregisterTitle
            cell.contentConfiguration = textConfig(reregisterTitle, color: theme.accent.uiColor, font: actionFont)
        case .disable:
            configureCell(cell, identifier: "notifications.disable")
            cell.selectionStyle = .default
            cell.accessibilityTraits = [.button]
            cell.accessibilityLabel = L10n.Settings.disableRemoveAll
            cell.contentConfiguration = textConfig(L10n.Settings.disableRemoveAll, color: theme.error.uiColor, font: actionFont)
        }
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard let row = row(at: indexPath) else { return }
        tableView.deselectRow(at: indexPath, animated: true)
        switch row {
        case .enable, .reregister:
            guard !model.busy else { return }
            let invite = model.inviteText
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = await self.model.enableNotifications(invite: invite)
                self.reloadTable()
            }
        case .openSettings:
            model.openSystemSettings()
        case .hostRow(let id):
            navigationController?.pushViewController(
                NotificationHostViewController(theme: theme, model: model, hostId: id), animated: true)
        case .preview:
            guard let previewModel else { return }
            navigationController?.pushViewController(
                NotificationPreviewPickerViewController(theme: theme, model: previewModel), animated: true)
        case .disable:
            presentDisableConfirmation()
        case .inviteField, .backgroundNotice, .deviceMessage, .hostsEmpty, .liveActivityLines, .olderHook:
            break
        }
    }
}
#endif
