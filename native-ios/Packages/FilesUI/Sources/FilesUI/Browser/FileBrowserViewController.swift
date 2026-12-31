import Foundation
import ShinL10n
#if canImport(UIKit)
import PhotosUI
import ShinDesign
import ShinFiles
import UIKit
import UniformTypeIdentifiers

@MainActor
public final class FileBrowserViewController: UIViewController, UITableViewDataSource, UITableViewDelegate,
    UIDocumentPickerDelegate, PHPickerViewControllerDelegate {
    public let model: FileBrowserModel
    public let theme: ShinTheme
    public let previewBackend: (any FilePreviewBackend)?
    public var onOpenFile: ((RemoteEntry) -> Void)?
    public var onPathChange: ((String) -> Void)?
    public var onShareFile: ((RemoteEntry) -> Void)?
    public var onOpenFileInTerminal: ((RemoteEntry) -> Void)?
    public var glassEnvironment: ShinGlassEnvironment?
    /// Where "Copy path" writes; the general pasteboard unless a test replaces it.
    var copyText: (String) -> Void = { UIPasteboard.general.string = $0 }

    // Split layout (regular width ≥ 700 pt): list on the left (~40%), preview on the right.
    let listPane = UIView()
    let previewPane = UIView()
    let previewEmptyState = UIView()
    let previewEmptyLabel = UILabel()
    let previewSummaryLabel = UILabel()
    let previewEmptyIcon = UIImageView()
    private let columnSeparator = UIView()

    let pathContainer = UIView()
    let pathScroll = UIScrollView()
    let pathStack = UIStackView()
    private let pathFadeMask = CAGradientLayer()
    private(set) var pathFadeLeading = false
    private(set) var pathFadeTrailing = false
    let searchField: UISearchTextField = ShinContextSearchTextField()
    let tableView = UITableView(frame: .zero, style: .insetGrouped)
    var breadcrumbPills: [UIButton] = []
    private(set) var selectedEntry: RemoteEntry?
    private(set) var isTwoColumnActive = false

    private let refreshControl = UIRefreshControl()
    private var bannerLabel: UILabel!
    private var retryButton: UIButton!
    private let bannerRow = UIStackView()
    let headerStack = UIStackView()
    private let emptyLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let transferBar = UIView()
    private let transferLabel = UILabel()
    private let transferProgress = UIProgressView(progressViewStyle: .default)
    private let transferCancel = UIButton(type: .system)
    private let sortButton = UIButton(type: .system)
    private let uploadButton = UIButton(type: .system)
    private var transferHeightConstraint: NSLayoutConstraint?
    private var pathHeightConstraint: NSLayoutConstraint?
    private var searchHeightConstraint: NSLayoutConstraint?
    private var listPaneTrailingCompact: NSLayoutConstraint!
    private var listPaneWidthFraction: NSLayoutConstraint!
    private var sharedDownloadURL: URL?
    private var reportedPath: String?
    private var lastInlineMetadata = false
    private var lastRevealedCreated: RemoteEntry?

    /// Where tests can capture sheet presentations without a host window.
    var onPresentSheet: ((UINavigationController) -> Void)?
    private var previewModel: FilePreviewModel?
    private var embeddedChild: UIViewController?

    public init(model: FileBrowserModel, theme: ShinTheme, previewBackend: (any FilePreviewBackend)? = nil) {
        self.model = model
        self.theme = theme
        self.previewBackend = previewBackend
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    public override func viewDidLoad() {
        super.viewDidLoad()
        // F4 (B8): a grouped page, so the rows' cards show in Light (canvas and raised are the same white there).
        view.backgroundColor = theme.groupedListBackground.uiColor
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        sortButton.setImage(UIImage(systemName: "arrow.up.arrow.down"), for: .normal)
        sortButton.tintColor = theme.text.uiColor
        sortButton.accessibilityLabel = L10n.Files.sort
        sortButton.accessibilityIdentifier = "files.sort"
        sortButton.showsMenuAsPrimaryAction = true
        sortButton.widthAnchor.constraint(equalToConstant: ShinHitSize.touch).isActive = true
        sortButton.heightAnchor.constraint(equalToConstant: ShinHitSize.touch).isActive = true
        uploadButton.setImage(UIImage(systemName: "plus"), for: .normal)
        uploadButton.tintColor = theme.text.uiColor
        uploadButton.accessibilityLabel = L10n.Common.add
        uploadButton.accessibilityIdentifier = "files.upload"
        uploadButton.showsMenuAsPrimaryAction = true
        uploadButton.widthAnchor.constraint(equalToConstant: ShinHitSize.touch).isActive = true
        uploadButton.heightAnchor.constraint(equalToConstant: ShinHitSize.touch).isActive = true
        // F4 (B8): Sort and Upload sit in the page, beside the path. As bar items they vanished whenever the
        // workspace embedded the browser (a child view has no navigation bar).
        rebuildSortMenu()

        buildSplitPanes()
        buildListHeader()
        buildTable()
        buildTransferBar()
        buildPreviewEmptyState()

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.rebuildPathBar()
            self.updateSearchHeight()
            self.view.setNeedsLayout()
            self.tableView.reloadData()
        }
        model.onChange = { [weak self] in self?.applyModel() }
        applyModel()
        if case .idle = model.state {
            Task { [weak self] in await self?.model.load() }
        }
    }

    public override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        updateColumns()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateColumns()
        scrollCurrentBreadcrumbIntoView()
        updatePathFade()
    }

    /// Two columns only when there is something to preview with; without a backend the right 60% stayed empty.
    private var isWideLayout: Bool { previewBackend != nil && hasRoomForColumns }

    /// Wide enough for a right-aligned metadata column (and for the preview column, when there is one).
    private var hasRoomForColumns: Bool {
        view.bounds.width >= 700
            && !(traitCollection.preferredContentSizeCategory.isAccessibilityCategory && view.bounds.width < 1000)
    }

    // MARK: - Split layout

    private func buildSplitPanes() {
        listPane.translatesAutoresizingMaskIntoConstraints = false
        previewPane.translatesAutoresizingMaskIntoConstraints = false
        previewPane.accessibilityIdentifier = "files.previewPane"
        columnSeparator.translatesAutoresizingMaskIntoConstraints = false
        columnSeparator.backgroundColor = theme.hairline.uiColor
        columnSeparator.accessibilityIdentifier = "files.columnSeparator"
        view.addSubview(listPane)
        view.addSubview(columnSeparator)
        view.addSubview(previewPane)

        let safe = view.safeAreaLayoutGuide
        listPaneTrailingCompact = listPane.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        listPaneWidthFraction = listPane.widthAnchor.constraint(equalTo: safe.widthAnchor, multiplier: 0.40)
        NSLayoutConstraint.activate([
            listPane.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            listPane.topAnchor.constraint(equalTo: safe.topAnchor),
            listPane.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            listPaneTrailingCompact,
            previewPane.leadingAnchor.constraint(equalTo: listPane.trailingAnchor),
            previewPane.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            previewPane.topAnchor.constraint(equalTo: safe.topAnchor),
            previewPane.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            columnSeparator.leadingAnchor.constraint(equalTo: listPane.trailingAnchor),
            columnSeparator.topAnchor.constraint(equalTo: safe.topAnchor),
            columnSeparator.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            columnSeparator.widthAnchor.constraint(equalToConstant: 0.5),
            previewPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 0),
        ])
        previewPane.isHidden = true
        columnSeparator.isHidden = true
    }

    private func updateColumns() {
        guard isViewLoaded, view.bounds.width > 0 else { return }
        let wide = isWideLayout
        if wide != isTwoColumnActive || (wide && !listPaneWidthFraction.isActive) {
            let wasWide = isTwoColumnActive
            isTwoColumnActive = wide
            if wide {
                listPaneTrailingCompact.isActive = false
                listPaneWidthFraction.isActive = true
                previewPane.isHidden = false
                columnSeparator.isHidden = false
            } else {
                listPaneWidthFraction.isActive = false
                listPaneTrailingCompact.isActive = true
                previewPane.isHidden = true
                columnSeparator.isHidden = true
                if wasWide {
                    teardownEmbeddedPreview()
                    selectedEntry = nil
                    previewEmptyState.isHidden = false
                }
            }
            lastInlineMetadata = wide && view.bounds.width >= 975
            tableView.reloadData()
        } else if wide {
            let inline = view.bounds.width >= 975
            if inline != lastInlineMetadata {
                lastInlineMetadata = inline
                tableView.reloadData()
            }
        }
        if wide {
            updatePreviewEmptyStateVisibility()
        }
    }

    private func buildListHeader() {
        pathContainer.translatesAutoresizingMaskIntoConstraints = false
        pathScroll.translatesAutoresizingMaskIntoConstraints = false
        pathScroll.showsHorizontalScrollIndicator = false
        pathScroll.contentInsetAdjustmentBehavior = .never
        pathScroll.delegate = self
        pathScroll.accessibilityIdentifier = "files.pathBar"
        pathStack.axis = .horizontal
        pathStack.alignment = .center
        pathStack.spacing = CGFloat(ShinSpacing.sm)
        pathStack.translatesAutoresizingMaskIntoConstraints = false
        pathScroll.addSubview(pathStack)
        pathContainer.addSubview(pathScroll)

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.accessibilityIdentifier = "files.search"
        searchField.accessibilityLabel = L10n.Files.searchFiles
        searchField.placeholder = L10n.Common.search
        searchField.autocorrectionType = .no
        searchField.autocapitalizationType = .none
        searchField.backgroundColor = theme.groupedFieldBackground.uiColor
        searchField.textColor = theme.text.uiColor
        searchField.tintColor = theme.accent.uiColor
        searchField.layer.cornerRadius = ShinRadius.controlContinuous
        searchField.layer.cornerCurve = .continuous
        searchField.layer.borderWidth = 0.5
        searchField.layer.borderColor = theme.cardBorder.uiColor.cgColor
        searchField.font = ShinTypography.font(for: .body)
        searchField.attributedPlaceholder = NSAttributedString(
            string: L10n.Common.search, attributes: [.foregroundColor: theme.textSecondary.uiColor])
        searchField.leftView?.tintColor = theme.textSecondary.uiColor // the glass stays a quiet secondary in both themes
        searchField.addTarget(self, action: #selector(searchChanged), for: .editingChanged)

        let pathHeight = pathScroll.heightAnchor.constraint(equalToConstant: ShinHitSize.touch)
        pathHeightConstraint = pathHeight
        let searchHeight = searchField.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch)
        searchHeightConstraint = searchHeight

        bannerLabel = UILabel()
        bannerLabel.font = ShinTypography.font(for: .subheadline)
        bannerLabel.textColor = theme.error.uiColor
        bannerLabel.numberOfLines = 0
        bannerLabel.lineBreakMode = .byWordWrapping
        bannerLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        bannerLabel.isHidden = true
        bannerLabel.accessibilityIdentifier = "files.banner"
        let retry = ShinTextAction(theme: theme, title: L10n.Common.retry, link: true) { [weak self] in
            Task { @MainActor [weak self] in await self?.model.retry() }
        }
        retry.accessibilityIdentifier = "files.retry"
        retry.setContentHuggingPriority(.required, for: .horizontal)
        retry.setContentCompressionResistancePriority(.required, for: .horizontal)
        retryButton = retry
        bannerRow.axis = .horizontal
        bannerRow.alignment = .center
        bannerRow.spacing = CGFloat(ShinSpacing.sm)
        bannerRow.addArrangedSubview(bannerLabel)
        bannerRow.addArrangedSubview(retry)
        bannerRow.isHidden = true

        headerStack.axis = .vertical
        headerStack.alignment = .fill
        headerStack.spacing = CGFloat(ShinSpacing.sm)
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        for button in [sortButton, uploadButton] {
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        pathContainer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        pathContainer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let toolRow = UIStackView(arrangedSubviews: [pathContainer, sortButton, uploadButton])
        toolRow.axis = .horizontal
        toolRow.alignment = .center
        toolRow.spacing = CGFloat(ShinSpacing.xs)
        toolRow.accessibilityIdentifier = "files.toolRow"
        headerStack.addArrangedSubview(toolRow)
        headerStack.addArrangedSubview(searchField)
        headerStack.addArrangedSubview(bannerRow)
        listPane.addSubview(headerStack)

        let listSafe = listPane.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            pathHeight,
            searchHeight,
            pathScroll.topAnchor.constraint(equalTo: pathContainer.topAnchor),
            pathScroll.bottomAnchor.constraint(equalTo: pathContainer.bottomAnchor),
            pathScroll.leadingAnchor.constraint(equalTo: pathContainer.leadingAnchor),
            pathScroll.trailingAnchor.constraint(equalTo: pathContainer.trailingAnchor),
            pathStack.topAnchor.constraint(equalTo: pathScroll.contentLayoutGuide.topAnchor),
            pathStack.bottomAnchor.constraint(equalTo: pathScroll.contentLayoutGuide.bottomAnchor),
            pathStack.leadingAnchor.constraint(equalTo: pathScroll.contentLayoutGuide.leadingAnchor),
            pathStack.trailingAnchor.constraint(equalTo: pathScroll.contentLayoutGuide.trailingAnchor),
            pathStack.heightAnchor.constraint(equalTo: pathScroll.frameLayoutGuide.heightAnchor),
            headerStack.topAnchor.constraint(equalTo: listPane.topAnchor, constant: ShinSpacing.sm),
            headerStack.leadingAnchor.constraint(equalTo: listSafe.leadingAnchor, constant: ShinSpacing.lg),
            headerStack.trailingAnchor.constraint(equalTo: listSafe.trailingAnchor, constant: -ShinSpacing.lg),
        ])
        updateSearchHeight()
    }

    private func buildTable() {
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = ShinHitSize.touch
        tableView.backgroundColor = theme.groupedListBackground.uiColor
        tableView.separatorColor = theme.hairline.uiColor
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.accessibilityIdentifier = "files.table"
        tableView.register(FileBrowserCell.self, forCellReuseIdentifier: "files.cell")
        refreshControl.tintColor = theme.textSecondary.uiColor
        refreshControl.accessibilityIdentifier = "files.refresh"
        refreshControl.addTarget(self, action: #selector(pullRefreshed), for: .valueChanged)
        tableView.refreshControl = refreshControl
        listPane.addSubview(tableView)

        emptyLabel.text = L10n.Files.noFilesHere
        emptyLabel.font = ShinTypography.font(for: .body)
        emptyLabel.textColor = theme.textSecondary.uiColor
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.lineBreakMode = .byWordWrapping
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.isHidden = true
        emptyLabel.accessibilityIdentifier = "files.empty"
        listPane.addSubview(emptyLabel)

        spinner.color = theme.textSecondary.uiColor
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        listPane.addSubview(spinner)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: ShinSpacing.sm),
            tableView.leadingAnchor.constraint(equalTo: listPane.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: listPane.trailingAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: listPane.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: listPane.leadingAnchor, constant: ShinSpacing.lg),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: listPane.trailingAnchor, constant: -ShinSpacing.lg),
            spinner.centerXAnchor.constraint(equalTo: listPane.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
        ])
        for v in [headerStack] {
            v.setContentHuggingPriority(.required, for: .vertical)
            v.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        tableView.setContentHuggingPriority(.defaultLow, for: .vertical)
        tableView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    }

    private func buildTransferBar() {
        transferBar.backgroundColor = theme.raised.uiColor
        transferBar.layer.borderWidth = 0.5
        transferBar.layer.borderColor = theme.cardBorder.uiColor.cgColor
        transferBar.translatesAutoresizingMaskIntoConstraints = false
        transferBar.accessibilityIdentifier = "files.transferBar"
        transferBar.isHidden = true
        listPane.addSubview(transferBar)
        transferLabel.font = ShinTypography.font(for: .subheadline)
        transferLabel.textColor = theme.text.uiColor
        transferLabel.numberOfLines = 0
        transferLabel.lineBreakMode = .byWordWrapping
        transferLabel.translatesAutoresizingMaskIntoConstraints = false
        transferBar.addSubview(transferLabel)
        transferProgress.translatesAutoresizingMaskIntoConstraints = false
        transferProgress.tintColor = theme.accent.uiColor
        transferBar.addSubview(transferProgress)
        transferCancel.setTitle(L10n.Common.cancel, for: .normal)
        transferCancel.setTitleColor(theme.accent.uiColor, for: .normal)
        transferCancel.titleLabel?.font = ShinTypography.font(for: .body)
        transferCancel.translatesAutoresizingMaskIntoConstraints = false
        transferCancel.addTarget(self, action: #selector(transferCancelTapped), for: .touchUpInside)
        transferBar.addSubview(transferCancel)
        let height = transferBar.heightAnchor.constraint(equalToConstant: 0)
        transferHeightConstraint = height
        NSLayoutConstraint.activate([
            height,
            transferBar.leadingAnchor.constraint(equalTo: listPane.leadingAnchor),
            transferBar.trailingAnchor.constraint(equalTo: listPane.trailingAnchor),
            transferBar.bottomAnchor.constraint(equalTo: listPane.bottomAnchor),
            tableView.bottomAnchor.constraint(equalTo: transferBar.topAnchor),
            transferLabel.leadingAnchor.constraint(equalTo: transferBar.leadingAnchor, constant: ShinSpacing.lg),
            transferLabel.topAnchor.constraint(equalTo: transferBar.topAnchor, constant: ShinSpacing.sm),
            transferProgress.leadingAnchor.constraint(equalTo: transferLabel.leadingAnchor),
            transferProgress.trailingAnchor.constraint(equalTo: transferCancel.leadingAnchor, constant: -ShinSpacing.sm),
            transferProgress.topAnchor.constraint(equalTo: transferLabel.bottomAnchor, constant: ShinSpacing.xs),
            transferCancel.trailingAnchor.constraint(equalTo: transferBar.trailingAnchor, constant: -ShinSpacing.lg),
            transferCancel.centerYAnchor.constraint(equalTo: transferBar.centerYAnchor),
            transferCancel.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            transferCancel.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
    }

    private func buildPreviewEmptyState() {
        previewEmptyIcon.image = UIImage(systemName: "doc.text")?
            .withRenderingMode(.alwaysTemplate)
        previewEmptyIcon.tintColor = theme.textTertiary.uiColor
        previewEmptyIcon.contentMode = .scaleAspectFit
        previewEmptyIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 40, weight: .regular)
        previewEmptyIcon.translatesAutoresizingMaskIntoConstraints = false
        previewEmptyIcon.isAccessibilityElement = false

        previewEmptyLabel.text = L10n.Files.selectAFile
        previewEmptyLabel.font = ShinTypography.font(for: .title2)
        previewEmptyLabel.textColor = theme.text.uiColor
        previewEmptyLabel.textAlignment = .center
        previewEmptyLabel.numberOfLines = 0
        previewEmptyLabel.lineBreakMode = .byWordWrapping
        previewEmptyLabel.accessibilityIdentifier = "files.previewEmpty.title"

        previewSummaryLabel.font = ShinTypography.font(for: .subheadline)
        previewSummaryLabel.textColor = theme.textSecondary.uiColor
        previewSummaryLabel.textAlignment = .center
        previewSummaryLabel.numberOfLines = 0
        previewSummaryLabel.lineBreakMode = .byWordWrapping
        previewSummaryLabel.accessibilityIdentifier = "files.previewEmpty.summary"

        let stack = UIStackView(arrangedSubviews: [previewEmptyIcon, previewEmptyLabel, previewSummaryLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = CGFloat(ShinSpacing.md)
        stack.translatesAutoresizingMaskIntoConstraints = false
        previewEmptyState.translatesAutoresizingMaskIntoConstraints = false
        previewEmptyState.accessibilityIdentifier = "files.previewEmptyState"
        previewEmptyState.addSubview(stack)
        previewPane.addSubview(previewEmptyState)
        NSLayoutConstraint.activate([
            previewEmptyIcon.widthAnchor.constraint(equalToConstant: 48),
            previewEmptyIcon.heightAnchor.constraint(equalToConstant: 48),
            stack.topAnchor.constraint(equalTo: previewEmptyState.topAnchor),
            stack.bottomAnchor.constraint(equalTo: previewEmptyState.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: previewEmptyState.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: previewEmptyState.trailingAnchor),
            previewEmptyState.centerXAnchor.constraint(equalTo: previewPane.centerXAnchor),
            previewEmptyState.centerYAnchor.constraint(equalTo: previewPane.centerYAnchor),
            previewEmptyState.leadingAnchor.constraint(greaterThanOrEqualTo: previewPane.leadingAnchor, constant: ShinSpacing.xl),
            previewEmptyState.trailingAnchor.constraint(lessThanOrEqualTo: previewPane.trailingAnchor, constant: -ShinSpacing.xl),
            previewEmptyState.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
        ])
    }

    private func updateSearchHeight() {
        let font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        searchField.font = font
        searchHeightConstraint?.constant = max(CGFloat(ShinHitSize.touch), ceil(font.lineHeight + 16))
    }

    private func updatePreviewEmptyStateVisibility() {
        previewEmptyState.isHidden = embeddedChild != nil
    }

    // MARK: - Model plumbing

    private func applyModel() {
        guard isViewLoaded else { return }
        let path = model.currentPath
        let pathChanged = reportedPath != path
        if pathChanged {
            reportedPath = path
            selectedEntry = nil
            teardownEmbeddedPreview()
            previewModel?.changeDirectory(to: path)
            onPathChange?(path)
        }
        navigationItem.title = path == "/" || path.isEmpty ? "/" : (path.split(separator: "/").last.map(String.init) ?? path)
        spinner.isHidden = model.state != .loading
        if model.state == .loading { spinner.startAnimating() } else { spinner.stopAnimating() }
        if model.state != .loading { refreshControl.endRefreshing() }
        let failed: String? = if case .failed(let m) = model.state { m } else { nil }
        bannerLabel.text = failed
        bannerLabel.isHidden = failed == nil
        bannerRow.isHidden = failed == nil
        emptyLabel.text = model.searchQuery.isEmpty ? L10n.Files.noFilesHere : L10n.Files.noMatchingFiles
        emptyLabel.isHidden = !(model.state == .empty || (model.state == .loaded && model.visibleEntries.isEmpty))
        rebuildPathBar()
        rebuildSortMenu()
        applyTransfer()
        updatePreviewSummary()
        updatePreviewEmptyStateVisibility()
        tableView.reloadData()
        revealCreatedIfNeeded()
        revealHighlightIfNeeded()
    }

    /// #958: a terminal link drives the mounted browser live: it lists `path` and selects `highlightFile` (and shows it
    /// in the preview column when there is one), without a new browser or a sheet.
    public func navigateTo(path: String, highlightFile: String? = nil) {
        Task { [weak self] in await self?.model.navigate(to: path, highlight: highlightFile) }
    }

    /// The row of the path a link asked for, once the listing that holds it is shown.
    private func revealHighlightIfNeeded() {
        guard let path = model.highlightedPath, model.state == .loaded || model.state == .empty else { return }
        model.clearHighlight()
        guard let row = model.visibleEntries.firstIndex(where: { $0.path == path }) else { return }
        let entry = model.visibleEntries[row]
        let indexPath = IndexPath(row: row, section: 0)
        tableView.selectRow(at: indexPath, animated: false, scrollPosition: .middle)
        if !entry.isDirectory, isTwoColumnActive, previewBackend != nil {
            showPreview(for: entry)
        }
    }

    /// The path of the row selected now (tests, the link handoff).
    var selectedRowPath: String? {
        tableView.indexPathForSelectedRow.flatMap { model.visibleEntries.indices.contains($0.row) ? model.visibleEntries[$0.row].path : nil }
    }

    /// Scrolls to the entry a successful New File / New Folder just created.
    private func revealCreatedIfNeeded() {
        guard let created = model.lastCreatedEntry, created != lastRevealedCreated else { return }
        lastRevealedCreated = created
        guard let row = model.visibleEntries.firstIndex(where: { $0.path == created.path }) else { return }
        tableView.scrollToRow(at: IndexPath(row: row, section: 0), at: .middle, animated: false)
    }

    private func applyTransfer() {
        switch model.transferState {
        case .active(let p):
            transferHeightConstraint?.constant = 64
            transferBar.isHidden = false
            transferCancel.isHidden = false
            let pct = p.fraction.map { " \(Int($0 * 100))%" } ?? ""
            transferLabel.text = p.kind == .upload ? L10n.Files.uploadingFile(p.name + pct) : L10n.Files.downloadingFile(p.name + pct)
            transferProgress.isHidden = p.fraction == nil
            if let fraction = p.fraction { transferProgress.progress = Float(fraction) }
        case .failed(let message):
            transferHeightConstraint?.constant = ShinHitSize.touch
            transferBar.isHidden = false
            transferCancel.isHidden = true
            transferProgress.isHidden = true
            transferLabel.text = message
        case .cancelled:
            transferHeightConstraint?.constant = ShinHitSize.touch
            transferBar.isHidden = false
            transferCancel.isHidden = true
            transferProgress.isHidden = true
            transferLabel.text = L10n.Files.transferCancelled
        case .idle, .completed:
            transferHeightConstraint?.constant = 0
            transferBar.isHidden = true
            if case .completed = model.transferState, let url = model.lastDownloadedURL, url != sharedDownloadURL {
                sharedDownloadURL = url
                presentShareSheet(for: url)
            }
        }
        view.layoutIfNeeded()
    }

    private func presentShareSheet(for url: URL) {
        guard presentedViewController == nil, view.window != nil else { return }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        present(sheet, animated: true)
    }

    // MARK: - Breadcrumb pills + search

    private func rebuildPathBar() {
        pathStack.arrangedSubviews.forEach { v in pathStack.removeArrangedSubview(v); v.removeFromSuperview() }
        breadcrumbPills = []
        let font = ShinTypography.font(for: .subheadline)
        let currentFont = UIFont.systemFont(ofSize: font.pointSize, weight: .bold)
        let barHeight = max(CGFloat(ShinHitSize.touch), ceil(font.lineHeight + 16))
        pathHeightConstraint?.constant = barHeight
        let ancestors = model.ancestors
        for (index, ancestor) in ancestors.enumerated() {
            let isCurrent = index == ancestors.count - 1
            let name = ancestor == "/" ? "/" : (ancestor.split(separator: "/").last.map(String.init) ?? ancestor)
            let pillFont = isCurrent ? currentFont : font
            let button = UIButton(type: .system)
            button.setTitle(name, for: .normal)
            button.setTitleColor((isCurrent ? theme.text : theme.textSecondary).uiColor, for: .normal)
            button.titleLabel?.font = pillFont
            button.titleLabel?.numberOfLines = 1
            button.titleLabel?.lineBreakMode = .byClipping
            button.backgroundColor = theme.surfaceRaised.uiColor
            button.layer.cornerCurve = .continuous
            button.layer.cornerRadius = barHeight / 2
            button.layer.masksToBounds = true
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .vertical)
            let textWidth = ceil((name as NSString).size(withAttributes: [.font: pillFont]).width)
            let width = max(CGFloat(ShinHitSize.touch), textWidth + 24)
            button.widthAnchor.constraint(equalToConstant: width).isActive = true
            button.heightAnchor.constraint(equalToConstant: barHeight).isActive = true
            button.accessibilityLabel = ancestor == "/" ? L10n.Files.goToRoot : L10n.Files.goTo(name)
            button.accessibilityIdentifier = "files.path.\(ancestor)"
            if isCurrent { button.accessibilityTraits.insert(.selected) }
            button.addTarget(self, action: #selector(pathTapped(_:)), for: .touchUpInside)
            pathStack.addArrangedSubview(button)
            breadcrumbPills.append(button)
        }
        pathScroll.layoutIfNeeded()
        scrollCurrentBreadcrumbIntoView()
    }

    private func scrollCurrentBreadcrumbIntoView() {
        guard let current = breadcrumbPills.last, pathScroll.bounds.width > 0 else {
            updatePathFade()
            return
        }
        pathScroll.layoutIfNeeded()
        let maxX = current.convert(current.bounds, to: pathScroll).maxX
        let target = max(0, min(pathScroll.contentSize.width - pathScroll.bounds.width, maxX - pathScroll.bounds.width))
        if abs(pathScroll.contentOffset.x - target) > 0.5 {
            pathScroll.setContentOffset(CGPoint(x: target, y: 0), animated: false)
        }
        updatePathFade()
    }

    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === pathScroll { updatePathFade() }
    }

    /// Fades overflowing leading/trailing edges of the breadcrumb strip so the leftmost `/` pill never hard-slices.
    private func updatePathFade() {
        let bounds = pathContainer.bounds
        let width = bounds.width
        let height = bounds.height
        let overflow = pathScroll.contentSize.width - pathScroll.bounds.width
        let offset = pathScroll.contentOffset.x
        let scrolls = width > 0 && height > 0 && overflow > 1
        pathFadeLeading = scrolls && offset > 1
        pathFadeTrailing = scrolls && offset < overflow - 1
        guard pathFadeLeading || pathFadeTrailing else {
            pathContainer.layer.mask = nil
            return
        }
        let clear = UIColor.clear.cgColor
        let solid = UIColor.black.cgColor
        let stop = min(0.25, 24 / width)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pathFadeMask.startPoint = CGPoint(x: 0, y: 0.5)
        pathFadeMask.endPoint = CGPoint(x: 1, y: 0.5)
        pathFadeMask.colors = [pathFadeLeading ? clear : solid, solid, solid, pathFadeTrailing ? clear : solid]
        pathFadeMask.locations = [0, NSNumber(value: stop), NSNumber(value: 1 - stop), 1]
        pathFadeMask.frame = bounds
        CATransaction.commit()
        if pathContainer.layer.mask !== pathFadeMask { pathContainer.layer.mask = pathFadeMask }
    }

    @objc func pathTapped(_ sender: UIButton) {
        guard let identifier = sender.accessibilityIdentifier, identifier.hasPrefix("files.path.") else { return }
        let path = String(identifier.dropFirst("files.path.".count))
        Task { await model.goToAncestor(path) }
    }

    /// Relabels the browser for an in-app language switch (#906): the bar buttons, menus, search field, empty and
    /// banner text, breadcrumbs and rows. File names, paths and sizes come from the server and stay as they are.
    public func applyLanguage() {
        guard isViewLoaded else { return }
        sortButton.accessibilityLabel = L10n.Files.sort
        uploadButton.accessibilityLabel = L10n.Common.add
        searchField.accessibilityLabel = L10n.Files.searchFiles
        searchField.placeholder = L10n.Common.search
        searchField.attributedPlaceholder = NSAttributedString(
            string: L10n.Common.search, attributes: [.foregroundColor: theme.textSecondary.uiColor])
        (retryButton as? ShinButtonBase)?.setTitleText(L10n.Common.retry)
        transferCancel.setTitle(L10n.Common.cancel, for: .normal)
        previewEmptyLabel.text = L10n.Files.selectAFile
        (embeddedChild as? FilePreviewViewController)?.applyLanguage()
        applyModel()
    }

    @objc func searchChanged() {
        model.setSearch(searchField.text ?? "")
    }

    private func rebuildSortMenu() {
        func item(_ title: String, _ key: BrowserSort, _ ascending: Bool) -> UIAction {
            let active = model.sortKey == key && model.sortAscending == ascending
            return UIAction(title: title, state: active ? .on : .off) { [weak self] _ in
                self?.model.setSort(key, ascending: ascending)
            }
        }
        uploadButton.menu = UIMenu(children: [
            UIAction(title: L10n.Files.newFolder, image: UIImage(systemName: "folder.badge.plus")) { [weak self] _ in self?.presentCreation(.directory) },
            UIAction(title: L10n.Files.newFile, image: UIImage(systemName: "doc.badge.plus")) { [weak self] _ in self?.presentCreation(.file) },
            UIAction(title: L10n.Files.uploadFromFiles, image: UIImage(systemName: "folder")) { [weak self] _ in self?.presentDocumentPicker() },
            UIAction(title: L10n.Files.uploadFromPhotos, image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in self?.presentPhotoPicker() },
        ])
        sortButton.menu = UIMenu(title: L10n.Files.sort, children: [
            item(L10n.Files.sortName, .name, true), item(L10n.Files.sortNameReverse, .name, false),
            item(L10n.Files.sortSize, .size, true), item(L10n.Files.sortSizeLargest, .size, false),
            item(L10n.Files.sortDateOldest, .date, true), item(L10n.Files.sortDateNewest, .date, false),
        ])
    }

    private func presentDocumentPicker() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }

    private func presentPhotoPicker() {
        var config = PHPickerConfiguration()
        config.filter = .any(of: [.images, .videos])
        config.selectionLimit = 0
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        for url in urls {
            Task { await model.startUpload(local: url) }
        }
    }

    public func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        for result in results {
            let provider = result.itemProvider
            guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { continue }
            provider.loadFileRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { [weak self] url, _ in
                guard let self, let url else { return }
                let copy = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString)
                    .appendingPathComponent(url.lastPathComponent)
                try? FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? FileManager.default.copyItem(at: url, to: copy)
                Task { @MainActor in await self.model.startUpload(local: copy) }
            }
        }
    }

    @objc func pullRefreshed() {
        Task { await model.refresh() }
    }

    @objc func transferCancelTapped() {
        model.cancelTransfer()
    }

    private func startDownload(_ entry: RemoteEntry) {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("shinphony-download-\(UUID().uuidString)")
            .appendingPathComponent(entry.name)
        try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        Task { await model.startDownload(entry, toLocal: destination) }
    }

    private func presentCreation(_ kind: EntryCreationKind) {
        model.requestCreation(of: kind)
        let sheet = FileBrowserCreateViewController(model: model, theme: theme, kind: kind)
        let nav = sheet.makePresentation(compactWidth: traitCollection.horizontalSizeClass != .regular)
        if let onPresentSheet { onPresentSheet(nav) } else { present(nav, animated: true) }
    }

    private func presentRename(for entry: RemoteEntry) {
        model.requestRename(entry)
        let sheet = FileBrowserRenameViewController(model: model, theme: theme)
        let nav = sheet.makePresentation(compactWidth: traitCollection.horizontalSizeClass != .regular)
        if let onPresentSheet { onPresentSheet(nav) } else { present(nav, animated: true) }
    }

    private func presentDeleteConfirmation(for entry: RemoteEntry) {
        model.requestDelete(entry)
        let alert = UIAlertController(
            title: L10n.Files.deleteEntryQuestion(entry.name),
            message: L10n.Files.deleteEntryBody(model.ancestors.last ?? model.currentPath),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel) { [weak self] _ in self?.model.cancelDelete() })
        alert.addAction(UIAlertAction(title: L10n.Common.delete, style: .destructive) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.model.confirmDelete() }
        })
        present(alert, animated: true)
    }

    // MARK: - Inline preview/editor (regular width)

    private func updatePreviewSummary() {
        let entries = model.visibleEntries
        let folders = entries.filter(\.isDirectory).count
        let files = entries.count - folders
        let items = entries.count == 1 ? L10n.Files.oneItem : L10n.Files.items(entries.count)
        let folderText = folders == 1 ? L10n.Files.oneFolder : L10n.Files.folders(folders)
        let fileText = files == 1 ? L10n.Files.oneFile : L10n.Files.files(files)
        let path = model.currentPath.isEmpty ? "/" : model.currentPath
        previewSummaryLabel.text = "\(items) · \(folderText), \(fileText) · \(path)"
    }

    private func ensurePreviewModel() -> FilePreviewModel? {
        guard let previewBackend else { return nil }
        if let previewModel { return previewModel }
        let created = FilePreviewModel(backend: previewBackend, directory: model.currentPath)
        previewModel = created
        return created
    }

    private func showPreview(for entry: RemoteEntry) {
        guard let previewModel = ensurePreviewModel() else { return }
        selectedEntry = entry
        installEmbedded(FilePreviewViewController(model: previewModel, theme: theme), editing: false)
        Task { await previewModel.open(entry) }
    }

    private func showEditor(for entry: RemoteEntry) {
        guard let previewModel = ensurePreviewModel() else { return }
        installEmbedded(FilePreviewEditorViewController(model: previewModel, theme: theme), editing: true)
    }

    private func installEmbedded(_ controller: UIViewController, editing: Bool) {
        teardownEmbeddedPreview()
        if let preview = controller as? FilePreviewViewController {
            preview.onEdit = { [weak self] in
                guard let self, let entry = self.selectedEntry else { return }
                self.showEditor(for: entry)
            }
            preview.onShare = onShareFile
            preview.onOpenInTerminal = onOpenFileInTerminal
            preview.glassEnvironment = glassEnvironment
        }
        if let editor = controller as? FilePreviewEditorViewController {
            editor.onDone = { [weak self] in
                guard let self, let entry = self.selectedEntry else { return }
                self.showPreview(for: entry)
            }
            editor.onShare = onShareFile
            editor.onOpenInTerminal = onOpenFileInTerminal
            editor.glassEnvironment = glassEnvironment
        }
        addChild(controller)
        controller.view.translatesAutoresizingMaskIntoConstraints = false
        previewPane.addSubview(controller.view)
        NSLayoutConstraint.activate([
            controller.view.topAnchor.constraint(equalTo: previewPane.topAnchor),
            controller.view.bottomAnchor.constraint(equalTo: previewPane.bottomAnchor),
            controller.view.leadingAnchor.constraint(equalTo: previewPane.leadingAnchor),
            controller.view.trailingAnchor.constraint(equalTo: previewPane.trailingAnchor),
        ])
        controller.didMove(toParent: self)
        embeddedChild = controller
        previewEmptyState.isHidden = true
    }

    private func teardownEmbeddedPreview() {
        guard let child = embeddedChild else { return }
        child.willMove(toParent: nil)
        child.view.removeFromSuperview()
        child.removeFromParent()
        embeddedChild = nil
        previewEmptyState.isHidden = false
    }

    // MARK: - Table

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        model.visibleEntries.count
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "files.cell", for: indexPath) as! FileBrowserCell
        let entry = model.visibleEntries[indexPath.row]
        cell.configure(
            entry: entry, theme: theme, wide: hasRoomForColumns,
            // One line when the list is wide enough: the whole page without a preview column, 40% of it with one.
            inlineMetadata: isWideLayout ? view.bounds.width >= 975 : hasRoomForColumns,
            category: traitCollection.preferredContentSizeCategory)
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let entry = model.visibleEntries[indexPath.row]
        if entry.isDirectory {
            tableView.deselectRow(at: indexPath, animated: true)
            Task { await model.open(entry) }
            return
        }
        if isTwoColumnActive, previewBackend != nil {
            showPreview(for: entry)
            return
        }
        tableView.deselectRow(at: indexPath, animated: true)
        if let onOpenFile {
            onOpenFile(entry)
        } else {
            startDownload(entry)
        }
    }

    /// A row's menu: Rename, Copy path, Download (files), and Delete last.
    func contextMenuActions(for entry: RemoteEntry) -> [UIAction] {
        var actions = [
            UIAction(title: L10n.Common.rename, image: UIImage(systemName: "pencil")) { [weak self] _ in self?.presentRename(for: entry) },
            UIAction(title: L10n.Files.copyPath, image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in self?.copyPath(of: entry) },
        ]
        if !entry.isDirectory {
            actions.append(UIAction(title: L10n.Files.download, image: UIImage(systemName: "arrow.down")) { [weak self] _ in
                self?.startDownload(entry)
            })
        }
        actions.append(UIAction(title: L10n.Common.delete, image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            self?.presentDeleteConfirmation(for: entry)
        })
        return actions
    }

    func copyPath(of entry: RemoteEntry) {
        copyText(entry.path)
    }

    public func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        let entry = model.visibleEntries[indexPath.row]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(children: self?.contextMenuActions(for: entry) ?? [])
        }
    }

    public func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let entry = model.visibleEntries[indexPath.row]
        let rename = UIContextualAction(style: .normal, title: L10n.Common.rename) { [weak self] _, _, done in
            self?.presentRename(for: entry); done(true)
        }
        // F4 (B8): the system draws the title white; `accent` is white in Dark.
        rename.backgroundColor = theme.swipeNeutral.uiColor
        let delete = UIContextualAction(style: .destructive, title: L10n.Common.delete) { [weak self] _, _, done in
            self?.presentDeleteConfirmation(for: entry); done(true)
        }
        return UISwipeActionsConfiguration(actions: [delete, rename])
    }
}

@MainActor
public final class FileBrowserRenameViewController: UIViewController {
    public let model: FileBrowserModel
    public let theme: ShinTheme
    public let textField: UITextField = ShinContextTextField(inputContext: .searchAndNaming)
    private let errorLabel = UILabel()
    private var currentError: String?
    private var previousOnChange: (() -> Void)?
    private var observerRestored = false

    public init(model: FileBrowserModel, theme: ShinTheme) {
        self.model = model
        self.theme = theme
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.shinNeverMinimizeBar() // R7f: the bar holds this page's Save/Done/Cancel (iOS 27 minimization)
        view.backgroundColor = theme.groupedListBackground.uiColor
        title = L10n.Common.rename
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: L10n.Common.cancel, style: .plain, target: self, action: #selector(cancelTapped))
        let done = UIBarButtonItem(title: L10n.Common.rename, style: .done, target: self, action: #selector(renameTapped))
        done.accessibilityIdentifier = "files.renameConfirm"
        navigationItem.rightBarButtonItem = done

        textField.text = model.pendingRename?.name ?? ""
        textField.font = ShinTypography.font(for: .body)
        textField.textColor = theme.text.uiColor
        textField.backgroundColor = theme.raised.uiColor
        textField.layer.cornerRadius = ShinRadius.controlContinuous
        textField.layer.cornerCurve = .continuous
        textField.layer.borderColor = theme.cardBorder.uiColor.cgColor
        textField.layer.borderWidth = 0.5
        textField.autocorrectionType = .no
        textField.autocapitalizationType = .none
        textField.smartQuotesType = .no
        textField.smartDashesType = .no
        textField.spellCheckingType = .no
        textField.clearButtonMode = .never
        // One view per side: a view has one superview, so sharing it left the leading side without padding.
        func padding() -> UIView { UIView(frame: CGRect(x: 0, y: 0, width: ShinSpacing.md, height: 1)) }
        textField.leftView = padding()
        textField.leftViewMode = .always
        textField.rightView = padding()
        textField.rightViewMode = .always
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.accessibilityIdentifier = "files.renameField"
        textField.accessibilityLabel = L10n.Files.fileName
        view.addSubview(textField)

        errorLabel.font = ShinTypography.font(for: .subheadline)
        errorLabel.textColor = theme.error.uiColor
        errorLabel.numberOfLines = 0
        errorLabel.lineBreakMode = .byWordWrapping
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        errorLabel.isHidden = true
        view.addSubview(errorLabel)

        let guide = view.layoutMarginsGuide
        NSLayoutConstraint.activate([
            textField.topAnchor.constraint(equalTo: guide.topAnchor, constant: ShinSpacing.xl),
            textField.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: ShinSpacing.xl + ShinSpacing.xs),
            textField.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -(ShinSpacing.xl + ShinSpacing.xs)),
            textField.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            errorLabel.topAnchor.constraint(equalTo: textField.bottomAnchor, constant: ShinSpacing.sm),
            errorLabel.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: ShinSpacing.xl + ShinSpacing.xs),
            errorLabel.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -(ShinSpacing.xl + ShinSpacing.xs)),
        ])
        let previous = model.onChange
        previousOnChange = previous
        model.onChange = { [weak self] in self?.applyModel(); previous?() }
        applyModel()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        textField.becomeFirstResponder()
        if let name = textField.text, let end = textField.position(from: textField.beginningOfDocument, offset: (name as NSString).deletingPathExtension.count) {
            textField.selectedTextRange = textField.textRange(from: textField.beginningOfDocument, to: end)
        }
    }

    public static let formSheetSize = CGSize(width: 440, height: 280)
    public static let fitDetentIdentifier = UISheetPresentationController.Detent.Identifier("files.rename.fit")
    private static let barHeight: CGFloat = 54

    public func fittingSheetHeight(width: CGFloat) -> CGFloat {
        loadViewIfNeeded()
        let contentWidth = max(120, (width > 0 ? width : Self.formSheetSize.width) - 2 * CGFloat(ShinSpacing.lg + ShinSpacing.xl + ShinSpacing.xs))
        let fieldHeight = max(CGFloat(ShinHitSize.touch), ceil((textField.font ?? ShinTypography.font(for: .body)).lineHeight + 20))
        let errorHeight: CGFloat
        if !errorLabel.isHidden, !(errorLabel.text ?? "").isEmpty {
            errorHeight = CGFloat(ShinSpacing.sm) + ceil(errorLabel.sizeThatFits(CGSize(width: contentWidth, height: .greatestFiniteMagnitude)).height)
        } else {
            errorHeight = 0
        }
        return max(200, ceil(Self.barHeight + CGFloat(ShinSpacing.xl) + fieldHeight + errorHeight + CGFloat(ShinSpacing.xl)))
    }

    public func makePresentation(compactWidth: Bool) -> UINavigationController {
        // UINavigationController adds its own navigation bar height (~54pt) on top of root.preferredContentSize.
        preferredContentSize = CGSize(width: Self.formSheetSize.width, height: Self.formSheetSize.height - Self.barHeight)
        let nav = UINavigationController(rootViewController: self)
        nav.modalPresentationStyle = .formSheet
        if compactWidth, let sheet = nav.sheetPresentationController {
            let fit = UISheetPresentationController.Detent.custom(
                identifier: Self.fitDetentIdentifier
            ) { [weak self, weak nav] context in
                guard let self else { return nil }
                let width = nav?.view.bounds.width ?? 0
                let height = self.fittingSheetHeight(width: width > 0 ? width : 393)
                return min(height, context.maximumDetentValue)
            }
            sheet.detents = [fit, .large()]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        }
        return nav
    }

    private func applyModel() {
        currentError = model.pendingRenameError
        errorLabel.text = currentError
        errorLabel.isHidden = currentError == nil
        navigationController?.sheetPresentationController?.invalidateDetents()
    }

    private func restorePreviousObserver() {
        guard !observerRestored else { return }
        observerRestored = true
        if let previousOnChange {
            model.onChange = previousOnChange
        }
        previousOnChange = nil
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        restorePreviousObserver()
    }

    @objc func cancelTapped() {
        model.cancelRename()
        restorePreviousObserver()
        dismiss(animated: true)
    }

    @objc func renameTapped() {
        let name = textField.text ?? ""
        Task { [weak self] in
            guard let self else { return }
            await self.model.confirmRename(to: name)
            if self.model.pendingRename == nil {
                self.restorePreviousObserver()
                self.dismiss(animated: true)
            } else {
                self.applyModel()
            }
        }
    }
}

@MainActor
public final class FileBrowserCreateViewController: UIViewController {
    public let model: FileBrowserModel
    public let theme: ShinTheme
    public let kind: EntryCreationKind
    public let textField: UITextField = ShinContextTextField(inputContext: .searchAndNaming)
    private let subtitleLabel = UILabel()
    private let errorLabel = UILabel()
    private var previousOnChange: (() -> Void)?
    private var observerRestored = false

    public init(model: FileBrowserModel, theme: ShinTheme, kind: EntryCreationKind) {
        self.model = model
        self.theme = theme
        self.kind = kind
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.shinNeverMinimizeBar() // R7f: the bar holds this page's Create/Cancel (iOS 27 minimization)
        view.backgroundColor = theme.groupedListBackground.uiColor
        title = kind.title
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: L10n.Common.cancel, style: .plain, target: self, action: #selector(cancelTapped))
        let create = UIBarButtonItem(title: L10n.Files.create, style: .done, target: self, action: #selector(createTapped))
        create.accessibilityIdentifier = "files.createConfirm"
        navigationItem.rightBarButtonItem = create

        subtitleLabel.text = L10n.Files.inPath(model.currentPath.isEmpty ? "/" : model.currentPath)
        subtitleLabel.textColor = theme.textSecondary.uiColor
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingMiddle
        subtitleLabel.accessibilityIdentifier = "files.createPath"
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(subtitleLabel)

        textField.placeholder = kind == .file ? L10n.Files.fileName : L10n.Files.folderName
        textField.textColor = theme.text.uiColor
        textField.backgroundColor = theme.raised.uiColor
        textField.layer.cornerRadius = ShinRadius.controlContinuous
        textField.layer.cornerCurve = .continuous
        textField.layer.borderColor = theme.cardBorder.uiColor.cgColor
        textField.layer.borderWidth = 0.5
        textField.autocorrectionType = .no
        textField.autocapitalizationType = .none
        textField.smartQuotesType = .no
        textField.smartDashesType = .no
        textField.spellCheckingType = .no
        textField.clearButtonMode = .never
        // One view per side: a view has one superview, so sharing it left the leading side without padding.
        func padding() -> UIView { UIView(frame: CGRect(x: 0, y: 0, width: ShinSpacing.md, height: 1)) }
        textField.leftView = padding()
        textField.leftViewMode = .always
        textField.rightView = padding()
        textField.rightViewMode = .always
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.accessibilityLabel = kind == .file ? L10n.Files.newFileName : L10n.Files.newFolderName
        textField.accessibilityIdentifier = "files.createField"
        view.addSubview(textField)

        errorLabel.textColor = theme.error.uiColor
        errorLabel.numberOfLines = 0
        errorLabel.lineBreakMode = .byWordWrapping
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        errorLabel.isHidden = true
        errorLabel.accessibilityIdentifier = "files.createError"
        view.addSubview(errorLabel)

        let guide = view.layoutMarginsGuide
        NSLayoutConstraint.activate([
            subtitleLabel.topAnchor.constraint(equalTo: guide.topAnchor, constant: ShinSpacing.xl),
            subtitleLabel.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: ShinSpacing.xl + ShinSpacing.xs),
            subtitleLabel.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -(ShinSpacing.xl + ShinSpacing.xs)),
            textField.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: ShinSpacing.md),
            textField.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: ShinSpacing.xl + ShinSpacing.xs),
            textField.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -(ShinSpacing.xl + ShinSpacing.xs)),
            textField.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            errorLabel.topAnchor.constraint(equalTo: textField.bottomAnchor, constant: ShinSpacing.sm),
            errorLabel.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: ShinSpacing.xl + ShinSpacing.xs),
            errorLabel.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -(ShinSpacing.xl + ShinSpacing.xs)),
        ])

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.applyTypography()
            self.view.setNeedsLayout()
        }
        applyTypography()

        let previous = model.onChange
        previousOnChange = previous
        model.onChange = { [weak self] in self?.applyModel(); previous?() }
        applyModel()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        textField.becomeFirstResponder()
    }

    private func applyTypography() {
        let category = traitCollection.preferredContentSizeCategory
        subtitleLabel.font = ShinTypography.font(for: .subheadline, category: category)
        textField.font = ShinTypography.font(for: .body, category: category)
        errorLabel.font = ShinTypography.font(for: .subheadline, category: category)
    }

    public static let formSheetSize = CGSize(width: 440, height: 300)
    public static let fitDetentIdentifier = UISheetPresentationController.Detent.Identifier("files.create.fit")
    private static let barHeight: CGFloat = 54

    public func fittingSheetHeight(width: CGFloat) -> CGFloat {
        loadViewIfNeeded()
        let contentWidth = max(120, (width > 0 ? width : Self.formSheetSize.width) - 2 * CGFloat(ShinSpacing.lg + ShinSpacing.xl + ShinSpacing.xs))
        let subtitleHeight = ceil(subtitleLabel.sizeThatFits(CGSize(width: contentWidth, height: .greatestFiniteMagnitude)).height)
        let fieldHeight = max(CGFloat(ShinHitSize.touch), ceil((textField.font ?? ShinTypography.font(for: .body)).lineHeight + 20))
        let errorHeight: CGFloat
        if !errorLabel.isHidden, !(errorLabel.text ?? "").isEmpty {
            errorHeight = CGFloat(ShinSpacing.sm) + ceil(errorLabel.sizeThatFits(CGSize(width: contentWidth, height: .greatestFiniteMagnitude)).height)
        } else {
            errorHeight = 0
        }
        return max(220, ceil(Self.barHeight + CGFloat(ShinSpacing.xl) + subtitleHeight + CGFloat(ShinSpacing.md) + fieldHeight + errorHeight + CGFloat(ShinSpacing.xl)))
    }

    public func makePresentation(compactWidth: Bool) -> UINavigationController {
        // UINavigationController adds its own navigation bar height (~54pt) on top of root.preferredContentSize.
        preferredContentSize = CGSize(width: Self.formSheetSize.width, height: Self.formSheetSize.height - Self.barHeight)
        let nav = UINavigationController(rootViewController: self)
        nav.modalPresentationStyle = .formSheet
        if compactWidth, let sheet = nav.sheetPresentationController {
            let fit = UISheetPresentationController.Detent.custom(
                identifier: Self.fitDetentIdentifier
            ) { [weak self, weak nav] context in
                guard let self else { return nil }
                let width = nav?.view.bounds.width ?? 0
                let height = self.fittingSheetHeight(width: width > 0 ? width : 393)
                return min(height, context.maximumDetentValue)
            }
            sheet.detents = [fit, .large()]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        }
        return nav
    }

    func applyModel() {
        let error = model.pendingCreationError
        errorLabel.text = error
        errorLabel.isHidden = error == nil
        navigationController?.sheetPresentationController?.invalidateDetents()
    }

    private func restorePreviousObserver() {
        guard !observerRestored else { return }
        observerRestored = true
        if let previousOnChange { model.onChange = previousOnChange }
        previousOnChange = nil
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        restorePreviousObserver()
    }

    @objc func cancelTapped() {
        model.cancelCreation()
        restorePreviousObserver()
        dismiss(animated: true)
    }

    @objc func createTapped() {
        let name = textField.text ?? ""
        Task { [weak self] in
            guard let self else { return }
            await self.model.confirmCreation(named: name)
            if self.model.pendingCreationKind == nil {
                self.restorePreviousObserver()
                self.dismiss(animated: true)
            } else {
                self.applyModel()
                self.textField.becomeFirstResponder()
            }
        }
    }
}

public enum FileBrowser {
    @MainActor
    public static func show(
        from: UIViewController,
        backend: any FileBrowserBackend,
        startPath: String = "~",
        theme: ShinTheme = .appDark
    ) {
        let model = FileBrowserModel(backend: backend, startPath: startPath)
        let root = FileBrowserViewController(model: model, theme: theme)
        let navigation = UINavigationController(rootViewController: root)
        navigation.modalPresentationStyle = .pageSheet
        navigation.preferredContentSize = CGSize(width: 540, height: 640)
        from.present(navigation, animated: true)
    }
}

extension FileBrowserViewController: ShinLanguageRefreshing {}
#endif
