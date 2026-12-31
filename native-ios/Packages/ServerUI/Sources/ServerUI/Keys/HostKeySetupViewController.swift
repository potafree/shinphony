import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// Per-computer device-key setup page (NR-56c): shows whether this computer
/// can use a device key, which key it would use, and the enroll action.
/// The computer name is the (large) navigation title. The current profile
/// is re-read on appearance and after returning from connection settings;
/// nothing here changes the auth method implicitly — `onEnroll` (wired by
/// NR-99) performs the real setup. Password login stays available throughout.
@MainActor
public final class HostKeySetupViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    public let theme: ShinTheme
    public private(set) var currentSnapshot: HostKeySetupSnapshot
    public let tableView: UITableView

    private let snapshotProvider: () -> HostKeySetupSnapshot
    private let onEnroll: () throws -> Void
    private let enroll: ((Bool) async throws -> Void)?
    /// The "Ask for Face ID" switch (#723): starts from the snapshot (the Security setting, off by default); the
    /// setup runs with its value.
    public private(set) var requiresFaceID: Bool
    /// The running async enrollment (NR-99b), for tests.
    public private(set) var enrollment: Task<Void, Never>?
    private let onConnectionSettings: (() -> Void)?
    private let onSelectNode: ((String) -> Void)?
    private var messageText: String?

    private enum SetupRow {
        case faceID
        case enroll
        case message
    }

    private var setupRows: [SetupRow] {
        var rows: [SetupRow] = currentSnapshot.showsFaceIDSwitch ? [.faceID, .enroll] : [.enroll]
        if messageText != nil { rows.append(.message) }
        return rows
    }

    private enum Section: CaseIterable {
        case login
        case route
        case setup
        case connection

        var title: String {
            switch self {
            case .login: return L10n.Server.setupLogin
            case .route: return L10n.Server.setupConnectionOrder
            case .setup: return L10n.Server.setupDeviceKey
            case .connection: return L10n.Server.setupConnection
            }
        }
    }

    private var sections: [Section] {
        var result: [Section] = [.login]
        if currentSnapshot.routes.count > 1 { result.append(.route) }
        result.append(.setup)
        if onConnectionSettings != nil { result.append(.connection) }
        return result
    }

    /// - Parameters:
    ///   - snapshot: re-reads the *current* profile; called on appearance,
    ///     after returning from connection settings, and after node changes.
    ///   - onEnroll: performs enrollment (NR-99 wiring); throws
    ///     `HostKeySetupError` to distinguish native-consent cancellation
    ///     from public-key-consent cancellation.
    public init(
        theme: ShinTheme,
        snapshot: @escaping () -> HostKeySetupSnapshot,
        onEnroll: @escaping () throws -> Void,
        onConnectionSettings: (() -> Void)? = nil,
        onSelectNode: ((String) -> Void)? = nil
    ) {
        self.theme = theme
        snapshotProvider = snapshot
        currentSnapshot = snapshot()
        requiresFaceID = currentSnapshot.requiresFaceID
        tableView = UITableView(frame: .zero, style: .insetGrouped)
        self.onEnroll = onEnroll
        enroll = nil
        self.onConnectionSettings = onConnectionSettings
        self.onSelectNode = onSelectNode
        super.init(nibName: nil, bundle: nil)
        title = currentSnapshot.name
        navigationItem.title = currentSnapshot.name
        navigationItem.largeTitleDisplayMode = .always
    }

    /// NR-99b: the real setup is async (SSH, the public-key consent, Face ID). The page says it is working, ignores
    /// another tap meanwhile, and shows the outcome when `enroll` returns or throws.
    public convenience init(
        theme: ShinTheme,
        snapshot: @escaping () -> HostKeySetupSnapshot,
        enroll: @escaping () async throws -> Void,
        onConnectionSettings: (() -> Void)? = nil,
        onSelectNode: ((String) -> Void)? = nil
    ) {
        self.init(theme: theme, snapshot: snapshot, enrollRequiringFaceID: { _ in try await enroll() },
                  onConnectionSettings: onConnectionSettings, onSelectNode: onSelectNode)
    }

    /// As above; `enrollRequiringFaceID` gets the "Ask for Face ID" switch's value at the tap (#723).
    public init(
        theme: ShinTheme,
        snapshot: @escaping () -> HostKeySetupSnapshot,
        enrollRequiringFaceID: @escaping (Bool) async throws -> Void,
        onConnectionSettings: (() -> Void)? = nil,
        onSelectNode: ((String) -> Void)? = nil
    ) {
        self.theme = theme
        snapshotProvider = snapshot
        currentSnapshot = snapshot()
        requiresFaceID = currentSnapshot.requiresFaceID
        tableView = UITableView(frame: .zero, style: .insetGrouped)
        onEnroll = {}
        self.enroll = enrollRequiringFaceID
        self.onConnectionSettings = onConnectionSettings
        self.onSelectNode = onSelectNode
        super.init(nibName: nil, bundle: nil)
        title = currentSnapshot.name
        navigationItem.title = currentSnapshot.name
        navigationItem.largeTitleDisplayMode = .always
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.groupedListBackground.uiColor

        ServerDesign.configureGroupedTable(tableView, theme: theme, id: "host-key-setup.table")
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "host-key-setup.cell")
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "host-key-setup.face-id.cell")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "host-key-setup.header")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "host-key-setup.footer")
        view.addSubview(tableView)
        ServerDesign.pinGroupedTable(tableView, in: self, theme: theme)
    }

    override public func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Returning to this page (e.g. from connection settings pushed by
        // NR-99) always re-reads eligibility; it never changes auth itself.
        reloadEligibility()
    }

    /// Re-reads the current profile and refreshes every row. Auth method is
    /// only ever changed by the enrollment wiring, never here.
    public func reloadEligibility() {
        currentSnapshot = snapshotProvider()
        title = currentSnapshot.name
        navigationItem.title = currentSnapshot.name
        guard isViewLoaded else { return }
        tableView.reloadData()
    }

    /// The connection-settings row was tapped and the user has returned:
    /// run the settings callback, then re-read eligibility.
    public func activateConnectionSettings() {
        onConnectionSettings?()
        reloadEligibility()
    }

    /// The "Ask for Face ID" switch changed. Neither direction asks (#723); off shows the risk under the section.
    public func setRequiresFaceID(_ on: Bool) {
        guard requiresFaceID != on else { return }
        requiresFaceID = on
        reloadAfterOutcome()
    }

    /// The enroll action row was tapped. A no-op while enrollment is
    /// disabled (unsupported device): password login simply stays.
    public func activateEnrollment() {
        guard currentSnapshot.enrollmentEnabled(requiresFaceID: requiresFaceID) else { return }
        if let enroll {
            guard enrollment == nil else { return }
            messageText = L10n.Server.setupSettingUp
            reloadAfterOutcome()
            let faceID = requiresFaceID
            enrollment = Task { @MainActor [weak self] in
                do {
                    try await enroll(faceID)
                    guard let self else { return }
                    self.currentSnapshot = self.snapshotProvider()
                    self.messageText = L10n.Server.setupReady
                } catch let error as HostKeySetupError {
                    self?.messageText = error.message
                } catch {
                    self?.messageText = String(describing: error)
                }
                self?.enrollment = nil
                self?.reloadAfterOutcome()
            }
            return
        }
        do {
            try onEnroll()
            currentSnapshot = currentSnapshot.withDeviceKeyInUse()
            messageText = L10n.Server.setupReady
        } catch let error as HostKeySetupError {
            // Native-consent and public-key-consent cancellations keep
            // their own sentences (see HostKeySetupError).
            messageText = error.message
        } catch {
            messageText = "\(error)"
        }
        reloadAfterOutcome()
    }

    private func reloadAfterOutcome() {
        guard isViewLoaded else { return }
        tableView.reloadData()
    }

    public func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch sections[section] {
        case .login: return 2
        case .route: return currentSnapshot.routes.count
        case .setup: return setupRows.count
        case .connection: return 1
        }
    }

    private func configureCell(_ cell: UITableViewCell, identifier: String, position: GroupedCellPosition = .single) {
        ServerDesign.configureCellBackground(cell, theme: theme, id: identifier, position: position)
        cell.accessoryType = .none
        cell.selectionStyle = .none
    }

    private func makeConfig(_ config: inout UIListContentConfiguration, category: UIContentSizeCategory) {
        config.textProperties.font = ShinTypography.font(for: .body, category: category)
        config.textProperties.color = theme.text.uiColor
        config.textProperties.numberOfLines = 0
        config.secondaryTextProperties.font = ShinTypography.font(for: .subheadline, category: category)
        config.secondaryTextProperties.color = theme.textSecondary.uiColor
        config.secondaryTextProperties.numberOfLines = 0
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let section = sections[indexPath.section]
        // The switch row embeds its own view: it never shares a reused cell with the list-configured rows.
        let isFaceIDRow = section == .setup && setupRows[indexPath.row] == .faceID
        let cell = tableView.dequeueReusableCell(
            withIdentifier: isFaceIDRow ? "host-key-setup.face-id.cell" : "host-key-setup.cell", for: indexPath)
        let position = GroupedCellPosition.at(row: indexPath.row, count: self.tableView(tableView, numberOfRowsInSection: indexPath.section))
        let category = traitCollection.preferredContentSizeCategory
        switch section {
        case .login:
            var config = UIListContentConfiguration.valueCell()
            makeConfig(&config, category: category)
            if indexPath.row == 0 {
                config.text = L10n.Server.setupMethod
                config.secondaryText = currentSnapshot.methodText
                configureCell(cell, identifier: "host-key-setup.method-cell", position: position)
                cell.accessibilityLabel = L10n.Server.setupMethodValue(currentSnapshot.methodText)
            } else {
                config.text = L10n.Server.setupDeviceKey
                config.secondaryText = currentSnapshot.deviceKeyText
                configureCell(cell, identifier: "host-key-setup.device-key-cell", position: position)
                cell.accessibilityLabel = L10n.Server.setupDeviceKeyValue(currentSnapshot.deviceKeyText)
            }
            cell.contentConfiguration = config
        case .route:
            let node = currentSnapshot.routes[indexPath.row]
            var config = UIListContentConfiguration.subtitleCell()
            config.text = node.name
            makeConfig(&config, category: category)
            config.secondaryText = node.statusText
            configureCell(cell, identifier: "host-key-setup.node.\(node.id)", position: position)
            let selectable = node.id != currentSnapshot.id && onSelectNode != nil
            cell.accessoryType = selectable ? .disclosureIndicator : .none
            cell.selectionStyle = selectable ? .default : .none
            cell.accessibilityLabel = "\(node.name), \(node.statusText)"
            cell.contentConfiguration = config
        case .setup:
            switch setupRows[indexPath.row] {
            case .faceID:
                configureCell(cell, identifier: "host-key-setup.face-id-cell", position: position)
                cell.contentView.subviews.forEach { $0.removeFromSuperview() }
                let row = ShinSwitchRow(
                    theme: theme, title: L10n.Server.setupAskFor(currentSnapshot.biometricName),
                    isOn: requiresFaceID
                ) { [weak self] on in self?.setRequiresFaceID(on) }
                row.accessibilityIdentifier = "host-key-setup.face-id"
                row.translatesAutoresizingMaskIntoConstraints = false
                cell.contentView.addSubview(row)
                NSLayoutConstraint.activate([
                    // The list rows' text sits on the layout margins: the switch title lines up with them.
                    row.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
                    row.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
                    row.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
                    row.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
                ])
            case .enroll:
                var config = UIListContentConfiguration.cell()
                config.text = currentSnapshot.enrollTitle
                makeConfig(&config, category: category)
                let enabled = currentSnapshot.enrollmentEnabled(requiresFaceID: requiresFaceID)
                config.textProperties.color = enabled ? theme.accent.uiColor : theme.textSecondary.uiColor
                configureCell(cell, identifier: "host-key-setup.enroll-cell", position: position)
                cell.selectionStyle = enabled ? .default : .none
                cell.accessibilityTraits = enabled ? [.button] : [.button, .notEnabled]
                cell.accessibilityLabel = currentSnapshot.enrollTitle
                cell.contentConfiguration = config
            case .message:
                var config = UIListContentConfiguration.cell()
                config.text = messageText
                makeConfig(&config, category: category)
                config.textProperties.font = ShinTypography.font(for: .subheadline, category: category)
                config.textProperties.color = theme.textSecondary.uiColor
                configureCell(cell, identifier: "host-key-setup.message-cell", position: position)
                cell.accessibilityLabel = messageText
                cell.contentConfiguration = config
            }
        case .connection:
            var config = UIListContentConfiguration.cell()
            config.text = L10n.Server.connectionSettings
            makeConfig(&config, category: category)
            configureCell(cell, identifier: "host-key-setup.connection-settings", position: position)
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            cell.accessibilityLabel = L10n.Server.connectionSettings
            cell.contentConfiguration = config
        }
        return cell
    }

    private func headerFooterLabel(in view: UITableViewHeaderFooterView, identifier: String) -> UILabel {
        ServerDesign.groupedHeaderFooterLabel(in: view, theme: theme, id: identifier)
    }

    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let view = tableView.dequeueReusableHeaderFooterView(withIdentifier: "host-key-setup.header") else { return nil }
        let label = headerFooterLabel(in: view, identifier: "host-key-setup.section-header")
        label.text = sections[section].title
        return view
    }

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard sections[section] == .setup,
              let text = currentSnapshot.setupFooter(requiresFaceID: requiresFaceID) else { return nil }
        guard let view = tableView.dequeueReusableHeaderFooterView(withIdentifier: "host-key-setup.footer") else { return nil }
        let id = currentSnapshot.unsupportedReason != nil ? "host-key-setup.unsupported-reason"
            : requiresFaceID ? "host-key-setup.face-id-unavailable" : "host-key-setup.face-id-risk"
        let label = headerFooterLabel(in: view, identifier: id)
        label.text = text
        return view
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch sections[indexPath.section] {
        case .connection:
            activateConnectionSettings()
        case .setup:
            if setupRows[indexPath.row] == .enroll { activateEnrollment() }
        case .route:
            let node = currentSnapshot.routes[indexPath.row]
            guard node.id != currentSnapshot.id, let onSelectNode else { return }
            onSelectNode(node.id)
            reloadEligibility()
        case .login:
            break
        }
    }
}
#endif
