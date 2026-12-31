import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

@MainActor
public final class KnownHostsViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    public let theme: ShinTheme
    public let model: KnownHostsListModel
    public let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let emptyStack = UIStackView()
    /// Where a copied fingerprint goes (the pasteboard; tests replace it).
    public var copyText: (String) -> Void = { UIPasteboard.general.string = $0 }

    public init(theme: ShinTheme, model: KnownHostsListModel) {
        self.theme = theme
        self.model = model
        super.init(nibName: nil, bundle: nil)
        title = L10n.Server.knownHostsTitle
        navigationItem.title = L10n.Server.knownHostsTitle
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.groupedListBackground.uiColor
        ServerDesign.configureGroupedTable(tableView, theme: theme, id: "known-hosts.table")
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "known-hosts.cell")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "known-hosts.header")
        view.addSubview(tableView)
        ServerDesign.pinGroupedTable(tableView, in: self, theme: theme)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.tableView.reloadData()
        }

        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        emptyStack.axis = .vertical
        emptyStack.alignment = .center
        emptyStack.spacing = CGFloat(ShinSpacing.sm)
        emptyStack.accessibilityIdentifier = "known-hosts.empty"
        view.addSubview(emptyStack)
        emptyStack.addArrangedSubview(ServerDesign.symbolView("checkmark.shield", color: theme.textSecondary, pointSize: 40))
        emptyStack.addArrangedSubview(ServerDesign.label(
            L10n.Server.noTrustedKeysYet, role: .title2, color: theme.text, alignment: .center))
        emptyStack.addArrangedSubview(ServerDesign.label(
            L10n.Server.trustedKeysHint,
            role: .body, color: theme.textSecondary, alignment: .center))
        NSLayoutConstraint.activate([
            emptyStack.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            emptyStack.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: CGFloat(ShinSpacing.xl)),
            emptyStack.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -CGFloat(ShinSpacing.xl)),
            emptyStack.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(ShinLayout.readableWidth)),
        ])
        refreshEmptyState()
    }

    private func refreshEmptyState() {
        let isEmpty = model.rows.isEmpty
        tableView.isHidden = isEmpty
        emptyStack.isHidden = !isEmpty
    }

    public func numberOfSections(in tableView: UITableView) -> Int { 1 }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        model.rows.count
    }


    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard !model.rows.isEmpty,
              let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: "known-hosts.header") else { return nil }
        let label = ServerDesign.groupedHeaderFooterLabel(in: header, theme: theme, id: "known-hosts.section-header")
        label.text = L10n.Server.trustedHostKeys
        return header
    }

    public func copyActionTitles(at indexPath: IndexPath) -> [String] {
        model.rows.indices.contains(indexPath.row) ? [L10n.Server.copyFingerprint] : []
    }

    public func copyFingerprint(at indexPath: IndexPath) {
        guard model.rows.indices.contains(indexPath.row) else { return }
        copyText(model.rows[indexPath.row].fingerprint)
        UIAccessibility.post(notification: .announcement, argument: L10n.Server.fingerprintCopied)
    }

    public func tableView(
        _ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard model.rows.indices.contains(indexPath.row) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(children: [
                UIAction(title: L10n.Server.copyFingerprint, image: UIImage(systemName: "doc.on.doc")) { _ in
                    self?.copyFingerprint(at: indexPath)
                },
            ])
        }
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = model.rows[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "known-hosts.cell", for: indexPath)
        let position = GroupedCellPosition.at(row: indexPath.row, count: model.rows.count)
        ServerDesign.configureCell(
            cell, theme: theme, id: "known-hosts.row-\(indexPath.row)", position: position)

        let title = ServerDesign.label(
            row.title, role: .headline, color: theme.text, id: "known-hosts.row-\(indexPath.row).title")
        let time = ServerDesign.label(
            row.formattedTrustedAt, role: .footnote, color: theme.textSecondary,
            id: "known-hosts.row-\(indexPath.row).time", alignment: .right)
        time.setContentHuggingPriority(.required, for: .horizontal)
        time.setContentCompressionResistancePriority(.required, for: .horizontal)
        let topRow = UIStackView(arrangedSubviews: [title, time])
        // At accessibility sizes the date goes under the host name: side by side both wrap mid-word (#755).
        let stacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        topRow.axis = stacked ? .vertical : .horizontal
        topRow.spacing = stacked ? CGFloat(ShinSpacing.xs) : CGFloat(ShinSpacing.sm)
        topRow.alignment = stacked ? .fill : .top
        time.textAlignment = stacked ? .natural : .right

        let fingerprint = ServerDesign.label(
            HostKeyFingerprintText.wrapped(row.fingerprint), role: .monoMeta, color: theme.text,
            id: "known-hosts.row-\(indexPath.row).fingerprint")
        let keyType = ServerDesign.label(
            row.keyType, role: .caption, color: theme.textSecondary,
            id: "known-hosts.row-\(indexPath.row).key-type")
        let stack = UIStackView(arrangedSubviews: [topRow, fingerprint, keyType])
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
        return cell
    }
}
#endif
