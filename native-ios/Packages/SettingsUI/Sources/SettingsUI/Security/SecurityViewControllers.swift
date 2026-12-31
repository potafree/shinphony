import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinAuth
import ShinDesign
import UIKit

/// Shared helpers for the NR-70 settings pages (M118): grouped footnote
/// headers/footers that scale with Dynamic Type, word-wrapped
/// `UIListContentConfiguration` rows, tinted action rows.
@MainActor
enum SecurityPageStyle {
    static func installHeaderFooter(_ tableView: UITableView, slug: String) {
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "\(slug).header")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "\(slug).footer")
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.sectionFooterHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = ShinHitSize.touch
        tableView.estimatedSectionFooterHeight = ShinHitSize.touch
    }

    static func headerView(
        theme: ShinTheme,
        in tableView: UITableView,
        reuseIdentifier: String,
        text: String,
        traitCollection: UITraitCollection,
        accessibilityIdentifier: String
    ) -> UIView {
        let view = tableView.dequeueReusableHeaderFooterView(withIdentifier: reuseIdentifier)
            ?? UITableViewHeaderFooterView(reuseIdentifier: reuseIdentifier)
        view.contentView.backgroundColor = .clear
        view.contentView.subviews.forEach { $0.removeFromSuperview() }
        let label = UILabel()
        label.text = text
        label.font = ShinTypography.font(for: .footnote, category: traitCollection.preferredContentSizeCategory)
        label.textColor = theme.textSecondary.uiColor
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        label.lineBreakMode = .byWordWrapping
        label.accessibilityIdentifier = accessibilityIdentifier
        label.translatesAutoresizingMaskIntoConstraints = false
        view.contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg + ShinSpacing.xs)),
            label.trailingAnchor.constraint(equalTo: view.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.xs * 0.5)),
            label.topAnchor.constraint(equalTo: view.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            label.bottomAnchor.constraint(equalTo: view.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm + 2)),
        ])
        return view
    }

    static func footnoteView(
        theme: ShinTheme,
        in tableView: UITableView,
        reuseIdentifier: String,
        text: String,
        traitCollection: UITraitCollection,
        accessibilityIdentifier: String
    ) -> UIView {
        let view = tableView.dequeueReusableHeaderFooterView(withIdentifier: reuseIdentifier)
            ?? UITableViewHeaderFooterView(reuseIdentifier: reuseIdentifier)
        view.contentView.backgroundColor = .clear
        view.contentView.subviews.forEach { $0.removeFromSuperview() }
        let label = UILabel()
        label.text = text
        label.font = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .systemFont(ofSize: 13), compatibleWith: traitCollection)
        label.textColor = theme.textSecondary.uiColor
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        label.lineBreakMode = .byWordWrapping
        label.accessibilityIdentifier = accessibilityIdentifier
        label.translatesAutoresizingMaskIntoConstraints = false
        view.contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg + ShinSpacing.xs)),
            label.trailingAnchor.constraint(equalTo: view.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.xs * 0.5)),
            label.topAnchor.constraint(equalTo: view.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            label.bottomAnchor.constraint(equalTo: view.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm + 2)),
        ])
        return view
    }

    static func textConfig(
        theme: ShinTheme,
        traitCollection: UITraitCollection,
        _ text: String,
        color: UIColor,
        secondary: String? = nil,
        secondaryColor: UIColor? = nil
    ) -> UIListContentConfiguration {
        var config = secondary == nil ? UIListContentConfiguration.cell() : UIListContentConfiguration.subtitleCell()
        config.text = text
        config.textProperties.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        config.textProperties.color = color
        config.textProperties.lineBreakMode = .byWordWrapping
        if let secondary {
            config.secondaryText = secondary
            config.secondaryTextProperties.font = ShinTypography.font(for: .subheadline, category: traitCollection.preferredContentSizeCategory)
            config.secondaryTextProperties.color = secondaryColor ?? theme.textSecondary.uiColor
            config.secondaryTextProperties.lineBreakMode = .byWordWrapping
        }
        return config
    }

    static func valueConfig(
        theme: ShinTheme,
        traitCollection: UITraitCollection,
        _ text: String,
        secondary: String?
    ) -> UIListContentConfiguration {
        var config = UIListContentConfiguration.valueCell()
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

    /// A switch row embedded in the cell content view (labels wrap beside
    /// the switch at AX sizes). A `ShinSwitch` as `accessoryView` renders
    /// at the leading edge in Catalyst host renders (#570 item 4).
    static func embedSwitchRow(
        in cell: UITableViewCell,
        theme: ShinTheme,
        traitCollection: UITraitCollection,
        title: String,
        subtitle: String? = nil,
        isOn: Bool,
        switchAccessibilityIdentifier: String,
        onToggle: @escaping (Bool) -> Void
    ) {
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        titleLabel.textColor = theme.text.uiColor
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.adjustsFontForContentSizeCategory = true
        let stack = UIStackView(arrangedSubviews: [titleLabel])
        stack.axis = .vertical
        stack.spacing = 2
        stack.isAccessibilityElement = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        if let subtitle {
            let subtitleLabel = UILabel()
            subtitleLabel.text = subtitle
            subtitleLabel.font = ShinTypography.font(for: .subheadline, category: traitCollection.preferredContentSizeCategory)
            subtitleLabel.textColor = theme.textSecondary.uiColor
            subtitleLabel.numberOfLines = 0
            subtitleLabel.lineBreakMode = .byWordWrapping
            subtitleLabel.adjustsFontForContentSizeCategory = true
            stack.addArrangedSubview(subtitleLabel)
        }
        let toggle = ShinSwitch(theme: theme, isOn: isOn, onChange: onToggle)
        toggle.accessibilityIdentifier = switchAccessibilityIdentifier
        toggle.switchControl.accessibilityLabel = title
        toggle.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(stack)
        cell.contentView.addSubview(toggle)
        // The labels' width is fixed by the switch (not just bounded), so self-sizing measures the wrapped title:
        // a "≥" left the fitting pass measuring one line and the second line was clipped (#723 render).
        toggle.setContentHuggingPriority(.required, for: .horizontal)
        toggle.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg + ShinSpacing.xs)),
            stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.md)),
            stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.md)),
            toggle.leadingAnchor.constraint(equalTo: stack.trailingAnchor, constant: CGFloat(ShinSpacing.md)),
            toggle.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.xl)),
            toggle.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
        ])
    }

    static func configureCell(_ cell: UITableViewCell, theme: ShinTheme, identifier: String) {
        cell.contentConfiguration = nil
        // D3: UIBackgroundConfiguration.listGroupedCell() owns the card (it was a plain background colour, F2b).
        cell.backgroundColor = .clear
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = theme.raised.uiColor
        background.strokeColor = .clear
        background.strokeWidth = 0
        cell.backgroundConfiguration = background
        cell.accessibilityIdentifier = identifier
        cell.accessoryType = .none
        cell.accessoryView = nil
        cell.selectionStyle = .none
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
    }
}

/// Settings › Security: the Face ID switch with its Ask-again policy and
/// timeouts, the restart note and one-time change note as footers, and
/// the workspace-preview privacy row. Every choice is a sub page.
@MainActor
public final class SecurityViewController: SettingsListViewController {
    public let model: SecuritySettingsModel
    public let previewModel: PreviewPreferenceModel?
    public let kindName: String
    /// Opens the trusted host keys (#755). The row shows only when the app wires it.
    public var onKnownHosts: (() -> Void)? {
        didSet {
            if isViewLoaded { reloadTable() }
        }
    }

    private enum Section: CaseIterable {
        case security
        case hosts
        case privacy

        var title: String? {
            switch self {
            case .security: return L10n.Settings.Security.security
            case .hosts: return L10n.Settings.Security.trustedComputers
            case .privacy: return L10n.Settings.Security.privacy
            }
        }
    }

    private enum Row {
        case faceID
        case askAgain
        case window
        case keepOpen
        case knownHosts
        case preview
    }

    // Keep section counts, row identities, headers and footers consistent across
    // model mutations while covered by a pushed settings controller.
    private var tableSnapshot: [(section: Section, rows: [Row], header: String?, footer: String?)] = []

    private var sections: [Section] {
        var result: [Section] = [.security]
        if onKnownHosts != nil { result.append(.hosts) }
        if previewModel != nil { result.append(.privacy) }
        return result
    }

    public init(
        theme: ShinTheme,
        model: SecuritySettingsModel,
        previewModel: PreviewPreferenceModel? = nil,
        kindName: String = "Face ID"
    ) {
        self.model = model
        self.previewModel = previewModel
        self.kindName = kindName
        super.init(theme: theme)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override func languageDidChange() {
        title = L10n.Settings.Security.security
        navigationItem.title = L10n.Settings.Security.security
        rebuildSnapshot()
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.Security.security
        navigationItem.title = L10n.Settings.Security.security
        tableView.accessibilityIdentifier = "security.table"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "security.cell")
        SecurityPageStyle.installHeaderFooter(tableView, slug: "security")
        reloadTable()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceIdiom.self]) { (self: Self, _: UITraitCollection) in
            self.reloadTable()
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.model.load()
            self.reloadTable()
        }
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadTable()
    }

    private func rows(in section: Section) -> [Row] {
        switch section {
        case .privacy:
            return [.preview]
        case .hosts:
            return [.knownHosts]
        case .security:
            guard model.settings.enabled else { return [.faceID] }
            var rows: [Row] = [.faceID, .askAgain]
            switch model.settings.policy {
            case .oncePerUnlock: rows.append(.window)
            case .keepWhileOpen: rows.append(.keepOpen)
            case .everyConnection: break
            }
            return rows
        }
    }

    private func footerText(for section: Section) -> String? {
        guard section == .security else { return nil }
        return model.footerText(kindName: kindName, deviceName: SettingsDeviceCopy.deviceName(for: traitCollection))
    }

    private func rebuildSnapshot() {
        tableSnapshot = sections.map { section in
            (section, rows(in: section), section.title, footerText(for: section))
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
              let title = tableSnapshot[section].header else { return nil }
        return SecurityPageStyle.headerView(theme: theme, in: tableView, reuseIdentifier: "security.header",
                                              text: title, traitCollection: traitCollection,
                                              accessibilityIdentifier: "security.header.\(section)")
    }

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard tableSnapshot.indices.contains(section),
              let text = tableSnapshot[section].footer else { return nil }
        return SecurityPageStyle.footnoteView(theme: theme, in: tableView, reuseIdentifier: "security.footer",
                                              text: text, traitCollection: traitCollection,
                                              accessibilityIdentifier: "security.footer.\(tableSnapshot[section].section)")
    }


    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let row = row(at: indexPath) else { return UITableViewCell() }
        let cell = tableView.dequeueReusableCell(withIdentifier: "security.cell", for: indexPath)
        switch row {
        case .faceID:
            SecurityPageStyle.configureCell(cell, theme: theme, identifier: "security.face-id")
            let title = L10n.Settings.Security.requireFor(kindName)
            cell.accessibilityLabel = "\(title), \(L10n.Settings.Security.askBeforeKey)"
            SecurityPageStyle.embedSwitchRow(
                in: cell, theme: theme, traitCollection: traitCollection,
                title: title, subtitle: L10n.Settings.Security.askBeforeKey,
                isOn: model.settings.enabled,
                switchAccessibilityIdentifier: "security.face-id.switch") { [weak self] on in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        _ = await self.model.setEnabled(on)
                        self.reloadTable()
                    }
                }
        case .askAgain:
            SecurityPageStyle.configureCell(cell, theme: theme, identifier: "security.ask-again")
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            let value = model.settings.policy == .keepWhileOpen
                ? "\(model.settings.policy.uiShortLabel) · \(model.settings.keepOpenHours) h"
                : model.settings.policy.uiShortLabel
            cell.accessibilityLabel = "\(L10n.Settings.Security.askAgain), \(value)"
            cell.contentConfiguration = SecurityPageStyle.valueConfig(
                theme: theme, traitCollection: traitCollection, L10n.Settings.Security.askAgain, secondary: value)
        case .window:
            SecurityPageStyle.configureCell(cell, theme: theme, identifier: "security.window")
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            let value = BiometricTexts.windowLabel(minutes: model.settings.windowMinutes)
            cell.accessibilityLabel = "\(L10n.Settings.Security.stayUnlockedInBackground), \(value)"
            cell.contentConfiguration = SecurityPageStyle.valueConfig(
                theme: theme, traitCollection: traitCollection,
                L10n.Settings.Security.stayUnlockedInBackground, secondary: value)
        case .keepOpen:
            SecurityPageStyle.configureCell(cell, theme: theme, identifier: "security.keep-open")
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            let value = BiometricTexts.keepOpenLabel(hours: model.settings.keepOpenHours)
            cell.accessibilityLabel = "\(L10n.Settings.Security.keepUnlockedFor), \(value)"
            cell.contentConfiguration = SecurityPageStyle.valueConfig(
                theme: theme, traitCollection: traitCollection, L10n.Settings.Security.keepUnlockedFor, secondary: value)
        case .knownHosts:
            SecurityPageStyle.configureCell(cell, theme: theme, identifier: "security.known-hosts")
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            cell.accessibilityLabel = L10n.Settings.Security.knownHosts
            cell.contentConfiguration = SecurityPageStyle.valueConfig(
                theme: theme, traitCollection: traitCollection, L10n.Settings.Security.knownHosts, secondary: nil)
        case .preview:
            SecurityPageStyle.configureCell(cell, theme: theme, identifier: "security.preview")
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            cell.accessibilityLabel = L10n.Settings.Security.workspacePreviews
            cell.contentConfiguration = SecurityPageStyle.valueConfig(
                theme: theme, traitCollection: traitCollection, L10n.Settings.Security.workspacePreviews, secondary: nil)
        }
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let row = row(at: indexPath) else { return }
        switch row {
        case .askAgain:
            navigationController?.pushViewController(
                BiometricPolicyViewController(theme: theme, model: model, kindName: kindName), animated: true)
        case .window:
            navigationController?.pushViewController(
                SecurityChoiceViewController(
                    theme: theme, title: L10n.Settings.Security.stayUnlockedInBackground,
                    identifierPrefix: "security.window",
                    options: BiometricChoices.windowMinutes.map {
                        (value: $0, label: BiometricTexts.windowLabel(minutes: $0))
                    },
                    selected: model.settings.windowMinutes) { [weak self] minutes in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            _ = await self.model.setWindowMinutes(minutes)
                            self.reloadTable()
                        }
                    }, animated: true)
        case .keepOpen:
            navigationController?.pushViewController(
                SecurityChoiceViewController(
                    theme: theme, title: L10n.Settings.Security.keepUnlockedFor,
                    identifierPrefix: "security.keep-open",
                    options: BiometricChoices.keepOpenHours.map {
                        (value: $0, label: BiometricTexts.keepOpenLabel(hours: $0))
                    },
                    selected: model.settings.keepOpenHours) { [weak self] hours in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            _ = await self.model.setKeepOpenHours(hours)
                            self.reloadTable()
                        }
                    }, animated: true)
        case .preview:
            guard let previewModel else { return }
            navigationController?.pushViewController(
                PreviewPreferenceViewController(theme: theme, model: previewModel), animated: true)
        case .knownHosts:
            onKnownHosts?()
        case .faceID:
            break
        }
    }
}

/// Ask again: one checkmarked list (never a dialog); keeping a key
/// unlocked needs a Face ID, and a cancel keeps the current choice.
@MainActor
public final class BiometricPolicyViewController: SettingsListViewController {
    public let model: SecuritySettingsModel
    public let kindName: String

    public init(theme: ShinTheme, model: SecuritySettingsModel, kindName: String = "Face ID") {
        self.model = model
        self.kindName = kindName
        super.init(theme: theme)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override func languageDidChange() {
        title = L10n.Settings.Security.askAgain
        navigationItem.title = L10n.Settings.Security.askAgain
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.Security.askAgain
        navigationItem.title = L10n.Settings.Security.askAgain
        tableView.accessibilityIdentifier = "security.policy.table"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "security.policy.cell")
        SecurityPageStyle.installHeaderFooter(tableView, slug: "security.policy")
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceIdiom.self]) { (self: Self, _: UITraitCollection) in
            self.tableView.reloadData()
        }
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        BiometricKeyPolicy.allCases.count
    }

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        SecurityPageStyle.footnoteView(
            theme: theme, in: tableView, reuseIdentifier: "security.policy.footer",
            text: BiometricTexts.policyFooter(kindName: kindName),
            traitCollection: traitCollection, accessibilityIdentifier: "security.policy.footer")
    }


    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard BiometricKeyPolicy.allCases.indices.contains(indexPath.row) else { return UITableViewCell() }
        let cell = tableView.dequeueReusableCell(withIdentifier: "security.policy.cell", for: indexPath)
        let policy = BiometricKeyPolicy.allCases[indexPath.row]
        SecurityPageStyle.configureCell(cell, theme: theme, identifier: "security.policy.\(policy)")
        cell.selectionStyle = .default
        let selected = policy == model.settings.policy
        cell.accessoryType = selected ? .checkmark : .none
        cell.accessibilityLabel = selected ? L10n.Common.itemSelected(policy.uiLabel) : policy.uiLabel
        cell.accessibilityTraits = selected ? [.button, .selected] : [.button]
        cell.contentConfiguration = SecurityPageStyle.textConfig(
            theme: theme, traitCollection: traitCollection, policy.uiLabel,
            color: theme.text.uiColor,
            secondary: policy.uiDetail(deviceName: SettingsDeviceCopy.deviceName(for: traitCollection)))
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard BiometricKeyPolicy.allCases.indices.contains(indexPath.row) else { return }
        let policy = BiometricKeyPolicy.allCases[indexPath.row]
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await self.model.setPolicy(policy)
            if ok {
                self.navigationController?.popViewController(animated: true)
            } else {
                self.tableView.reloadData()
            }
        }
    }
}

/// A checkmarked choice list (background timeout, keep-unlocked hours).
@MainActor
public final class SecurityChoiceViewController: SettingsListViewController {
    private let options: [(value: Int, label: String)]
    private let selected: Int
    private let identifierPrefix: String
    private let onSelect: (Int) -> Void

    public init(
        theme: ShinTheme,
        title: String,
        identifierPrefix: String,
        options: [(value: Int, label: String)],
        selected: Int,
        onSelect: @escaping (Int) -> Void
    ) {
        self.options = options
        self.selected = selected
        self.identifierPrefix = identifierPrefix
        self.onSelect = onSelect
        super.init(theme: theme)
        self.title = title
        navigationItem.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override func viewDidLoad() {
        super.viewDidLoad()
        tableView.accessibilityIdentifier = "\(identifierPrefix).table"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "security.choice.cell")
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.tableView.reloadData()
        }
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        options.count
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard options.indices.contains(indexPath.row) else { return UITableViewCell() }
        let cell = tableView.dequeueReusableCell(withIdentifier: "security.choice.cell", for: indexPath)
        let option = options[indexPath.row]
        SecurityPageStyle.configureCell(cell, theme: theme, identifier: "\(identifierPrefix).\(option.value)")
        cell.selectionStyle = .default
        let isSelected = option.value == selected
        cell.accessoryType = isSelected ? .checkmark : .none
        cell.accessibilityLabel = isSelected ? L10n.Common.itemSelected(option.label) : option.label
        cell.accessibilityTraits = isSelected ? [.button, .selected] : [.button]
        cell.contentConfiguration = SecurityPageStyle.textConfig(
            theme: theme, traitCollection: traitCollection, option.label, color: theme.text.uiColor)
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard options.indices.contains(indexPath.row) else { return }
        onSelect(options[indexPath.row].value)
        navigationController?.popViewController(animated: true)
    }
}

/// Workspace-preview privacy: Save persists the draft, Cancel discards
/// it; a late saved value updates an untouched draft.
@MainActor
public final class PreviewPreferenceViewController: SettingsListViewController {
    public let model: PreviewPreferenceModel

    public init(theme: ShinTheme, model: PreviewPreferenceModel) {
        self.model = model
        super.init(theme: theme)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override func languageDidChange() {
        title = L10n.Settings.Security.workspacePreviews
        navigationItem.title = L10n.Settings.Security.workspacePreviews
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.Security.workspacePreviews
        navigationItem.title = L10n.Settings.Security.workspacePreviews
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: L10n.Common.cancel, style: .plain, target: self, action: #selector(cancelTapped))
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: L10n.Common.save, style: .done, target: self, action: #selector(saveTapped))
        tableView.accessibilityIdentifier = "security.preview.table"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "security.preview.cell")
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.tableView.reloadData()
        }
    }

    @objc private func cancelTapped() {
        model.cancel()
        navigationController?.popViewController(animated: true)
    }

    @objc private func saveTapped() {
        model.save()
        navigationController?.popViewController(animated: true)
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 1 }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "security.preview.cell", for: indexPath)
        SecurityPageStyle.configureCell(cell, theme: theme, identifier: "security.preview.toggle")
        cell.accessibilityLabel = L10n.Settings.Security.workspacePreviews
        SecurityPageStyle.embedSwitchRow(
            in: cell, theme: theme, traitCollection: traitCollection,
            title: L10n.Settings.Security.workspacePreviews,
            subtitle: L10n.Settings.Security.privateSnapshotsHidden,
            isOn: model.showsPreviews,
            switchAccessibilityIdentifier: "security.preview.switch") { [weak self] on in
                self?.model.setShowsPreviews(on)
            }
        return cell
    }
}
#endif
