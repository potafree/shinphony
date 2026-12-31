#if canImport(UIKit)
import AppCore
import ShinDesign
import UIKit

/// The recovery notices for the categories that could be read only partially: a grouped list (F3, A10②), one row
/// per notice, with the "nothing was deleted" sentence as its header.
@MainActor
public final class MigrationRecoveryListViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    public let theme: ShinTheme
    public let items: [MigrationRecoveryItem]
    public var onSelect: ((MigrationRecoveryItem) -> Void)?
    public let tableView = UITableView(frame: .zero, style: .insetGrouped)
    /// The list scrolls (kept for callers that held the old scroll view).
    public var scrollView: UIScrollView { tableView }
    public let subtitleLabel = UILabel()
    public private(set) var banners: [MigrationNoticeBanner] = []
    private var cells: [UITableViewCell] = []
    private static let headerReuseIdentifier = "migration.recovery.header"
    private var dynCategory: UIContentSizeCategory?

    public init(
        theme: ShinTheme,
        items: [MigrationRecoveryItem],
        onSelect: ((MigrationRecoveryItem) -> Void)? = nil
    ) {
        self.theme = theme
        self.items = items
        self.onSelect = onSelect
        super.init(nibName: nil, bundle: nil)
        title = MigrationRecoveryScreen.recoveryListTitle
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.groupedListBackground.uiColor
        view.accessibilityIdentifier = "migration.recovery.page"
        navigationItem.largeTitleDisplayMode = .never

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.accessibilityIdentifier = "migration.recovery.scroll"
        tableView.backgroundColor = theme.groupedListBackground.uiColor
        tableView.separatorColor = theme.hairline.uiColor
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 72
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = 60
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: Self.headerReuseIdentifier)
        view.addSubview(tableView)
        let leading = tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        let trailing = tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        leading.priority = UILayoutPriority(999)
        trailing.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            tableView.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(ShinLayout.readableWidth)),
            leading, trailing,
        ])

        subtitleLabel.accessibilityIdentifier = "migration.recovery.subtitle"
        subtitleLabel.text = MigrationRecoveryScreen.recoveryListSubtitle
        subtitleLabel.numberOfLines = 0
        subtitleLabel.lineBreakMode = .byWordWrapping
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        banners = items.map { item in
            // The grouped cell is the card; the banner draws the notice and takes the tap.
            let banner = MigrationNoticeBanner(theme: theme, item: item, onTap: { [weak self] in
                self?.onSelect?(item)
            })
            banner.useRowChrome()
            return banner
        }
        cells = banners.map { banner in
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            cell.selectionStyle = .none
            var background = UIBackgroundConfiguration.listGroupedCell()
            background.backgroundColor = theme.raised.uiColor
            cell.backgroundConfiguration = background
            banner.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(banner)
            let bottom = banner.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor)
            bottom.priority = .required - 1
            NSLayoutConstraint.activate([
                banner.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
                bottom,
                banner.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor),
                banner.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor),
            ])
            return cell
        }

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceIdiom.self]) { (self: Self, _: UITraitCollection) in
            self.dynCategory = self.traitCollection.preferredContentSizeCategory
            self.refreshAppearance()
            self.tableView.reloadData()
        }
        refreshAppearance()
    }

    /// The rows are built once, before the page's Dynamic Type reaches them, and a row outside a window does not
    /// always pick the size up later (hosted pages and renders): the table takes the page's size and hands it on.
    public override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let category = traitCollection.preferredContentSizeCategory
        let idiom = traitCollection.userInterfaceIdiom
        let categoryChanged = tableView.traitCollection.preferredContentSizeCategory != category
        let idiomChanged = tableView.traitCollection.userInterfaceIdiom != idiom
        guard categoryChanged || idiomChanged else { return }
        if categoryChanged { tableView.traitOverrides.preferredContentSizeCategory = category }
        if idiomChanged { tableView.traitOverrides.userInterfaceIdiom = idiom }
        tableView.updateTraitsIfNeeded()
        dynCategory = category
        refreshAppearance()
        tableView.reloadData()
    }

    public func refreshAppearance() {
        let category = dynCategory ?? traitCollection.preferredContentSizeCategory
        subtitleLabel.font = ShinTypography.font(for: .subheadline, category: category)
        subtitleLabel.textColor = theme.textSecondary.uiColor
        banners.forEach { $0.refreshAppearance() }
    }

    // MARK: - Table

    public func numberOfSections(in tableView: UITableView) -> Int { 1 }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { cells.count }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        cells[indexPath.row]
    }

    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: Self.headerReuseIdentifier) else {
            return nil
        }
        header.contentView.backgroundColor = .clear
        if subtitleLabel.superview !== header.contentView {
            subtitleLabel.removeFromSuperview()
            header.contentView.addSubview(subtitleLabel)
            let margins = header.contentView.layoutMarginsGuide
            let bottom = subtitleLabel.bottomAnchor.constraint(
                equalTo: header.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.md))
            bottom.priority = .required - 1
            NSLayoutConstraint.activate([
                subtitleLabel.topAnchor.constraint(
                    equalTo: header.contentView.topAnchor, constant: CGFloat(ShinSpacing.md)),
                bottom,
                subtitleLabel.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
                subtitleLabel.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            ])
        }
        return header
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        onSelect?(items[indexPath.row])
    }
}
#endif
