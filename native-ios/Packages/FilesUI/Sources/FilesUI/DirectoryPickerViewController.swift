import ShinL10n
#if canImport(UIKit)
import ShinDesign
import ShinFiles
import UIKit

@MainActor
public final class DirectoryPickerViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    public let model: DirectoryPickerModel
    public let theme: ShinTheme

    private let onFinish: (String?) -> Void
    private let startPath: String?
    private var displayedPath: String?
    private var didFinish = false

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let pathScroll = UIScrollView()
    private let pathStack = UIStackView()
    private let hiddenRow: ShinSwitchRow
    private let filterField: UISearchTextField = ShinContextSearchTextField()
    private let spinner = UIActivityIndicatorView(style: .medium)
    let bannerLabel = UILabel()
    let retryButton = UIButton(type: .system)
    private var bannerInlineConstraints: [NSLayoutConstraint] = []
    private var bannerStackedConstraints: [NSLayoutConstraint] = []
    /// Retry sits under the message (accessibility sizes, while the error shows).
    public private(set) var bannerIsStacked = false
    private let emptyLabel = UILabel()
    private var bannerHeightConstraint: NSLayoutConstraint?
    private var bannerMinimumConstraint: NSLayoutConstraint?
    private var pathHeightConstraint: NSLayoutConstraint?
    private var filterHeightConstraint: NSLayoutConstraint?

    public init(
        model: DirectoryPickerModel,
        theme: ShinTheme,
        startPath: String? = nil,
        onFinish: @escaping (String?) -> Void
    ) {
        self.model = model
        self.theme = theme
        self.startPath = startPath
        self.onFinish = onFinish
        self.hiddenRow = ShinSwitchRow(theme: theme, title: L10n.Files.showHidden, isOn: model.includeHidden)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    public override func viewDidLoad() {
        super.viewDidLoad()
        // F4 (B9): a grouped page (cards and the filter field show in Light); the bar is the system's (D2), and
        // it never minimizes because Choose and Cancel live in it.
        view.backgroundColor = theme.groupedListBackground.uiColor
        navigationItem.shinNeverMinimizeBar()
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: L10n.Files.choose,
            style: .done,
            target: self,
            action: #selector(chooseTapped)
        )
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: L10n.Common.cancel,
            style: .plain,
            target: self,
            action: #selector(cancelTapped)
        )
        applyTitle()

        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = ShinHitSize.touch
        tableView.backgroundColor = theme.groupedListBackground.uiColor
        tableView.separatorColor = theme.hairline.uiColor
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.accessibilityIdentifier = "dirpicker.table"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "dirpicker.cell")
        tableView.register(ShinGroupedHeaderView.self, forHeaderFooterViewReuseIdentifier: ShinGroupedHeaderView.reuseIdentifier)
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = 40
        view.addSubview(tableView)

        pathScroll.translatesAutoresizingMaskIntoConstraints = false
        pathScroll.showsHorizontalScrollIndicator = false
        view.addSubview(pathScroll)
        pathStack.axis = .horizontal
        pathStack.spacing = ShinSpacing.sm
        pathStack.translatesAutoresizingMaskIntoConstraints = false
        pathScroll.addSubview(pathStack)

        hiddenRow.translatesAutoresizingMaskIntoConstraints = false
        hiddenRow.accessibilityIdentifier = "dirpicker.hiddenToggle"
        view.addSubview(hiddenRow)
        hiddenRow.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let value = self.hiddenRow.isRowOn
            Task { await self.model.setIncludeHidden(value) }
        }, for: .touchUpInside)

        filterField.attributedPlaceholder = NSAttributedString(
            string: L10n.Files.filter,
            attributes: [.foregroundColor: theme.textSecondary.uiColor]
        )
        filterField.font = ShinTypography.font(for: .body)
        filterField.textColor = theme.text.uiColor
        filterField.backgroundColor = theme.groupedFieldBackground.uiColor
        filterField.layer.cornerRadius = ShinRadius.control
        filterField.autocorrectionType = .no
        filterField.translatesAutoresizingMaskIntoConstraints = false
        filterField.accessibilityIdentifier = "dirpicker.filter"
        filterField.accessibilityLabel = L10n.Files.filter
        filterField.leftView?.tintColor = theme.textSecondary.uiColor
        filterField.addTarget(self, action: #selector(filterChanged), for: .editingChanged)
        view.addSubview(filterField)

        bannerLabel.font = ShinTypography.font(for: .subheadline)
        bannerLabel.textColor = theme.error.uiColor
        bannerLabel.numberOfLines = 0
        bannerLabel.lineBreakMode = .byWordWrapping
        bannerLabel.translatesAutoresizingMaskIntoConstraints = false
        bannerLabel.isHidden = true
        bannerLabel.accessibilityIdentifier = "dirpicker.banner"
        view.addSubview(bannerLabel)

        retryButton.setTitle(L10n.Common.retry, for: .normal)
        retryButton.setTitleColor(theme.accent.uiColor, for: .normal)
        retryButton.translatesAutoresizingMaskIntoConstraints = false
        retryButton.isHidden = true
        retryButton.accessibilityIdentifier = "dirpicker.retry"
        retryButton.titleLabel?.font = ShinTypography.font(for: .body)
        retryButton.titleLabel?.adjustsFontForContentSizeCategory = true
        retryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        retryButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)
        view.addSubview(retryButton)

        spinner.color = theme.textSecondary.uiColor
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.accessibilityIdentifier = "dirpicker.spinner"
        view.addSubview(spinner)

        emptyLabel.text = L10n.Files.noFoldersHere
        emptyLabel.font = ShinTypography.font(for: .body)
        emptyLabel.textColor = theme.textSecondary.uiColor
        emptyLabel.textAlignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.isHidden = true
        view.addSubview(emptyLabel)

        // Zero while there is no error; with one, the label is as tall as its text (it was fixed at 44 pt and cut).
        let bannerHeight = bannerLabel.heightAnchor.constraint(equalToConstant: 0)
        bannerHeightConstraint = bannerHeight
        let bannerMinimum = bannerLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch)
        bannerMinimumConstraint = bannerMinimum
        let pathHeight = pathScroll.heightAnchor.constraint(equalToConstant: ShinHitSize.touch)
        pathHeightConstraint = pathHeight
        let filterHeight = filterField.heightAnchor.constraint(equalToConstant: ShinHitSize.touch)
        filterHeightConstraint = filterHeight
        let tableSafe = tableView.safeAreaLayoutGuide
        func soft(_ constraint: NSLayoutConstraint) -> NSLayoutConstraint {
            constraint.priority = UILayoutPriority(999)
            return constraint
        }

        NSLayoutConstraint.activate([
            bannerHeight, pathHeight, filterHeight,
            pathScroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            soft(pathScroll.leadingAnchor.constraint(equalTo: tableSafe.leadingAnchor, constant: ShinSpacing.lg)),
            soft(pathScroll.trailingAnchor.constraint(equalTo: tableSafe.trailingAnchor, constant: -ShinSpacing.lg)),
            pathScroll.widthAnchor.constraint(lessThanOrEqualToConstant: ShinLayout.readableWidth),
            pathStack.topAnchor.constraint(equalTo: pathScroll.contentLayoutGuide.topAnchor),
            pathStack.bottomAnchor.constraint(equalTo: pathScroll.contentLayoutGuide.bottomAnchor),
            pathStack.leadingAnchor.constraint(equalTo: pathScroll.contentLayoutGuide.leadingAnchor),
            pathStack.trailingAnchor.constraint(equalTo: pathScroll.contentLayoutGuide.trailingAnchor),
            pathStack.heightAnchor.constraint(equalTo: pathScroll.frameLayoutGuide.heightAnchor),

            hiddenRow.topAnchor.constraint(equalTo: pathScroll.bottomAnchor),
            soft(hiddenRow.leadingAnchor.constraint(equalTo: tableSafe.leadingAnchor, constant: ShinSpacing.lg + ShinSpacing.xs)),
            soft(hiddenRow.trailingAnchor.constraint(equalTo: tableSafe.trailingAnchor, constant: -(ShinSpacing.lg + ShinSpacing.xs))),
            hiddenRow.widthAnchor.constraint(lessThanOrEqualToConstant: ShinLayout.readableWidth),
            hiddenRow.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            { let c = hiddenRow.heightAnchor.constraint(equalToConstant: ShinHitSize.touch); c.priority = UILayoutPriority(250); return c }(),

            filterField.topAnchor.constraint(equalTo: hiddenRow.bottomAnchor, constant: ShinSpacing.sm),
            soft(filterField.leadingAnchor.constraint(equalTo: tableSafe.leadingAnchor, constant: ShinSpacing.lg + ShinSpacing.xs)),
            soft(filterField.trailingAnchor.constraint(equalTo: tableSafe.trailingAnchor, constant: -(ShinSpacing.lg + ShinSpacing.xs))),
            filterField.widthAnchor.constraint(lessThanOrEqualToConstant: ShinLayout.readableWidth),


            bannerLabel.topAnchor.constraint(equalTo: filterField.bottomAnchor, constant: ShinSpacing.sm),
            // The banner lines up with the filter field above it (it sat 20 pt further out).
            bannerLabel.leadingAnchor.constraint(equalTo: filterField.leadingAnchor, constant: ShinSpacing.sm),
            soft(bannerLabel.trailingAnchor.constraint(lessThanOrEqualTo: filterField.trailingAnchor, constant: -ShinSpacing.sm)),
            // Pin UITableView(.insetGrouped) horizontally to view edges (not safeArea/layoutMargins) so UIKit
            // applies safeAreaInsets internally and preserves 16pt rounded corners on iPhone Duo.
            soft(tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor)),
            soft(tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor)),
            tableView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            tableView.widthAnchor.constraint(lessThanOrEqualToConstant: ShinLayout.readableWidth),
            tableView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: tableSafe.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),

            spinner.centerXAnchor.constraint(equalTo: tableSafe.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
        ])
        // The error and Retry share a line; at accessibility sizes Retry moves under the message, so the message
        // has the full width and no word is cut ("Permissi/on", F4 round 2).
        bannerInlineConstraints = [
            retryButton.centerYAnchor.constraint(equalTo: bannerLabel.centerYAnchor),
            retryButton.trailingAnchor.constraint(equalTo: filterField.trailingAnchor, constant: -ShinSpacing.sm),
            retryButton.leadingAnchor.constraint(greaterThanOrEqualTo: bannerLabel.trailingAnchor, constant: ShinSpacing.sm),
            tableView.topAnchor.constraint(equalTo: bannerLabel.bottomAnchor, constant: ShinSpacing.sm),
        ]
        bannerStackedConstraints = [
            retryButton.topAnchor.constraint(equalTo: bannerLabel.bottomAnchor),
            retryButton.leadingAnchor.constraint(equalTo: bannerLabel.leadingAnchor),
            tableView.topAnchor.constraint(equalTo: retryButton.bottomAnchor, constant: ShinSpacing.sm),
        ]
        applyBannerLayout()

        for view in [hiddenRow, filterField, bannerLabel, retryButton, pathScroll] {
            view.setContentHuggingPriority(.required, for: .vertical)
            view.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        tableView.setContentHuggingPriority(.defaultLow, for: .vertical)
        tableView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.updateFilterHeight()
            self.applyModel()
        }
        updateFilterHeight()
        model.onChange = { [weak self] in self?.applyModel() }
        applyModel()
        Task { [weak self] in
            guard let self else { return }
            await self.model.loadRecents()
            await self.model.loadInitialIfNeeded(self.startPath ?? "~")
        }
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        model.onChange = { [weak self] in self?.applyModel() }
        applyModel()
        if let displayedPath, displayedPath != model.currentPath {
            Task { [weak self] in await self?.model.load(displayedPath) }
        }
    }

    public func setIncludeHiddenForTesting(_ value: Bool) {
        hiddenRow.tapForTesting()
    }

    private var showsRecents: Bool {
        model.isAtStart && !model.recentsVisible.isEmpty
    }

    private var listingSection: Int {
        showsRecents ? 1 : 0
    }

    private func applyTitle() {
        let path = model.currentPath
        if path == "/" || path.isEmpty {
            navigationItem.title = "/"
        } else {
            navigationItem.title = path.split(separator: "/").last.map(String.init) ?? path
        }
    }

    private func applyModel() {
        guard isViewLoaded else { return }
        displayedPath = model.currentPath
        applyTitle()
        spinner.isHidden = !model.showsLoadingIndicator
        if model.showsLoadingIndicator {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
        switch model.state {
        case .failed(let message, _):
            bannerLabel.text = message
            bannerLabel.isHidden = false
            bannerHeightConstraint?.isActive = false
            bannerMinimumConstraint?.isActive = true
            retryButton.isHidden = false
        default:
            bannerLabel.isHidden = true
            bannerMinimumConstraint?.isActive = false
            bannerHeightConstraint?.isActive = true
            retryButton.isHidden = true
        }
        applyBannerLayout()
        emptyLabel.isHidden = model.state != .empty
        rebuildPathBar()
        tableView.reloadData()
    }

    private var contentCategory: UIContentSizeCategory { traitCollection.preferredContentSizeCategory }

    private func applyBannerLayout() {
        if case .failed = model.state { bannerIsStacked = contentCategory.isAccessibilityCategory } else { bannerIsStacked = false }
        NSLayoutConstraint.deactivate(bannerIsStacked ? bannerInlineConstraints : bannerStackedConstraints)
        NSLayoutConstraint.activate(bannerIsStacked ? bannerStackedConstraints : bannerInlineConstraints)
    }

    private func updateFilterHeight() {
        let font = ShinTypography.font(for: .body, category: contentCategory)
        bannerLabel.font = ShinTypography.font(for: .subheadline, category: contentCategory)
        retryButton.titleLabel?.font = font
        emptyLabel.font = font
        filterField.font = font
        filterHeightConstraint?.constant = max(CGFloat(ShinHitSize.touch), ceil(font.lineHeight + 16))
    }

    private func rebuildPathBar() {
        pathStack.arrangedSubviews.forEach { view in
            pathStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let font = ShinTypography.font(for: .subheadline, category: traitCollection.preferredContentSizeCategory)
        let barHeight = max(CGFloat(ShinHitSize.touch), ceil(font.lineHeight + 12))
        pathHeightConstraint?.constant = barHeight
        for (index, ancestor) in model.ancestors.enumerated() {
            if index > 0, model.ancestors[index - 1] != "/" {
                let separator = UILabel()
                separator.text = "/"
                separator.font = font
                separator.textColor = theme.textSecondary.uiColor
                separator.accessibilityIdentifier = "dirpicker.pathSeparator"
                separator.translatesAutoresizingMaskIntoConstraints = false
                separator.setContentCompressionResistancePriority(.required, for: .vertical)
                pathStack.addArrangedSubview(separator)
            }
            let name = ancestor == "/" ? "/" : (ancestor.split(separator: "/").last.map(String.init) ?? ancestor)
            let button = UIButton(type: .system)
            button.setTitle(name, for: .normal)
            button.setTitleColor(theme.accent.uiColor, for: .normal)
            button.titleLabel?.font = font
            button.titleLabel?.numberOfLines = 1
            button.accessibilityLabel = ancestor == "/" ? L10n.Files.goToRoot : L10n.Files.goTo(name)
            button.accessibilityIdentifier = "dirpicker.path.\(ancestor)"
            button.addTarget(self, action: #selector(pathTapped(_:)), for: .touchUpInside)
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: max(CGFloat(ShinHitSize.touch), barHeight - 4)).isActive = true
            pathStack.addArrangedSubview(button)
        }
    }

    public func numberOfSections(in tableView: UITableView) -> Int {
        showsRecents ? 2 : 1
    }

    /// The header in the theme's secondary colour (the system header follows the system appearance, not the theme).
    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let text = headerTitle(forSection: section) else { return nil }
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: ShinGroupedHeaderView.reuseIdentifier)
            as? ShinGroupedHeaderView ?? ShinGroupedHeaderView(reuseIdentifier: ShinGroupedHeaderView.reuseIdentifier)
        header.configure(text: text, theme: theme, category: traitCollection.preferredContentSizeCategory)
        return header
    }

    // Not `titleForHeaderInSection`: UIKit would also fill its own label and draw the text twice.
    private func headerTitle(forSection section: Int) -> String? {
        if showsRecents && section == 0 { return L10n.Files.recent }
        if section == listingSection { return model.currentPath }
        return nil
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if showsRecents && section == 0 { return model.recentsVisible.count }
        return model.visibleEntries.count
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "dirpicker.cell", for: indexPath)
        cell.backgroundColor = .clear
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = theme.raised.uiColor
        cell.backgroundConfiguration = background
        if showsRecents && indexPath.section == 0 {
            let path = model.recentsVisible[indexPath.row]
            cell.textLabel?.text = path
            cell.textLabel?.font = ShinTypography.font(for: .body, category: contentCategory)
            cell.textLabel?.textColor = theme.text.uiColor
            cell.textLabel?.numberOfLines = 0
            cell.textLabel?.lineBreakMode = .byWordWrapping
            cell.imageView?.image = UIImage(systemName: "clock.arrow.circlepath")?.withTintColor(theme.textSecondary.uiColor, renderingMode: .alwaysOriginal)
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            return cell
        }
        let entry = model.visibleEntries[indexPath.row]
        let selectable = model.isSelectable(entry)
        cell.textLabel?.text = entry.name
        cell.textLabel?.font = ShinTypography.font(for: .body, category: contentCategory)
        cell.textLabel?.textColor = selectable ? theme.text.uiColor : theme.disabledText.uiColor
        cell.textLabel?.numberOfLines = 0
        cell.textLabel?.lineBreakMode = .byWordWrapping
        let symbol = entry.kind == .directory || entry.kind == .symlink ? "folder" : "doc"
        let tint = theme.textSecondary
        cell.imageView?.image = UIImage(systemName: symbol)?.withTintColor(tint.uiColor, renderingMode: .alwaysOriginal)
        cell.accessoryType = selectable ? .disclosureIndicator : .none
        cell.selectionStyle = selectable ? .default : .none
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if showsRecents && indexPath.section == 0 {
            let path = model.recentsVisible[indexPath.row]
            Task { await self.model.jumpToAncestor(path) }
            return
        }
        let entry = model.visibleEntries[indexPath.row]
        guard model.isSelectable(entry) else { return }
        let pagePath = entry.path
        Task { [weak self] in
            guard let self else { return }
            await self.model.open(entry)
            guard self.model.currentPath == pagePath || !self.model.currentPath.isEmpty else { return }
            if let navigationController = self.navigationController {
                let page = DirectoryPickerViewController(model: self.model, theme: self.theme, onFinish: self.onFinish)
                page.displayedPath = self.model.currentPath
                navigationController.pushViewController(page, animated: true)
            }
        }
    }

    @objc func pathTapped(_ sender: UIButton) {
        guard let identifier = sender.accessibilityIdentifier, identifier.hasPrefix("dirpicker.path.") else { return }
        let path = String(identifier.dropFirst("dirpicker.path.".count))
        navigationController?.popToRootViewController(animated: true)
        Task { await self.model.jumpToAncestor(path) }
    }

    @objc func filterChanged() {
        model.filterPrefix = filterField.text ?? ""
    }

    @objc func retryTapped() {
        Task { await self.model.retry() }
    }

    @objc func chooseTapped() {
        guard !didFinish else { return }
        didFinish = true
        Task { [weak self] in
            guard let self else { return }
            let chosen = try? await self.model.choose()
            self.finish(with: chosen)
        }
    }

    @objc func cancelTapped() {
        guard !didFinish else { return }
        didFinish = true
        finish(with: nil)
    }

    private func finish(with path: String?) {
        let completion = onFinish
        dismiss(animated: true) {
            completion(path)
        }
    }
}
#endif
