import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import ShinModels
import UIKit

/// Shared inset-grouped settings list: grouped background is the theme's canvas
/// token, cells sit on the raised token with the Light 0.5pt cardBorder, and on wide
/// screens the list is centred at a 640pt reading width inside `contentGuide`.
@MainActor
public class SettingsListViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, SettingsThemeApplying,
    SettingsLanguageApplying {
    /// Changes while the page is open when the user picks Light or Dark in Settings ▸ Appearance (F2b #752).
    public private(set) var theme: ShinTheme
    public let tableView: UITableView
    public let contentGuide = UILayoutGuide()
    public private(set) var contentLeadingConstraint: NSLayoutConstraint!
    public private(set) var contentTrailingConstraint: NSLayoutConstraint!

    public init(theme: ShinTheme) {
        self.theme = theme
        tableView = UITableView(frame: .zero, style: .insetGrouped)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private var groupedPageColor: ShinColor {
        theme.isAppAppearance && !theme.isDark ? theme.surfaceRaised : theme.canvas
    }

    /// Recolours the page and redraws its rows with `theme`. Rows read `self.theme` when they are built, so a
    /// reload is enough; a subclass that keeps themed views of its own overrides `themeDidChange()`.
    public func apply(theme: ShinTheme) {
        guard theme != self.theme else { return }
        self.theme = theme
        guard isViewLoaded else { return }
        applyPageColors()
        themeDidChange()
        tableView.reloadData()
    }

    /// Called after `theme` changed and the page colours were applied, before the rows reload.
    public func themeDidChange() {}

    /// Relabels the page in the current UI language (#906): `languageDidChange()`, then the rows reload.
    public func applyLanguage() {
        guard isViewLoaded else { return }
        languageDidChange()
        tableView.reloadData()
    }

    /// Called when the UI language changed, before the rows reload; pages with a localized title override it.
    public func languageDidChange() {}

    private func applyPageColors() {
        view.backgroundColor = groupedPageColor.uiColor
        tableView.backgroundColor = groupedPageColor.uiColor
        tableView.tintColor = theme.accent.uiColor
        tableView.separatorColor = theme.hairline.uiColor
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        // Only the Settings root shows a Large Title; every page under it uses the inline title (F2b).
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = groupedPageColor.uiColor
        view.addLayoutGuide(contentGuide)
        contentLeadingConstraint = contentGuide.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        contentTrailingConstraint = contentGuide.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        NSLayoutConstraint.activate([
            contentLeadingConstraint,
            contentTrailingConstraint,
            contentGuide.topAnchor.constraint(equalTo: view.topAnchor),
            contentGuide.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        tableView.backgroundColor = groupedPageColor.uiColor
        tableView.tintColor = theme.accent.uiColor
        tableView.separatorColor = theme.hairline.uiColor
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 44
        tableView.cellLayoutMarginsFollowReadableWidth = false
        tableView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        // R7d: a field focused in any Settings list page stays above the keyboard (short Duo screens).
        ShinKeyboardAvoider.attach(to: tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: contentGuide.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: contentGuide.bottomAnchor),
            tableView.leadingAnchor.constraint(greaterThanOrEqualTo: contentGuide.leadingAnchor, constant: 16),
            tableView.trailingAnchor.constraint(lessThanOrEqualTo: contentGuide.trailingAnchor, constant: -16),
            tableView.centerXAnchor.constraint(equalTo: contentGuide.centerXAnchor),
            tableView.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
            // Fill the width up to 640 (NR-98d): inequalities alone left the width ambiguous, and the simulator laid
            // the key bar editor out with no width at all.
            { let fill = tableView.widthAnchor.constraint(equalTo: contentGuide.widthAnchor, constant: -32); fill.priority = .defaultHigh; return fill }(),
        ])
    }

    public func configuredCell(in tableView: UITableView, indexPath: IndexPath, reuseIdentifier: String = "cell") -> UITableViewCell {
        configuredCell(in: tableView, reuseIdentifier: reuseIdentifier)
    }

    public func configuredCell(in tableView: UITableView, reuseIdentifier: String = "cell") -> UITableViewCell {
        let ax = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let reuseID = ax ? reuseIdentifier + ".subtitle" : reuseIdentifier
        let cell = tableView.dequeueReusableCell(withIdentifier: reuseID)
            ?? UITableViewCell(style: ax ? .subtitle : .value1, reuseIdentifier: reuseID)
        cell.backgroundColor = .clear
        cell.layoutMargins = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        cell.contentView.layoutMargins = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        // DESIGN.md 2026-12-16 grouped pages: page surfaceRaised in App Light, white cards, no border;
        // UIBackgroundConfiguration.listGroupedCell() owns the grouped corners.
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = theme.raised.uiColor
        background.strokeColor = .clear
        background.strokeWidth = 0
        cell.backgroundConfiguration = background
        cell.imageView?.image = nil
        cell.imageView?.accessibilityIdentifier = nil
        cell.imageView?.contentMode = .center
        cell.textLabel?.font = ShinTypography.font(for: .body)
        cell.textLabel?.textColor = theme.text.uiColor
        cell.textLabel?.numberOfLines = 0
        cell.textLabel?.lineBreakMode = .byWordWrapping
        cell.textLabel?.adjustsFontForContentSizeCategory = true
        cell.detailTextLabel?.font = ShinTypography.font(for: .subheadline)
        cell.detailTextLabel?.textColor = theme.textSecondary.uiColor
        // A legacy `.value1` cell sits the detail text at the trailing edge; a long value wrapped to four lines
        // and clipped into the neighbouring rows (#826). It truncates to one line. AX uses `.subtitle`, where the
        // detail text is its own line and wraps in full.
        cell.detailTextLabel?.numberOfLines = ax ? 0 : 1
        cell.detailTextLabel?.lineBreakMode = ax ? .byWordWrapping : .byTruncatingTail
        cell.detailTextLabel?.adjustsFontForContentSizeCategory = true
        cell.accessibilityLabel = cell.textLabel?.text
        return cell
    }

    public func numberOfSections(in tableView: UITableView) -> Int { 1 }
    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 0 }
    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        configuredCell(in: tableView, indexPath: indexPath)
    }
    /// The system's own header label is never used (it ignored the App theme and sat under the themed one):
    /// pages give their titles through `headerTitle(forSection:)`.
    public final func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { nil }

    /// A section's title; nil for an untitled section. Drawn by the themed grouped header.
    public func headerTitle(forSection section: Int) -> String? { nil }

    /// A titled section gets the themed grouped header (theme colour, footnote role, grows with Dynamic Type)
    /// in place of the system's label, which ignored the App theme (F2b round 2).
    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let title = headerTitle(forSection: section), !title.isEmpty else { return nil }
        return groupedHeader(in: tableView, slug: "settings.section.\(section)", text: title)
    }
    public func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { nil }

}

/// Placeholder page for settings sections owned by later tasks (Terminal: NR-69b,
/// Notifications: NR-68).
@MainActor
public final class SettingsPlaceholderViewController: UIViewController, SettingsThemeApplying {
    private var theme: ShinTheme
    private let placeholderTitle: String
    private let message: String
    private let label = UILabel()

    public func apply(theme: ShinTheme) {
        self.theme = theme
        guard isViewLoaded else { return }
        view.backgroundColor = theme.canvas.uiColor
        label.textColor = theme.textSecondary.uiColor
    }

    public init(theme: ShinTheme, title: String, message: String) {
        self.theme = theme
        placeholderTitle = title
        self.message = message
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = placeholderTitle
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = theme.canvas.uiColor
        label.text = message
        label.font = ShinTypography.font(for: .body)
        label.textColor = theme.textSecondary.uiColor
        label.numberOfLines = 0
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        label.accessibilityLabel = message
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
        ])
    }
}

/// Settings root (R5a): Apple Settings style `.insetGrouped` list with 28×28 monochrome
/// badges, trailing current values and disclosure chevrons. Large Title "Settings".
/// Regular width (≥ 700pt) adds a categories sidebar on the left and a readable-width 640
/// page on the right; compact widths keep the single grouped list.
@MainActor
public final class SettingsRootViewController: SettingsListViewController {
    private let model: AppearanceSettingsModel
    private let appVersion: String
    private let appBuild: String
    private let terminal: TerminalAppearanceSettingsModel?
    private let terminalFonts: TerminalFontProvider?
    /// Handed to the Terminal page it pushes: opens the key bar editor from there.
    public var onCustomizeKeyBar: ((UIViewController) -> Void)?
    /// NR-99: the app's pages for these rows. Notifications falls back to the placeholder when nil; Security and
    /// Device keys are shown only when set.
    public var onNotifications: ((UINavigationController) -> Void)?
    public var onSecurity: ((UINavigationController) -> Void)?
    public var onDeviceKeys: ((UINavigationController) -> Void)?
    /// NR-100: the app's M5 pages, shown only when the app wires them.
    public var onVoice: ((UINavigationController) -> Void)?
    public var onHelp: ((UINavigationController) -> Void)?
    /// #906/#952: Settings › General › Language (Follow System default, en, zh-Hans, zh-Hant); shown when wired.
    public var language: LanguageSettingsModel?
    /// R2a (D4): Settings › Home layout (Cards / List); the row is shown when the app wires the model.
    public var homeLayout: HomeLayoutSettingsModel?
    /// U16: Settings › Background Keepalive; the row is shown when the app wires the model.
    public var backgroundKeepAlive: BackgroundKeepAliveSettingsModel?
    /// The terminal frame rate the Terminal page reads; shown only when the app wires the model.
    public var terminalFrameRate: TerminalFrameRateSettingsModel?
    /// R5a: regular-width categories sidebar and selected category.
    private(set) var sidebarView: SettingsSidebarView?
    private(set) var selectedCategory: SettingsCategory = .general
    private(set) var isRegularSplit = false
    private var compactGuideLeading: NSLayoutConstraint?
    private var wideGuideLeading: NSLayoutConstraint?
    private var sidebarWidthConstraint: NSLayoutConstraint?

    public enum MainRow: Equatable {
        case appearance, language, homeLayout, terminal, backgroundKeepAlive, notifications, security, deviceKeys, voice, help
    }

    /// The main section's rows, in order.
    public var mainRows: [MainRow] {
        var rows: [MainRow] = [.appearance]
        if language != nil { rows.append(.language) }
        if homeLayout != nil { rows.append(.homeLayout) }
        rows.append(.terminal)
        if backgroundKeepAlive != nil { rows.append(.backgroundKeepAlive) }
        rows.append(.notifications)
        if onSecurity != nil { rows.append(.security) }
        if onDeviceKeys != nil { rows.append(.deviceKeys) }
        if onVoice != nil { rows.append(.voice) }
        if onHelp != nil { rows.append(.help) }
        return rows
    }

    public init(theme: ShinTheme, model: AppearanceSettingsModel, appVersion: String, appBuild: String,
                terminal: TerminalAppearanceSettingsModel? = nil, terminalFonts: TerminalFontProvider? = nil) {
        self.model = model
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.terminal = terminal
        self.terminalFonts = terminalFonts
        super.init(theme: theme)
    }

    public var terminalValueText: String? { terminal?.summary }

    /// Phone: one group per category (General, Notifications, Security, Help), the same split the iPad
    /// sidebar uses. It was one nine-row group (F2 #752).
    public var sectionCount: Int { availableCategories.count }

    /// The rows of each phone group, in order.
    public var groupedRows: [[MainRow]] { availableCategories.map(rows(in:)) }

    public var appearanceValueText: String? {
        SettingsAppearanceOption(mode: model.current).title
    }

    /// The version sits under the last group (About's row is gone; Help & privacy shows the version too).
    public func footerText(forSection section: Int) -> String? {
        guard section == sectionCount - 1 else { return nil }
        return L10n.Settings.versionFooter(appVersion, appBuild)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.title
        navigationItem.largeTitleDisplayMode = .always
        navigationController?.navigationBar.prefersLargeTitles = true
        let sidebar = SettingsSidebarView(theme: theme)
        sidebar.isHidden = true
        view.addSubview(sidebar)
        let width = sidebar.widthAnchor.constraint(equalToConstant: 300)
        sidebarWidthConstraint = width
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: view.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            width,
        ])
        sidebarView = sidebar
        contentLeadingConstraint.isActive = false
        let compact = contentGuide.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        let wide = contentGuide.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor)
        compact.isActive = true
        compactGuideLeading = compact
        wideGuideLeading = wide
        registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (self: Self, _: UITraitCollection) in
            self.view.setNeedsLayout()
        }
    }

    public override func themeDidChange() {
        sidebarView?.apply(theme: theme)
    }

    /// #906: the title and a titled Done button follow the UI language; rows reload after this.
    public override func languageDidChange() {
        title = L10n.Settings.title
        if let done = navigationItem.rightBarButtonItem, done.title != nil { done.title = L10n.Common.done }
        sidebarView?.applyLanguage()
        reloadSidebar()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.reloadData()
        reloadSidebar()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateLayoutMode()
    }

    private func updateLayoutMode() {
        let accessibility = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        // On a narrow regular iPad at accessibility sizes one centered list beats a cramped split.
        let wide = view.bounds.width >= 700 && !(accessibility && view.bounds.width < 1000)
        let sidebarWidth: CGFloat = accessibility ? 420 : 300
        if sidebarWidthConstraint?.constant != sidebarWidth {
            sidebarWidthConstraint?.constant = sidebarWidth
            view.setNeedsLayout()
        }
        if wide != isRegularSplit {
            isRegularSplit = wide
            sidebarView?.isHidden = !wide
            if wide {
                compactGuideLeading?.isActive = false
                wideGuideLeading?.isActive = true
            } else {
                wideGuideLeading?.isActive = false
                compactGuideLeading?.isActive = true
            }
            tableView.reloadData()
        }
        reloadSidebar()
    }

    private func rows(in category: SettingsCategory) -> [MainRow] {
        mainRows.filter { row in
            switch (category, row) {
            case (.general, .appearance), (.general, .language), (.general, .homeLayout), (.general, .terminal),
                 (.general, .backgroundKeepAlive), (.general, .voice): true
            case (.notifications, .notifications): true
            case (.security, .security), (.security, .deviceKeys): true
            case (.support, .help): true
            default: false
            }
        }
    }

    private var availableCategories: [SettingsCategory] {
        SettingsCategory.allCases.filter { !rows(in: $0).isEmpty }
    }

    private func reloadSidebar() {
        guard let sidebar = sidebarView else { return }
        let categories = availableCategories
        if !categories.contains(selectedCategory) {
            selectedCategory = categories.first ?? .general
        }
        sidebar.configure(categories: categories, selected: selectedCategory) { [weak self] category in
            guard let self else { return }
            self.selectedCategory = category
            self.sidebarView?.setSelected(category)
            self.tableView.reloadData()
            self.tableView.setContentOffset(.zero, animated: false)
        }
    }

    private func rowItem(at indexPath: IndexPath) -> MainRow {
        let categories = availableCategories
        let category = isRegularSplit ? selectedCategory
            : (categories.indices.contains(indexPath.section) ? categories[indexPath.section] : .general)
        let items = rows(in: category)
        return items.indices.contains(indexPath.row) ? items[indexPath.row] : .appearance
    }

    public override func numberOfSections(in tableView: UITableView) -> Int {
        isRegularSplit ? 1 : sectionCount
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if isRegularSplit { return rows(in: selectedCategory).count }
        let groups = groupedRows
        return groups.indices.contains(section) ? groups[section].count : 0
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if isRegularSplit {
            return (selectedCategory == .support || selectedCategory == .general) && section == 0 ? L10n.Settings.versionFooter(appVersion, appBuild) : nil
        }
        return footerText(forSection: section)
    }

    /// The version footer drawn as the themed grouped footnote (`theme.textSecondary`); the system footer label
    /// ignored the App theme and was unreadable in Dark (#906 PR 2). The text is the one above.
    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard let text = self.tableView(tableView, titleForFooterInSection: section) else { return nil }
        return groupedFooter(in: tableView, slug: "settings.version", section: section, text: text)
    }

    /// `titleForFooterInSection` still answers with the version (tests and VoiceOver read it), so UIKit also fills
    /// the footer's system label; it is hidden under the themed one.
    public func tableView(_ tableView: UITableView, willDisplayFooterView view: UIView, forSection section: Int) {
        guard let footer = view as? UITableViewHeaderFooterView else { return }
        footer.textLabel?.text = nil
        footer.textLabel?.isHidden = true
    }

    /// At accessibility sizes on a compact width a 40 pt title has ~245 pt beside the badge, and "Appearance"
    /// broke after "Appearanc". The badge gives its room to the title there, and a word that still cannot fit
    /// ("Notifications") is hyphenated instead of cut anywhere (F2b round 2).
    private func keepWordsWhole(in cell: UITableViewCell) {
        guard traitCollection.preferredContentSizeCategory.isAccessibilityCategory, !isRegularSplit,
              let label = cell.textLabel, let text = label.text else { return }
        cell.imageView?.image = nil
        let style = NSMutableParagraphStyle()
        style.hyphenationFactor = 1
        style.lineBreakMode = .byWordWrapping
        label.attributedText = NSAttributedString(string: text, attributes: [
            .paragraphStyle: style, .font: label.font as Any, .foregroundColor: label.textColor as Any,
        ])
    }

    private func badgeSymbol(for row: MainRow) -> String {
        switch row {
        case .appearance: return "circle.lefthalf.filled"
        case .language: return "globe"
        case .homeLayout: return "rectangle.grid.2x2"
        case .terminal: return "terminal"
        case .backgroundKeepAlive: return "bolt.horizontal"
        case .notifications: return "bell"
        case .security: return "lock.shield"
        case .deviceKeys: return "key"
        case .voice: return "waveform"
        case .help: return "questionmark.circle"
        }
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = configuredCell(in: tableView, indexPath: indexPath)
        let row = rowItem(at: indexPath)
        cell.imageView?.image = SettingsIconBadge.image(symbol: badgeSymbol(for: row), theme: theme)
        cell.imageView?.accessibilityIdentifier = "settings.badge.\(row)"
        switch row {
        case .appearance:
            cell.textLabel?.text = L10n.Settings.appearance
            cell.detailTextLabel?.text = appearanceValueText
            cell.accessibilityLabel = "\(L10n.Settings.appearance), \(appearanceValueText ?? "")"
        case .language:
            // #952: the value is the shown language's own name only ("System · English" truncated at 320 pt);
            // VoiceOver also says Follow System.
            let value: String?
            let spoken: String?
            switch language?.selection {
            case .system?:
                let endonym = language?.systemLanguage.endonym ?? ""
                value = endonym
                spoken = "\(L10n.Settings.followSystem), \(endonym)"
            case let .explicit(picked)?:
                value = picked.endonym
                spoken = picked.endonym
            case nil:
                value = nil
                spoken = nil
            }
            cell.textLabel?.text = L10n.Settings.language
            cell.detailTextLabel?.text = value
            cell.accessibilityLabel = spoken.map { "\(L10n.Settings.language), \($0)" } ?? L10n.Settings.language
        case .homeLayout:
            let value = homeLayout?.current.title
            cell.textLabel?.text = L10n.Settings.homeLayout
            cell.detailTextLabel?.text = value
            cell.accessibilityLabel = value.map { "\(L10n.Settings.homeLayout), \($0)" } ?? L10n.Settings.homeLayout
        case .terminal:
            cell.textLabel?.text = L10n.Settings.terminal
            cell.detailTextLabel?.text = terminalValueText
            cell.accessibilityLabel = terminalValueText.map { "\(L10n.Settings.terminal), \($0)" } ?? L10n.Settings.terminal
        case .backgroundKeepAlive:
            // The row label is short so both it and the one-line value fit at 393 pt; the pushed page keeps the
            // full name "Background Keepalive" (and VoiceOver reads it).
            cell.textLabel?.text = L10n.Settings.keepalive
            cell.detailTextLabel?.text = backgroundKeepAlive?.shortSummary
            cell.accessibilityLabel = backgroundKeepAlive.map { "\(L10n.Settings.backgroundKeepalive), \($0.summary)" } ?? L10n.Settings.backgroundKeepalive
        case .notifications:
            cell.textLabel?.text = L10n.Settings.notifications
            cell.detailTextLabel?.text = nil
            cell.accessibilityLabel = L10n.Settings.notifications
        case .security:
            cell.textLabel?.text = L10n.Settings.security
            cell.detailTextLabel?.text = nil
            cell.accessibilityLabel = L10n.Settings.security
        case .deviceKeys:
            // The page this opens is titled "SSH Keys"; the row uses the same name (F2b).
            cell.textLabel?.text = L10n.Settings.sshKeys
            cell.detailTextLabel?.text = nil
            cell.accessibilityLabel = L10n.Settings.sshKeys
        case .voice:
            cell.textLabel?.text = L10n.Settings.voiceInput
            cell.detailTextLabel?.text = nil
            cell.accessibilityLabel = L10n.Settings.voiceInput
        case .help:
            cell.textLabel?.text = L10n.Settings.help
            cell.detailTextLabel?.text = nil
            cell.accessibilityLabel = L10n.Settings.help
        }
        cell.accessibilityIdentifier = "settings.row.\(row)"
        cell.accessoryType = .disclosureIndicator
        keepWordsWhole(in: cell)
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch rowItem(at: indexPath) {
        case .appearance:
            navigationController?.pushViewController(
                AppearanceViewController(theme: theme, model: model), animated: true)
        case .language:
            if let language {
                navigationController?.pushViewController(LanguageSettingsViewController(theme: theme, model: language), animated: true)
            }
        case .homeLayout:
            if let homeLayout {
                navigationController?.pushViewController(HomeLayoutViewController(theme: theme, model: homeLayout), animated: true)
            }
        case .terminal where terminal != nil:
            guard let terminal else { return }
            let page = TerminalSettingsViewController(
                theme: theme, model: terminal, fonts: terminalFonts ?? TerminalFontProvider(fontDirectory: nil),
                frameRateModel: terminalFrameRate)
            page.onCustomizeKeyBar = onCustomizeKeyBar
            navigationController?.pushViewController(page, animated: true)
        case .terminal:
            navigationController?.pushViewController(
                SettingsPlaceholderViewController(
                    theme: theme, title: L10n.Settings.terminal,
                    message: L10n.Settings.terminalPlaceholder),
                animated: true)
        case .backgroundKeepAlive:
            guard let backgroundKeepAlive else { return }
            navigationController?.pushViewController(
                BackgroundKeepAliveViewController(theme: theme, model: backgroundKeepAlive), animated: true)
        case .notifications where onNotifications != nil:
            if let navigationController { onNotifications?(navigationController) }
        case .security:
            if let navigationController { onSecurity?(navigationController) }
        case .deviceKeys:
            if let navigationController { onDeviceKeys?(navigationController) }
        case .voice:
            if let navigationController { onVoice?(navigationController) }
        case .help:
            if let navigationController { onHelp?(navigationController) }
        case .notifications:
            navigationController?.pushViewController(
                SettingsPlaceholderViewController(
                    theme: theme, title: L10n.Settings.notifications,
                    message: L10n.Settings.notificationsPlaceholder),
                animated: true)
        }
    }
}

/// Appearance: System / Dark / Light radio list. Choosing a row persists the
/// choice and switches the app theme through `ThemeApplying` once per change.
@MainActor
public final class AppearanceViewController: SettingsListViewController {
    private let model: AppearanceSettingsModel

    public init(theme: ShinTheme, model: AppearanceSettingsModel) {
        self.model = model
        super.init(theme: theme)
    }

    public override func languageDidChange() {
        title = L10n.Settings.appearance
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.appearance
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        SettingsAppearanceOption.allCases.count
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let option = SettingsAppearanceOption.allCases[indexPath.row]
        let cell = configuredCell(in: tableView, indexPath: indexPath)
        let isCurrent = option.mode == model.current
        cell.textLabel?.text = option.title
        cell.accessoryType = isCurrent ? .checkmark : .none
        cell.accessibilityLabel = isCurrent ? L10n.Common.itemSelected(option.title) : option.title
        cell.accessibilityTraits = isCurrent ? [.button, .selected] : [.button]
        return cell
    }

    /// Selects a row as if tapped (also used by tests).
    public func selectRow(at row: Int) {
        select(option: SettingsAppearanceOption.allCases[row])
    }

    private func select(option: SettingsAppearanceOption) {
        _ = model.select(option.mode)
        tableView.reloadData()
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        selectRow(at: indexPath.row)
    }
}

/// Home layout: Cards (snapshot cards, default) / List radio list (R2a, D4).
@MainActor
public final class HomeLayoutViewController: SettingsListViewController {
    private let model: HomeLayoutSettingsModel

    public init(theme: ShinTheme, model: HomeLayoutSettingsModel) {
        self.model = model
        super.init(theme: theme)
    }

    public override func languageDidChange() {
        title = L10n.Settings.homeLayout
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.homeLayout
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        HomeLayout.allCases.count
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        L10n.Settings.homeLayoutFooter
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let layout = HomeLayout.allCases[indexPath.row]
        let cell = configuredCell(in: tableView, indexPath: indexPath)
        let isCurrent = layout == model.current
        cell.textLabel?.text = layout.title
        cell.accessoryType = isCurrent ? .checkmark : .none
        cell.accessibilityLabel = isCurrent ? L10n.Common.itemSelected(layout.title) : layout.title
        cell.accessibilityTraits = isCurrent ? [.button, .selected] : [.button]
        return cell
    }

    /// Selects a row as if tapped (also used by tests).
    public func selectRow(at row: Int) {
        _ = model.select(HomeLayout.allCases[row])
        tableView.reloadData()
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        selectRow(at: indexPath.row)
    }
}

/// Open-source licenses: one row per licence. Reached from Help & privacy, which also shows the version (the
/// separate About page was merged into it, F2 #752).
@MainActor
public final class LicencesViewController: SettingsListViewController {
    private let licences: [LicenceEntry]

    public init(theme: ShinTheme, licences: [LicenceEntry]) {
        self.licences = licences
        super.init(theme: theme)
    }

    public override func languageDidChange() {
        title = L10n.Settings.licenses
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.licenses
        navigationItem.largeTitleDisplayMode = .never
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        licences.count
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = configuredCell(in: tableView, indexPath: indexPath)
        let entry = licences[indexPath.row]
        cell.textLabel?.text = entry.name
        cell.detailTextLabel?.text = entry.subtitle
        cell.accessoryType = .disclosureIndicator
        cell.accessibilityLabel = entry.subtitle.map { "\(entry.name), \($0)" } ?? entry.name
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard licences.indices.contains(indexPath.row) else { return }
        navigationController?.pushViewController(
            LicenceDetailViewController(theme: theme, entry: licences[indexPath.row]), animated: true)
    }
}

/// Full licence text: monospaced, selectable, not editable.
@MainActor
public final class LicenceDetailViewController: UIViewController, SettingsThemeApplying {
    private var theme: ShinTheme
    private let entry: LicenceEntry
    private let textView = UITextView()

    public init(theme: ShinTheme, entry: LicenceEntry) {
        self.theme = theme
        self.entry = entry
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public var text: String? { textView.text }
    public var isTextEditable: Bool { textView.isEditable }
    public var isTextSelectable: Bool { textView.isSelectable }
    public var textFont: UIFont? { textView.font }

    public func apply(theme: ShinTheme) {
        self.theme = theme
        if isViewLoaded { applyStyle() }
    }

    /// Colours and the monospaced text at the current Dynamic Type size (it was fixed at the Large size).
    private func applyStyle() {
        view.backgroundColor = theme.canvas.uiColor
        textView.backgroundColor = theme.canvas.uiColor
        textView.textColor = theme.text.uiColor
        textView.font = ShinTypography.font(for: .monoMeta, category: traitCollection.preferredContentSizeCategory)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = entry.name
        navigationItem.largeTitleDisplayMode = .never
        textView.text = entry.text
        textView.isEditable = false
        textView.isSelectable = true
        textView.textContainerInset = UIEdgeInsets(top: 16, left: 0, bottom: 24, right: 0)
        applyStyle()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.applyStyle()
        }
        textView.accessibilityLabel = L10n.Settings.licenceText(entry.name)
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: guide.topAnchor),
            textView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            textView.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            textView.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: 16),
            textView.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -16),
            textView.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
            { let fill = textView.widthAnchor.constraint(equalTo: guide.widthAnchor, constant: -32); fill.priority = .defaultHigh; return fill }(),
        ])
    }
}
#endif
