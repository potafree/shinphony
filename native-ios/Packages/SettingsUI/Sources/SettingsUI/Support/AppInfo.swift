import Foundation
import ShinL10n

public enum AppInfoLinks {
    public static let privacy = URL(string: "https://shinphony.app/privacy/")!
    public static let support = URL(string: "https://shinphony.app/support/")!
    public static let sourceCode = URL(string: "https://github.com/potafree/shinphony")!
    public static let appleTerms = URL(
        string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
}

public enum AppInfoLink: String, CaseIterable, Sendable {
    case privacy
    case appleTerms
    case support
    case sourceCode

    public var title: String {
        switch self {
        case .privacy: return L10n.Settings.privacyPolicy
        case .appleTerms: return L10n.Settings.termsOfUse
        case .support: return L10n.Settings.support
        case .sourceCode: return L10n.Settings.sourceCode
        }
    }

    public var url: URL {
        switch self {
        case .privacy: return AppInfoLinks.privacy
        case .appleTerms: return AppInfoLinks.appleTerms
        case .support: return AppInfoLinks.support
        case .sourceCode: return AppInfoLinks.sourceCode
        }
    }
}

#if canImport(UIKit)
import ShinDesign
import UIKit

/// Help & privacy (F2 #752): a standard grouped Settings page. Version and maker (what About showed), the two
/// public pages that open in the browser, then Support diagnostics and the open-source licenses.
@MainActor
public final class HelpAndPrivacyViewController: SettingsListViewController {
    public var onOpenDiagnostics: (() -> Void)?
    public var onOpenLicences: (() -> Void)?

    public static var privacyNote: String { L10n.Settings.privacyNote }
    private enum Row: Equatable {
        case brand
        case link(AppInfoLink)
        case fallback(URL)
        case diagnostics
        case licences
    }

    private let appVersion: String
    private let appBuild: String
    private let launcher: (URL) async throws -> Bool
    private let copyText: (String) -> Void
    /// The address the browser could not open, offered for copying under the links.
    private var fallbackURL: URL?
    private var fallbackCopied = false

    public init(
        theme: ShinTheme, appVersion: String = "", appBuild: String = "",
        launcher: ((URL) async throws -> Bool)? = nil,
        copyText: @escaping (String) -> Void = { UIPasteboard.general.string = $0 }
    ) {
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.launcher = launcher ?? { url in
            await withCheckedContinuation { continuation in
                UIApplication.shared.open(url, options: [:]) { continuation.resume(returning: $0) }
            }
        }
        self.copyText = copyText
        super.init(theme: theme)
    }

    private var sections: [[Row]] {
        var links: [Row] = [.link(.privacy), .link(.support), .link(.sourceCode)]
        if let fallbackURL { links.append(.fallback(fallbackURL)) }
        return [[.brand], links, [.diagnostics, .licences]]
    }

    public var versionText: String? {
        guard !appVersion.isEmpty else { return nil }
        return appBuild.isEmpty ? L10n.Settings.version(appVersion) : L10n.Settings.versionBuild(appVersion, appBuild)
    }

    public override func languageDidChange() {
        title = L10n.Settings.help
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.help
        navigationItem.largeTitleDisplayMode = .never
        view.accessibilityIdentifier = "help.page"
        SecurityPageStyle.installHeaderFooter(tableView, slug: "help")
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.tableView.reloadData()
        }
    }

    public override func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].count
    }

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard section == 0 else { return nil }
        return groupedFooter(in: tableView, slug: "help", section: section, text: Self.privacyNote)
    }

    public func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        section == 0 ? CGFloat(ShinSpacing.sm) : UITableView.automaticDimension
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch sections[indexPath.section][indexPath.row] {
        case .brand:
            let detail = [versionText, L10n.Settings.byPotafree].compactMap { $0 }
            let cell = rowCell(in: tableView, identifier: "help.brand")
            let category = traitCollection.preferredContentSizeCategory
            let name = UILabel()
            name.text = "Shinphony"
            name.font = ShinTypography.font(for: .headline, category: category)
            name.textColor = theme.text.uiColor
            let stack = UIStackView(arrangedSubviews: [name])
            for line in detail {
                let label = UILabel()
                label.text = line
                label.font = ShinTypography.font(for: .subheadline, category: category)
                label.textColor = theme.textSecondary.uiColor
                stack.addArrangedSubview(label)
            }
            stack.arrangedSubviews.compactMap { $0 as? UILabel }.forEach {
                $0.numberOfLines = 0
                $0.lineBreakMode = .byWordWrapping
            }
            stack.axis = .vertical
            stack.spacing = 2
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(stack)
            let margins = cell.contentView.layoutMarginsGuide
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
                stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.md)),
                stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.md)),
            ])
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = (["Shinphony"] + detail).joined(separator: ", ")
            cell.accessibilityTraits = [.staticText]
            return cell
        case .link(let link):
            let cell = actionRow(
                in: tableView, identifier: "help.\(link.rawValue)", title: link.title,
                accessory: .symbol("arrow.up.right", identifier: "help.external"))
            cell.accessibilityTraits = [.link]
            cell.accessibilityHint = L10n.Settings.opensInBrowser
            return cell
        case .fallback(let url):
            return actionRow(
                in: tableView, identifier: "help.fallback", title: L10n.Settings.browserFailed,
                note: L10n.Settings.tapToCopyAddress(url.absoluteString),
                accessory: fallbackCopied ? .status(L10n.Common.copied) : .symbol("doc.on.doc", identifier: "settings.copy"))
        case .diagnostics:
            return actionRow(
                in: tableView, identifier: "help.diagnostics", title: L10n.Settings.supportDiagnostics, accessory: .disclosure)
        case .licences:
            return actionRow(
                in: tableView, identifier: "help.licences", title: L10n.Settings.licenses, accessory: .disclosure)
        }
    }

    public func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        sections[indexPath.section][indexPath.row] != .brand
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch sections[indexPath.section][indexPath.row] {
        case .brand:
            break
        case .link(let link):
            Task { @MainActor [weak self] in await self?.open(link.url) }
        case .fallback(let url):
            copyText(url.absoluteString)
            fallbackCopied = true
            tableView.reloadData()
            UIAccessibility.post(notification: .announcement, argument: L10n.Common.copied)
        case .diagnostics:
            if let onOpenDiagnostics {
                onOpenDiagnostics()
            } else {
                navigationController?.pushViewController(SupportDiagnosticsViewController(theme: theme), animated: true)
            }
        case .licences:
            if let onOpenLicences {
                onOpenLicences()
            } else {
                navigationController?.pushViewController(
                    LicencesViewController(theme: theme, licences: LicenceCatalog.load()), animated: true)
            }
        }
    }

    private func open(_ url: URL) async {
        let opened = (try? await launcher(url)) ?? false
        let next = opened ? nil : url
        guard next != fallbackURL || fallbackCopied else { return }
        fallbackURL = next
        fallbackCopied = false
        tableView.reloadData()
    }
}
#endif
