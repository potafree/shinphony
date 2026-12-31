#if canImport(UIKit)
import Foundation
import ShinDesign
import ShinL10n
import UIKit

/// Footer view for `.insetGrouped` sections in `ScreenHostStatusViewController` following D1/D3 Dynamic Type.
@MainActor
private final class ScreenGroupedFooterView: UITableViewHeaderFooterView {
    static let reuseIdentifier = "screenHost.grouped-footer"
    let label = UILabel()
    private var explicitCategory: UIContentSizeCategory?

    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        contentView.backgroundColor = .clear
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(label)
        let margins = contentView.layoutMarginsGuide
        let bottom = label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm))
        bottom.priority = .required - 1
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            label.topAnchor.constraint(equalTo: contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            bottom
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.applyFont()
        }
        applyFont()
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(text: String, theme: ShinTheme, id: String, category: UIContentSizeCategory) {
        explicitCategory = category
        label.text = text
        label.textColor = theme.textSecondary.uiColor
        label.accessibilityIdentifier = id
        applyFont()
    }

    private func applyFont() {
        let font = ShinTypography.font(
            for: .footnote,
            category: explicitCategory ?? traitCollection.preferredContentSizeCategory
        )
        if label.font != font {
            label.font = font
        }
    }
}

/// Separate table delegate/dataSource adapter forwarding callbacks to `ScreenHostStatusViewController`.
@MainActor
private final class ScreenHostTableAdapter: NSObject, UITableViewDataSource, UITableViewDelegate {
    weak var owner: ScreenHostStatusViewController?

    func numberOfSections(in tableView: UITableView) -> Int {
        owner?.sectionCount() ?? 0
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        owner?.rowCount(inSection: section) ?? 0
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        owner?.makeCell(in: tableView, at: indexPath) ?? UITableViewCell()
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        owner?.makeHeader(in: tableView, section: section)
    }

    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        owner?.makeFooter(in: tableView, section: section)
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        owner?.handleRowSelection(at: indexPath)
    }
}

/// `.insetGrouped` Hook Screen Host status & controls sheet (`NR-89`) adhering to `DESIGN.md` D1–D3.
@MainActor
public final class ScreenHostStatusViewController: UIViewController {
    private enum SectionKind: Equatable {
        case host
        case actions
    }

    private enum RowKind: Equatable {
        case status
        case permissions(String)
        case connection(String)
        case udpMode
        case progress(String)
        case outcome(HookAppInstallOutcome)
        case primaryAction(title: String, isUpdate: Bool, isHookUpdate: Bool)
        case setupAction(title: String)
        case checkAgain
    }

    private static let cellReuseID = "screenHost.cell"

    public let hostName: String
    public private(set) var platform: ScreenHostPlatform

    public func updatePlatform(_ next: ScreenHostPlatform) {
        guard next != platform else { return }
        platform = next
        if isViewLoaded { tableView.reloadData() }
    }
    public private(set) var theme: ShinTheme
    public private(set) var status: HookAppStatus
    public private(set) var isBusy = false
    public private(set) var lastOutcome: HookAppInstallOutcome?
    private var progressMessage: String?

    public let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let adapter = ScreenHostTableAdapter()

    public var onRefreshStatus: (() async throws -> HookAppStatus)?
    public var onInstallOrUpdate: ((Bool) async throws -> HookAppInstallOutcome)?
    public var onUpdateHookFirst: (() -> Void)?
    /// Runs the one-tap setup for the current gap (install Hook + Hook App, turn the screen host on, or show the
    /// permission prompt on the computer); the row is offered only when this is wired.
    public var onSetupAction: ((ScreenSetupAction) async throws -> HookAppInstallOutcome)?
    public var onDone: (() -> Void)?
    /// The Connection row (#939 OD-7); nil while not connected, which hides both transport rows.
    public private(set) var transport: ScreenTransportDisclosure?
    /// The per-server U24 "UDP Acceleration" switch state.
    public private(set) var udpAccelerationEnabled = true
    /// The user flipped "UDP Acceleration"; the row is offered only when this is wired.
    public var onUDPAccelerationChanged: ((Bool) -> Void)?
    /// Keeps the Connection row live while the sheet is open.
    public var transportObservation: AnyObject?

    public init(
        hostName: String,
        platform: ScreenHostPlatform,
        status: HookAppStatus = HookAppStatus(state: .unknown),
        theme: ShinTheme = .appDark
    ) {
        self.hostName = hostName
        self.platform = platform
        self.status = status
        self.theme = theme
        super.init(nibName: nil, bundle: nil)
        self.title = L10n.Screen.title
        self.navigationItem.title = L10n.Screen.title
        self.navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        adapter.owner = self

        tableView.accessibilityIdentifier = "screenHost.table"
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = adapter
        tableView.delegate = adapter
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = ShinHitSize.touch
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.sectionFooterHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = 32
        tableView.estimatedSectionFooterHeight = 44
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.cellReuseID)
        tableView.register(ShinGroupedHeaderView.self, forHeaderFooterViewReuseIdentifier: ShinGroupedHeaderView.reuseIdentifier)
        tableView.register(ScreenGroupedFooterView.self, forHeaderFooterViewReuseIdentifier: ScreenGroupedFooterView.reuseIdentifier)

        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        installModalDoneButtonIfNeeded()
        applyThemeColors()

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.tableView.reloadData()
        }
    }

    override public func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        installModalDoneButtonIfNeeded()
    }

    public func apply(theme newTheme: ShinTheme) {
        theme = newTheme
        guard isViewLoaded else { return }
        applyThemeColors()
        tableView.reloadData()
    }

    /// Title, rows and footers in the current UI language (#906).
    public func applyLanguage() {
        title = L10n.Screen.title
        navigationItem.title = L10n.Screen.title
        guard isViewLoaded else { return }
        tableView.reloadData()
    }

    /// The live session's transport (nil = not connected) and the UDP Acceleration choice.
    public func updateTransport(_ disclosure: ScreenTransportDisclosure?, udpAccelerationEnabled enabled: Bool) {
        guard transport != disclosure || udpAccelerationEnabled != enabled else { return }
        let structural = (transport == nil) != (disclosure == nil) || udpAccelerationEnabled != enabled
        transport = disclosure
        udpAccelerationEnabled = enabled
        guard isViewLoaded else { return }
        if !structural, let index = indexPath(ofRowID: "screenHost.transport"),
           tableView.numberOfSections > index.section,
           tableView.numberOfRows(inSection: index.section) > index.row {
            tableView.reloadRows(at: [index], with: .none)
        } else {
            tableView.reloadData()
        }
    }

    private func indexPath(ofRowID id: String) -> IndexPath? {
        let sections = activeSections()
        for (sectionIndex, section) in sections.enumerated() {
            for (rowIndex, row) in rows(for: section).enumerated() where Self.rowID(row) == id {
                return IndexPath(row: rowIndex, section: sectionIndex)
            }
        }
        return nil
    }

    private static func rowID(_ row: RowKind) -> String {
        switch row {
        case .connection: "screenHost.transport"
        case .udpMode: "screenHost.udpMode"
        default: ""
        }
    }

    public func updateStatus(_ newStatus: HookAppStatus) {
        status = newStatus
        if isViewLoaded {
            tableView.reloadData()
        }
    }

    public func performCheckAgain() async {
        guard !isBusy, let onRefreshStatus else { return }
        isBusy = true
        progressMessage = L10n.Screen.checkingHookApp(hostName)
        lastOutcome = nil
        if isViewLoaded { tableView.reloadData() }

        do {
            status = try await onRefreshStatus()
        } catch {
            status = HookAppStatus(state: .unknown)
            lastOutcome = HookAppInstallOutcome(
                ok: false,
                message: (error as? ScreenHostHandoffError)?.message ?? L10n.Screen.sshUnreachable(hostName)
            )
        }

        isBusy = false
        progressMessage = nil
        if isViewLoaded { tableView.reloadData() }
    }

    public func performPrimaryInstallAction() async {
        guard !isBusy else { return }
        if status.state == .hookTooOld {
            onUpdateHookFirst?()
            return
        }
        let isUpdate: Bool
        switch status.state {
        case .notInstalled:
            isUpdate = false
        case .updateAvailable:
            isUpdate = true
        default:
            return
        }
        guard let onInstallOrUpdate else { return }

        isBusy = true
        lastOutcome = nil
        progressMessage = isUpdate
            ? L10n.Screen.updatingHookApp(hostName)
            : L10n.Screen.installingHookApp(hostName)
        if isViewLoaded { tableView.reloadData() }

        let outcome: HookAppInstallOutcome
        do {
            outcome = try await onInstallOrUpdate(isUpdate)
        } catch {
            outcome = HookAppInstallOutcome(
                ok: false,
                message: L10n.Screen.sshUnreachable(hostName)
            )
        }

        if !outcome.ok {
            lastOutcome = outcome
            isBusy = false
            progressMessage = nil
            if isViewLoaded { tableView.reloadData() }
            return
        }

        lastOutcome = outcome
        if let onRefreshStatus {
            progressMessage = L10n.Screen.checkingHookApp(hostName)
            if isViewLoaded { tableView.reloadData() }
            if let refreshed = try? await onRefreshStatus() {
                status = refreshed
            }
        }

        isBusy = false
        progressMessage = nil
        if isViewLoaded { tableView.reloadData() }
    }

    /// The setup action the current state offers, if any.
    var offeredSetupAction: ScreenSetupAction? {
        guard onSetupAction != nil else { return nil }
        switch status.state {
        case .noHook: return .installHookAndApp
        case .switchedOff: return .turnOn
        case .needsGrants: return .showPermissionPrompt
        case .hookTooOld, .notInstalled, .updateAvailable, .ready, .unknown: return nil
        }
    }

    private func setupActionTitle(_ action: ScreenSetupAction) -> String {
        switch action {
        case .installHookAndApp: L10n.Screen.statusInstallHookAndApp
        case .turnOn: L10n.Screen.setupPrimaryTurnOn
        case .showPermissionPrompt: L10n.Screen.statusShowPermissionPrompt(hostName)
        }
    }

    public func performSetupAction() async {
        guard !isBusy, let action = offeredSetupAction, let onSetupAction else { return }
        isBusy = true
        lastOutcome = nil
        progressMessage = L10n.Screen.statusSettingUp(hostName)
        if isViewLoaded { tableView.reloadData() }

        let outcome: HookAppInstallOutcome
        do {
            outcome = try await onSetupAction(action)
        } catch {
            outcome = HookAppInstallOutcome(ok: false, message: L10n.Screen.sshUnreachable(hostName))
        }
        lastOutcome = outcome
        if outcome.ok, let onRefreshStatus {
            progressMessage = L10n.Screen.checkingHookApp(hostName)
            if isViewLoaded { tableView.reloadData() }
            if let refreshed = try? await onRefreshStatus() {
                status = refreshed
            }
        }
        isBusy = false
        progressMessage = nil
        if isViewLoaded { tableView.reloadData() }
    }

    /// MARK: - Table Model & Cell Construction

    private func activeSections() -> [SectionKind] {
        [.host, .actions]
    }

    private func rows(for section: SectionKind) -> [RowKind] {
        switch section {
        case .host:
            var out: [RowKind] = [.status]
            if let screen = status.screenStatus, screen.running {
                out.append(.permissions(
                    platform.permissionSummary(screen: screen.screenPermission, input: screen.inputPermission)))
            }
            if let transport {
                out.append(.connection(transport.text))
                if onUDPAccelerationChanged != nil {
                    out.append(.udpMode)
                }
            }
            if let progressMessage {
                out.append(.progress(progressMessage))
            }
            if let lastOutcome {
                out.append(.outcome(lastOutcome))
            }
            return out

        case .actions:
            var out: [RowKind] = []
            switch status.state {
            case .notInstalled:
                out.append(.primaryAction(title: L10n.Screen.installHookApp, isUpdate: false, isHookUpdate: false))
            case .updateAvailable:
                out.append(.primaryAction(title: L10n.Screen.updateHookApp, isUpdate: true, isHookUpdate: false))
            case .hookTooOld:
                out.append(.primaryAction(title: L10n.Screen.updateHookFirst, isUpdate: false, isHookUpdate: true))
            default:
                break
            }
            if let setup = offeredSetupAction {
                out.append(.setupAction(title: setupActionTitle(setup)))
            }
            out.append(.checkAgain)
            return out
        }
    }

    fileprivate func sectionCount() -> Int {
        activeSections().count
    }

    fileprivate func rowCount(inSection section: Int) -> Int {
        let sections = activeSections()
        guard sections.indices.contains(section) else { return 0 }
        return rows(for: sections[section]).count
    }

    fileprivate func makeHeader(in tableView: UITableView, section: Int) -> UIView? {
        let sections = activeSections()
        guard sections.indices.contains(section) else { return nil }
        let titleText: String? = switch sections[section] {
        case .host: hostName
        case .actions: nil
        }
        guard let titleText else { return nil }
        let header = tableView.dequeueReusableHeaderFooterView(
            withIdentifier: ShinGroupedHeaderView.reuseIdentifier
        ) as? ShinGroupedHeaderView ?? ShinGroupedHeaderView(reuseIdentifier: ShinGroupedHeaderView.reuseIdentifier)
        header.configure(
            text: titleText,
            theme: theme,
            id: "screenHost.header.\(section)",
            category: traitCollection.preferredContentSizeCategory
        )
        return header
    }

    fileprivate func makeFooter(in tableView: UITableView, section: Int) -> UIView? {
        let sections = activeSections()
        guard sections.indices.contains(section) else { return nil }
        let footerText: String?
        switch sections[section] {
        case .host:
            footerText = hostFooterText()
        case .actions:
            footerText = nil
        }
        guard let footerText else { return nil }
        let footer = tableView.dequeueReusableHeaderFooterView(
            withIdentifier: ScreenGroupedFooterView.reuseIdentifier
        ) as? ScreenGroupedFooterView ?? ScreenGroupedFooterView(reuseIdentifier: ScreenGroupedFooterView.reuseIdentifier)
        footer.configure(
            text: footerText,
            theme: theme,
            id: "screenHost.footer.\(section)",
            category: traitCollection.preferredContentSizeCategory
        )
        return footer
    }

    fileprivate func makeCell(in tableView: UITableView, at indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.cellReuseID, for: indexPath)
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
        cell.contentConfiguration = nil
        cell.accessoryView = nil
        cell.accessoryType = .none
        cell.selectionStyle = .none

        var bg = UIBackgroundConfiguration.listGroupedCell()
        bg.backgroundColor = theme.raised.uiColor
        bg.strokeColor = .clear
        bg.strokeWidth = 0
        cell.backgroundConfiguration = bg

        let category = traitCollection.preferredContentSizeCategory
        let isAX = category.isAccessibilityCategory
        let section = activeSections()[indexPath.section]
        let row = rows(for: section)[indexPath.row]

        switch row {
        case .status:
            cell.accessibilityIdentifier = "screenHost.status"
            let valueText = (isBusy && status.state == .unknown) ? L10n.Screen.checking : status.shortLabel(platform: platform)
            let statusColor: ShinColor = switch status.state {
            case .ready: theme.success
            case .updateAvailable, .needsGrants, .switchedOff: theme.warning
            case .noHook, .hookTooOld: theme.danger
            case .notInstalled, .unknown: theme.textSecondary
            }
            var config = isAX ? UIListContentConfiguration.subtitleCell() : UIListContentConfiguration.valueCell()
            config.text = "Hook App"
            config.textProperties.font = ShinTypography.font(for: .body, category: category)
            config.textProperties.color = theme.text.uiColor
            config.textProperties.lineBreakMode = .byWordWrapping
            config.secondaryText = valueText
            config.secondaryTextProperties.font = ShinTypography.font(for: isAX ? .subheadline : .body, category: category)
            config.secondaryTextProperties.color = statusColor.uiColor
            config.secondaryTextProperties.lineBreakMode = .byWordWrapping
            cell.contentConfiguration = config
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = L10n.Screen.hookAppValue(valueText)
            cell.accessibilityTraits = [.staticText]

        case let .permissions(summary):
            cell.accessibilityIdentifier = "screenHost.permissions"
            var config = isAX ? UIListContentConfiguration.subtitleCell() : UIListContentConfiguration.valueCell()
            config.text = L10n.Screen.permissions
            config.textProperties.font = ShinTypography.font(for: .body, category: category)
            config.textProperties.color = theme.text.uiColor
            config.textProperties.lineBreakMode = .byWordWrapping
            config.secondaryText = summary
            config.secondaryTextProperties.font = ShinTypography.font(for: .subheadline, category: category)
            config.secondaryTextProperties.color = theme.textSecondary.uiColor
            config.secondaryTextProperties.lineBreakMode = .byWordWrapping
            cell.contentConfiguration = config
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = L10n.Screen.permissionsValue(summary)
            cell.accessibilityTraits = [.staticText]

        case let .connection(text):
            cell.accessibilityIdentifier = "screenHost.transport"
            var config = isAX ? UIListContentConfiguration.subtitleCell() : UIListContentConfiguration.valueCell()
            config.text = L10n.Screen.transportConnection
            config.textProperties.font = ShinTypography.font(for: .body, category: category)
            config.textProperties.color = theme.text.uiColor
            config.textProperties.lineBreakMode = .byWordWrapping
            config.secondaryText = text
            config.secondaryTextProperties.font = ShinTypography.font(for: .subheadline, category: category)
            // Neutral on every path: SSH is the secure default, not a degraded state (spec §6.3).
            config.secondaryTextProperties.color = theme.textSecondary.uiColor
            config.secondaryTextProperties.lineBreakMode = .byWordWrapping
            cell.contentConfiguration = config
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = L10n.Screen.transportConnectionValue(text)
            cell.accessibilityTraits = [.staticText]

        case .udpMode:
            cell.accessibilityIdentifier = "screenHost.udpMode"
            var config = UIListContentConfiguration.cell()
            config.text = L10n.Screen.transportUDPMode
            config.textProperties.font = ShinTypography.font(for: .body, category: category)
            config.textProperties.color = theme.text.uiColor
            config.textProperties.lineBreakMode = .byWordWrapping
            cell.contentConfiguration = config
            let toggle = ShinSwitch(theme: theme, isOn: udpAccelerationEnabled) { [weak self] on in
                self?.udpAccelerationToggled(on)
            }
            toggle.accessibilityIdentifier = "screenHost.udpMode.switch"
            toggle.accessibilityLabel = L10n.Screen.transportUDPMode
            toggle.translatesAutoresizingMaskIntoConstraints = true
            toggle.frame = CGRect(origin: .zero, size: toggle.sizeThatFits(.zero))
            cell.accessoryView = toggle
            cell.isAccessibilityElement = false

        case let .progress(text):
            cell.accessibilityIdentifier = "screenHost.progress"
            var config = UIListContentConfiguration.cell()
            config.text = text
            config.textProperties.font = ShinTypography.font(for: .subheadline, category: category)
            config.textProperties.color = theme.textSecondary.uiColor
            config.textProperties.lineBreakMode = .byWordWrapping
            cell.contentConfiguration = config
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = text
            cell.accessibilityTraits = [.staticText]

        case let .outcome(outcome):
            cell.accessibilityIdentifier = "screenHost.outcome"
            var config = UIListContentConfiguration.cell()
            config.text = outcome.message
            config.textProperties.font = ShinTypography.font(for: .subheadline, category: category)
            config.textProperties.color = (outcome.ok ? theme.textSecondary : theme.danger).uiColor
            config.textProperties.lineBreakMode = .byWordWrapping
            cell.contentConfiguration = config
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = outcome.message
            cell.accessibilityTraits = [.staticText]

        case let .primaryAction(title, _, _):
            cell.accessibilityIdentifier = "screenHost.primaryAction"
            cell.selectionStyle = isBusy ? .none : .default
            var config = UIListContentConfiguration.cell()
            let baseFont = ShinTypography.font(for: .body, category: category)
            config.text = title
            config.textProperties.font = UIFont.systemFont(ofSize: baseFont.pointSize, weight: .semibold)
            config.textProperties.color = (isBusy ? theme.textTertiary : theme.text).uiColor
            config.textProperties.lineBreakMode = .byWordWrapping
            cell.contentConfiguration = config
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = title
            cell.accessibilityTraits = isBusy ? [.button, .notEnabled] : [.button]

        case let .setupAction(title):
            cell.accessibilityIdentifier = "screenHost.setupAction"
            cell.selectionStyle = isBusy ? .none : .default
            var config = UIListContentConfiguration.cell()
            let baseFont = ShinTypography.font(for: .body, category: category)
            config.text = title
            config.textProperties.font = UIFont.systemFont(ofSize: baseFont.pointSize, weight: .semibold)
            config.textProperties.color = (isBusy ? theme.textTertiary : theme.text).uiColor
            config.textProperties.lineBreakMode = .byWordWrapping
            cell.contentConfiguration = config
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = title
            cell.accessibilityTraits = isBusy ? [.button, .notEnabled] : [.button]

        case .checkAgain:
            cell.accessibilityIdentifier = "screenHost.checkAgain"
            cell.selectionStyle = isBusy ? .none : .default
            var config = UIListContentConfiguration.cell()
            config.text = L10n.Screen.checkAgain
            config.textProperties.font = ShinTypography.font(for: .body, category: category)
            config.textProperties.color = (isBusy ? theme.textTertiary : theme.text).uiColor
            config.textProperties.lineBreakMode = .byWordWrapping
            cell.contentConfiguration = config
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = L10n.Screen.checkAgain
            cell.accessibilityTraits = isBusy ? [.button, .notEnabled] : [.button]
        }

        return cell
    }

    /// The UDP Acceleration switch flipped (also the UIKit tests' entry point).
    public func udpAccelerationToggled(_ on: Bool) {
        guard udpAccelerationEnabled != on else { return }
        udpAccelerationEnabled = on
        onUDPAccelerationChanged?(on)
    }

    /// The host section's footer: what the state means, where permissions are granted on this platform, and the
    /// desktop-example requirement when the computer has none (a headless Linux or SSH-only server).
    func hostFooterText() -> String {
        var lines = [status.explanation(platform: platform)]
        switch platform {
        case .macOS:
            lines.append(L10n.Screen.footerMac)
        case .linux:
            lines.append(L10n.Screen.footerLinux)
        case .windows:
            lines.append(L10n.Screen.footerWindows)
        case .unknown:
            break
        }
        if status.screenStatus?.desktop == "none" {
            lines.append(ScreenHostPlatform.headlessGuidance)
        }
        return lines.joined(separator: "\n")
    }

    fileprivate func handleRowSelection(at indexPath: IndexPath) {
        let sections = activeSections()
        guard sections.indices.contains(indexPath.section) else { return }
        let sectionRows = rows(for: sections[indexPath.section])
        guard sectionRows.indices.contains(indexPath.row), !isBusy else { return }

        switch sectionRows[indexPath.row] {
        case .primaryAction:
            Task { @MainActor [weak self] in
                await self?.performPrimaryInstallAction()
            }
        case .setupAction:
            Task { @MainActor [weak self] in
                await self?.performSetupAction()
            }
        case .checkAgain:
            Task { @MainActor [weak self] in
                await self?.performCheckAgain()
            }
        default:
            break
        }
    }

    private func applyThemeColors() {
        let bg = theme.groupedListBackground.uiColor
        view.backgroundColor = bg
        tableView.backgroundColor = bg
        tableView.separatorColor = theme.hairline.uiColor
        if let navBar = navigationController?.navigationBar {
            navBar.tintColor = theme.text.uiColor
            navBar.titleTextAttributes = [.foregroundColor: theme.text.uiColor]
        }
    }

    private func installModalDoneButtonIfNeeded() {
        guard let navigationController,
              navigationController.viewControllers.first === self,
              navigationItem.rightBarButtonItem == nil else {
            return
        }
        let done = UIBarButtonItem(
            systemItem: .done,
            primaryAction: UIAction { [weak self] _ in
                if let onDone = self?.onDone {
                    onDone()
                } else {
                    self?.dismiss(animated: true)
                }
            }
        )
        done.accessibilityIdentifier = "screenHost.done"
        navigationItem.rightBarButtonItem = done
    }
}
#endif
