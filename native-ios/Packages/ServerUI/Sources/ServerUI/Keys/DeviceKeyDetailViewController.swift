import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

@MainActor
public final class DeviceKeyListRowView: UIControl {
    public let theme: ShinTheme
    public let detail: DeviceKeyDetail

    public init(theme: ShinTheme, detail: DeviceKeyDetail) {
        self.theme = theme
        self.detail = detail
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "device-key-row"
        isAccessibilityElement = true
        accessibilityLabel = "\(detail.name), \(detail.listRowSubtitle)"

        let nameLabel = ServerDesign.label(
            detail.name, role: .headline, color: theme.text, id: "device-key-row.name")
        nameLabel.numberOfLines = 1
        let statusLabel = ServerDesign.label(
            detail.listRowSubtitle, role: .subheadline,
            color: detail.needsReimport ? theme.error : theme.textSecondary, id: "device-key-row.status")
        let stack = UIStackView(arrangedSubviews: [nameLabel, statusLabel])
        stack.axis = .vertical
        stack.spacing = CGFloat(ShinSpacing.xs)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.isAccessibilityElement = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: CGFloat(ShinSpacing.xs)),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -CGFloat(ShinSpacing.xs)),
            heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

@MainActor
public final class DeviceKeyDetailViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    public let theme: ShinTheme
    public let detail: DeviceKeyDetail
    public let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let gate: DeviceKeyGate
    private let onImportAgain: () -> Void
    private var copiedLabel: UILabel!
    private var copiedShown = false
    /// Where the copied public key goes (the pasteboard; tests replace it).
    public var copyText: (String) -> Void = { UIPasteboard.general.string = $0 }
    private var alwaysAskRow: ShinSwitchRow?
    private var applyingGateResult = false
    /// The Face ID wait of an `AsyncDeviceKeyGate` toggle, for tests.
    public private(set) var pendingGate: Task<Void, Never>?

    private enum Section: Equatable {
        case recovery
        case key
        case publicKey
        case actions
        case faceID

        var title: String? {
            switch self {
            case .recovery: return nil
            case .key: return L10n.Server.deviceKeyDetailKey
            case .publicKey: return L10n.Server.publicKey
            case .actions: return nil
            case .faceID: return L10n.Server.faceIdLabel
            }
        }
    }

    private var sections: [Section] {
        var result: [Section] = []
        if detail.needsReimport { result.append(.recovery) }
        result.append(.key)
        result.append(.publicKey)
        result.append(.actions)
        if detail.showsAlwaysAskSwitch || detail.faceIdCaption != nil { result.append(.faceID) }
        return result
    }

    public init(
        theme: ShinTheme,
        detail: DeviceKeyDetail,
        gate: DeviceKeyGate,
        onImportAgain: @escaping () -> Void
    ) {
        self.theme = theme
        self.detail = detail
        self.gate = gate
        self.onImportAgain = onImportAgain
        super.init(nibName: nil, bundle: nil)
        title = detail.name
        navigationItem.title = detail.name
        navigationItem.largeTitleDisplayMode = .always
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.groupedListBackground.uiColor
        ServerDesign.configureGroupedTable(tableView, theme: theme, id: "device-key-detail.table")
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(ServerGroupedCell.self, forCellReuseIdentifier: "device-key-detail.cell")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "device-key-detail.header")
        view.addSubview(tableView)
        ServerDesign.pinGroupedTable(
            tableView, in: self, theme: theme, maxWidth: CGFloat(ShinLayout.readableWidth))
        registerForTraitChanges([UITraitUserInterfaceIdiom.self]) { (self: Self, _: UITraitCollection) in
            self.tableView.reloadData()
        }
    }

    private func rowCount(in section: Section) -> Int {
        switch section {
        case .recovery: return 3
        case .key: return 3
        case .publicKey: return 1
        case .actions: return 2
        case .faceID: return detail.showsAlwaysAskSwitch ? 2 : 1
        }
    }

    public func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rowCount(in: sections[section])
    }


    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let sectionKind = sections[section]
        guard let title = sectionKind.title else { return nil }
        guard let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: "device-key-detail.header") else { return nil }
        let id = sectionKind == .faceID ? "device-key-detail.faceid-section" : "device-key-detail.section-header"
        let label = ServerDesign.groupedHeaderFooterLabel(in: header, theme: theme, id: id)
        label.text = title
        return header
    }

    private func embed(_ view: UIView, in cell: UITableViewCell, top: CGFloat = CGFloat(ShinSpacing.sm), bottom: CGFloat = CGFloat(ShinSpacing.sm)) {
        view.removeFromSuperview()
        cell.contentView.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            view.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            view.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: top),
            view.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -bottom),
        ])
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let section = sections[indexPath.section]
        let count = rowCount(in: section)
        let cell = tableView.dequeueReusableCell(withIdentifier: "device-key-detail.cell", for: indexPath)
        let position = GroupedCellPosition.at(row: indexPath.row, count: count)
        ServerDesign.configureCell(
            cell, theme: theme, id: "device-key-detail.cell.\(indexPath.section).\(indexPath.row)",
            position: position, selection: section == .actions ? .default : .none)
        switch section {
        case .recovery:
            if indexPath.row == 0 {
                let heading = ServerDesign.label(
                    L10n.Server.needsReimport, role: .title3, color: theme.error, id: "device-key-detail.needs-reimport")
                embed(heading, in: cell)
            } else if indexPath.row == 1 {
                let device = ServerDeviceCopy.deviceName(for: traitCollection)
                let explanation = ServerDesign.label(
                    L10n.Server.deviceKeyMissingBody(device, device),
                    role: .body, color: theme.textSecondary, id: "device-key-detail.needs-reimport-explanation")
                embed(explanation, in: cell)
            } else {
                let importButton = ServerDesign.primaryButton(
                    theme: theme, title: L10n.Server.importAgain, id: "device-key-detail.import-again"
                ) { [weak self] in self?.onImportAgain() }
                embed(importButton, in: cell)
                ServerDesign.hideSeparator(of: cell)
            }
        case .key:
            let rows: [(String, String, String, Bool)] = [
                (L10n.Server.keyType, detail.typeLabel, "device-key-detail.type", false),
                (L10n.Server.keyFingerprint, detail.wrappedFingerprint, "device-key-detail.fingerprint", true),
                (L10n.Server.installedOn, detail.installedOnText, "device-key-detail.installed", false),
            ]
            let row = rows[indexPath.row]
            let caption = ServerDesign.label(row.0, role: .footnote, color: theme.textSecondary)
            let value = ServerDesign.label(row.1, role: row.3 ? .monoMeta : .body, color: theme.text, id: row.2)
            let stack = UIStackView(arrangedSubviews: [caption, value])
            stack.axis = .vertical
            stack.spacing = CGFloat(ShinSpacing.xs)
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
                stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
                stack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
                stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            ])
        case .publicKey:
            let publicKey = UITextView()
            publicKey.text = detail.publicKeyLine
            publicKey.font = ShinTypography.font(for: .monoMeta, category: traitCollection.preferredContentSizeCategory)
            publicKey.textColor = theme.text.uiColor
            publicKey.backgroundColor = .clear
            publicKey.isEditable = false
            publicKey.isSelectable = true
            publicKey.isScrollEnabled = false
            publicKey.textContainerInset = .zero
            publicKey.textContainer.lineFragmentPadding = 0
            publicKey.accessibilityIdentifier = "device-key-detail.public-key"
            publicKey.accessibilityLabel = L10n.Server.publicKey
            publicKey.setContentHuggingPriority(.required, for: .vertical)
            publicKey.translatesAutoresizingMaskIntoConstraints = false
            embed(publicKey, in: cell)
        case .actions:
            ServerDesign.hideSeparator(of: cell)
            if indexPath.row == 0 {
                let copyButton = ServerDesign.secondaryButton(
                    theme: theme, title: L10n.Server.copyPublicKey, id: "device-key-detail.copy", systemImage: "doc.on.doc"
                ) { [weak self] in self?.copyPublicKey() }
                copiedLabel = ServerDesign.label(
                    L10n.Server.publicKeyCopiedPeriod, role: .subheadline, color: theme.textSecondary,
                    id: "device-key-detail.copied", alignment: .center)
                copiedLabel.isHidden = !copiedShown
                let stack = UIStackView(arrangedSubviews: [copyButton, copiedLabel])
                stack.axis = .vertical
                stack.spacing = CGFloat(ShinSpacing.sm)
                stack.translatesAutoresizingMaskIntoConstraints = false
                cell.contentView.addSubview(stack)
                NSLayoutConstraint.activate([
                    stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
                    stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
                    stack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
                    stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
                ])
            } else {
                let shareButton = ServerDesign.secondaryButton(
                    theme: theme, title: L10n.Server.sharePublicKey, id: "device-key-detail.share",
                    systemImage: "square.and.arrow.up"
                ) { [weak self] in self?.sharePublicKey() }
                embed(shareButton, in: cell)
            }
        case .faceID:
            if detail.showsAlwaysAskSwitch {
                if indexPath.row == 0 {
                    let row = alwaysAskRow ?? ShinSwitchRow(
                        theme: theme,
                        title: L10n.Server.alwaysAskForKey,
                        subtitle: nil,
                        isOn: detail.alwaysAsk
                    ) { [weak self] value in
                        self?.alwaysAskToggled(value)
                    }
                    row.accessibilityIdentifier = "device-key-detail.always-ask"
                    ServerDesign.hideSeparator(of: cell) // the next row is this switch's caption
                    row.translatesAutoresizingMaskIntoConstraints = false
                    alwaysAskRow = row
                    row.removeFromSuperview()
                    cell.contentView.addSubview(row)
                    NSLayoutConstraint.activate([
                        row.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
                        row.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
                        row.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
                        row.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
                    ])
                } else {
                    let caption = ServerDesign.label(
                        L10n.Server.alwaysAskFooter,
                        role: .subheadline, color: theme.textSecondary,
                        id: "device-key-detail.always-ask-caption")
                    embed(caption, in: cell)
                }
            } else if let caption = detail.faceIdCaption(deviceName: ServerDeviceCopy.deviceName(for: traitCollection)) {
                let label = ServerDesign.label(
                    caption, role: .subheadline, color: theme.textSecondary, id: "device-key-detail.faceid-caption")
                embed(label, in: cell)
            }
        }
        return cell
    }

    private func copyPublicKey() {
        copyText(detail.copyText)
        copiedShown = true
        copiedLabel?.isHidden = false
        // The row grows for the note (#755: it was clipped until the table was laid out again).
        tableView.performBatchUpdates(nil)
        UIAccessibility.post(notification: .announcement, argument: L10n.Server.publicKeyCopied)
    }

    private func sharePublicKey() {
        let activity = UIActivityViewController(activityItems: [detail.shareText], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = view
        activity.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(activity, animated: true)
    }

    private func alwaysAskToggled(_ value: Bool) {
        guard !applyingGateResult, let row = alwaysAskRow else { return }
        let previous = !value
        let reason = L10n.Server.changeFaceIdSetting
        if let asyncGate = gate as? AsyncDeviceKeyGate {
            row.setComponentEnabled(false)
            let keyID = detail.id
            pendingGate = Task { @MainActor [weak self, weak row] in
                let allowed = await asyncGate.authenticateAsync(reason: reason)
                guard let self, let row else { return }
                row.setComponentEnabled(true)
                if allowed {
                    asyncGate.setAlwaysAsk(value, forKeyID: keyID)
                } else {
                    self.applyingGateResult = true
                    row.setRowOn(previous)
                    self.applyingGateResult = false
                }
            }
            return
        }
        guard gate.authenticate(reason: reason) else {
            applyingGateResult = true
            row.setRowOn(previous)
            applyingGateResult = false
            return
        }
        gate.setAlwaysAsk(value, forKeyID: detail.id)
    }
}
#endif
