#if canImport(UIKit)
import Inventory
import ShinDesign
import ShinL10n
import ShinModels
import UIKit

/// Home (DESIGN.md D4, R2a): Large Title "Home" with search; Needs You, Continue Working (snapshot cards by default,
/// rows in the List layout) and one inset-grouped section per computer. On iPad the same controller is the sidebar
/// (Computers only, `theme.sidebar`) and, as `.dashboard`, the detail column (Needs You + adaptive card grid).
@MainActor
public final class HomeListViewController: UIViewController, UISearchResultsUpdating {
    public var theme: ShinTheme
    public var onSelect: ((String) -> Void)?
    public var onRefresh: (() -> Void)?
    public var onAddComputer: (() -> Void)?
    /// Toggles "Keep in background" for an open session's row: `(rowId, desired)`. Does not touch any bookmark.
    public var onSetBackgroundKeepAlive: ((String, Bool) -> Void)?
    /// Pins or unpins a row's target (`Pin to Home` / `Unpin from Home`); tmux/Rex are local, hc writes the host.
    public var onSetHomePin: ((HomePinMenuState, Bool) -> Void)?
    /// The Home pin state of a row (F3b / Phase 2): nil or `isPinnable == false` offers no pin action.
    public var homePinState: ((String) -> HomePinMenuState?)?
    /// Whether a row is an open session and whether it is kept in the background (F3b); see `HomeOpenSessionState`.
    public var openSessionState: ((String) -> HomeOpenSessionState?)?
    // #835 server-scoped variants: `(serverId?, rowId)`. When set they win, so two hosts that share a raw tmux / hc
    // id resolve the right computer; otherwise the unscoped closure above is used unchanged.
    public var onSelectScoped: ((String?, String) -> Void)?
    public var homePinStateScoped: ((String?, String) -> HomePinMenuState?)?
    public var openSessionStateScoped: ((String?, String) -> HomeOpenSessionState?)?
    public var onSetBackgroundKeepAliveScoped: ((String?, String, Bool) -> Void)?
    public var onCloseScoped: ((String?, String) -> Void)?
    /// The SF Symbol a kept-in-background row uses. Never a pin: that is the bookmark action.
    public static let backgroundKeepAliveSymbol = "bolt.horizontal"
    /// A choice from a computer header's menu: (computer id, action).
    public var onComputerAction: ((String, HomeComputerAction) -> Void)?
    public var onClose: ((String) -> Void)?
    public var onCopyAddress: ((String) -> Void)?
    public var onRenameSession: ((String, String?, String) -> Void)?
    public var canRenameSession: ((String?, String) -> Bool)?
    public var onOpenHostNote: ((String) -> Void)?
    /// A computer header that asks to connect was tapped, or an offline computer's Reconnect row (NR-98c).
    public var onConnectComputer: ((String) -> Void)?
    /// ⌘N.
    public var onNewSession: (() -> Void)?
    /// R7: the search text changed. On iPad the sidebar owns the one search; the app forwards the query to the
    /// dashboard (`dashboard.search(_:)`), which has no search field of its own.
    public var onSearchQueryChanged: ((String) -> Void)?
    /// R7: ⌘F on a controller without its own search field (the regular-width dashboard); the app focuses the
    /// sidebar's search.
    public var onFocusSearch: (() -> Void)?
    /// Home is about to show (a terminal page is leaving): the app captures that page's snapshot (R2c).
    public var onWillAppear: (() -> Void)?

    /// The input as last applied, with the presentation, card metrics and snapshot times this controller resolved.
    public private(set) var currentInput: HomeListInput
    public private(set) var snapshot = HomeListSnapshot(sections: [])
    public private(set) var searchQuery = ""

    /// #748: the person's expansion, kept across every render so a read, a connect state or a live update cannot
    /// reset it. The app persists the collapsed computers in `conversationTree.collapsedGroups` when this fires
    /// after a toggle.
    public var onCollapsedMachinesChanged: ((Set<String>) -> Void)?
    private var expansion = HomeExpansion()

    public let collectionView: UICollectionView
    public let listBackgroundView = UIView()
    public let searchController = UISearchController(searchResultsController: nil)
    private var dataSource: UICollectionViewDiffableDataSource<String, HomeListItem>?

    /// `.dashboard` is fixed; otherwise the controller is the full Home, or the sidebar while it is the primary
    /// column of an expanded split view.
    public let requestedPresentation: HomePresentation
    /// Overrides the split-view check (tests and renders).
    public var presentationOverride: HomePresentation? {
        didSet { refreshPresentation() }
    }
    public private(set) var presentation: HomePresentation

    /// Bar items (D4, #882: `+` menu and Settings), shown in `.full` and primary `.sidebar`; hidden on `.dashboard`
    /// beside `.sidebar` so Settings and Add remain reachable while Terminal/Files/Git is open.
    public var barItemGroups: [UIBarButtonItemGroup] = [] {
        didSet { installBarItems() }
    }

    /// Where card snapshots come from; nil draws no thumbnails (title, provider and state only).
    public var snapshots: (any HomeSnapshotProviding)? {
        didSet { if snapshots != nil { reloadSnapshots() } }
    }
    private var images: [String: UIImage] = [:]
    private var snapshotTimes: [String: Date] = [:]
    private var requestedSnapshotIds: [String] = []
    private(set) var snapshotTask: Task<Void, Never>?

    /// #810: the person is dragging or the list is decelerating; the Wave 2 live refresher pauses so the scroll
    /// stays 120 FPS. Kept by the scroll delegate so it is observable without an on-screen gesture.
    public private(set) var isUserScrolling = false
    /// Called when `isUserScrolling` changes (start/end of a drag, and the end of deceleration).
    public var onScrollStateChanged: ((Bool) -> Void)?

    private func setScrolling(_ scrolling: Bool) {
        guard scrolling != isUserScrolling else { return }
        isUserScrolling = scrolling
        onScrollStateChanged?(scrolling)
    }

    /// Vertical hinges in this view's coordinates (Duo): no card crosses one.
    public var hinges: [ClosedRange<CGFloat>] = [] {
        didSet { if hinges != oldValue { collectionView.collectionViewLayout.invalidateLayout() } }
    }

    private var lastLayoutWidth: CGFloat = 0
    private var lastCategory: UIContentSizeCategory?
    private var lastAppliedSnapshot: HomeListSnapshot?
    private var lastAppliedMetrics: HomeCardMetrics?
    private var lastCompactHeightSidebar = false
    private let compactSidebarTitleLabel = UILabel()
    private lazy var compactSidebarTitleItem: UIBarButtonItem = {
        compactSidebarTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        compactSidebarTitleLabel.accessibilityTraits = [.header]
        compactSidebarTitleLabel.accessibilityIdentifier = "home.sidebar.inline-title"
        let container = UIView()
        container.addSubview(compactSidebarTitleLabel)
        // Leading 20pt + standard 16pt nav bar margin = 36pt, clearing Duo's deep top-left outer bezel corner arc.
        NSLayoutConstraint.activate([
            compactSidebarTitleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            compactSidebarTitleLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            compactSidebarTitleLabel.topAnchor.constraint(equalTo: container.topAnchor),
            compactSidebarTitleLabel.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        let item = UIBarButtonItem(customView: container)
        if #available(iOS 26.0, *) {
            item.hidesSharedBackground = true
        }
        return item
    }()
    private var installedCompactSidebarTitleItem = false
    private var appliedCompactSidebarTopInset = false

    public var dataSourceItemCount: Int { snapshot.itemIds.count }

    private(set) var layoutInvalidationCount = 0

    public var listSurfaceColor: UIColor { surfaceColor.uiColor }

    public func listBackgroundViewColor() -> UIColor? { listBackgroundView.backgroundColor }

    private var surfaceColor: ShinColor { presentation == .sidebar ? theme.sidebar : theme.canvas }

    public init(theme: ShinTheme, input: HomeListInput = .loading, presentation: HomePresentation = .full) {
        self.theme = theme
        self.currentInput = input
        requestedPresentation = presentation
        self.presentation = presentation
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
        super.init(nibName: nil, bundle: nil)
        title = L10n.Home.title
        navigationItem.largeTitleDisplayMode = .always
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = L10n.Home.searchAll
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = true
        navigationItem.preferredSearchBarPlacement = .stacked
        if #available(iOS 26.0, *) {
            navigationItem.searchBarPlacementAllowsToolbarIntegration = false
        }
        installTitleAndSearch()
        HomeGroupBackgroundView.theme = theme
        collectionView.collectionViewLayout = makeLayout()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Theme

    public func apply(theme newTheme: ShinTheme) {
        theme = newTheme
        HomeGroupBackgroundView.theme = newTheme
        overrideUserInterfaceStyle = newTheme.isDark ? .dark : .light
        applyListBackground()
        if installedCompactSidebarTitleItem { updateCompactSidebarTitleAppearance() }
        collectionView.refreshControl?.tintColor = newTheme.textSecondary.uiColor
        guard isViewLoaded else { return }
        restyleDecorations()
        reconfigureAll()
        collectionView.collectionViewLayout.invalidateLayout()
    }

    public func applyTheme(_ newTheme: ShinTheme) {
        apply(theme: newTheme)
    }

    private func applyListBackground() {
        let color = surfaceColor.uiColor
        if let loadedView = viewIfLoaded {
            loadedView.backgroundColor = color
            loadedView.layer.backgroundColor = color.cgColor
        }
        collectionView.backgroundColor = color
        listBackgroundView.backgroundColor = color
    }

    private func restyleDecorations() {
        for view in collectionView.subviews {
            (view as? HomeGroupBackgroundView)?.apply(theme: theme)
        }
    }

    private func configureHeader(_ header: HomeSectionHeaderView, at indexPath: IndexPath) {
        guard snapshot.sections.indices.contains(indexPath.section) else { return }
        let section = snapshot.sections[indexPath.section]
        let rawWidth = collectionView.bounds.width > 0 ? collectionView.bounds.width : (usableWidth > 0 ? usableWidth : 393)
        let margin = Self.sideMargin(width: rawWidth)
        let isList = section.style == .list
        header.configure(
            title: section.title ?? "",
            theme: theme,
            category: traitCollection.preferredContentSizeCategory,
            leadingInset: isList ? (margin + 4) : 4,
            trailingInset: isList ? margin : 0,
            compact: isCompactHeightSidebar
        )
    }

    private func reconfigureVisibleHeaders() {
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: HomeSectionHeaderView.elementKind) {
            guard let header = collectionView.supplementaryView(
                forElementKind: HomeSectionHeaderView.elementKind, at: indexPath
            ) as? HomeSectionHeaderView else { continue }
            configureHeader(header, at: indexPath)
        }
    }

    private func reconfigureAll() {
        reconfigureVisibleHeaders()
        guard let dataSource else { return }
        var update = dataSource.snapshot()
        let ids = update.itemIdentifiers
        guard !ids.isEmpty else { return }
        update.reconfigureItems(ids)
        dataSource.apply(update, animatingDifferences: false)
    }

    // MARK: - Lifecycle

    override public func viewDidLoad() {
        super.viewDidLoad()
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundView = listBackgroundView
        collectionView.alwaysBounceVertical = true
        collectionView.keyboardDismissMode = .onDrag
        collectionView.accessibilityIdentifier = "home.collection"
        applyListBackground()
        collectionView.delegate = self
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in self?.handleRefresh() }, for: .valueChanged)
        collectionView.refreshControl = refresh
        view.addSubview(collectionView)
        // iOS 27 UISplitViewController gives the secondary column full screen width with `safeAreaInsets.left`
        // under the sidebar: pin horizontally to `safeAreaLayoutGuide` so dashboard cards measure the visible
        // pane (3×2 on 13" portrait instead of 4 squeezed columns) and `.list` headers never hide behind the sidebar.
        NSLayoutConstraint.activate([
            collectionView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        let rowRegistration = UICollectionView.CellRegistration<HomeListCell, HomeListItem> { [weak self] cell, _, item in
            guard let self else { return }
            cell.configure(item: item, theme: self.theme)
            cell.onFold = item.kind == .computerHeader
                ? { [weak self] in self?.toggleMachine(String(item.id.dropFirst("computer:".count))) } : nil
            cell.onAdd = item.computer.map { computer in { [weak self] in self?.onSelect?(computer.newSessionSelection) } }
        }
        let cardRegistration = UICollectionView.CellRegistration<HomeSessionCardCell, HomeListItem> { [weak self] cell, _, item in
            guard let self else { return }
            cell.configure(item: item, theme: self.theme,
                           image: item.card.flatMap { self.images[$0.snapshotKey] ?? self.images[$0.sessionId] },
                           category: self.traitCollection.preferredContentSizeCategory)
        }
        let headerRegistration = UICollectionView.SupplementaryRegistration<HomeSectionHeaderView>(
            elementKind: HomeSectionHeaderView.elementKind
        ) { [weak self] header, _, indexPath in
            self?.configureHeader(header, at: indexPath)
        }
        let source = UICollectionViewDiffableDataSource<String, HomeListItem>(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            let inCards = self.map { $0.snapshot.sections.indices.contains(indexPath.section) && $0.snapshot.sections[indexPath.section].style != .list } ?? false
            if Self.isCard(item.kind) || (inCards && item.kind == .needsYouMore) {
                return collectionView.dequeueConfiguredReusableCell(using: cardRegistration, for: indexPath, item: item)
            }
            return collectionView.dequeueConfiguredReusableCell(using: rowRegistration, for: indexPath, item: item)
        }
        source.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
        }
        dataSource = source
        registerForTraitChanges([
            UITraitPreferredContentSizeCategory.self,
            UITraitHorizontalSizeClass.self,
            UITraitUserInterfaceIdiom.self,
        ]) { (self: Self, _: UITraitCollection) in
            self.refreshPresentation()
            self.installBarItems()
            self.rebuild()
        }
        installBarItems()
        apply(currentInput)
    }

    override public func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        refreshPresentation()
        let width = usableWidth
        let category = traitCollection.preferredContentSizeCategory
        let compactSidebar = isCompactHeightSidebar
        if compactSidebar != lastCompactHeightSidebar {
            lastCompactHeightSidebar = compactSidebar
            installBarItems()
            collectionView.collectionViewLayout.invalidateLayout()
        } else if compactSidebar {
            updateCompactSidebarTopInset()
        }
        if width != lastLayoutWidth || category != lastCategory {
            lastLayoutWidth = width
            lastCategory = category
            installBarItems()
            rebuild()
        }
    }

    override public func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        let width = usableWidth
        if width > 0, width != lastLayoutWidth {
            lastLayoutWidth = width
            rebuild()
        }
        updateBottomScrollInset()
    }

    override public func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshPresentation()
        installBarItems()
        onWillAppear?()
        if snapshots != nil { reloadSnapshots() }
    }

    override public func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        restyleDecorations()
        layoutTopAccessory()
        updateBottomScrollInset()
    }

    /// Bottom clearance reserved when iOS 26/27 integrates search in a bottom capsule, ensuring the final
    /// section at max scroll offset always clears floating bottom chrome.
    public static let dockedBottomSearchClearance: CGFloat = 88

    private func updateBottomScrollInset() {
        guard isViewLoaded else { return }
        let desiredBottom: CGFloat
        if presentation == .full, navigationItem.searchController != nil {
            if #available(iOS 26.0, *),
               navigationItem.searchBarPlacement == .integrated
                || navigationItem.searchBarPlacement == .integratedButton {
                desiredBottom = max(
                    CGFloat(ShinSpacing.lg),
                    Self.dockedBottomSearchClearance - collectionView.safeAreaInsets.bottom
                )
            } else {
                desiredBottom = CGFloat(ShinSpacing.lg)
            }
        } else {
            desiredBottom = 0
        }
        if abs(collectionView.contentInset.bottom - desiredBottom) > 0.25 {
            collectionView.contentInset.bottom = desiredBottom
        }
        if abs(collectionView.verticalScrollIndicatorInsets.bottom - desiredBottom) > 0.25 {
            collectionView.verticalScrollIndicatorInsets.bottom = desiredBottom
        }
    }

    // MARK: - Top accessory (F3, A7②)

    private var topAccessory: UIView?
    private var topAccessoryHeight: ((CGFloat) -> CGFloat)?

    /// A view above the first row that scrolls away with the list (D5: the Next Step pill after the first
    /// computer). `height` is asked at the list's width on every layout; 0 hides the view and takes no room.
    /// Call `view.setNeedsLayout()` when the answer changes. Nil removes the view.
    public func setTopAccessory(_ accessory: UIView?, height: ((CGFloat) -> CGFloat)?) {
        if topAccessory !== accessory {
            if topAccessory?.superview === collectionView { topAccessory?.removeFromSuperview() }
            topAccessory = accessory
        }
        topAccessoryHeight = accessory == nil ? nil : height
        guard isViewLoaded else { return }
        if let accessory, accessory.superview !== collectionView {
            accessory.translatesAutoresizingMaskIntoConstraints = true
            accessory.autoresizingMask = []
            collectionView.addSubview(accessory)
        }
        view.setNeedsLayout()
        layoutTopAccessory()
    }

    private func layoutTopAccessory() {
        let width = collectionView.bounds.width
        let height = topAccessory == nil ? 0 : max(0, ceil(topAccessoryHeight?(width) ?? 0))
        if let accessory = topAccessory {
            if accessory.superview !== collectionView {
                accessory.translatesAutoresizingMaskIntoConstraints = true
                accessory.autoresizingMask = []
                collectionView.addSubview(accessory)
            }
            accessory.isHidden = height == 0
            let frame = CGRect(x: 0, y: -height, width: width, height: height)
            if accessory.frame != frame { accessory.frame = frame }
        }
        let baseTopInset: CGFloat = isDetailBesideSidebar ? CGFloat(ShinSpacing.lg) : 0
        let totalTopInset = height + baseTopInset
        guard collectionView.contentInset.top != totalTopInset else { return }
        // At the top the list stays at the top, so the accessory shows instead of appearing scrolled out of view.
        let wasAtTop = collectionView.contentOffset.y <= -collectionView.adjustedContentInset.top + 0.5
        collectionView.contentInset.top = totalTopInset
        if wasAtTop {
            collectionView.contentOffset.y = -collectionView.adjustedContentInset.top
        }
    }

    @objc private func handleRefresh() {
        onRefresh?()
    }

    static func isCard(_ kind: HomeListItemKind) -> Bool {
        switch kind {
        case .needsYouCard, .sessionCard, .startSessionCard, .computerCard, .showAll, .showLess: return true
        default: return false
        }
    }

    // MARK: - Presentation

    private func resolvedPresentation() -> HomePresentation {
        if let presentationOverride { return presentationOverride }
        if requestedPresentation == .dashboard { return .dashboard }
        if let split = splitViewController, !split.isCollapsed, navigationController.map({ split.viewController(for: .primary) === $0 }) ?? false {
            return .sidebar
        }
        return requestedPresentation
    }

    private func refreshPresentation() {
        let next = resolvedPresentation()
        guard next != presentation else { return }
        presentation = next
        applyListBackground()
        installBarItems()
        if isViewLoaded { rebuild() }
    }

    private func installBarItems() {
        // #882 (DESIGN.md D4): in split view, primary `.sidebar` owns `[Settings | +]` so actions never vanish when
        // Terminal/Files/Git opens; `.dashboard` beside `.sidebar` hides them and its empty secondary nav bar.
        navigationItem.trailingItemGroups = isDetailBesideSidebar ? [] : barItemGroups
        installTitleAndSearch()
    }

    /// R7 (#702): beside the sidebar the dashboard is not a second Home — no large title, no second search field
    /// (the sidebar's search drives it through `onSearchQueryChanged`). Compact width keeps the full Home chrome.
    private var isDetailBesideSidebar: Bool {
        presentation == .dashboard && traitCollection.horizontalSizeClass != .compact
    }

    /// True when the split-view primary sidebar sits in a short landscape / foldable viewport (< 760 pt tall)
    /// or phone idiom where iOS docks UISearchController at the bottom (#882, DESIGN.md D4).
    public var isCompactHeightSidebar: Bool {
        guard presentation == .sidebar else { return false }
        let height = viewIfLoaded?.bounds.height ?? 0
        return traitCollection.userInterfaceIdiom == .phone || (height > 0 && height < 760)
    }

    private func updateCompactSidebarTitleAppearance() {
        let category = traitCollection.preferredContentSizeCategory
        compactSidebarTitleLabel.text = title ?? L10n.Home.title
        compactSidebarTitleLabel.font = ShinTypography.font(for: .headline, category: category)
        compactSidebarTitleLabel.textColor = theme.text.uiColor
        compactSidebarTitleLabel.sizeToFit()
        if let container = compactSidebarTitleLabel.superview {
            let size = compactSidebarTitleLabel.intrinsicContentSize
            container.frame = CGRect(x: 0, y: 0, width: ceil(size.width) + 20, height: max(22, ceil(size.height)))
            container.layoutIfNeeded()
        }
    }

    private func clearCompactSidebarTitle() {
        guard installedCompactSidebarTitleItem else { return }
        installedCompactSidebarTitleItem = false
        if navigationItem.leftBarButtonItem === compactSidebarTitleItem {
            navigationItem.leftBarButtonItem = nil
        }
    }

    private func updateCompactSidebarTopInset() {
        guard let nav = navigationController, nav.topViewController === self else { return }
        // Read the top safe area inherited from the window/parent (never `nav.view.safeAreaInsets.top - additional`,
        // which would feed back negatively before safe-area propagation).
        let inheritedTop = max(0, nav.view.window?.safeAreaInsets.top ?? nav.parent?.view.safeAreaInsets.top ?? 0)
        let desired = max(0, 4 - inheritedTop)
        if abs(nav.additionalSafeAreaInsets.top - desired) > 0.25 {
            nav.additionalSafeAreaInsets.top = desired
        }
        appliedCompactSidebarTopInset = desired > 0
    }

    private func clearCompactSidebarTopInset() {
        guard appliedCompactSidebarTopInset else { return }
        appliedCompactSidebarTopInset = false
        if let nav = navigationController, nav.additionalSafeAreaInsets.top != 0 {
            nav.additionalSafeAreaInsets.top = 0
        }
    }

    private func installTitleAndSearch() {
        let compactSidebar = isCompactHeightSidebar
        if isDetailBesideSidebar {
            clearCompactSidebarTitle()
            clearCompactSidebarTopInset()
            navigationItem.largeTitleDisplayMode = .never
            navigationItem.title = ""
            if navigationItem.searchController != nil { navigationItem.searchController = nil }
            if let nav = navigationController, nav.topViewController === self, !nav.isNavigationBarHidden {
                nav.setNavigationBarHidden(true, animated: false)
            }
            return
        }
        if let nav = navigationController, nav.topViewController === self, presentation == .dashboard, nav.isNavigationBarHidden {
            nav.setNavigationBarHidden(false, animated: false)
        }
        searchController.searchBar.placeholder = presentation == .sidebar
            ? L10n.Home.searchSessions
            : L10n.Home.searchAll
        navigationItem.hidesSearchBarWhenScrolling = presentation != .sidebar
        navigationItem.preferredSearchBarPlacement = .stacked
        if #available(iOS 26.0, *) {
            navigationItem.searchBarPlacementAllowsToolbarIntegration = false
        }
        if navigationItem.searchController !== searchController {
            navigationItem.searchController = searchController
        }
        if compactSidebar {
            navigationItem.largeTitleDisplayMode = .never
            if let nav = navigationController, nav.topViewController === self, nav.navigationBar.prefersLargeTitles {
                nav.navigationBar.prefersLargeTitles = false
            }
            navigationItem.title = nil
            updateCompactSidebarTitleAppearance()
            if navigationItem.leftBarButtonItem !== compactSidebarTitleItem {
                navigationItem.leftBarButtonItem = compactSidebarTitleItem
                installedCompactSidebarTitleItem = true
            }
            updateCompactSidebarTopInset()
        } else {
            clearCompactSidebarTitle()
            clearCompactSidebarTopInset()
            navigationItem.largeTitleDisplayMode = .always
            if let nav = navigationController, nav.topViewController === self, !nav.navigationBar.prefersLargeTitles {
                nav.navigationBar.prefersLargeTitles = true
            }
            navigationItem.title = title
        }
    }

    /// `title` names the controller (accessibility, state restoration); the bar shows it unless this is the detail.
    override public var title: String? {
        didSet { installTitleAndSearch() }
    }

    /// Visible horizontal width clear of split-view sidebar / foldable safe-area insets.
    /// Reads `viewIfLoaded` so off-window `apply(_:)` never triggers re-entrant `viewDidLoad()` (#883).
    private var usableWidth: CGFloat {
        guard let loadedView = viewIfLoaded else { return 0 }
        let safe = loadedView.safeAreaLayoutGuide.layoutFrame.width
        return safe > 0 ? safe : loadedView.bounds.width
    }

    /// The content width cards are laid out in: the visible safe width minus the layout margins.
    private var cardAreaWidth: CGFloat {
        let rawWidth = usableWidth
        let width = rawWidth > 0 ? rawWidth : 393
        return max(0, width - Self.sideMargin(width: width) * 2)
    }

    static func sideMargin(width: CGFloat) -> CGFloat { width >= 600 ? 20 : 16 }

    private func resolvedMetrics() -> HomeCardMetrics {
        let accessibility = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        if presentation == .dashboard {
            return .dashboard(width: cardAreaWidth, accessibility: accessibility)
        }
        return .phone(accessibility: accessibility)
    }

    // MARK: - Data

    public func apply(_ input: HomeListInput) {
        var resolved = input
        resolved.presentation = presentation
        resolved.cardMetrics = resolvedMetrics()
        resolved.snapshotTimes.merge(snapshotTimes) { _, loaded in loaded }
        // #748/#829: the list owns expansion. The first apply takes the incoming seed; every later apply keeps the
        // person's toggles (a new computer expands, a removed one is forgotten, "Show all"/"Show less" stick).
        expansion.merge(input)
        resolved.continueExpanded = expansion.continueExpanded
        resolved.expandedMachines = expansion.expandedMachines
        resolved.collapsedGroups = expansion.collapsedGroups
        resolved.expandedGroups = expansion.expandedGroups
        resolved.expandedHelpers = expansion.expandedHelpers
        resolved.historyExpanded = expansion.historyExpanded
        currentInput = resolved
        var built = HomeListSnapshot.build(filterHomeListInput(resolved, query: searchQuery))
        // F3b (A3): a search that matches nothing says so; "Add computer" is for a Home with no computers.
        if built.allItems.map(\.kind) == [.emptyHome],
           let query = Optional(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)), !query.isEmpty {
            built = HomeListSnapshot.noResults(query: query, expandedHelperIds: built.expandedHelperIds)
        }
        snapshot = built
        guard let dataSource else { return }
        var snap = NSDiffableDataSourceSnapshot<String, HomeListItem>()
        snap.appendSections(built.sections.map(\.id))
        for section in built.sections {
            snap.appendItems(section.items, toSection: section.id)
        }
        dataSource.apply(snap, animatingDifferences: false)
        reconfigureVisibleHeaders()
        if built != lastAppliedSnapshot || resolved.cardMetrics != lastAppliedMetrics {
            layoutInvalidationCount += 1
            collectionView.collectionViewLayout.invalidateLayout()
        }
        lastAppliedSnapshot = built
        lastAppliedMetrics = resolved.cardMetrics
        scheduleSnapshotLoad()
    }

    private func rebuild() {
        apply(currentInput)
    }

    /// Re-reads the title, search placeholder and every section, card and row after an in-app language switch
    /// (the snapshot is rebuilt from the last input, so expansion and search stay).
    public func applyLanguage() {
        title = L10n.Home.title
        installTitleAndSearch()
        guard isViewLoaded else { return }
        rebuild()
        reconfigureAll()
    }

    // MARK: - Search

    public func updateSearchResults(for searchController: UISearchController) {
        search(searchController.searchBar.text ?? "")
    }

    /// Filters Home by session title, directory and computer name (D4).
    public func search(_ query: String) {
        guard query != searchQuery else { return }
        searchQuery = query
        rebuild()
        onSearchQueryChanged?(query)
    }

    /// R7 (#702): on iPad the sidebar (`home`) owns the one search. Its query filters the dashboard too, and ⌘F on
    /// the dashboard focuses the sidebar's field.
    public static func linkSearch(sidebar home: HomeListViewController, dashboard: HomeListViewController) {
        home.onSearchQueryChanged = { [weak dashboard] query in dashboard?.search(query) }
        dashboard.onFocusSearch = { [weak home] in home?.focusSearch() }
    }

    public func focusSearch() {
        guard navigationItem.searchController != nil else {
            onFocusSearch?()
            return
        }
        searchController.isActive = true
        searchController.searchBar.becomeFirstResponder()
    }

    override public var keyCommands: [UIKeyCommand]? {
        let newSession = UIKeyCommand(title: L10n.Home.newSessionCommand, action: #selector(newSessionCommand), input: "n", modifierFlags: .command)
        let find = UIKeyCommand(title: L10n.Common.search, action: #selector(searchCommand), input: "f", modifierFlags: .command)
        return [newSession, find]
    }

    @objc private func newSessionCommand() { onNewSession?() }
    @objc private func searchCommand() { focusSearch() }

    // MARK: - Snapshots

    /// The key each visible card is read by: its canonical `snapshotKey`, else the bare session id.
    private var cardSnapshotKeys: [String] {
        snapshot.allItems.filter { $0.kind == .sessionCard }.compactMap { item -> String? in
            guard let card = item.card else { return nil }
            return card.snapshotKey.isEmpty ? card.sessionId : card.snapshotKey
        }
    }

    private func scheduleSnapshotLoad() {
        guard snapshots != nil else { return }
        let keys = cardSnapshotKeys
        guard keys != requestedSnapshotIds else { return }
        reloadSnapshots()
    }

    /// Reads the snapshots again (after a capture).
    public func reloadSnapshots() {
        snapshotTask?.cancel()
        snapshotTask = Task { [weak self] in await self?.loadSnapshots() }
    }

    /// Loads the snapshot of every visible card, then redraws the cards that have one. Images are kept under the
    /// card's canonical `snapshotKey` (with the bare session id as a legacy fallback).
    public func loadSnapshots() async {
        guard let snapshots else { return }
        let cards = snapshot.allItems.filter { $0.kind == .sessionCard }.compactMap(\.card)
        requestedSnapshotIds = cardSnapshotKeys
        var changed = false
        for card in cards {
            let id = card.sessionId
            let key = card.snapshotKey.isEmpty ? id : card.snapshotKey
            // Canonical key first; a pre-#810 cache stored under the bare session id, so fall back once.
            var stored = await snapshots.snapshot(for: key)
            if stored == nil, key != id { stored = await snapshots.snapshot(for: id) }
            if Task.isCancelled { return }
            if let stored, let image = UIImage(data: stored.data) {
                if snapshotTimes[key] != stored.capturedAt || images[key] == nil { changed = true }
                images[key] = image
                snapshotTimes[key] = stored.capturedAt
                if key != id {
                    images[id] = image
                    snapshotTimes[id] = stored.capturedAt
                }
            } else if images.removeValue(forKey: key) != nil || snapshotTimes.removeValue(forKey: key) != nil {
                images.removeValue(forKey: id)
                snapshotTimes.removeValue(forKey: id)
                changed = true
            }
        }
        if changed {
            var input = currentInput
            input.snapshotTimes = snapshotTimes
            apply(input)
            reconfigureAll()
            collectionView.setNeedsLayout()
            collectionView.layoutIfNeeded()
        }
    }

    /// #810: the 1 Hz live refresher hands a fresh thumbnail for `key`. When the matching card already shows an
    /// image its `UIImageView` and capture chip are replaced in place with no collection-view layout invalidation;
    /// the first image for a placeholder card is reconciled once.
    public func updateLiveSnapshot(key: String, image: UIImage, capturedAt: Date, now: Date = Date()) {
        images[key] = image
        snapshotTimes[key] = capturedAt
        guard let item = snapshot.allItems.first(where: { $0.kind == .sessionCard && $0.card?.snapshotKey == key }),
              let indexPath = dataSource?.indexPath(for: item),
              let cell = collectionView.cellForItem(at: indexPath) as? HomeSessionCardCell else { return }
        let hadImage = !cell.thumbnailView.isHidden && cell.thumbnailView.image != nil
        cell.updateLiveThumbnail(image: image, capturedAt: capturedAt, now: now)
        if !hadImage {
            var input = currentInput
            input.snapshotTimes = snapshotTimes
            apply(input)
            reconfigureAll()
        }
    }

    // MARK: - Layout

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            self?.layoutSection(index, environment: environment) ?? Self.emptySection()
        }
        layout.register(HomeGroupBackgroundView.self, forDecorationViewOfKind: HomeGroupBackgroundView.elementKind)
        return layout
    }

    private static func emptySection() -> NSCollectionLayoutSection {
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(1)))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: item.layoutSize, subitems: [item])
        return NSCollectionLayoutSection(group: group)
    }

    private func headerHeight(for section: HomeListSection, width: CGFloat, category: UIContentSizeCategory) -> CGFloat {
        guard let title = section.title, !title.isEmpty else { return 0 }
        return HomeSectionHeaderView.height(title: title, width: width, category: category, compact: isCompactHeightSidebar)
    }

    private func header(for section: HomeListSection, width: CGFloat, category: UIContentSizeCategory) -> NSCollectionLayoutBoundarySupplementaryItem? {
        guard let title = section.title, !title.isEmpty else { return nil }
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1),
                                          heightDimension: .absolute(HomeSectionHeaderView.height(
                                              title: title, width: width, category: category, compact: isCompactHeightSidebar)))
        return NSCollectionLayoutBoundarySupplementaryItem(layoutSize: size, elementKind: HomeSectionHeaderView.elementKind, alignment: .top)
    }

    private func layoutSection(_ index: Int, environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        guard snapshot.sections.indices.contains(index) else { return Self.emptySection() }
        let section = snapshot.sections[index]
        let category = environment.traitCollection.preferredContentSizeCategory
        let width = environment.container.effectiveContentSize.width
        let margin = Self.sideMargin(width: width)
        let headerItem = header(for: section, width: width - margin * 2, category: category)
        let headerHeight = headerHeight(for: section, width: width - margin * 2, category: category)
        let built: NSCollectionLayoutSection
        switch section.style {
        case .list:
            var config = UICollectionLayoutListConfiguration(appearance: .plain)
            config.showsSeparators = true
            config.backgroundColor = .clear
            // #883: let UIKit's list solver natively own supplementary headers (`headerMode = .supplementary`)
            // so non-structural layout invalidation after split-view resize preserves Pinned/Working headers.
            config.headerMode = headerItem == nil ? .none : .supplementary
            config.headerTopPadding = 0
            config.separatorConfiguration.color = theme.hairline.uiColor
            let lastItem = section.items.count - 1
            config.itemSeparatorHandler = { indexPath, separator in
                var separator = separator
                // The group's own border closes it; no separator under the last row.
                if indexPath.item == lastItem { separator.bottomSeparatorVisibility = .hidden }
                return separator
            }
            config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
                self?.trailingSwipeActions(indexPath: indexPath)
            }
            config.leadingSwipeActionsConfigurationProvider = { [weak self] indexPath in
                self?.leadingSwipeActions(indexPath: indexPath)
            }
            built = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            for item in built.boundarySupplementaryItems {
                item.pinToVisibleBounds = false
            }
            built.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: margin, bottom: 20, trailing: margin)
            let background = NSCollectionLayoutDecorationItem.background(elementKind: HomeGroupBackgroundView.elementKind)
            background.contentInsets = NSDirectionalEdgeInsets(top: headerHeight, leading: margin, bottom: 20, trailing: margin)
            built.decorationItems = [background]
        case .strip:
            built = stripSection(section, width: width - margin * 2, category: category)
            if let headerItem { built.boundarySupplementaryItems = [headerItem] }
            built.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: margin, bottom: 20, trailing: margin)
        case let .grid(columns):
            built = gridSection(section, columns: columns, width: width - margin * 2, margin: margin, category: category)
            if let headerItem { built.boundarySupplementaryItems = [headerItem] }
            built.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: margin, bottom: 20, trailing: margin)
        }
        return built
    }

    private func hasImage(_ item: HomeListItem) -> Bool {
        guard item.kind == .sessionCard, let card = item.card, card.hasSnapshot else { return false }
        return images[card.snapshotKey] != nil || images[card.sessionId] != nil
    }

    private func stripSection(_ section: HomeListSection, width: CGFloat, category: UIContentSizeCategory) -> NSCollectionLayoutSection {
        // One card fills the row; more cards peek so the strip reads as scrollable.
        let cardWidth = section.items.count == 1 ? width : min(300, max(220, width * 0.82))
        let height = section.items.map {
            HomeSessionCardCell.height(for: $0, width: $0.kind == .needsYouMore ? 140 : cardWidth, category: category, hasImage: false)
        }.max() ?? CGFloat(ShinHitSize.touch)
        let items = section.items.map { item -> NSCollectionLayoutItem in
            let itemWidth: CGFloat = item.kind == .needsYouMore ? 140 : cardWidth
            return NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(itemWidth), heightDimension: .absolute(height)))
        }
        let total = items.reduce(CGFloat(0)) { $0 + $1.layoutSize.widthDimension.dimension } + CGFloat(max(0, items.count - 1)) * 12
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(max(1, total)), heightDimension: .absolute(height)),
            subitems: items.isEmpty ? [NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(1), heightDimension: .absolute(height)))] : items)
        group.interItemSpacing = .fixed(12)
        let built = NSCollectionLayoutSection(group: group)
        built.orthogonalScrollingBehavior = .continuous
        return built
    }

    private func gridSection(
        _ section: HomeListSection, columns: Int, width: CGFloat, margin: CGFloat, category: UIContentSizeCategory
    ) -> NSCollectionLayoutSection {
        let spacing: CGFloat = 12
        let localHinges = hinges.compactMap { hinge -> ClosedRange<CGFloat>? in
            let lower = hinge.lowerBound - margin
            let upper = hinge.upperBound - margin
            guard upper > 0, lower < width else { return nil }
            return lower...upper
        }
        let columnRanges = homeGridColumns(width: width, columns: columns, spacing: spacing, fold: localHinges.first)
        var frames: [CGRect] = []
        var y: CGFloat = 0
        let cards = section.items.filter { $0.kind != .showAll && $0.kind != .showLess }
        var row = 0
        while row * columnRanges.count < cards.count {
            let start = row * columnRanges.count
            let rowItems = Array(cards[start..<min(cards.count, start + columnRanges.count)])
            let rowHeight = rowItems.enumerated().map { index, item in
                HomeSessionCardCell.height(for: item, width: columnRanges[index].upperBound - columnRanges[index].lowerBound,
                                           category: category, hasImage: hasImage(item))
            }.max() ?? 0
            for (index, _) in rowItems.enumerated() {
                let range = columnRanges[index]
                frames.append(CGRect(x: range.lowerBound, y: y, width: range.upperBound - range.lowerBound, height: rowHeight))
            }
            y += rowHeight + spacing
            row += 1
        }
        for item in section.items where item.kind == .showAll || item.kind == .showLess {
            let height = HomeSessionCardCell.height(for: item, width: width, category: category, hasImage: false)
            frames.append(CGRect(x: 0, y: y, width: width, height: height))
            y += height + spacing
        }
        let total = max(1, y - spacing)
        let group = NSCollectionLayoutGroup.custom(
            layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(max(1, width)), heightDimension: .absolute(total))
        ) { _ in
            frames.map { NSCollectionLayoutGroupCustomItem(frame: $0) }
        }
        return NSCollectionLayoutSection(group: group)
    }

    // MARK: - Items

    public func indexPath(ofItemId id: String) -> IndexPath? {
        guard let dataSource, let found = snapshot.item(id: id) else { return nil }
        return dataSource.indexPath(for: found)
    }

    public func item(at indexPath: IndexPath) -> HomeListItem? {
        guard snapshot.sections.indices.contains(indexPath.section) else { return nil }
        let items = snapshot.sections[indexPath.section].items
        guard items.indices.contains(indexPath.item) else { return nil }
        return items[indexPath.item]
    }

    public func selectItem(atSection section: Int, item: Int) {
        guard let found = self.item(at: IndexPath(item: item, section: section)) else { return }
        handleSelect(found)
    }

    public func visibleCells() -> [HomeListCell] {
        collectionView.visibleCells.compactMap { $0 as? HomeListCell }
    }

    public func visibleCardCells() -> [HomeSessionCardCell] {
        collectionView.visibleCells.compactMap { $0 as? HomeSessionCardCell }
    }

    public func visibleAccessibilityLabels() -> [String] {
        collectionView.visibleCells.compactMap(\.accessibilityLabel)
    }

    private func rowId(of item: HomeListItem) -> String? {
        if let card = item.card { return card.sessionId }
        guard item.agent != nil || item.tree != nil else { return nil }
        return item.agent?.id ?? item.tree?.id
    }

    /// The computer a row belongs to (#835), so a scoped closure can resolve the right host.
    private func itemServerId(_ item: HomeListItem) -> String? {
        item.tree?.serverId ?? item.card?.serverId ?? item.agent?.hostId
    }

    /// What a session row can still do. `nil` from `openSessionState`: the row is not an open session, so there
    /// is nothing to close or keep. With no provider (previews, tests) every session row counts as open.
    private func openState(_ rowId: String, serverId: String? = nil) -> HomeOpenSessionState? {
        if let openSessionStateScoped { return openSessionStateScoped(serverId, rowId) }
        guard let openSessionState else { return HomeOpenSessionState(keptInBackground: false) }
        return openSessionState(rowId)
    }

    private func pinState(_ rowId: String, serverId: String?) -> HomePinMenuState? {
        if let homePinStateScoped { return homePinStateScoped(serverId, rowId) }
        return homePinState?(rowId)
    }

    private func reportSelect(_ selection: String, serverId: String?) {
        if let onSelectScoped { onSelectScoped(serverId, selection) } else { onSelect?(selection) }
    }

    /// Pins or unpins the row's target (the menu's `Pin to Home` / `Unpin from Home`).
    public func performSetHomePin(_ rowId: String, desired: Bool, serverId: String? = nil) {
        guard let state = pinState(rowId, serverId: serverId) else { return }
        onSetHomePin?(state, desired)
    }

    /// Toggles only the U16 background keep-alive of an open session; it never writes a pin.
    public func performSetBackgroundKeepAlive(_ rowId: String, desired: Bool, serverId: String? = nil) {
        if let onSetBackgroundKeepAliveScoped {
            onSetBackgroundKeepAliveScoped(serverId, rowId, desired)
        } else {
            onSetBackgroundKeepAlive?(rowId, desired)
        }
    }
    public func performClose(_ rowId: String, serverId: String? = nil) {
        if let onCloseScoped { onCloseScoped(serverId, rowId) } else { onClose?(rowId) }
    }
    public func performComputerAction(_ action: HomeComputerAction, machineId: String) {
        onComputerAction?(machineId, action)
    }

    private func computerMenuActions(machineId: String) -> [UIAction] {
        guard onComputerAction != nil else { return [] }
        return HomeComputerAction.allCases.map { action in
            UIAction(
                title: action.title, image: UIImage(systemName: action.symbol),
                attributes: action == .delete ? .destructive : []
            ) { [weak self] _ in
                self?.performComputerAction(action, machineId: machineId)
            }
        }
    }

    public func contextMenuActions(indexPath: IndexPath) -> [UIAction] {
        guard let item = item(at: indexPath) else { return [] }
        if item.kind == .computerHeader {
            return computerMenuActions(machineId: String(item.id.dropFirst("computer:".count)))
        }
        guard let rowId = rowId(of: item) else { return [] }
        let itemServerId = itemServerId(item)
        let helperCount = item.agent?.helperCount ?? item.tree?.helperCount ?? 0
        var actions: [UIAction] = []
        actions.append(UIAction(title: L10n.Home.open, image: UIImage(systemName: "arrow.up.forward.app")) { [weak self] _ in
            self?.reportSelect(item.selection ?? rowId, serverId: itemServerId)
        })
        let canRename = item.tree?.isFinished != true && (
            canRenameSession?(itemServerId, rowId) ?? !rowId.hasPrefix("push:")
        )
        if canRename {
            let currentTitle = item.agent?.title ?? item.tree?.title ?? item.card?.title ?? ""
            actions.append(UIAction(title: L10n.Common.rename, image: UIImage(systemName: "pencil")) { [weak self] _ in
                self?.onRenameSession?(rowId, itemServerId, currentTitle)
            })
        }
        actions.append(UIAction(title: L10n.Home.copyAddress, image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
            self?.onCopyAddress?(rowId)
        })
        if helperCount > 0, let helperId = item.agent?.id ?? item.tree?.id {
            actions.append(UIAction(title: L10n.Home.showHelpers, image: UIImage(systemName: "person.2")) { [weak self] _ in
                self?.toggleHelpers(helperId)
            })
        }
        // Phase 2 (#835): the bookmark action. `Pin to Home` / `Unpin from Home` (or `Pin session to Home` on a tmux
        // row) writes a target-level `HomePinState`; its subtitle says which end stores it.
        if let pin = pinState(rowId, serverId: itemServerId), pin.isPinnable {
            let title: String
            if pin.isPinned {
                title = L10n.Home.unpin
            } else if pin.isWindowRow {
                title = L10n.Home.pinSession
            } else {
                title = L10n.Home.pin
            }
            let action = UIAction(
                title: title, image: UIImage(systemName: pin.isPinned ? "pin.slash" : "pin")
            ) { [weak self] _ in self?.onSetHomePin?(pin, !pin.isPinned) }
            action.subtitle = pin.source == .hostHC
                ? L10n.Home.pinSynced(pin.hostName)
                : L10n.Home.pinLocalOnly
            actions.append(action)
        }
        if item.tree?.isFinished != true, let state = openState(rowId, serverId: itemServerId) {
            // Tab-level U16 keep-alive: a checkmark toggle with a connection icon, never a pin. It is independent of
            // the bookmark above and never writes one.
            if let kept = state.keptInBackground {
                actions.append(UIAction(
                    title: L10n.Home.keepInBackground,
                    image: UIImage(systemName: Self.backgroundKeepAliveSymbol), state: kept ? .on : .off
                ) { [weak self] _ in
                    self?.performSetBackgroundKeepAlive(rowId, desired: !kept, serverId: itemServerId)
                })
            }
            actions.append(UIAction(title: L10n.Common.close, image: UIImage(systemName: "xmark"), attributes: .destructive) { [weak self] _ in
                self?.performClose(rowId, serverId: itemServerId)
            })
        }
        return actions
    }

    public func contextMenuConfiguration(indexPath: IndexPath) -> UIContextMenuConfiguration? {
        guard !contextMenuActions(indexPath: indexPath).isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return UIMenu(title: "", children: []) }
            return UIMenu(title: "", children: self.contextMenuActions(indexPath: indexPath))
        }
    }

    /// The swipe closes an open session; keeping one in the background is a menu choice with a checkmark.
    public func trailingSwipeActions(indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard let item = item(at: indexPath), !Self.isCard(item.kind), item.tree?.isFinished != true,
              let rowId = rowId(of: item), openState(rowId, serverId: itemServerId(item)) != nil else { return nil }
        let serverId = itemServerId(item)
        let close = UIContextualAction(style: .destructive, title: L10n.Common.close) { [weak self] _, _, done in
            self?.performClose(rowId, serverId: serverId)
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [close])
    }

    /// #884: swipe right on a connected computer header → `Monitor` (Host Monitor in one gesture, no resting chrome).
    public func leadingSwipeActions(indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard let item = item(at: indexPath), item.kind == .computerHeader, item.isConnected, !item.asksToConnect,
              onComputerAction != nil else { return nil }
        let machineId = String(item.id.dropFirst("computer:".count))
        let monitor = UIContextualAction(style: .normal, title: L10n.Home.monitor) { [weak self] _, _, done in
            self?.performComputerAction(.hostMonitor, machineId: machineId)
            done(true)
        }
        monitor.image = UIImage(systemName: HomeComputerAction.hostMonitor.symbol)
        monitor.backgroundColor = theme.surfaceRaised.uiColor
        return UISwipeActionsConfiguration(actions: [monitor])
    }

    private func handleSelect(_ item: HomeListItem) {
        switch item.kind {
        case .listNote:
            break
        case .needsYouMore:
            var input = currentInput
            input.needsYouExpanded = true
            apply(input)
        case .showAll:
            expansion.setContinueExpanded(true)
            rebuild()
        case .showLess:
            expansion.setContinueExpanded(false)
            rebuild()
        case .emptyHome:
            onAddComputer?()
        case .reconnect:
            onConnectComputer?(String(item.id.dropFirst("reconnect:".count)))
        case .computerCard:
            onConnectComputer?(String(item.id.dropFirst("connect:".count)))
        case .computerHeader:
            let machineId = String(item.id.dropFirst("computer:".count))
            if item.asksToConnect {
                onConnectComputer?(machineId)
            } else {
                toggleMachine(machineId)
            }
        case .groupHeader:
            let key = String(item.id.dropFirst("group:".count))
            let rawKey = key.split(separator: "/").last.map(String.init) ?? key
            let collapsed = expansion.collapsedGroups.contains(rawKey) || expansion.collapsedGroups.contains(key)
            expansion.setGroupCollapsed(rawKey, !collapsed)
            if collapsed { expansion.setGroupCollapsed(key, false) }
            rebuild()
        case .otherTerminals:
            let key = String(item.id.dropFirst("group:".count))
            let rawKey = key.split(separator: "/").last.map(String.init) ?? key
            let expanded = expansion.expandedGroups.contains(key) || expansion.expandedGroups.contains(rawKey)
            expansion.setGroupExpanded(key, !expanded)
            if expanded { expansion.setGroupExpanded(rawKey, false) }
            rebuild()
        case .historyHeader:
            expansion.setHistoryExpanded(!expansion.historyExpanded)
            rebuild()
        case .helperSummary:
            if let rowId = item.agent?.id ?? item.tree?.id {
                toggleHelpers(rowId)
            } else if let convId = item.id.split(separator: ":").last.map(String.init) {
                toggleHelpers(convId)
            }
        case .hostNote:
            if let note = item.note {
                if note.canOpen { onOpenHostNote?(note.hostId) }
                onSelect?(note.hostId)
            }
        case .needsYouCard, .sessionCard, .startSessionCard:
            if let selection = item.selection { reportSelect(selection, serverId: itemServerId(item)) }
        case .needsYouRow, .recentRow, .agentRow, .treeRow, .helperRow:
            if let target = item.selection ?? item.agent?.id ?? item.tree?.id {
                reportSelect(target, serverId: itemServerId(item))
            }
        }
    }

    private func toggleMachine(_ machineId: String) {
        expansion.setExpanded(machineId, !expansion.isExpanded(machineId))
        onCollapsedMachinesChanged?(expansion.collapsedMachines)
        rebuild()
    }

    private func toggleHelpers(_ conversationId: String) {
        expansion.setHelperExpanded(conversationId, !expansion.expandedHelpers.contains(conversationId))
        rebuild()
    }
}

extension HomeListViewController: UICollectionViewDelegate {
    public func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        setScrolling(true)
    }

    public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { setScrolling(false) }
    }

    public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        setScrolling(false)
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        guard let item = item(at: indexPath) else { return }
        handleSelect(item)
    }

    public func collectionView(
        _ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        contextMenuConfiguration(indexPath: indexPath)
    }

    public func collectionView(
        _ collectionView: UICollectionView, trailingSwipeActionsConfigurationForItemAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        trailingSwipeActions(indexPath: indexPath)
    }

    public func collectionView(
        _ collectionView: UICollectionView, leadingSwipeActionsConfigurationForItemAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        leadingSwipeActions(indexPath: indexPath)
    }

    public func collectionView(
        _ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath
    ) {
        (cell as? HomeListCell)?.statusSpinner.stopAnimating()
        (cell as? HomeSessionCardCell)?.spinner.stopAnimating()
    }
}
#endif
