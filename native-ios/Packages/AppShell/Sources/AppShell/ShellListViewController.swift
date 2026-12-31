import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// The list page: system navigation bar, inset grouped rows of `ShellEntry`.
@MainActor
public final class ShellListViewController: UITableViewController, ShellThemeable {
    static let cellID = "entry"

    private let entries: [ShellEntry]
    private var theme: ShinTheme
    private let footer = UILabel()
    var onSelect: ((ShellEntry) -> Void)?

    init(theme: ShinTheme, entries: [ShellEntry]) {
        self.theme = theme
        self.entries = entries
        super.init(style: .insetGrouped)
        navigationItem.title = "Shinphony"
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.cellID)
        tableView.accessibilityIdentifier = "shell.list"
        footer.numberOfLines = 0
        footer.textAlignment = .center
        footer.adjustsFontForContentSizeCategory = true
        footer.text = L10n.Shell.emptyList
        footer.accessibilityIdentifier = "shell.list.footer"
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 88))
        footer.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(footer)
        NSLayoutConstraint.activate([
            footer.leadingAnchor.constraint(equalTo: container.layoutMarginsGuide.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: container.layoutMarginsGuide.trailingAnchor),
            footer.topAnchor.constraint(equalTo: container.topAnchor, constant: ShinSpacing.lg),
        ])
        tableView.tableFooterView = container
        apply(theme: theme)
    }

    public func apply(theme: ShinTheme) {
        self.theme = theme
        guard isViewLoaded else { return }
        tableView.backgroundColor = theme.frame.uiColor
        tableView.separatorColor = theme.hairline.uiColor
        footer.font = ShinTypography.font(for: .secondary)
        footer.textColor = theme.textSecondary.uiColor
        for cell in tableView.visibleCells {
            if let indexPath = tableView.indexPath(for: cell) {
                configure(cell, entry: entries[indexPath.row])
            }
        }
    }

    override public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        entries.count
    }

    override public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.cellID, for: indexPath)
        configure(cell, entry: entries[indexPath.row])
        return cell
    }

    override public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        onSelect?(entries[indexPath.row])
    }

    private func configure(_ cell: UITableViewCell, entry: ShellEntry) {
        var content = UIListContentConfiguration.cell()
        content.text = entry.title
        content.textProperties.font = ShinTypography.font(for: .body)
        content.textProperties.color = theme.text.uiColor
        content.image = UIImage(systemName: entry.systemImage)
        content.imageProperties.tintColor = theme.accent.uiColor
        content.imageProperties.maximumSize = CGSize(width: ShinSpacing.xl, height: ShinSpacing.xl)
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        cell.backgroundColor = theme.raised.uiColor
        cell.accessibilityIdentifier = "shell.entry.\(entry.id)"
    }
}
#endif
