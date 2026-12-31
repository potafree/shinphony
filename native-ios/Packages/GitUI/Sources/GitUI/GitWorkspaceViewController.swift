import ShinL10n
#if canImport(UIKit)
import Foundation
import ShinDesign
import ShinGit
import UIKit

/// UIKit Git workspace: compact repo + branch capsule header with a trailing `⋯`
/// remote menu, native Changes/History segmented control, `.insetGrouped` cards,
/// and an inline diff pane on regular widths (>= 700pt) or an overlay on narrow
/// widths. No SwiftUI, no storage.
@MainActor
public final class GitWorkspaceViewController: UIViewController {
    public let model: GitWorkspaceModel
    public let theme: ShinTheme
    /// Test/render seam for the glass fallback; nil uses the running environment.
    public var glassEnvironment: ShinGlassEnvironment?

    public private(set) var headerBar: UIVisualEffectView!
    public let repoCapsule = UIButton(type: .system)
    public let repoLabel = UILabel()
    public let branchCapsule: UIView = GitCapsuleView()
    public let branchLabel = UILabel()
    public let branchIconView = UIImageView()
    public let moreButton = UIButton(type: .system)
    public let modeControl = UISegmentedControl(items: [L10n.Git.changes, L10n.Git.history])

    public let tableView = UITableView(frame: .zero, style: .insetGrouped)
    public let statusLabel: UILabel = GitFooterLabel()
    public let emptyView = UIView()
    public let detailView = GitDetailView()
    public let detailNavBar = GitDetailNavBarView()
    public private(set) var isTwoColumnLayout = false

    lazy var stageButton = ShinTextAction(theme: theme, title: L10n.Git.stage)

    private let repoIconView = UIImageView()
    private let headerContainer = UIStackView()
    private let headerWrapper = UIView()
    private let headerInnerStack = UIStackView()
    private let chromeStack = UIStackView()
    private let modeScroll = UIScrollView()
    private var modeHeight: NSLayoutConstraint?
    private let emptyIcon = UIImageView()
    private let emptyTitle = UILabel()
    private let emptyMessage = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let tableFooter = UIView()
    private let footerStack = UIStackView()
    private let loadMoreContainer = UIView()
    private lazy var loadMoreButton = ShinTextAction(theme: theme, title: L10n.Git.loadMoreCommits, link: true)
    private let divider = UIView()
    private var contentStack: UIStackView?
    private var sidebarView: UIView?
    private var sidebarWidth: NSLayoutConstraint?
    private var lastCategory: UIContentSizeCategory?
    private var detailAccessoryAttached: UIView?
    private var detailHidesSingleHeader = false

    public init(model: GitWorkspaceModel, theme: ShinTheme) {
        self.model = model
        self.theme = theme
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.canvas.uiColor
        view.accessibilityIdentifier = "git.canvas"
        buildHeader()
        buildContent()
        model.onChange = { [weak self] in self?.render() }
        modeControl.addAction(UIAction { [weak self] _ in self?.modeChanged() }, for: .valueChanged)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshDynamicType()
            self.updateLayout()
        }
        refreshDynamicType()
        render()
    }

    public override func loadView() {
        let root = LayoutCallbackView()
        root.onLayout = { [weak self] in self?.updateLayout() }
        view = root
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateLayout()
        layoutTableFooter()
    }

    private var category: UIContentSizeCategory {
        traitCollection.preferredContentSizeCategory
    }

    /// Relabels the workspace for an in-app language switch (#906): the mode control, the capsule and remote menus,
    /// the rows, the detail chrome and the empty state. Paths, hashes, branch names, the raw diff and commit text
    /// come from the repository and are not touched.
    public func applyLanguage() {
        guard isViewLoaded else { return }
        modeControl.setTitle(L10n.Git.changes, forSegmentAt: 0)
        modeControl.setTitle(L10n.Git.history, forSegmentAt: 1)
        modeControl.accessibilityLabel = L10n.Git.gitMode
        moreButton.accessibilityLabel = L10n.Git.repositoryActions
        loadMoreButton.setTitleText(L10n.Git.loadMoreCommits)
        detailNavBar.applyLanguage()
        render()
        updateDetailChrome()
        view.setNeedsLayout()
    }

    private func buildHeader() {
        repoCapsule.accessibilityIdentifier = "git.repoCapsule"
        repoCapsule.showsMenuAsPrimaryAction = true
        repoCapsule.translatesAutoresizingMaskIntoConstraints = false
        repoCapsule.setContentHuggingPriority(.defaultLow, for: .horizontal)
        repoCapsule.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        repoIconView.image = UIImage(systemName: "folder")
        repoIconView.contentMode = .scaleAspectFit
        repoIconView.tintColor = theme.textSecondary.uiColor
        repoIconView.translatesAutoresizingMaskIntoConstraints = false
        repoLabel.font = ShinTypography.font(for: .headline, category: category)
        repoLabel.textColor = theme.text.uiColor
        repoLabel.numberOfLines = 1
        repoLabel.lineBreakMode = .byTruncatingMiddle
        repoLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        repoLabel.translatesAutoresizingMaskIntoConstraints = false
        let repoRow = UIStackView(arrangedSubviews: [repoIconView, repoLabel])
        repoRow.axis = .horizontal
        repoRow.alignment = .center
        repoRow.spacing = 6
        repoRow.isUserInteractionEnabled = false
        repoRow.translatesAutoresizingMaskIntoConstraints = false
        repoCapsule.addSubview(repoRow)

        branchCapsule.accessibilityIdentifier = "git.branchCapsule"
        branchCapsule.backgroundColor = theme.surfaceRaised.uiColor
        branchCapsule.translatesAutoresizingMaskIntoConstraints = false
        branchCapsule.setContentHuggingPriority(UILayoutPriority(999), for: .horizontal)
        branchCapsule.setContentCompressionResistancePriority(UILayoutPriority(999), for: .horizontal)
        branchIconView.image = UIImage(systemName: "arrow.triangle.branch")
        branchIconView.contentMode = .scaleAspectFit
        branchIconView.tintColor = theme.textSecondary.uiColor
        branchIconView.translatesAutoresizingMaskIntoConstraints = false
        branchLabel.font = ShinTypography.font(for: .monoMeta, category: category)
        branchLabel.textColor = theme.text.uiColor
        branchLabel.numberOfLines = 1
        branchLabel.lineBreakMode = .byTruncatingMiddle
        branchLabel.setContentHuggingPriority(UILayoutPriority(999), for: .horizontal)
        branchLabel.setContentCompressionResistancePriority(UILayoutPriority(999), for: .horizontal)
        branchLabel.translatesAutoresizingMaskIntoConstraints = false
        let branchRow = UIStackView(arrangedSubviews: [branchIconView, branchLabel])
        branchRow.axis = .horizontal
        branchRow.alignment = .center
        branchRow.spacing = 5
        branchRow.translatesAutoresizingMaskIntoConstraints = false
        branchCapsule.addSubview(branchRow)

        moreButton.accessibilityIdentifier = "git.moreMenu"
        moreButton.accessibilityLabel = L10n.Git.repositoryActions
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.tintColor = theme.text.uiColor
        moreButton.setImage(UIImage(systemName: "ellipsis"), for: .normal)
        moreButton.translatesAutoresizingMaskIntoConstraints = false
        moreButton.setContentHuggingPriority(.required, for: .horizontal)
        moreButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        headerBar = ShinGlass.makeGlassView(
            theme: theme, radius: ShinRadius.controlContinuous, environment: glassEnvironment)
        headerBar.accessibilityIdentifier = "git.header"
        headerBar.translatesAutoresizingMaskIntoConstraints = false

        headerInnerStack.axis = .horizontal
        headerInnerStack.alignment = .center
        headerInnerStack.spacing = ShinSpacing.sm
        let moreWrapper = UIView()
        moreWrapper.translatesAutoresizingMaskIntoConstraints = false
        moreWrapper.addSubview(moreButton)
        moreWrapper.setContentHuggingPriority(.required, for: .horizontal)
        let compactMoreWidth = moreWrapper.widthAnchor.constraint(equalTo: moreButton.widthAnchor)
        compactMoreWidth.priority = UILayoutPriority(999)
        headerInnerStack.addArrangedSubview(repoCapsule)
        headerInnerStack.addArrangedSubview(branchCapsule)
        headerInnerStack.addArrangedSubview(moreWrapper)
        headerInnerStack.translatesAutoresizingMaskIntoConstraints = false
        headerBar.contentView.addSubview(headerInnerStack)

        modeControl.accessibilityIdentifier = "git.mode"
        modeControl.accessibilityLabel = L10n.Git.gitMode
        modeControl.selectedSegmentIndex = model.mode == .changes ? 0 : 1
        modeControl.selectedSegmentTintColor = theme.surfaceRaised.uiColor
        modeControl.backgroundColor = theme.raised.uiColor
        modeControl.layer.cornerRadius = ShinRadius.controlContinuous
        modeControl.layer.cornerCurve = .continuous
        modeControl.layer.borderWidth = 0.5
        modeControl.layer.borderColor = theme.cardBorder.uiColor.cgColor
        modeControl.layer.masksToBounds = true
        modeControl.translatesAutoresizingMaskIntoConstraints = false

        modeControl.setContentCompressionResistancePriority(.required, for: .horizontal)
        modeControl.setContentHuggingPriority(.defaultLow, for: .horizontal)
        modeScroll.accessibilityIdentifier = "git.modeScroll"
        modeScroll.showsHorizontalScrollIndicator = false
        modeScroll.showsVerticalScrollIndicator = false
        modeScroll.alwaysBounceHorizontal = false
        modeScroll.alwaysBounceVertical = false
        modeScroll.translatesAutoresizingMaskIntoConstraints = false
        modeScroll.addSubview(modeControl)

        headerContainer.axis = .vertical
        headerContainer.alignment = .leading
        headerContainer.spacing = ShinSpacing.sm
        headerContainer.addArrangedSubview(headerBar)
        headerContainer.addArrangedSubview(modeScroll)
        headerContainer.translatesAutoresizingMaskIntoConstraints = false

        headerWrapper.translatesAutoresizingMaskIntoConstraints = false
        headerWrapper.addSubview(headerContainer)

        detailNavBar.isHidden = true
        detailNavBar.accessibilityIdentifier = "git.detailNavBar"
        detailNavBar.onClose = { [weak self] in self?.model.dismissDetail() }
        detailNavBar.onStage = { [weak self] in self?.toggleStage() }
        chromeStack.axis = .vertical
        chromeStack.alignment = .fill
        chromeStack.spacing = 0
        chromeStack.addArrangedSubview(detailNavBar)
        chromeStack.addArrangedSubview(headerWrapper)
        chromeStack.translatesAutoresizingMaskIntoConstraints = false

        let headerWidth = modeScroll.widthAnchor.constraint(equalTo: headerContainer.widthAnchor)
        headerWidth.priority = .defaultHigh
        let maxModeWidth = modeScroll.widthAnchor.constraint(lessThanOrEqualToConstant: 360)
        let modeFill = modeControl.widthAnchor.constraint(equalTo: modeScroll.frameLayoutGuide.widthAnchor)
        modeFill.priority = .defaultHigh
        let modeMinFill = modeControl.widthAnchor.constraint(greaterThanOrEqualTo: modeScroll.frameLayoutGuide.widthAnchor)
        let modeHeightConstraint = modeControl.heightAnchor.constraint(equalToConstant: ShinHitSize.touch)
        modeHeight = modeHeightConstraint

        NSLayoutConstraint.activate([
            headerContainer.topAnchor.constraint(equalTo: headerWrapper.topAnchor, constant: ShinSpacing.sm),
            headerContainer.leadingAnchor.constraint(equalTo: headerWrapper.leadingAnchor, constant: ShinSpacing.lg),
            headerContainer.trailingAnchor.constraint(equalTo: headerWrapper.trailingAnchor, constant: -ShinSpacing.lg),
            headerContainer.bottomAnchor.constraint(equalTo: headerWrapper.bottomAnchor),
            repoRow.leadingAnchor.constraint(equalTo: repoCapsule.leadingAnchor, constant: 8),
            repoRow.trailingAnchor.constraint(equalTo: repoCapsule.trailingAnchor, constant: -8),
            repoRow.topAnchor.constraint(equalTo: repoCapsule.topAnchor, constant: 4),
            repoRow.bottomAnchor.constraint(equalTo: repoCapsule.bottomAnchor, constant: -4),
            repoCapsule.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            repoIconView.widthAnchor.constraint(equalToConstant: 20),
            repoIconView.heightAnchor.constraint(equalToConstant: 20),
            branchRow.leadingAnchor.constraint(equalTo: branchCapsule.leadingAnchor, constant: 10),
            branchRow.trailingAnchor.constraint(equalTo: branchCapsule.trailingAnchor, constant: -10),
            branchRow.topAnchor.constraint(equalTo: branchCapsule.topAnchor, constant: 6),
            branchRow.bottomAnchor.constraint(equalTo: branchCapsule.bottomAnchor, constant: -6),
            branchCapsule.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
            branchIconView.widthAnchor.constraint(equalToConstant: 16),
            branchIconView.heightAnchor.constraint(equalToConstant: 16),
            moreButton.widthAnchor.constraint(equalToConstant: ShinHitSize.touch),
            moreButton.heightAnchor.constraint(equalToConstant: ShinHitSize.touch),
            moreButton.trailingAnchor.constraint(equalTo: moreWrapper.trailingAnchor),
            moreButton.leadingAnchor.constraint(greaterThanOrEqualTo: moreWrapper.leadingAnchor),
            moreButton.topAnchor.constraint(equalTo: moreWrapper.topAnchor),
            moreButton.bottomAnchor.constraint(equalTo: moreWrapper.bottomAnchor),
            moreWrapper.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            compactMoreWidth,
            headerInnerStack.leadingAnchor.constraint(equalTo: headerBar.contentView.leadingAnchor, constant: 8),
            headerInnerStack.trailingAnchor.constraint(equalTo: headerBar.contentView.trailingAnchor, constant: -6),
            headerInnerStack.topAnchor.constraint(equalTo: headerBar.contentView.topAnchor, constant: 6),
            headerInnerStack.bottomAnchor.constraint(equalTo: headerBar.contentView.bottomAnchor, constant: -6),
            headerBar.widthAnchor.constraint(equalTo: headerContainer.widthAnchor),
            modeControl.leadingAnchor.constraint(equalTo: modeScroll.contentLayoutGuide.leadingAnchor),
            modeControl.trailingAnchor.constraint(equalTo: modeScroll.contentLayoutGuide.trailingAnchor),
            modeControl.topAnchor.constraint(equalTo: modeScroll.contentLayoutGuide.topAnchor),
            modeControl.bottomAnchor.constraint(equalTo: modeScroll.contentLayoutGuide.bottomAnchor),
            modeScroll.heightAnchor.constraint(equalTo: modeControl.heightAnchor),
            modeScroll.contentLayoutGuide.heightAnchor.constraint(equalTo: modeScroll.frameLayoutGuide.heightAnchor),
            modeHeightConstraint,
            modeMinFill,
            modeFill,
            maxModeWidth,
            headerWidth,
        ])
    }

    private func buildContent() {
        tableView.dataSource = self
        tableView.delegate = self
        tableView.backgroundColor = theme.canvas.uiColor
        tableView.separatorStyle = .singleLine
        tableView.separatorColor = theme.hairline.uiColor
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 68
        tableView.sectionHeaderTopPadding = 0
        tableView.sectionFooterHeight = 0
        tableView.accessibilityIdentifier = "git.table"
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.register(GitChangeCell.self, forCellReuseIdentifier: GitChangeCell.reuseID)
        tableView.register(GitCommitCell.self, forCellReuseIdentifier: GitCommitCell.reuseID)
        tableView.register(GitChangesHeaderView.self, forHeaderFooterViewReuseIdentifier: GitChangesHeaderView.reuseID)
        tableView.estimatedSectionHeaderHeight = 44
        tableView.refreshControl = UIRefreshControl()
        tableView.refreshControl?.tintColor = theme.textSecondary.uiColor
        tableView.refreshControl?.accessibilityIdentifier = "git.refresh"
        tableView.refreshControl?.addTarget(self, action: #selector(refreshPulled), for: .valueChanged)

        emptyView.backgroundColor = .clear
        emptyView.accessibilityIdentifier = "git.empty"
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        emptyIcon.contentMode = .scaleAspectFit
        emptyIcon.tintColor = theme.textSecondary.uiColor
        emptyTitle.font = ShinTypography.font(for: .title2, category: category)
        emptyTitle.textColor = theme.text.uiColor
        emptyTitle.textAlignment = .center
        emptyTitle.numberOfLines = 0
        emptyMessage.font = ShinTypography.font(for: .subheadline, category: category)
        emptyMessage.textColor = theme.textSecondary.uiColor
        emptyMessage.textAlignment = .center
        emptyMessage.numberOfLines = 0
        let emptyStack = UIStackView(arrangedSubviews: [emptyIcon, emptyTitle, emptyMessage])
        emptyStack.axis = .vertical
        emptyStack.alignment = .center
        emptyStack.spacing = ShinSpacing.sm
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        emptyView.addSubview(emptyStack)
        NSLayoutConstraint.activate([
            emptyIcon.widthAnchor.constraint(equalToConstant: 36),
            emptyIcon.heightAnchor.constraint(equalToConstant: 36),
            emptyStack.centerXAnchor.constraint(equalTo: emptyView.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: emptyView.centerYAnchor),
            emptyStack.leadingAnchor.constraint(greaterThanOrEqualTo: emptyView.leadingAnchor, constant: ShinSpacing.lg),
            emptyStack.trailingAnchor.constraint(lessThanOrEqualTo: emptyView.trailingAnchor, constant: -ShinSpacing.lg),
        ])

        statusLabel.font = ShinTypography.font(for: .footnote, category: category)
        statusLabel.textColor = theme.textSecondary.uiColor
        statusLabel.numberOfLines = 1
        statusLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.textAlignment = .left
        statusLabel.accessibilityIdentifier = "git.status"
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        buildTableFooter()

        spinner.color = theme.textSecondary.uiColor
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false

        detailView.translatesAutoresizingMaskIntoConstraints = false
        detailView.accessibilityIdentifier = "git.detail"
        detailView.isHidden = true
        detailView.contentInsetTop = 0
        stageButton.translatesAutoresizingMaskIntoConstraints = false
        stageButton.accessibilityIdentifier = "git.stageAction"
        stageButton.addAction(UIAction { [weak self] _ in self?.toggleStage() }, for: .touchUpInside)
        applyPageBackground()
        divider.backgroundColor = theme.hairline.uiColor
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.widthAnchor.constraint(equalToConstant: 1).isActive = true

        let list = UIView()
        list.translatesAutoresizingMaskIntoConstraints = false
        [tableView, emptyView, spinner].forEach(list.addSubview)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: list.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: list.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: list.bottomAnchor),
            emptyView.topAnchor.constraint(equalTo: tableView.topAnchor),
            emptyView.bottomAnchor.constraint(equalTo: tableView.bottomAnchor),
            emptyView.leadingAnchor.constraint(equalTo: tableView.leadingAnchor),
            emptyView.trailingAnchor.constraint(equalTo: tableView.trailingAnchor),
            spinner.centerXAnchor.constraint(equalTo: list.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: list.centerYAnchor),
        ])
        sidebarView = list

        let stack = UIStackView(arrangedSubviews: [list, divider, detailView])
        stack.axis = .horizontal
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(chromeStack)
        view.addSubview(stack)
        contentStack = stack
        NSLayoutConstraint.activate([
            chromeStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            chromeStack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            chromeStack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: chromeStack.bottomAnchor, constant: ShinSpacing.xs),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
        let width = list.widthAnchor.constraint(equalToConstant: max(view.bounds.width, 1))
        width.priority = .required
        width.isActive = true
        sidebarWidth = width
        list.setContentHuggingPriority(.required, for: .horizontal)
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateLayout()
    }

    /// The width left for the column once the safe area is taken out. On iPad split view the 320pt sidebar
    /// overlays the detail column's leading safe area, so `view.bounds.width` would size the list under it (#870).
    private var usableContentWidth: CGFloat {
        let guideWidth = view.safeAreaLayoutGuide.layoutFrame.width
        return guideWidth > 0 ? guideWidth : max(view.bounds.width, 1)
    }

    private func updateLayout() {
        guard isViewLoaded, contentStack != nil else { return }
        let category = self.category
        let usableWidth = usableContentWidth
        let wide = usableWidth >= 700
        isTwoColumnLayout = wide
        let sidebarTarget: CGFloat
        if wide {
            let fraction: CGFloat = category.isAccessibilityCategory ? 0.46 : 0.34
            sidebarTarget = max(300, min(420, usableWidth * fraction))
        } else {
            sidebarTarget = max(usableWidth, 1)
        }
        if sidebarWidth?.constant != sidebarTarget {
            sidebarWidth?.constant = sidebarTarget
        }
        applyContentLayout()
        applyRearrangementForCategory(category)
        if let lastCategory, lastCategory != category {
            refreshDynamicType()
        }
        updateDetailChrome()
        layoutTableFooter()
    }

    private func applyRearrangementForCategory(_ category: UIContentSizeCategory) {
        let ax = category.isAccessibilityCategory
        if headerInnerStack.axis != (ax ? .vertical : .horizontal) {
            headerInnerStack.axis = ax ? .vertical : .horizontal
            headerInnerStack.alignment = ax ? .fill : .center
        }
        repoLabel.numberOfLines = ax ? 0 : 1
        repoLabel.lineBreakMode = ax ? .byWordWrapping : .byTruncatingMiddle
        branchLabel.numberOfLines = ax ? 0 : 1
        branchLabel.lineBreakMode = ax ? .byWordWrapping : .byTruncatingMiddle
    }

    private func refreshDynamicType() {
        let category = self.category
        let ax = category.isAccessibilityCategory
        lastCategory = category
        repoLabel.font = ShinTypography.font(for: .headline, category: category)
        branchLabel.font = ShinTypography.font(for: .monoMeta, category: category)
        let iconSize = ax ? 28.0 : 20.0
        let branchIconSize = ax ? 22.0 : 16.0
        repoIconView.image = UIImage(
            systemName: "folder",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: iconSize * 0.7, weight: .regular))
        branchIconView.image = UIImage(
            systemName: "arrow.triangle.branch",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: branchIconSize * 0.85, weight: .regular))
        moreButton.setImage(
            UIImage(systemName: "ellipsis",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: ax ? 26 : 18, weight: .medium)),
            for: .normal)
        let segmentFont = ShinTypography.font(for: .subheadline, category: category)
        modeControl.setTitleTextAttributes(
            [.font: segmentFont, .foregroundColor: theme.textSecondary.uiColor], for: .normal)
        modeControl.setTitleTextAttributes(
            [.font: segmentFont, .foregroundColor: theme.text.uiColor], for: .selected)
        modeHeight?.constant = max(CGFloat(ShinHitSize.touch), ceil(segmentFont.lineHeight + 14))
        modeControl.apportionsSegmentWidthsByContent = ax
        modeScroll.showsHorizontalScrollIndicator = ax
        modeScroll.alwaysBounceHorizontal = ax
        emptyTitle.font = ShinTypography.font(for: .title2, category: category)
        emptyMessage.font = ShinTypography.font(for: .subheadline, category: category)
        statusLabel.font = ShinTypography.font(for: .footnote, category: category)
        configureNavBarAppearance()
        applyRearrangementForCategory(category)
        layoutTableFooter()
        tableView.reloadData()
    }

    private func applyContentLayout() {
        guard let contentStack else { return }
        let showDetailNav = !isTwoColumnLayout && model.detailRequested
        detailNavBar.isHidden = !showDetailNav
        headerWrapper.isHidden = showDetailNav
        divider.isHidden = !isTwoColumnLayout
        if isTwoColumnLayout {
            contentStack.axis = .horizontal
            sidebarView?.isHidden = false
            detailView.isHidden = false
        } else {
            contentStack.axis = .vertical
            sidebarView?.isHidden = model.detailRequested
            detailView.isHidden = !model.detailRequested
        }
        detailView.contentInsetTop = 0
    }

    private func applyPageBackground() {
        let background = theme.gitGroupedPage.uiColor
        view.backgroundColor = background
        tableView.backgroundColor = background
        detailView.backgroundColor = background
        tableFooter.backgroundColor = background
    }

    private func buildTableFooter() {
        loadMoreButton.accessibilityIdentifier = "git.loadMore"
        loadMoreButton.translatesAutoresizingMaskIntoConstraints = false
        loadMoreButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Task { await self.model.loadMoreHistory() }
        }, for: .touchUpInside)
        let statusContainer = UIView()
        statusContainer.translatesAutoresizingMaskIntoConstraints = false
        statusContainer.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(equalTo: statusContainer.leadingAnchor, constant: ShinSpacing.lg),
            statusLabel.trailingAnchor.constraint(equalTo: statusContainer.trailingAnchor, constant: -ShinSpacing.lg),
            statusLabel.topAnchor.constraint(equalTo: statusContainer.topAnchor, constant: ShinSpacing.sm),
            statusLabel.bottomAnchor.constraint(equalTo: statusContainer.bottomAnchor, constant: -ShinSpacing.sm),
        ])
        loadMoreContainer.translatesAutoresizingMaskIntoConstraints = false
        loadMoreContainer.addSubview(loadMoreButton)
        NSLayoutConstraint.activate([
            loadMoreButton.centerXAnchor.constraint(equalTo: loadMoreContainer.centerXAnchor),
            loadMoreButton.topAnchor.constraint(equalTo: loadMoreContainer.topAnchor, constant: ShinSpacing.xs),
            loadMoreButton.bottomAnchor.constraint(equalTo: loadMoreContainer.bottomAnchor, constant: -ShinSpacing.xs),
            loadMoreButton.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
        footerStack.axis = .vertical
        footerStack.alignment = .fill
        footerStack.spacing = 0
        footerStack.translatesAutoresizingMaskIntoConstraints = false
        footerStack.addArrangedSubview(statusContainer)
        footerStack.addArrangedSubview(loadMoreContainer)
        tableFooter.translatesAutoresizingMaskIntoConstraints = true
        tableFooter.addSubview(footerStack)
        NSLayoutConstraint.activate([
            footerStack.topAnchor.constraint(equalTo: tableFooter.topAnchor),
            footerStack.leadingAnchor.constraint(equalTo: tableFooter.leadingAnchor),
            footerStack.trailingAnchor.constraint(equalTo: tableFooter.trailingAnchor),
            footerStack.bottomAnchor.constraint(equalTo: tableFooter.bottomAnchor),
        ])
        tableView.tableFooterView = tableFooter
    }

    private func layoutTableFooter() {
        let width = tableView.bounds.width
        guard width > 0 else { return }
        let lineHeight = ceil(ShinTypography.font(for: .footnote, category: category).lineHeight)
        let extra: CGFloat = loadMoreContainer.isHidden ? 0 : 52
        let height = lineHeight + CGFloat(ShinSpacing.sm) * 2 + extra
        let frame = CGRect(x: 0, y: 0, width: width, height: max(44, height))
        if tableFooter.frame != frame {
            tableFooter.frame = frame
            tableView.tableFooterView = tableFooter
        }
    }

    private func setStatusText(_ text: String) {
        (statusLabel as? GitFooterLabel)?.fullText = text
        statusLabel.text = text
        statusLabel.setNeedsLayout()
    }

    private func toggleStage() {
        Task {
            if model.selectedChangeIsStaged {
                await model.unstageSelected()
            } else {
                await model.stageSelected()
            }
        }
    }

    private func configureNavBarAppearance() {
        detailNavBar.apply(theme: theme, category: category)
    }

    private func detailTitle() -> String {
        if let change = model.selectedChange {
            let trimmed = change.path.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
            let name = trimmed.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init)
            if let name, !name.isEmpty { return name }
            return change.path
        }
        if let commit = model.selectedCommit { return commit.shortHash }
        return model.mode == .changes ? L10n.Git.changes : L10n.Git.history
    }

    private func updateDetailChrome() {
        guard isViewLoaded else { return }
        let canStage = model.mode == .changes && model.selectedChange != nil
        let stageTitle = model.selectedChangeIsStaged ? L10n.Git.unstage : L10n.Git.stage
        stageButton.setTitle(stageTitle, for: .normal)
        stageButton.configuration?.title = stageTitle
        stageButton.accessibilityLabel = stageTitle
        configureNavBarAppearance()
        detailNavBar.setTitle(detailTitle())
        detailNavBar.setStage(title: stageTitle, visible: canStage)

        let accessory: UIView? = (isTwoColumnLayout && canStage) ? stageButton : nil
        stageButton.isHidden = accessory == nil
        let hideHeader = !isTwoColumnLayout && model.mode == .changes && model.plainDetailText.isEmpty
        let headerChanged = detailHidesSingleHeader != hideHeader
        detailHidesSingleHeader = hideHeader
        if detailView.stageAccessory !== accessory || detailAccessoryAttached !== accessory || headerChanged {
            detailView.stageAccessory = accessory
            detailView.hidesSingleFileHeader = hideHeader
            detailAccessoryAttached = accessory
            detailView.render(model: model, theme: theme, category: category)
        }
    }

    @objc private func modeChanged() {
        let mode: GitWorkspaceMode = modeControl.selectedSegmentIndex == 1 ? .history : .changes
        model.setMode(mode)
    }

    @objc private func refreshPulled() {
        Task {
            await model.loadWorkspace()
            tableView.refreshControl?.endRefreshing()
        }
    }

    private func rebuildMenus() {
        var repoActions: [UIMenuElement] = []
        for option in model.pathOptions {
            repoActions.append(UIAction(
                title: option.label,
                subtitle: option.path,
                image: UIImage(systemName: "folder")
            ) { [weak self] _ in
                guard let self else { return }
                Task { await self.model.applyRootOption(option) }
            })
        }
        repoActions.append(UIAction(
            title: L10n.Git.parentFolder,
            image: UIImage(systemName: "arrow.up")
        ) { [weak self] _ in
            guard let self else { return }
            Task { await self.model.loadRoot(self.model.parentRoot) }
        })
        repoCapsule.menu = UIMenu(title: L10n.Git.repository, children: repoActions)

        let remoteActions: [UIMenuElement] = [
            UIAction(title: L10n.Common.refresh, image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
                guard let self else { return }
                Task { await self.model.loadWorkspace() }
            },
            UIAction(title: L10n.Git.fetch, image: UIImage(systemName: "arrow.down.to.line")) { [weak self] _ in
                guard let self else { return }
                Task { await self.model.performRemote(.fetch) }
            },
            UIAction(title: L10n.Git.pull, image: UIImage(systemName: "arrow.down")) { [weak self] _ in
                guard let self else { return }
                Task { await self.model.performRemote(.pull) }
            },
            UIAction(title: L10n.Git.push, image: UIImage(systemName: "arrow.up")) { [weak self] _ in
                guard let self else { return }
                Task { await self.model.performRemote(.push) }
            },
        ]
        moreButton.menu = UIMenu(title: L10n.Git.repositoryActions, children: remoteActions)
    }

    private func render() {
        repoLabel.text = model.repoName
        branchLabel.text = model.branchDisplayName
        repoCapsule.accessibilityLabel = L10n.Git.repositoryNamed(model.repoName)
        branchCapsule.accessibilityLabel = L10n.Git.branchNamed(model.branchDisplayName)
        repoCapsule.isEnabled = !model.workspaceLoading
        moreButton.isEnabled = !model.workspaceLoading && model.remoteBusy == nil
        rebuildMenus()
        let desiredSegment = model.mode == .changes ? 0 : 1
        if modeControl.selectedSegmentIndex != desiredSegment {
            modeControl.selectedSegmentIndex = desiredSegment
        }
        tableView.reloadData()
        restoreTableSelection()
        setStatusText(model.statusLineText)
        let changesEmpty = model.mode == .changes && model.changes.isEmpty
        let historyEmpty = model.mode == .history && model.history.isEmpty
        emptyView.isHidden = !(changesEmpty || historyEmpty)
        emptyTitle.text = model.emptyTitle
        emptyMessage.text = model.modeStatus
        emptyIcon.image = UIImage(systemName: model.mode == .changes ? "checkmark.circle" : "clock")
        tableView.isHidden = changesEmpty || historyEmpty
        let hasMore = model.mode == .history && model.historyHasMore
        loadMoreContainer.isHidden = !hasMore
        layoutTableFooter()
        if model.loading || model.historyLoading || model.workspaceLoading || model.remoteBusy != nil {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
        tableView.refreshControl?.isEnabled = !model.workspaceLoading
        let accessory: UIView? = (isTwoColumnLayout && model.mode == .changes && model.selectedChange != nil)
            ? stageButton : nil
        let hideHeader = !isTwoColumnLayout && model.mode == .changes && model.plainDetailText.isEmpty
        detailView.stageAccessory = accessory
        detailView.hidesSingleFileHeader = hideHeader
        detailAccessoryAttached = accessory
        detailHidesSingleHeader = hideHeader
        detailView.render(model: model, theme: theme, category: category)
        detailView.backgroundColor = theme.gitGroupedPage.uiColor
        applyContentLayout()
        updateDetailChrome()
        updateLayout()
    }

    private func restoreTableSelection() {
        guard tableRowCount() > 0 else {
            tableView.indexPathsForSelectedRows?.forEach { tableView.deselectRow(at: $0, animated: false) }
            return
        }
        let path: IndexPath
        if model.mode == .changes {
            guard let selected = model.selectedChange, let found = indexPath(ofChange: selected.path) else { return }
            path = found
        } else {
            guard let selected = model.selectedCommit,
                  let index = model.history.firstIndex(where: { $0.hash == selected.hash }) else { return }
            path = IndexPath(row: index, section: 0)
        }
        if !(tableView.indexPathsForSelectedRows ?? []).contains(path) {
            tableView.selectRow(at: path, animated: false, scrollPosition: .none)
        }
    }

    public func tableRowCount() -> Int {
        model.mode == .changes ? model.changes.count : model.history.count
    }

    // MARK: - Staged / Changes groups (F4b, B11)

    struct ChangeGroup {
        let title: String
        let actionTitle: String
        let actionID: String
        let staged: Bool
        let changes: [GitFileChange]
    }

    /// The non-empty groups of the Changes list, staged first (the order `git status` prints them in).
    var changeGroups: [ChangeGroup] {
        guard model.mode == .changes else { return [] }
        var groups: [ChangeGroup] = []
        let staged = model.stagedChanges
        if !staged.isEmpty {
            groups.append(ChangeGroup(
                title: L10n.Git.staged, actionTitle: L10n.Git.unstageAll, actionID: "git.unstageAll", staged: true, changes: staged))
        }
        let unstaged = model.unstagedChanges
        if !unstaged.isEmpty {
            groups.append(ChangeGroup(
                title: L10n.Git.changes, actionTitle: L10n.Git.stageAll, actionID: "git.stageAll", staged: false, changes: unstaged))
        }
        return groups
    }

    private func change(at indexPath: IndexPath) -> GitFileChange? {
        let groups = changeGroups
        guard indexPath.section < groups.count, indexPath.row < groups[indexPath.section].changes.count else { return nil }
        return groups[indexPath.section].changes[indexPath.row]
    }

    private func indexPath(ofChange path: String) -> IndexPath? {
        for (section, group) in changeGroups.enumerated() {
            if let row = group.changes.firstIndex(where: { $0.path == path }) { return IndexPath(row: row, section: section) }
        }
        return nil
    }
}

extension GitWorkspaceViewController: UITableViewDataSource, UITableViewDelegate {
    public func numberOfSections(in tableView: UITableView) -> Int {
        model.mode == .changes ? max(1, changeGroups.count) : 1
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if model.mode == .changes {
            let groups = changeGroups
            return section < groups.count ? groups[section].changes.count : 0
        }
        return section == 0 ? model.history.count : 0
    }

    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let groups = changeGroups
        guard section < groups.count else { return nil }
        let group = groups[section]
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: GitChangesHeaderView.reuseID)
            as? GitChangesHeaderView ?? GitChangesHeaderView(reuseIdentifier: GitChangesHeaderView.reuseID)
        header.configure(
            title: group.title, actionTitle: group.actionTitle, actionID: group.actionID, theme: theme, category: category
        ) { [weak self] in
            guard let self else { return }
            Task {
                if group.staged {
                    await self.model.unstageAll()
                } else {
                    await self.model.stageAll()
                }
            }
        }
        return header
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if model.mode == .changes {
            let cell = tableView.dequeueReusableCell(withIdentifier: GitChangeCell.reuseID, for: indexPath) as! GitChangeCell
            guard let change = change(at: indexPath) else { return cell }
            let selected = model.selectedChange?.path == change.path
            cell.configure(change: change, selected: selected, theme: theme, category: category)
            cell.accessibilityIdentifier = "git.change.\(change.path)"
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: GitCommitCell.reuseID, for: indexPath) as! GitCommitCell
        let commit = model.history[indexPath.row]
        let selected = model.selectedCommit?.hash == commit.hash
        cell.configure(commit: commit, selected: selected, theme: theme, category: category) { [weak self] in
            guard let self else { return }
            UIPasteboard.general.string = commit.hash
            self.setStatusText(self.model.copyCommitHash(commit))
        }
        cell.accessibilityIdentifier = "git.commit.\(commit.shortHash)"
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if model.mode == .changes {
            guard let change = change(at: indexPath) else { return }
            Task { await model.selectChange(change, presentDetail: !isTwoColumnLayout) }
        } else {
            guard indexPath.row < model.history.count else { return }
            Task { await model.selectCommit(model.history[indexPath.row], presentDetail: !isTwoColumnLayout) }
        }
    }

    public func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard model.mode == .changes, let change = change(at: indexPath) else { return nil }
        let action = UIContextualAction(
            style: .normal,
            title: change.isStaged ? L10n.Git.unstage : L10n.Git.stage
        ) { [weak self] _, _, done in
            guard let self else { done(false); return }
            Task {
                if change.isStaged {
                    await self.model.unstage(change)
                } else {
                    await self.model.stage(change)
                }
                done(true)
            }
        }
        // Not the accent: it is white in Dark, under a white title (F4b, B11).
        action.backgroundColor = theme.swipeNeutral.uiColor
        return UISwipeActionsConfiguration(actions: [action])
    }

    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard model.mode == .history, model.historyHasMore, !model.historyLoading else { return }
        let remaining = scrollView.contentSize.height - scrollView.contentOffset.y - scrollView.bounds.height
        if remaining < 120 {
            Task { await model.loadMoreHistory() }
        }
    }
}

/// Header of one group in the Changes list: the group name and its "all" action (Stage All / Unstage All).
/// At accessibility sizes the action moves under the name.
final class GitChangesHeaderView: UITableViewHeaderFooterView {
    static let reuseID = "git.changesHeader"
    let titleLabel = UILabel()
    private(set) var actionButton = ShinTextAction(theme: .appDark, title: "")
    private let row = UIStackView()
    private var buttonTheme: ShinTheme?

    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        contentView.backgroundColor = .clear
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.accessibilityTraits.insert(.header)
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row.translatesAutoresizingMaskIntoConstraints = false
        row.spacing = ShinSpacing.sm
        row.addArrangedSubview(titleLabel)
        contentView.addSubview(row)
        let margins = contentView.layoutMarginsGuide
        let bottom = row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        bottom.priority = .required - 1
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -ShinSpacing.xs),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: ShinSpacing.xs),
            bottom,
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(
        title: String, actionTitle: String, actionID: String, theme: ShinTheme, category: UIContentSizeCategory,
        onAction: @escaping () -> Void
    ) {
        titleLabel.text = title
        titleLabel.textColor = theme.textSecondary.uiColor
        titleLabel.font = ShinTypography.font(for: .footnote, category: category)
        if buttonTheme != theme || actionButton.configuration?.title != actionTitle {
            actionButton.removeFromSuperview()
            actionButton = ShinTextAction(theme: theme, title: actionTitle, link: true) // D3: text colour at 600
            actionButton.setContentHuggingPriority(.required, for: .horizontal)
            actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
            row.addArrangedSubview(actionButton)
            buttonTheme = theme
        }
        actionButton.onTap = onAction
        actionButton.accessibilityIdentifier = actionID
        actionButton.accessibilityLabel = actionTitle
        let ax = category.isAccessibilityCategory
        row.axis = ax ? .vertical : .horizontal
        row.alignment = ax ? .leading : .center
        // Under the name, the action starts at the name's edge.
        actionButton.configuration?.contentInsets.leading = ax ? 0 : 16
    }
}

/// Continuous rounded capsule for the branch chip; radius is clamped to half height.
private final class GitCapsuleView: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerCurve = .continuous
        layer.cornerRadius = min(CGFloat(ShinRadius.pill), bounds.height / 2)
    }
}

extension ShinTheme {
    /// D3 "Grouped pages": App Light grouped screens use the `surfaceRaised`
    /// page background with white cards; Dark keeps the canvas background.
    var gitGroupedPage: ShinColor {
        isAppAppearance && !isDark ? surfaceRaised : canvas
    }
}

/// One-line footer that shortens in the middle when the row is narrower than
/// the full status text (Dynamic Type AX keeps the footer to one line).
final class GitFooterLabel: UILabel {
    var fullText = ""

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, let font, !fullText.isEmpty else { return }
        let shown = ShinMiddleEllipsis.shown(fullText) { candidate in
            (candidate as NSString).size(withAttributes: [.font: font]).width <= bounds.width
        }
        if text != shown { text = shown }
    }
}

/// Small grouped ref capsule (e.g. `main` from `HEAD -> main`); pill radius clamped to half height.
final class GitRefCapsuleView: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerCurve = .continuous
        layer.cornerRadius = min(CGFloat(ShinRadius.pill), bounds.height / 2)
    }
}

/// One continuous `.insetGrouped` section: UIKit rounds the first/last cells
/// around the whole group and draws standard selection, with no per-row pill.
@MainActor
func configureGroupedCellBackground(_ cell: UITableViewCell, theme: ShinTheme) {
    cell.backgroundColor = .clear
    cell.contentView.backgroundColor = .clear
    cell.backgroundView = nil
    cell.selectedBackgroundView = nil
    cell.selectionStyle = .default
    let normal = theme.raised.uiColor
    let selected = theme.text.withAlpha(0.08).composited(over: theme.raised).uiColor
    func background(fill: UIColor) -> UIBackgroundConfiguration {
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = fill
        background.strokeWidth = 0
        background.strokeColor = nil
        return background
    }
    cell.configurationUpdateHandler = { target, state in
        let fill = (state.isSelected || state.isHighlighted) ? selected : normal
        target.backgroundConfiguration = background(fill: fill)
    }
    cell.backgroundConfiguration = background(fill: normal)
}

final class GitPathLabel: UILabel {
    var fullPath = ""
    var truncatesInMiddle = true

    override func layoutSubviews() {
        super.layoutSubviews()
        guard truncatesInMiddle, !fullPath.isEmpty, bounds.width > 0, let font else { return }
        let shown = ShinMiddleEllipsis.shown(fullPath) { candidate in
            (candidate as NSString).size(withAttributes: [.font: font]).width <= bounds.width
        }
        if text != shown { text = shown }
    }
}

final class GitChangeCell: UITableViewCell {
    static let reuseID = "git.change"
    let badgeBackground = UIView()
    let badgeLabel = UILabel()
    let pathLabel = GitPathLabel()
    let originalLabel = UILabel()
    let summaryLabel = UILabel()
    private let labels = UIStackView()
    private let row = UIStackView()
    private var badgeWidth: NSLayoutConstraint!
    private var badgeHeight: NSLayoutConstraint!
    private var isAX = false

    override func systemLayoutSizeFitting(
        _ targetSize: CGSize,
        withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
        verticalFittingPriority: UILayoutPriority
    ) -> CGSize {
        if targetSize.width > 0 {
            let badge = badgeWidth.constant
            let summaryWidth = isAX ? 0 : ceil(summaryLabel.intrinsicContentSize.width)
            let available = max(60, targetSize.width - 24 - badge - 16 - summaryWidth - 8)
            pathLabel.preferredMaxLayoutWidth = available
            originalLabel.preferredMaxLayoutWidth = available
            if isAX { summaryLabel.preferredMaxLayoutWidth = available }
        }
        return super.systemLayoutSizeFitting(
            targetSize, withHorizontalFittingPriority: horizontalFittingPriority,
            verticalFittingPriority: verticalFittingPriority)
    }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .default
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        backgroundView = nil
        selectedBackgroundView = nil

        badgeBackground.translatesAutoresizingMaskIntoConstraints = false
        badgeBackground.layer.cornerCurve = .continuous
        badgeBackground.layer.cornerRadius = ShinRadius.control
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.textAlignment = .center
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        badgeBackground.addSubview(badgeLabel)

        pathLabel.numberOfLines = 1
        pathLabel.lineBreakMode = .byClipping
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        originalLabel.numberOfLines = 0
        originalLabel.lineBreakMode = .byWordWrapping
        originalLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        labels.axis = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        labels.addArrangedSubview(pathLabel)
        labels.addArrangedSubview(originalLabel)

        summaryLabel.numberOfLines = 0
        summaryLabel.setContentHuggingPriority(.required, for: .horizontal)
        summaryLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        summaryLabel.textAlignment = .right

        row.axis = .horizontal
        row.alignment = .center
        row.spacing = ShinSpacing.sm
        row.addArrangedSubview(badgeBackground)
        row.addArrangedSubview(labels)
        row.addArrangedSubview(summaryLabel)
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)

        badgeWidth = badgeBackground.widthAnchor.constraint(equalToConstant: 28)
        badgeHeight = badgeBackground.heightAnchor.constraint(equalToConstant: 28)
        NSLayoutConstraint.activate([
            badgeWidth, badgeHeight,
            badgeLabel.centerXAnchor.constraint(equalTo: badgeBackground.centerXAnchor),
            badgeLabel.centerYAnchor.constraint(equalTo: badgeBackground.centerYAnchor),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: ShinSpacing.md),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -ShinSpacing.md),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: ShinSpacing.md),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -ShinSpacing.md),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(change: GitFileChange, selected _: Bool, theme: ShinTheme, category: UIContentSizeCategory) {
        isAX = category.isAccessibilityCategory
        let badge = GitStatusBadge(status: change.status)
        let badgeColor = GitWorkspaceViewController.color(for: badge.tone, theme: theme)
        let captionFont = UIFont.systemFont(
            ofSize: ShinTypography.font(for: .caption, category: category).pointSize, weight: .semibold)
        badgeLabel.font = captionFont
        badgeLabel.text = badge.letter
        badgeLabel.textColor = badgeColor.uiColor
        badgeLabel.accessibilityIdentifier = "git.change.badge"
        badgeBackground.backgroundColor = badgeColor.withAlpha(0.14).uiColor
        badgeBackground.layer.borderWidth = 0
        let side = ceil(max(28, captionFont.lineHeight + 12, captionFont.pointSize + 14))
        badgeWidth.constant = side
        badgeHeight.constant = side
        badgeBackground.layer.cornerRadius = min(CGFloat(ShinRadius.control), side / 2)

        pathLabel.font = ShinTypography.font(for: .monoMeta, category: category)
        pathLabel.textColor = theme.text.uiColor
        pathLabel.numberOfLines = isAX ? 0 : 1
        pathLabel.lineBreakMode = isAX ? .byWordWrapping : .byClipping
        pathLabel.fullPath = change.path
        pathLabel.truncatesInMiddle = !isAX
        pathLabel.text = change.path
        pathLabel.setNeedsLayout()
        pathLabel.accessibilityIdentifier = "git.change.path"

        originalLabel.font = ShinTypography.font(for: .footnote, category: category)
        originalLabel.textColor = theme.textSecondary.uiColor
        originalLabel.text = change.originalPath.map { L10n.Git.fromPath($0) }
        originalLabel.isHidden = change.originalPath == nil

        let mono = ShinTypography.font(for: .monoMeta, category: category)
        summaryLabel.font = mono
        let additions = change.additions
        let deletions = change.deletions
        let hasCounts = additions > 0 || deletions > 0
        if hasCounts {
            let summary = NSMutableAttributedString(
                string: "+\(additions)",
                attributes: [.font: mono, .foregroundColor: theme.success.uiColor])
            summary.append(NSAttributedString(
                string: " ",
                attributes: [.font: mono, .foregroundColor: theme.textSecondary.uiColor]))
            summary.append(NSAttributedString(
                string: "−\(deletions)",
                attributes: [.font: mono, .foregroundColor: theme.danger.uiColor]))
            summaryLabel.attributedText = summary
            summaryLabel.isHidden = false
        } else {
            summaryLabel.attributedText = nil
            summaryLabel.text = ""
            summaryLabel.isHidden = true
        }
        summaryLabel.accessibilityIdentifier = "git.change.summary"

        if isAX {
            if summaryLabel.superview === row {
                row.removeArrangedSubview(summaryLabel)
                summaryLabel.removeFromSuperview()
            }
            if summaryLabel.superview == nil { labels.addArrangedSubview(summaryLabel) }
            row.alignment = .top
        } else {
            if summaryLabel.superview === labels {
                labels.removeArrangedSubview(summaryLabel)
                summaryLabel.removeFromSuperview()
            }
            if summaryLabel.superview == nil { row.addArrangedSubview(summaryLabel) }
            row.alignment = .center
        }
        configureGroupedCellBackground(self, theme: theme)
        contentView.setNeedsLayout()
        accessibilityLabel = hasCounts
            ? "\(badge.letter) \(change.path), +\(additions) −\(deletions)"
            : "\(badge.letter) \(change.path)"
    }
}

final class GitCommitCell: UITableViewCell {
    static let reuseID = "git.commit"
    let subjectLabel = UILabel()
    let shaLabel = UILabel()
    let metaLabel = UILabel()
    let refsStack = UIStackView()
    private let labels = UIStackView()
    private let metaRow = UIStackView()
    private let copyButton = UIButton(type: .system)
    private var onCopy: (() -> Void)?
    private var leadingConstraint: NSLayoutConstraint!
    private var trailingSpacingConstraint: NSLayoutConstraint!
    private var copyTrailingConstraint: NSLayoutConstraint!
    private var copyWidthConstraint: NSLayoutConstraint!
    private var copyHeightConstraint: NSLayoutConstraint!

    override func systemLayoutSizeFitting(
        _ targetSize: CGSize,
        withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
        verticalFittingPriority: UILayoutPriority
    ) -> CGSize {
        if targetSize.width > 0 {
            let margin = leadingConstraint?.constant ?? CGFloat(ShinSpacing.md)
            let trailing = copyTrailingConstraint?.constant ?? -CGFloat(ShinSpacing.xs)
            let spacing = trailingSpacingConstraint?.constant ?? -CGFloat(ShinSpacing.sm)
            let available = max(CGFloat(60), targetSize.width - margin - abs(trailing) - CGFloat(ShinHitSize.touch) - abs(spacing))
            for label in [subjectLabel, shaLabel, metaLabel] {
                label.preferredMaxLayoutWidth = available
            }
        }
        return super.systemLayoutSizeFitting(
            targetSize, withHorizontalFittingPriority: horizontalFittingPriority,
            verticalFittingPriority: verticalFittingPriority)
    }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .default
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        backgroundView = nil
        selectedBackgroundView = nil

        refsStack.axis = .horizontal
        refsStack.alignment = .leading
        refsStack.spacing = 6
        refsStack.setContentCompressionResistancePriority(.required, for: .vertical)

        subjectLabel.numberOfLines = 0
        subjectLabel.lineBreakMode = .byWordWrapping
        subjectLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        shaLabel.numberOfLines = 1
        shaLabel.setContentHuggingPriority(.required, for: .horizontal)
        shaLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        metaLabel.numberOfLines = 0
        metaLabel.lineBreakMode = .byWordWrapping
        metaLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        metaRow.axis = .horizontal
        metaRow.alignment = .firstBaseline
        metaRow.spacing = 6
        metaRow.addArrangedSubview(shaLabel)
        metaRow.addArrangedSubview(metaLabel)

        labels.axis = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        labels.addArrangedSubview(refsStack)
        labels.addArrangedSubview(subjectLabel)
        labels.addArrangedSubview(metaRow)
        labels.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(labels)

        copyButton.translatesAutoresizingMaskIntoConstraints = false
        copyWidthConstraint = copyButton.widthAnchor.constraint(equalToConstant: ShinHitSize.touch)
        copyHeightConstraint = copyButton.heightAnchor.constraint(equalToConstant: ShinHitSize.touch)
        copyButton.setContentHuggingPriority(.required, for: .horizontal)
        copyButton.addAction(UIAction { [weak self] _ in self?.onCopy?() }, for: .touchUpInside)
        contentView.addSubview(copyButton)

        leadingConstraint = labels.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: ShinSpacing.md)
        copyTrailingConstraint = copyButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -ShinSpacing.xs)
        trailingSpacingConstraint = copyButton.leadingAnchor.constraint(
            equalTo: labels.trailingAnchor, constant: ShinSpacing.sm)
        let labelsBottom = contentView.bottomAnchor.constraint(equalTo: labels.bottomAnchor, constant: ShinSpacing.md)
        labelsBottom.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            leadingConstraint,
            copyTrailingConstraint,
            trailingSpacingConstraint,
            copyWidthConstraint,
            copyHeightConstraint,
            copyButton.centerYAnchor.constraint(equalTo: metaRow.centerYAnchor),
            copyButton.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: ShinSpacing.xs),
            contentView.bottomAnchor.constraint(greaterThanOrEqualTo: copyButton.bottomAnchor, constant: ShinSpacing.xs),
            labels.topAnchor.constraint(equalTo: contentView.topAnchor, constant: ShinSpacing.md),
            labelsBottom,
            contentView.bottomAnchor.constraint(greaterThanOrEqualTo: labels.bottomAnchor, constant: ShinSpacing.md),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(
        commit: GitCommit, selected _: Bool, theme: ShinTheme, category: UIContentSizeCategory,
        onCopy: @escaping () -> Void
    ) {
        self.onCopy = onCopy
        let ax = category.isAccessibilityCategory
        leadingConstraint.constant = ax ? ShinSpacing.sm : ShinSpacing.md
        trailingSpacingConstraint.constant = ax ? 0 : ShinSpacing.sm
        copyTrailingConstraint.constant = ax ? 0 : -ShinSpacing.xs

        subjectLabel.font = ShinTypography.font(for: .body, category: category)
        subjectLabel.textColor = theme.text.uiColor
        subjectLabel.text = commit.subject
        subjectLabel.accessibilityIdentifier = "git.commit.subject"
        shaLabel.font = ShinTypography.font(for: .monoMeta, category: category)
        shaLabel.textColor = theme.textTertiary.uiColor
        shaLabel.text = commit.shortHash
        shaLabel.accessibilityIdentifier = "git.commit.sha"
        metaLabel.font = ShinTypography.font(for: .footnote, category: category)
        metaLabel.textColor = theme.textSecondary.uiColor
        let relative = GitRelativeTime.describe(commit.date)
        metaLabel.text = [commit.author, relative].filter { !$0.isEmpty }.joined(separator: " · ")
        metaLabel.accessibilityIdentifier = "git.commit.meta"

        refsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let refNames = GitCommitRefs.displayNames(from: commit.refs)
        let refFont = ShinTypography.font(for: .caption, category: category)
        for name in refNames {
            let capsule = GitRefCapsuleView()
            capsule.translatesAutoresizingMaskIntoConstraints = false
            capsule.backgroundColor = theme.surfaceRaised.uiColor
            capsule.accessibilityIdentifier = "git.commit.ref.\(name)"
            let label = UILabel()
            label.font = refFont
            label.textColor = theme.text.uiColor
            label.text = name
            label.numberOfLines = 0
            label.lineBreakMode = .byWordWrapping
            label.translatesAutoresizingMaskIntoConstraints = false
            capsule.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: capsule.leadingAnchor, constant: ShinSpacing.sm),
                label.trailingAnchor.constraint(equalTo: capsule.trailingAnchor, constant: -ShinSpacing.sm),
                label.topAnchor.constraint(equalTo: capsule.topAnchor, constant: 3),
                label.bottomAnchor.constraint(equalTo: capsule.bottomAnchor, constant: -3),
            ])
            refsStack.addArrangedSubview(capsule)
        }
        refsStack.isHidden = refNames.isEmpty
        refsStack.axis = ax ? .vertical : .horizontal

        metaRow.axis = ax ? .vertical : .horizontal
        metaRow.alignment = ax ? .leading : .firstBaseline
        metaRow.spacing = ax ? 2 : 6
        copyButton.tintColor = theme.textSecondary.uiColor
        copyButton.setImage(
            UIImage(systemName: "doc.on.doc",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: ax ? 24 : 17, weight: .regular)),
            for: .normal)
        copyButton.accessibilityLabel = L10n.Git.copyShortHash(commit.shortHash)
        configureGroupedCellBackground(self, theme: theme)
        accessibilityLabel = [
            refNames.joined(separator: " "),
            commit.subject,
            commit.author,
            relative,
        ].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Native-styled detail navigation bar for the narrow diff page: centered
/// file name, leading Close and trailing Stage/Unstage; at AX sizes the title
/// takes the full width with the actions stacked underneath.
public final class GitDetailNavBarView: UIView {
    public let titleLabel = UILabel()
    public let closeButton = UIButton(type: .system)
    public let stageButton = UIButton(type: .system)
    public var onClose: (() -> Void)?
    public var onStage: (() -> Void)?

    /// Relabels the bar for an in-app language switch (#906).
    public func applyLanguage() {
        closeButton.setTitle(L10n.Common.close, for: .normal)
        closeButton.accessibilityLabel = L10n.Common.close
        stageButton.setTitle(L10n.Git.stage, for: .normal)
        stageButton.accessibilityLabel = L10n.Git.stage
    }

    private let hairline = UIView()
    private var defaultConstraints: [NSLayoutConstraint] = []
    private var axConstraints: [NSLayoutConstraint] = []
    private var isAXLayout = false
    private var lastCategory: UIContentSizeCategory = .large

    public override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingMiddle
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setTitle(L10n.Common.close, for: .normal)
        closeButton.accessibilityIdentifier = "git.detailNavClose"
        closeButton.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        stageButton.translatesAutoresizingMaskIntoConstraints = false
        stageButton.setTitle(L10n.Git.stage, for: .normal)
        stageButton.accessibilityIdentifier = "git.detailNavStage"
        stageButton.addAction(UIAction { [weak self] _ in self?.onStage?() }, for: .touchUpInside)
        hairline.translatesAutoresizingMaskIntoConstraints = false
        [titleLabel, closeButton, stageButton, hairline].forEach(addSubview)

        defaultConstraints = [
            heightAnchor.constraint(equalToConstant: CGFloat(ShinHitSize.touch)),
            closeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(ShinSpacing.sm)),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeButton.heightAnchor.constraint(equalToConstant: CGFloat(ShinHitSize.touch)),
            closeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
            stageButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -CGFloat(ShinSpacing.sm)),
            stageButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            stageButton.heightAnchor.constraint(equalToConstant: CGFloat(ShinHitSize.touch)),
            stageButton.widthAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
            titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: closeButton.trailingAnchor, constant: CGFloat(ShinSpacing.sm)),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: stageButton.leadingAnchor, constant: -CGFloat(ShinSpacing.sm)),
        ]
        axConstraints = [
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(ShinSpacing.md)),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -CGFloat(ShinSpacing.md)),
            closeButton.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: CGFloat(ShinSpacing.xs)),
            closeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(ShinSpacing.sm)),
            closeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
            closeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
            closeButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -CGFloat(ShinSpacing.xs)),
            stageButton.topAnchor.constraint(equalTo: closeButton.topAnchor),
            stageButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -CGFloat(ShinSpacing.sm)),
            stageButton.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
            stageButton.widthAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
            stageButton.bottomAnchor.constraint(equalTo: closeButton.bottomAnchor),
        ]
        NSLayoutConstraint.activate([
            hairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 0.5),
        ] + defaultConstraints)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func apply(theme: ShinTheme, category: UIContentSizeCategory) {
        backgroundColor = theme.gitGroupedPage.uiColor
        hairline.backgroundColor = theme.hairline.uiColor
        titleLabel.font = ShinTypography.font(for: .headline, category: category)
        titleLabel.textColor = theme.text.uiColor
        let buttonFont = ShinTypography.font(for: .body, category: category)
        closeButton.titleLabel?.font = buttonFont
        closeButton.setTitleColor(theme.text.uiColor, for: .normal)
        // DESIGN D3: the bar's text action is the text colour at 600.
        stageButton.titleLabel?.font = UIFont.systemFont(ofSize: buttonFont.pointSize, weight: .semibold)
        stageButton.setTitleColor(theme.text.uiColor, for: .normal)
        let ax = category.isAccessibilityCategory
        titleLabel.numberOfLines = ax ? 0 : 1
        titleLabel.lineBreakMode = ax ? .byCharWrapping : .byTruncatingMiddle
        if ax != isAXLayout || category != lastCategory {
            isAXLayout = ax
            lastCategory = category
            NSLayoutConstraint.deactivate(ax ? defaultConstraints : axConstraints)
            NSLayoutConstraint.activate(ax ? axConstraints : defaultConstraints)
            setNeedsLayout()
        }
    }

    func setTitle(_ text: String) {
        titleLabel.text = text
    }

    func setStage(title: String, visible: Bool) {
        stageButton.setTitle(title, for: .normal)
        stageButton.accessibilityLabel = title
        stageButton.isHidden = !visible
        stageButton.isUserInteractionEnabled = visible
    }
}

/// One thing a long press in the detail can copy.
struct GitCopyAction: Equatable {
    let title: String
    let text: String
}

/// Diff and commit detail. Rebuilt on every model change; owns no model and
/// no closure that captures one, so it cannot keep the controller or the model alive.
///
/// Text can be copied by long press (F4b, B11): a hunk, a file's path or whole diff, a commit's message or hash.
@MainActor
public final class GitDetailView: UIView, UIContextMenuInteractionDelegate {
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    /// Where Copy writes; the general pasteboard unless a test replaces it.
    var copyText: (String) -> Void = { UIPasteboard.general.string = $0 }
    private let copySources = NSMapTable<UIView, NSArray>.weakToStrongObjects()
    public var stageAccessory: UIView?
    public var hidesSingleFileHeader = false
    private var accessoryAttached = false
    public var contentInsetTop: CGFloat = 0 {
        didSet { scroll.contentInset.top = contentInsetTop }
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = ShinSpacing.md
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: ShinSpacing.md),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: ShinSpacing.lg),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -ShinSpacing.lg),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -ShinSpacing.lg),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -ShinSpacing.lg * 2),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    public func render(model: GitWorkspaceModel, theme: ShinTheme, category: UIContentSizeCategory? = nil) {
        backgroundColor = theme.gitGroupedPage.uiColor
        let renderingCategory = category ?? traitCollection.preferredContentSizeCategory
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        copySources.removeAllObjects()
        accessoryAttached = false
        if !model.plainDetailText.isEmpty {
            renderCommitDetail(model.plainDetailText, theme: theme, category: renderingCategory)
            attachAccessoryRowIfNeeded()
            return
        }
        if let diff = model.diff, !diff.isEmpty {
            let hideHeader = hidesSingleFileHeader && diff.files.count == 1
            for file in diff.files {
                addFile(file, theme: theme, category: renderingCategory, showsHeader: !hideHeader)
            }
            attachAccessoryRowIfNeeded()
            return
        }
        let label = UILabel()
        label.font = ShinTypography.font(for: .monoMeta, category: renderingCategory)
        label.textColor = theme.textSecondary.uiColor
        label.numberOfLines = 0
        label.text = model.diffMessage
        label.accessibilityIdentifier = "git.detail.message"
        stack.addArrangedSubview(label)
        attachAccessoryRowIfNeeded()
    }

    private func attachAccessoryRowIfNeeded() {
        guard let accessory = stageAccessory, !accessoryAttached else { return }
        accessoryAttached = true
        let spacer = UIView()
        let row = UIStackView(arrangedSubviews: [spacer, accessory])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = ShinSpacing.sm
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        accessory.setContentHuggingPriority(.required, for: .horizontal)
        stack.addArrangedSubview(row)
    }

    // MARK: - Copy

    func copyActions(for view: UIView) -> [GitCopyAction] {
        (copySources.object(forKey: view) as? [GitCopyActionBox])?.map(\.action) ?? []
    }

    func copy(_ action: GitCopyAction) {
        copyText(action.text)
    }

    private func makeCopyable(_ view: UIView, _ actions: [GitCopyAction]) {
        let usable = actions.filter { !$0.text.isEmpty }
        guard !usable.isEmpty else { return }
        view.isUserInteractionEnabled = true
        view.addInteraction(UIContextMenuInteraction(delegate: self))
        copySources.setObject(usable.map(GitCopyActionBox.init) as NSArray, forKey: view)
    }

    public func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let view = interaction.view else { return nil }
        let actions = copyActions(for: view)
        guard !actions.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(children: actions.map { action in
                UIAction(title: action.title, image: UIImage(systemName: "doc.on.doc")) { _ in self?.copy(action) }
            })
        }
    }

    static func patchText(_ hunk: DiffHunk) -> String {
        ([hunk.header] + hunk.lines.map { line in
            switch line.kind {
            case .added: return "+" + line.content
            case .removed: return "-" + line.content
            case .context: return " " + line.content
            case .metadata: return "\\" + line.content
            }
        }).joined(separator: "\n")
    }

    static func patchText(_ file: DiffFile) -> String {
        (["--- a/\(file.oldPath)", "+++ b/\(file.newPath)"] + file.hunks.map(patchText)).joined(separator: "\n")
    }

    private func styleCard(_ view: UIView, theme: ShinTheme, radius: Double) {
        view.layer.cornerCurve = .continuous
        view.layer.cornerRadius = radius
        view.clipsToBounds = true
        view.backgroundColor = theme.raised.uiColor
        view.layer.borderWidth = 0
        view.layer.borderColor = nil
    }

    private func addFile(
        _ file: DiffFile, theme: ShinTheme, category: UIContentSizeCategory, showsHeader: Bool = true
    ) {
        if showsHeader {
            let header = UILabel()
            header.font = ShinTypography.font(for: .headline, category: category)
            header.textColor = theme.text.uiColor
            header.numberOfLines = 0
            header.lineBreakMode = .byWordWrapping
            header.text = file.displayPath + (file.isBinary ? L10n.Git.binarySuffix : "")
            header.accessibilityIdentifier = "git.detail.fileHeader"
            makeCopyable(header, [
                GitCopyAction(title: L10n.Git.copyPath, text: file.displayPath),
                GitCopyAction(title: L10n.Git.copyFileDiff, text: file.hunks.isEmpty ? "" : Self.patchText(file)),
            ])
            if let accessory = stageAccessory, !accessoryAttached {
                accessoryAttached = true
                let row = UIStackView(arrangedSubviews: [header, accessory])
                row.axis = .horizontal
                row.alignment = .center
                row.spacing = ShinSpacing.sm
                header.setContentHuggingPriority(.defaultLow, for: .horizontal)
                accessory.setContentHuggingPriority(.required, for: .horizontal)
                stack.addArrangedSubview(row)
            } else {
                stack.addArrangedSubview(header)
            }
        }
        for hunk in file.hunks {
            let box = UIView()
            box.accessibilityIdentifier = "git.diff.hunk"
            makeCopyable(box, [GitCopyAction(title: L10n.Git.copyHunk, text: Self.patchText(hunk))])
            styleCard(box, theme: theme, radius: ShinRadius.cardContinuous)
            let lines = UIStackView()
            lines.axis = .vertical
            lines.spacing = 0
            lines.translatesAutoresizingMaskIntoConstraints = false
            let hunkHeader = UILabel()
            hunkHeader.accessibilityIdentifier = "git.diff.hunkHeader"
            hunkHeader.font = ShinTypography.font(for: .monoMeta, category: category)
            hunkHeader.textColor = theme.textSecondary.uiColor
            hunkHeader.text = hunk.header
            hunkHeader.numberOfLines = 0
            hunkHeader.lineBreakMode = .byCharWrapping
            lines.addArrangedSubview(padded(
                hunkHeader,
                horizontal: 12,
                vertical: 6,
                // A tint of the card, not `surfaceRaised`: that is the page's own colour in App Light, so the
                // band read as a gap and the card lost its rounded top (F4b round 2).
                background: theme.text.withAlpha(0.08).uiColor
            ))
            for line in hunk.lines {
                lines.addArrangedSubview(lineView(line, theme: theme, category: category))
            }
            box.addSubview(lines)
            NSLayoutConstraint.activate([
                lines.topAnchor.constraint(equalTo: box.topAnchor),
                lines.leadingAnchor.constraint(equalTo: box.leadingAnchor),
                lines.trailingAnchor.constraint(equalTo: box.trailingAnchor),
                lines.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            ])
            stack.addArrangedSubview(box)
        }
    }

    private func padded(
        _ content: UIView,
        horizontal: CGFloat,
        vertical: CGFloat,
        background: UIColor? = nil
    ) -> UIView {
        let container = UIView()
        container.backgroundColor = background
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: horizontal),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -horizontal),
            content.topAnchor.constraint(equalTo: container.topAnchor, constant: vertical),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -vertical),
        ])
        return container
    }

    private func lineNumber(_ value: Int?) -> String {
        guard let value else { return "    " }
        let text = String(value)
        return String(repeating: " ", count: max(0, 4 - text.count)) + text
    }

    private func lineView(
        _ line: DiffLine, theme: ShinTheme, category: UIContentSizeCategory
    ) -> UIView {
        let ax = category.isAccessibilityCategory
        let container = UIView()
        let kindName: String
        let background: UIColor
        switch line.kind {
        case .added:
            kindName = "added"
            background = theme.success.withAlpha(0.12).uiColor
        case .removed:
            kindName = "removed"
            background = theme.danger.withAlpha(0.12).uiColor
        case .metadata:
            kindName = "metadata"
            background = .clear
        case .context:
            kindName = "context"
            background = .clear
        }
        container.backgroundColor = background
        container.accessibilityIdentifier = "git.diff.line.\(kindName)"

        let number = UILabel()
        number.font = ShinTypography.font(for: .monoMeta, category: category)
        number.textColor = theme.textTertiary.uiColor
        if ax {
            let old = line.oldLine.map(String.init) ?? ""
            let new = line.newLine.map(String.init) ?? ""
            number.text = old.isEmpty && new.isEmpty ? "" : "\(old) \(new)"
        } else {
            number.text = "\(lineNumber(line.oldLine)) \(lineNumber(line.newLine))"
        }
        number.accessibilityIdentifier = "git.diff.lineNumber"
        number.setContentHuggingPriority(.required, for: .horizontal)
        number.setContentCompressionResistancePriority(.required, for: .horizontal)

        let marker = UILabel()
        marker.font = ShinTypography.font(for: .monoMeta, category: category)
        let markerText: String
        switch line.kind {
        case .added:
            markerText = "+"
            marker.textColor = theme.success.uiColor
        case .removed:
            markerText = "−"
            marker.textColor = theme.danger.uiColor
        case .metadata:
            markerText = "\\"
            marker.textColor = theme.textSecondary.uiColor
        case .context:
            markerText = " "
            marker.textColor = theme.textSecondary.uiColor
        }
        marker.text = markerText
        marker.setContentHuggingPriority(.required, for: .horizontal)
        marker.setContentCompressionResistancePriority(.required, for: .horizontal)

        let content = UILabel()
        content.font = ShinTypography.font(for: .monoMeta, category: category)
        content.numberOfLines = 0
        content.lineBreakMode = .byCharWrapping
        content.text = line.content
        content.accessibilityIdentifier = "git.diff.lineContent"
        switch line.kind {
        case .added, .removed, .context:
            content.textColor = theme.text.uiColor
        case .metadata:
            content.textColor = theme.textSecondary.uiColor
        }

        let row = UIStackView()
        row.translatesAutoresizingMaskIntoConstraints = false
        if ax {
            let topRow = UIStackView(arrangedSubviews: [number, marker, UIView()])
            topRow.axis = .horizontal
            topRow.alignment = .firstBaseline
            topRow.spacing = ShinSpacing.xs
            row.axis = .vertical
            row.alignment = .fill
            row.spacing = 0
            row.addArrangedSubview(topRow)
            row.addArrangedSubview(content)
        } else {
            row.axis = .horizontal
            row.alignment = .top
            row.spacing = ShinSpacing.xs
            row.addArrangedSubview(number)
            row.addArrangedSubview(marker)
            row.addArrangedSubview(content)
        }
        container.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: container.topAnchor, constant: 2),
            row.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -2),
        ])
        return container
    }

    private func renderCommitDetail(_ text: String, theme: ShinTheme, category: UIContentSizeCategory) {
        let lines = GitCommitDetailLine.parse(text)
        let diffStart = lines.firstIndex { $0.text.hasPrefix("diff --git ") }
        let head = diffStart.map { Array(lines[..<$0]) } ?? lines
        func field(_ name: String) -> String? {
            head.first { $0.text.hasPrefix("\(name):") }
                .map { String($0.text.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces) }
        }
        let commitLine = head.first { $0.kind == .commit }
        let hash = commitLine?.text.split(separator: " ").dropFirst().first.map(String.init) ?? ""
        let author = (field("Author") ?? "").replacingOccurrences(of: #"\s*<[^>]*>"#, with: "", options: .regularExpression)
        let date = field("AuthorDate") ?? field("Date") ?? ""
        let message = head.filter { $0.kind == .message }.map { $0.text.trimmingCharacters(in: .whitespaces) }
        let title = message.first ?? L10n.Git.commitFallbackTitle
        let body = message.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        // The commit's own text sits in one group, so a long press anywhere on it offers Copy.
        let headStack = UIStackView()
        headStack.axis = .vertical
        headStack.spacing = ShinSpacing.md
        headStack.accessibilityIdentifier = "git.detail.commitHead"
        func add(_ text: String, role: ShinTextRole, color: ShinColor) {
            let label = UILabel()
            label.font = ShinTypography.font(for: role, category: category)
            label.textColor = color.uiColor
            label.numberOfLines = 0
            label.lineBreakMode = .byWordWrapping
            label.text = text
            headStack.addArrangedSubview(label)
        }
        add(title, role: .title2, color: theme.text)
        let metaText = [hash.isEmpty ? "" : String(hash.prefix(8)), author, date].filter { !$0.isEmpty }.joined(separator: " · ")
        if !metaText.isEmpty { add(metaText, role: .monoMeta, color: theme.textSecondary) }
        if !body.isEmpty { add(body, role: .body, color: theme.text) }
        for line in head where line.kind == .stat {
            add(line.text.trimmingCharacters(in: .whitespaces), role: .monoMeta, color: theme.textSecondary)
        }
        makeCopyable(headStack, [
            GitCopyAction(title: L10n.Git.copyMessage, text: message.isEmpty ? "" : (body.isEmpty ? title : "\(title)\n\n\(body)")),
            GitCopyAction(title: L10n.Git.copyHash, text: hash),
        ])
        stack.addArrangedSubview(headStack)
        if let diffStart {
            let diffText = lines[diffStart...].map(\.text).joined(separator: "\n")
            for file in DiffParser.parse(diffText).files { addFile(file, theme: theme, category: category) }
        }
    }
}

/// `GitCopyAction` in a class, so a weak-keyed map can hold a view's actions.
private final class GitCopyActionBox: NSObject {
    let action: GitCopyAction
    init(_ action: GitCopyAction) { self.action = action }
}

private final class LayoutCallbackView: UIView {
    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

extension GitWorkspaceViewController {
    static func color(for tone: GitStatusBadgeTone, theme: ShinTheme) -> ShinColor {
        switch tone {
        case .success: return theme.success
        case .warning: return theme.warning
        case .danger: return theme.danger
        case .neutral: return theme.textSecondary
        }
    }
}

extension GitWorkspaceViewController: ShinLanguageRefreshing {}
#endif
