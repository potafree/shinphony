import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

@MainActor
public final class PublicKeyViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    public let theme: ShinTheme
    public let details: PublicKeyDetails
    public let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let onDone: () -> Void
    private var copiedLabel: UILabel!
    private var copiedShown = false
    /// Where the copied public key goes (the pasteboard; tests replace it).
    public var copyText: (String) -> Void = { UIPasteboard.general.string = $0 }

    private enum Section: CaseIterable {
        case header
        case values
        case copy

        var title: String? {
            switch self {
            case .header: return nil
            case .values: return L10n.Server.publicKey
            case .copy: return nil
            }
        }
    }

    public init(theme: ShinTheme, details: PublicKeyDetails, onDone: @escaping () -> Void) {
        self.theme = theme
        self.details = details
        self.onDone = onDone
        super.init(nibName: nil, bundle: nil)
        title = L10n.Server.publicKeyTitle
        navigationItem.title = L10n.Server.publicKeyTitle
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.shinNeverMinimizeBar() // R7f: the bar holds this page's Save/Done/Cancel (iOS 27 minimization)
        view.backgroundColor = theme.groupedListBackground.uiColor
        let done = UIBarButtonItem(title: L10n.Common.done, style: .done, target: self, action: #selector(doneTapped))
        done.accessibilityIdentifier = "public-key-page.done"
        navigationItem.rightBarButtonItem = done

        ServerDesign.configureGroupedTable(tableView, theme: theme, id: "public-key-page.table")
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(ServerGroupedCell.self, forCellReuseIdentifier: "public-key-page.cell")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "public-key-page.header")
        view.addSubview(tableView)
        ServerDesign.pinGroupedTable(tableView, in: self, theme: theme)
    }

    @objc private func doneTapped() { onDone() }

    public func doneForTesting() { onDone() }

    public func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section.allCases[section] {
        case .header: return 1
        case .values: return 3
        case .copy: return 1
        }
    }


    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let title = Section.allCases[section].title else { return nil }
        guard let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: "public-key-page.header") else { return nil }
        let label = ServerDesign.groupedHeaderFooterLabel(in: header, theme: theme, id: "public-key-page.section-header")
        label.text = title
        return header
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let section = Section.allCases[indexPath.section]
        let count = self.tableView(tableView, numberOfRowsInSection: indexPath.section)
        let cell = tableView.dequeueReusableCell(withIdentifier: "public-key-page.cell", for: indexPath)
        ServerDesign.configureCell(
            cell, theme: theme, id: "public-key-page.cell.\(indexPath.section).\(indexPath.row)",
            position: GroupedCellPosition.at(row: indexPath.row, count: count))
        switch section {
        case .header:
            let heading = ServerDesign.label(
                L10n.Server.keyImported, role: .title2, color: theme.text, id: "public-key-page.heading", alignment: .center)
            let explanation = ServerDesign.label(
                L10n.Server.publicKeyShareBody,
                role: .subheadline, color: theme.textSecondary, id: "public-key-page.explanation", alignment: .center)
            let stack = UIStackView(arrangedSubviews: [heading, explanation])
            stack.axis = .vertical
            stack.spacing = CGFloat(ShinSpacing.sm)
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.lg)),
                stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.lg)),
                stack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
                stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            ])
        case .values:
            let rows: [(String, String, String, Bool)] = [
                (L10n.Server.algorithm, details.algorithm, "public-key-page.algorithm", false),
                (L10n.Server.keyFingerprint, details.wrappedFingerprint, "public-key-page.fingerprint", true),
                (L10n.Server.publicKey, details.publicKeyLine, "public-key-page.public-key", true),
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
        case .copy:
            ServerDesign.hideSeparator(of: cell)
            let copy = ServerDesign.secondaryButton(
                theme: theme, title: L10n.Server.copyPublicKey, id: "public-key-page.copy", systemImage: "doc.on.doc"
            ) { [weak self] in self?.copyPublicKey() }
            copiedLabel = ServerDesign.label(
                L10n.Server.publicKeyCopiedPeriod, role: .subheadline, color: theme.textSecondary,
                id: "public-key-page.copied", alignment: .center)
            copiedLabel.isHidden = !copiedShown
            let stack = UIStackView(arrangedSubviews: [copy, copiedLabel])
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
        }
        return cell
    }

    private func copyPublicKey() {
        copyText(details.publicKeyLine)
        copiedShown = true
        copiedLabel?.isHidden = false
        // The row grows for the note (#755: it was clipped until the table was laid out again).
        tableView.performBatchUpdates(nil)
        UIAccessibility.post(notification: .announcement, argument: L10n.Server.publicKeyCopied)
    }
}
#endif
