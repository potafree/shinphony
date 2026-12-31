import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// The scene's root: a navigation stack on iPhone, a sidebar + content split view elsewhere that UIKit collapses at
/// compact width. Theme changes recolour the existing views.
@MainActor
public final class ShellRootViewController: UIViewController, UISplitViewControllerDelegate {
    public let container: ShellContainer
    public private(set) var theme: ShinTheme
    public let list: UIViewController
    /// The built-in entry list; nil when the scene was given its own list.
    public let listController: ShellListViewController!
    public let listNavigationController = ShellNavigationController()
    public let contentNavigationController: ShellNavigationController
    public private(set) var splitController: UISplitViewController?

    /// True when the shell presents a single collapsed navigation stack (slab iPhones, or a split view collapsed to
    /// compact width such as folded Duo or narrow iPad Slide Over; #882).
    public var isCollapsed: Bool {
        guard container == .splitView else { return true }
        return splitController?.isCollapsed ?? (traitCollection.horizontalSizeClass == .compact)
    }

    public var isSidebarVisible: Bool {
        guard let splitController else { return false }
        return Self.sidebarVisible(collapsed: splitController.isCollapsed, displayMode: splitController.displayMode)
    }

    public static func sidebarVisible(collapsed: Bool, displayMode: UISplitViewController.DisplayMode) -> Bool {
        guard !collapsed else { return false }
        switch displayMode {
        case .oneBesideSecondary, .oneOverSecondary, .twoBesideSecondary, .twoOverSecondary,
             .twoDisplaceSecondary: return true
        default: return false
        }
    }

    public var onSidebarVisibilityChanged: ((Bool) -> Void)?
    private var lastSidebarVisibility: Bool?

    private func publishSidebarVisibility() {
        let visible = isSidebarVisible
        guard visible != lastSidebarVisibility else { return }
        lastSidebarVisibility = visible
        onSidebarVisibilityChanged?(visible)
    }

    /// When true, `contentNavigationController` hides its empty navigation bar while `contentRoot` is shown beside
    /// the sidebar (`!isCollapsed`). Terminal pages and pushed pages still control their own bar visibility (#882).
    public var hidesContentRootNavigationBarWhenExpanded: Bool {
        didSet {
            guard hidesContentRootNavigationBarWhenExpanded != oldValue else { return }
            contentNavigationController.updateBarVisibility(animated: false)
        }
    }

    private let entries: [ShellEntry]
    private let onThemeChoice: ((ShinThemeID) -> Void)?
    /// The detail column's root while no session is open: the app's Home dashboard (D4), or a blank canvas.
    public let contentRoot: UIViewController
    private var selectedEntry: String?
    private var pendingRestore: ShellRestorationState?
    private var folds: [ShellRect] = []

    /// The starting terminal page is retained by the coordinator until the departure commits.
    public var onReturnToList: ((UIViewController) -> Void)?
    public var onPopRecognizer: ((UIViewController, UIGestureRecognizer?) -> Void)?
    public var onInteractivePop: ((UIViewController, Bool) -> Void)?
    private weak var terminalPage: UIViewController?
    public var hasTerminalPresentation: Bool { terminalPage != nil }
    public var onVisibleTerminalChanged: (() -> Void)?
    private var awaitingTerminalArrival = false
    private var navigationGeneration = 0
    private var publishedGeneration = 0
    private var publishedTerminal: ObjectIdentifier?
    private var arrivalProbe: TerminalArrivalProbe?
    private var observingArrivalGeneration: Int?
    // The headless Catalyst suite can drive window arrival without instantiating a UIWindow/NSApplication.
    var terminalHasWindow: (UIViewController) -> Bool = { $0.viewIfLoaded?.window != nil }

    public var hasPendingTerminalTransition: Bool {
        awaitingTerminalArrival || returningPage != nil || frozenPage != nil
    }

    private func expectTerminal(_ page: UIViewController?) {
        navigationGeneration += 1
        terminalPage = page
        awaitingTerminalArrival = page != nil
        observingArrivalGeneration = nil
        arrivalProbe?.removeFromSuperview()
        arrivalProbe = nil
        if let page {
            let probe = TerminalArrivalProbe(frame: .zero)
            let generation = navigationGeneration
            probe.isHidden = true
            probe.isUserInteractionEnabled = false
            probe.accessibilityElementsHidden = true
            probe.onWindowArrival = { [weak self, weak page] in
                guard let self, let page, self.terminalPage === page,
                      self.navigationGeneration == generation else { return }
                self.settleArrivals()
            }
            arrivalProbe = probe
            page.view.addSubview(probe)
        }
    }

    private func publishVisibleTerminal() {
        guard !hasPendingTerminalTransition else { return }
        if let terminalPage, !isPresentingTerminal(terminalPage) { return }
        let identity = terminalPage.map(ObjectIdentifier.init)
        guard publishedGeneration != navigationGeneration || publishedTerminal != identity else { return }
        publishedGeneration = navigationGeneration
        publishedTerminal = identity
        onVisibleTerminalChanged?()
    }
    private weak var returningPage: UIViewController?
    private weak var frozenPage: UIViewController?
    private weak var popRecognizer: UIGestureRecognizer?
    private var suppressedContentPop: [ObjectIdentifier: ContentPopState] = [:]
    private var pendingArrivals: [Arrival] = []

    private struct Arrival {
        weak var page: UIViewController?
        let continuation: CheckedContinuation<Bool, Never>
    }

    private struct ContentPopState {
        weak var recognizer: UIGestureRecognizer?
        let wasEnabled: Bool
    }

    public init(
        theme: ShinTheme,
        container: ShellContainer,
        entries: [ShellEntry],
        onThemeChoice: ((ShinThemeID) -> Void)? = nil
    ) {
        self.theme = theme
        self.container = container
        self.entries = entries
        self.onThemeChoice = onThemeChoice
        let entryList = ShellListViewController(theme: theme, entries: entries)
        listController = entryList
        list = entryList
        contentRoot = ShellBlankContentViewController(theme: theme)
        contentNavigationController = container == .splitView ? ShellNavigationController() : listNavigationController
        hidesContentRootNavigationBarWhenExpanded = false
        super.init(nibName: nil, bundle: nil)
        entryList.onSelect = { [weak self] entry in self?.showEntry(id: entry.id, animated: true) }
        configureNavigation()
    }

    /// A scene whose list page is `list`; pages are shown with `showPage`. On iPad `placeholder` (the Home dashboard)
    /// fills the detail column until a session opens; there is no empty "open a session" page (D4).
    public init(theme: ShinTheme, container: ShellContainer, list: UIViewController, placeholder: UIViewController? = nil) {
        self.theme = theme
        self.container = container
        entries = []
        onThemeChoice = nil
        listController = nil
        self.list = list
        contentRoot = placeholder ?? ShellBlankContentViewController(theme: theme)
        contentNavigationController = container == .splitView ? ShellNavigationController() : listNavigationController
        hidesContentRootNavigationBarWhenExpanded = placeholder != nil
        super.init(nibName: nil, bundle: nil)
        configureNavigation()
    }

    private func configureNavigation() {
        listNavigationController.setViewControllers([list], animated: false)
        listNavigationController.onVisiblePageChanged = { [weak self] in self?.navigationChanged() }
        contentNavigationController.onVisiblePageChanged = { [weak self] in self?.navigationChanged() }
        if container == .splitView {
            contentNavigationController.hidesBarForPage = { [weak self] page in
                guard let self, self.hidesContentRootNavigationBarWhenExpanded else { return false }
                return page === self.contentRoot && !self.isCollapsed
            }
            contentNavigationController.setViewControllers([contentRoot], animated: false)
            contentNavigationController.onReturnToRoot = { [weak self] in self?.selectedEntry = nil }
        } else {
            listNavigationController.onReturnToRoot = { [weak self] in self?.selectedEntry = nil }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        let child: UIViewController
        if container == .splitView {
            let split = UISplitViewController(style: .doubleColumn)
            split.preferredSplitBehavior = .tile
            split.preferredDisplayMode = .oneBesideSecondary
            split.presentsWithGesture = false
            split.delegate = self
            split.setViewController(listNavigationController, for: .primary)
            split.setViewController(contentNavigationController, for: .secondary)
            splitController = split
            child = split
        } else {
            child = listNavigationController
        }
        addChild(child)
        child.view.frame = view.bounds
        child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(child.view)
        child.didMove(toParent: self)
        apply(theme: theme)
        if let state = pendingRestore {
            pendingRestore = nil
            restore(state)
        }
        registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (self: Self, _: UITraitCollection) in
            self.contentNavigationController.updateBarVisibility(animated: false)
            self.refreshInteractivePopPolicy()
        }
        contentNavigationController.updateBarVisibility(animated: false)
        refreshInteractivePopPolicy()
        applyFolds()
    }

    override public func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        publishSidebarVisibility()
        applyFolds()
        contentNavigationController.updateBarVisibility(animated: false)
        refreshInteractivePopPolicy()
        if transitionCoordinator == nil && contentNavigationController.transitionCoordinator == nil {
            settleArrivals()
        }
    }


    public override var preferredStatusBarStyle: UIStatusBarStyle {
        theme.isDark ? .lightContent : .darkContent
    }

    public func apply(theme: ShinTheme) {
        self.theme = theme
        overrideUserInterfaceStyle = theme.isDark ? .dark : .light
        setNeedsStatusBarAppearanceUpdate()
        listController?.navigationItem.trailingItemGroups = [ShellBarItems.group([themeMenuItem()], priority: .low)]
        guard isViewLoaded else { return }
        view.backgroundColor = theme.frame.uiColor
        var navigations = [listNavigationController]
        if contentNavigationController !== listNavigationController {
            navigations.append(contentNavigationController)
        }
        for navigation in navigations {
            navigation.apply(theme: theme)
            for controller in navigation.viewControllers {
                (controller as? ShellThemeable)?.apply(theme: theme)
            }
        }
    }

    public func choose(theme id: ShinThemeID) {
        apply(theme: id.theme)
        onThemeChoice?(id)
    }

    public func showEntry(id: String, animated: Bool) {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        selectedEntry = entry.id
        let content = entry.makeContent()
        if container == .splitView {
            contentNavigationController.setViewControllers([content], animated: false)
            splitController?.show(.secondary)
        } else {
            listNavigationController.setViewControllers([list, content], animated: animated)
        }
    }

    @discardableResult
    public func showTerminal(_ content: UIViewController, title: String, animated: Bool) -> ShellTerminalPageViewController {
        let page = ShellTerminalPageViewController(title: title, content: content)
        page.apply(theme: theme)
        expectTerminal(page)
        if container == .splitView, contentNavigationController.viewControllers.first === contentRoot {
            contentNavigationController.setViewControllers([page], animated: false)
            splitController?.show(.secondary)
        } else {
            contentNavigationController.pushViewController(page, animated: animated)
        }
        syncFolds(into: page)
        refreshInteractivePopPolicy()
        return page
    }

    /// Shows `page` in the content column, replacing the one there (pushed over the list on iPhone). A page that draws its own top bar
    /// hides the system navigation bar while it is on top.
    public func showPage(_ page: UIViewController, drawsOwnTopBar: Bool, animated: Bool) {
        let navigation = contentNavigationController
        expectTerminal(drawsOwnTopBar ? page : nil)
        navigation.markOwnTopBar(page, drawsOwnTopBar)
        if container == .splitView {
            let isPeerSwitch = drawsOwnTopBar
                && navigation.topViewController.map { $0 !== page && navigation.isTerminalPage($0) } == true
            let secondaryAlreadyVisible = isPeerSwitch
                && splitController?.isCollapsed == true
                && navigation.topViewController.map(terminalHasWindow) == true
            navigation.setViewControllers([page], animated: isPeerSwitch ? animated : false)
            if !secondaryAlreadyVisible {
                splitController?.show(.secondary)
            }
        } else if navigation.topViewController === page, terminalHasWindow(page) {
            // A page that is the top but is not in a window was left detached; it must still be shown again.
            settleArrivals()
            return
        } else if let list = navigation.viewControllers.first, navigation.viewControllers.count > 1 {
            // Switching sessions replaces the page over the list: pushing each one piled them up, and going back to
            // an earlier session pushed a page already in the stack, which UIKit aborts on (NR-98d, B2).
            navigation.setViewControllers([list, page], animated: animated)
        } else {
            navigation.pushViewController(page, animated: animated)
        }
        refreshInteractivePopPolicy()
        if activeTransition(of: page) == nil { settleArrivals() }
    }

    /// Empties the detail column when `page` is the session shown there; closing a background session leaves the one on
    /// screen alone. A phone keeps its stack: its list is the page below, so there is nothing to empty.
    public func closePage(_ page: UIViewController, animated: Bool = true) {
        guard container == .splitView, contentNavigationController.viewControllers.contains(page) else { return }
        showEmptyContent(animated: animated)
    }

    public func showEmptyContent(animated: Bool) {
        guard container == .splitView else { return }
        expectTerminal(nil)
        contentNavigationController.setViewControllers([contentRoot], animated: animated)
        if !isCollapsed {
            splitController?.show(.secondary)
        }
        refreshInteractivePopPolicy()
    }

    public var restorationState: ShellRestorationState {
        guard let selectedEntry else { return .initial }
        return ShellRestorationState(selectedEntry: selectedEntry, showsContent: true)
    }

    public func restore(_ state: ShellRestorationState) {
        guard isViewLoaded else {
            pendingRestore = state
            return
        }
        guard state.showsContent, let id = state.selectedEntry, entries.contains(where: { $0.id == id }) else { return }
        showEntry(id: id, animated: false)
    }

    public func updateFolds(_ localFolds: [ShellRect]) {
        folds = localFolds
        applyFolds()
    }

    func syncFolds(into page: ShellTerminalPageViewController) {
        guard isViewLoaded else { return }
        page.setFolds(folds, in: view)
    }

    public func splitViewController(
        _ svc: UISplitViewController,
        topColumnForCollapsingToProposedTopColumn proposedTopColumn: UISplitViewController.Column
    ) -> UISplitViewController.Column {
        ShellLayout.topColumnWhenCollapsing(contentShowsSession: contentShowsSession).splitColumn
    }

    public func splitViewControllerDidCollapse(_ svc: UISplitViewController) {
        publishSidebarVisibility()
        contentNavigationController.updateBarVisibility(animated: false)
        refreshInteractivePopPolicy()
        settleArrivals()
    }

    public func splitViewControllerDidExpand(_ svc: UISplitViewController) {
        publishSidebarVisibility()
        contentNavigationController.updateBarVisibility(animated: false)
        refreshInteractivePopPolicy()
        settleArrivals()
    }

    public func splitViewController(_ svc: UISplitViewController, willChangeTo displayMode: UISplitViewController.DisplayMode) {
        let visible = Self.sidebarVisible(collapsed: svc.isCollapsed, displayMode: displayMode)
        guard visible != lastSidebarVisibility else { return }
        lastSidebarVisibility = visible
        onSidebarVisibilityChanged?(visible)
    }

    /// Called from the injected list's appearance callback, including the split's outer navigation transition.
    public func observeListAppearance() {
        guard isCollapsed, !awaitingTerminalArrival, let source = terminalPage, returningPage == nil else { return }
        if let coordinator = activeTransition(of: list) ?? activeTransition(of: source) {
            if observeReturn(from: source, coordinator: coordinator) { return }
        }
        if frozenPage == nil { completeReturnToList(from: source, cancelled: false) }
    }

    private func activeTransition(of page: UIViewController) -> (any UIViewControllerTransitionCoordinator)? {
        var ancestor: UIViewController? = page
        while let candidate = ancestor {
            if let coordinator = candidate.transitionCoordinator { return coordinator }
            ancestor = candidate.parent
        }
        return nil
    }

    private func observeReturn(from source: UIViewController, coordinator: any UIViewControllerTransitionCoordinator) -> Bool {
        returningPage = source
        if coordinator.isInteractive { beginInteractivePop(from: source) }
        let registered = coordinator.animate(alongsideTransition: nil) { [weak self, weak source] context in
            guard let self, let source else { return }
            self.completeReturnToList(from: source, cancelled: context.isCancelled)
        }
        if !registered { returningPage = nil }
        return registered
    }

    /// The explicit Back button follows the same departure path as native pop.
    public func returnToList(animated: Bool) {
        if !isCollapsed {
            if let source = terminalPage { completeReturnToList(from: source, cancelled: false) }
            showEmptyContent(animated: animated)
            return
        }
        if let splitController {
            splitController.show(.primary)
        } else {
            listNavigationController.popToRootViewController(animated: animated)
        }
        if returningPage == nil, let source = terminalPage {
            observeListAppearance()
            if returningPage == nil && frozenPage == nil { completeReturnToList(from: source, cancelled: false) }
        }
    }

    /// The one outcome handler. A duplicate completion or a stale source cannot clear a newer page.
    public func completeReturnToList(from source: UIViewController, cancelled: Bool) {
        if returningPage === source { returningPage = nil }
        if frozenPage === source {
            frozenPage = nil
            onInteractivePop?(source, false)
        }
        guard terminalPage === source else { settleArrivals(); return }
        if cancelled {
            contentNavigationController.updateBarVisibility(animated: false)
            refreshInteractivePopPolicy()
            navigationGeneration += 1
            settleArrivals()
            return
        }
        expectTerminal(nil)
        selectedEntry = nil
        onReturnToList?(source)
        settleArrivals()
        if container == .splitView, isCollapsed {
            contentNavigationController.setViewControllers([contentRoot], animated: false)
        }
        refreshInteractivePopPolicy()
    }

    /// Wait for UIKit's presentation completion before a return flow closes its child or a push presents a question.
    public func confirmTerminalArrival(_ page: UIViewController) async -> Bool {
        guard terminalPage === page else { return false }
        if isPresentingTerminal(page), !hasPendingTerminalTransition { return true }
        return await withCheckedContinuation { continuation in
            waitForArrival(page, continuation: continuation)
            settleArrivals()
        }
    }

    /// A new navigation intent supersedes a still-deferred presentation.
    public func cancelPendingArrivals() {
        let pending = pendingArrivals
        pendingArrivals.removeAll()
        for arrival in pending { arrival.continuation.resume(returning: false) }
    }

    private func waitForArrival(_ page: UIViewController, continuation: CheckedContinuation<Bool, Never>) {
        guard terminalPage === page, viewIfLoaded?.window != nil else {
            continuation.resume(returning: false)
            return
        }
        pendingArrivals.append(Arrival(page: page, continuation: continuation))
    }

    private func settleArrivals(confirmedNavigation: Bool = false) {
        if awaitingTerminalArrival, let page = terminalPage, isPresentingTerminal(page) {
            if !confirmedNavigation, let transition = activeTransition(of: page) {
                let generation = navigationGeneration
                if observingArrivalGeneration != generation {
                    observingArrivalGeneration = generation
                    let registered = transition.animate(alongsideTransition: nil) { [weak self, weak page] _ in
                        guard let self, let page, self.terminalPage === page,
                              self.navigationGeneration == generation else { return }
                        self.observingArrivalGeneration = nil
                        self.settleArrivals(confirmedNavigation: true)
                    }
                    if !registered { observingArrivalGeneration = nil }
                }
            }
            if observingArrivalGeneration == nil || confirmedNavigation {
                awaitingTerminalArrival = false
                observingArrivalGeneration = nil
                arrivalProbe?.removeFromSuperview()
                arrivalProbe = nil
            }
        }
        var deferred: [Arrival] = []
        let pending = pendingArrivals
        pendingArrivals.removeAll()
        for arrival in pending {
            guard let page = arrival.page, terminalPage === page else {
                arrival.continuation.resume(returning: false)
                continue
            }
            if !hasPendingTerminalTransition, isPresentingTerminal(page) {
                arrival.continuation.resume(returning: true)
            } else {
                deferred.append(arrival)
            }
        }
        pendingArrivals.append(contentsOf: deferred)
        publishVisibleTerminal()
    }

    public func isPresentingTerminal(_ page: UIViewController?) -> Bool {
        guard let page, terminalPage === page, terminalHasWindow(page) else { return false }
        return frozenPage === page || visibleNavigationAncestors(of: page) != nil
    }

    private func navigationChanged() {
        if isCollapsed, !awaitingTerminalArrival, returningPage == nil, let source = terminalPage,
           container == .navigationStack, listNavigationController.topViewController === list {
            completeReturnToList(from: source, cancelled: false)
        }
        refreshInteractivePopPolicy()
        settleArrivals(confirmedNavigation: true)
    }

    /// Follow the visible containment chain, including UIKit's compact split navigation owner.
    private func visibleNavigationAncestors(of page: UIViewController) -> [UINavigationController]? {
        var navigations: [UINavigationController] = []
        var child = page
        while let parent = child.parent {
            if let navigation = parent as? UINavigationController {
                guard navigation.topViewController === child else { return nil }
                navigations.append(navigation)
            }
            child = parent
        }
        return navigations
    }

    private func refreshInteractivePopPolicy() {
        guard isViewLoaded, frozenPage == nil, returningPage == nil else { return }
        let ancestors = terminalPage.flatMap { visibleNavigationAncestors(of: $0) } ?? []
        var active: Set<ObjectIdentifier> = []
        if #available(iOS 26.0, *) {
            for navigation in ancestors {
                guard let recognizer = navigation.interactiveContentPopGestureRecognizer else { continue }
                let id = ObjectIdentifier(recognizer)
                active.insert(id)
                if suppressedContentPop[id] == nil {
                    suppressedContentPop[id] = ContentPopState(recognizer: recognizer, wasEnabled: recognizer.isEnabled)
                }
                if recognizer.isEnabled { recognizer.isEnabled = false }
            }
        }
        for id in suppressedContentPop.keys where !active.contains(id) {
            if let state = suppressedContentPop.removeValue(forKey: id) {
                state.recognizer?.isEnabled = state.wasEnabled
            }
        }
        let recognizer = isCollapsed ? ancestors.first(where: { $0.viewControllers.count > 1 })?.interactivePopGestureRecognizer : nil
        if popRecognizer !== recognizer {
            popRecognizer?.removeTarget(self, action: #selector(popGestureChanged(_:)))
            popRecognizer = recognizer
            recognizer?.addTarget(self, action: #selector(popGestureChanged(_:)))
        }
        if let terminalPage { onPopRecognizer?(terminalPage, recognizer) }
    }

    @objc private func popGestureChanged(_ gesture: UIGestureRecognizer) {
        if gesture.state == .began, let source = terminalPage {
            beginInteractivePop(from: source)
        } else if gesture.state == .cancelled || gesture.state == .failed || gesture.state == .ended {
            guard returningPage == nil, let source = frozenPage else { return }
            if let coordinator = activeTransition(of: source) ?? activeTransition(of: list),
               observeReturn(from: source, coordinator: coordinator) { return }
            let listVisible = list.viewIfLoaded?.window != nil &&
                (container == .navigationStack ? listNavigationController.topViewController === list : source.viewIfLoaded?.window == nil)
            completeReturnToList(from: source, cancelled: gesture.state != .ended || !listVisible)
        }
    }

    private func beginInteractivePop(from source: UIViewController) {
        guard frozenPage == nil else { return }
        frozenPage = source
        onPopRecognizer?(source, popRecognizer)
        onInteractivePop?(source, true)
    }

    private var contentShowsSession: Bool {
        contentNavigationController.viewControllers.contains {
            $0 is ShellTerminalPageViewController || contentNavigationController.drawsOwnTopBar($0)
        }
    }

    private func applyFolds() {
        guard isViewLoaded else { return }
        if let split = splitController {
            if let book = ShellFold.bookSidebar(folds: folds, left: 0, width: view.bounds.width) {
                if split.minimumPrimaryColumnWidth != book.sidebar {
                    split.minimumPrimaryColumnWidth = book.sidebar
                }
                if split.preferredPrimaryColumnWidth != book.sidebar {
                    split.preferredPrimaryColumnWidth = book.sidebar
                }
                if split.maximumPrimaryColumnWidth != book.sidebar {
                    split.maximumPrimaryColumnWidth = book.sidebar
                }
                let gap = CGFloat(book.gap)
                if contentNavigationController.additionalSafeAreaInsets.left != gap {
                    contentNavigationController.additionalSafeAreaInsets.left = gap
                }
            } else {
                if split.minimumPrimaryColumnWidth != UISplitViewController.automaticDimension {
                    split.minimumPrimaryColumnWidth = UISplitViewController.automaticDimension
                }
                if split.preferredPrimaryColumnWidth != UISplitViewController.automaticDimension {
                    split.preferredPrimaryColumnWidth = UISplitViewController.automaticDimension
                }
                if split.maximumPrimaryColumnWidth != UISplitViewController.automaticDimension {
                    split.maximumPrimaryColumnWidth = UISplitViewController.automaticDimension
                }
                if contentNavigationController.additionalSafeAreaInsets.left != 0 {
                    contentNavigationController.additionalSafeAreaInsets.left = 0
                }
            }
        } else if contentNavigationController.additionalSafeAreaInsets.left != 0 {
            contentNavigationController.additionalSafeAreaInsets.left = 0
        }
        for page in contentNavigationController.viewControllers.compactMap({ $0 as? ShellTerminalPageViewController }) {
            page.setFolds(folds, in: view)
        }
    }

    private func themeMenuItem() -> UIBarButtonItem {
        let current = ShinThemeID.matching(theme)
        let actions = ShinThemeID.builtIns.map { id in
            UIAction(title: id.label, state: id == current ? .on : .off) { [weak self] _ in
                self?.choose(theme: id)
            }
        }
        let item = UIBarButtonItem(image: UIImage(systemName: "circle.lefthalf.filled"), menu: UIMenu(children: actions))
        item.accessibilityLabel = L10n.Shell.appearance
        return item
    }
}
/// Window attachment is independent of the navigation controller's didShow callback
/// when a modal or collapsed split temporarily delays UIKit's containment.
@MainActor
private final class TerminalArrivalProbe: UIView {
    var onWindowArrival: (() -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.onWindowArrival?() }
    }
}
#endif
