import AppCore
import AppShell
import AppWiring
import FilesUI
import HomeUI
import Inventory
import MigrationUI
import ServerUI
import SettingsUI
import ShinRouting
import ShinConnect
import ShinDesign
import ShinKit
import ShinL10n
import ShinModels
import ShinNotify
import ShinStore
import ShinTrace
import TerminalCore
import TerminalRenderer
import TerminalScreen
import TerminalUI
import UIKit
import os

/// The one path of the app: the home list, a row tap, `ensureConnected(.interactive)` through the registry, the
/// terminal page. Also the pages around it: add or edit a computer, import a key, the failure page.
@MainActor
final class AppCoordinator {
    let shell: ShellRootViewController
    let home: HomeListViewController
    /// R2a (D4): the iPad detail column's Home dashboard (Needs You + Continue Working cards).
    let dashboard: HomeListViewController
    let prompts = AppPrompts()
    private(set) var theme: ShinTheme
    var services: AppServices?
    var servers: [ServerProfile] = [] {
        didSet {
            let byID = Dictionary(uniqueKeysWithValues: servers.map { ($0.id, $0) })
            for old in oldValue where byID[old.id] != old {
                HerdrTreeStore.shared.markServerStale(old.id)
                railVerifiedTargets[old.id] = nil
            }
        }
    }
    var snapshot = RegistrySnapshot()
    var discovered: [String: TreeDiscovery] = [:]
    /// #913: helper tabs opened from the helpers viewer (off Home, with their parent) and the open viewer.
    var helperTabs = HerdrHelperTabs()
    var helpersViewer: AppHelpersViewer?
    var pendingParentReturn: Task<Void, Never>?
    /// #898: the open lazy-history overlay per hc session id.
    var hcHistories: [String: AppHcHistory] = [:]
    /// #884/#913: the app lifecycle for the Host Monitor and helpers pollers (NR05).
    var appLifecycle: ShellLifecyclePhaseSource?
    /// #732: the computers the pool reports live or resuming, kept from `ConnectionPool.reachabilityUpdates()`.
    private var liveServers: Set<String> = []
    private var sentVisibleSession: String?
    private var asksToConnect: Set<String> = []
    /// #740: computers whose connect the person started and that has not ended; Home says "Connecting…" at once.
    private var connectingComputers: Set<String> = []
    /// #740: by computer id, the cause of the last failed round of Home's connect while it goes on.
    private var retryingComputers: [String: ConnectFailure] = [:]
    /// #740: by computer id, why its last connect or read failed.
    private var connectFailures: [String: ConnectFailure] = [:]
    private var retryWatch: Task<Void, Never>?
    private(set) var tree = ConversationTree()
    /// The Needs You tree ids of the last render (the switcher's Recent order).
    private var needsYouIds: Set<String> = []
    private var railUrgentEntries: [AgentEntry] = []
    fileprivate var railVerifiedTargets: [String: [RemoteSessionTarget]] = [:]
    private var railReportedEnds: [String: Int] = [:]
    private var railPreviewGenerations: [String: Int] = [:]
    var pages: [String: (page: TerminalPageViewController, link: TerminalPageLink, terminal: Terminal, renderer: TerminalRenderer)] = [:]
    private var watcher: Task<Void, Never>?
    private var liveWatch: Task<Void, Never>?
    private var discoveryWatch: Task<Void, Never>?
    private var returns: Task<Void, Never>?
    private var keepAliveWatch: Task<Void, Never>?
    private var sentHomeVisible: Bool?
    private var history = FocusHistory()
    weak var window: UIWindow?
    private var keyBar = KeyBarSettingsSnapshot.defaults
    private var keyBarObserver: NSObjectProtocol?
    private let appearance = TerminalAppearanceFanout(current: TerminalAppearance())
    private let frameRateFanout = TerminalFrameRateFanout()
    private let launchRecovery = LaunchRecovery()
    private var terminalSettings: TerminalAppearanceSettingsModel?
    private var appSettings: AppearanceSettingsModel?
    var backgroundKeepAliveSettings: BackgroundKeepAliveSettingsModel?
    var notificationPreviewSettings: NotificationPreviewSettingsModel?
    var terminalFrameRateSettings: TerminalFrameRateSettingsModel?
    private let themeApplier = AppThemeApplier()
    private var homeMenuProxies: [ObjectIdentifier: HomeComputerMenuProxy] = [:]
    private var renamer: AppSessionRenamer?
    private var needsYou = NeedsYouFeed()
    private var addButtonKind: HomeAddButton?
    private var addItem: UIBarButtonItem?
    private var dashboardAddItem: UIBarButtonItem?
    private var settingsItems: (home: UIBarButtonItem, dashboard: UIBarButtonItem)?
    /// R2c: per-session terminal snapshots for Home's cards (Caches/SessionSnapshots).
    let snapshotStore: SessionSnapshotStore
    /// #811: the Home adapter that resolves canonical and pre-#810 snapshot keys.
    let snapshots: HomeSessionSnapshots
    /// #811: the synchronous `snapshotTimes` map, so Home draws real cards on frame 0.
    let homeSnapshotCache = HomeSnapshotHotCache()
    /// #811: the 1 Hz dirty-frame refresher for Home's live snapshot cards.
    let liveSnapshots = HomeLiveSnapshotRefresher()
    let quickSwitcher = QuickSwitcherAppWiring()
    lazy var quickRail = AppQuickSwitcherRail(theme: theme)
    private var railPreviewEntries: [String: HomeSnapshotHotCache.Entry] = [:]
    private var railPreviews: [String: QuickSwitcherRailPreview] = [:]
    var helperLineages: [String: HerdrLineage] = [:]
    /// #811: the tap router that pushes the terminal page before any network await.
    var immediateOpen: ImmediateOpenRouter?
    /// #811: true while the app phase is `.active`; the live refresher pauses otherwise.
    fileprivate var lifecycleActive = true
    /// #811: true while Home's list is dragging or decelerating, so the live refresher pauses.
    private var homeScrolling = false
    /// Settings › Home layout (Cards / List), loaded with the preferences.
    private var homeLayout: HomeLayoutSettingsModel?
    private var languageSettings: LanguageSettingsModel?
    /// #748: Home's collapsed computers across launches (`conversationTree.collapsedGroups`), loaded with the
    /// preferences.
    private var homeExpansion: HomeExpansionModel?
    private let capsule: NeedsYouCapsuleViewController
    private weak var switcher: SessionSwitcherViewController?
    /// F3b: true only while the background setting keeps *pinned* sessions; Home offers "Keep in background" then.
    /// (The scope has no native settings page yet; it comes from a migrated Flutter setting.)
    private var keepsPinnedInBackground = false
    /// Phase 2 (#835): the local Home pin records last read from `HomePinStore`, injected into Home on render.
    private var homePinRecords: [HomePinRecord] = []
    private var sessionCustomTitles: [String: [String: String]] = [:]
    /// NR-80: the full-page recovery screen when U1 server profiles are unreadable as a whole.
    private var migrationPage: MigrationUnreadableViewController?
    /// The open Settings stack, so an Appearance change can recolour it (F2b #752).
    weak var settingsNavigation: UINavigationController?
    /// NR-99: pairing, links, notification taps, Live Activity and onboarding state (AppM4.swift).
    let m4 = AppM4State()
    /// NR-100: M5 tool, overlay and settings state (AppM5.swift).
    let m5 = AppM5State()
    /// NR-87/88/89: Remote screen state (AppScreen.swift).
    let screen = AppScreenState()

    init(theme: ShinTheme, container: ShellContainer) {
        let snapshotStore = SessionSnapshotStore()
        self.snapshotStore = snapshotStore
        snapshots = HomeSessionSnapshots(store: snapshotStore)
        self.theme = theme
        home = HomeListViewController(theme: theme)
        dashboard = HomeListViewController(theme: theme, presentation: .dashboard)
        capsule = NeedsYouCapsuleViewController(theme: theme)
        home.title = L10n.Home.title
        home.view.accessibilityIdentifier = AppIdentifiers.home
        dashboard.title = L10n.Home.title
        dashboard.view.accessibilityIdentifier = AppIdentifiers.dashboard
        shell = ShellRootViewController(
            theme: theme, container: container, list: home,
            placeholder: container == .splitView ? dashboard : nil)
        prompts.host = shell
        prompts.theme = theme
        for list in [home, dashboard] {
            list.onSelect = { [weak self] id in self?.select(id) }
            list.onAddComputer = { [weak self] in self?.startPairing() }
            list.onRefresh = { [weak self] in self?.refresh() }
            list.onClose = { [weak self] id in self?.closeRow(id) }
            list.onCopyAddress = { [weak self] id in self?.copyAddress(of: id) }
            list.onRenameSession = { [weak self] rowId, serverId, currentTitle in
                self?.promptRenameHomeRow(rowId: rowId, serverId: serverId, currentTitle: currentTitle)
            }
            list.canRenameSession = { [weak self] serverId, rowId in
                guard let self else { return false }
                return HomeRenameResolver.resolve(
                    rowId: rowId, serverId: serverId, tree: self.tree,
                    sessions: self.snapshot.sessions, servers: self.servers,
                    agentEntries: self.renameAgentEntries()) != nil
            }
            list.openSessionState = { [weak self] id in self?.openSessionState(ofRow: id) }
            list.homePinState = { [weak self] id in self?.homePinState(ofRow: id) }
            list.onSetHomePin = { [weak self] state, desired in self?.setHomePin(state, desired: desired) }
            list.onSetBackgroundKeepAlive = { [weak self] id, desired in
                self?.setBackgroundKeepAlive(row: id, desired: desired)
            }
            // #835 server-scoped variants (they win over the unscoped closures above): two hosts can share a raw
            // tmux / hc id, so the row's own computer must carry the route and the pin state.
            list.onSelectScoped = { [weak self] serverId, id in self?.select(id, serverId: serverId) }
            list.openSessionStateScoped = { [weak self] serverId, id in
                self?.openSessionState(ofRow: id, serverId: serverId)
            }
            list.homePinStateScoped = { [weak self] serverId, id in
                self?.homePinState(ofRow: id, serverId: serverId)
            }
            list.onSetBackgroundKeepAliveScoped = { [weak self] serverId, id, desired in
                self?.setBackgroundKeepAlive(row: id, desired: desired, serverId: serverId)
            }
            list.onCloseScoped = { [weak self] serverId, id in self?.closeRow(id, serverId: serverId) }
            list.onComputerAction = { [weak self] id, action in self?.computerAction(action, serverID: id) }
            list.onConnectComputer = { [weak self] id in self?.connectComputer(id) }
            list.onNewSession = { [weak self] in self?.newSessionFromKeyboard() }
            list.onWillAppear = { [weak self, weak list] in
                guard let self else { return }
                self.installHomeMenuProxies()
                // The shell retains the starting page and observes the real transition completion.
                let hadTerminal = self.shell.hasTerminalPresentation
                if list === self.home { self.shell.observeListAppearance() }
                if !hadTerminal || !self.shell.isCollapsed {
                    DispatchQueue.main.async {
                        self.liveSnapshots.reconsider()
                        self.syncDiscoveryVisibility()
                    }
                }
            }
            list.snapshots = snapshots
        }
        home.onScrollStateChanged = { [weak self] scrolling in
            self?.homeScrolling = scrolling
            self?.liveSnapshots.reconsider()
        }
        dashboard.onScrollStateChanged = { [weak self] _ in self?.liveSnapshots.reconsider() }
        installLiveSnapshots()
        shell.onReturnToList = { [weak self] source in
            guard let self else { return }
            if let id = self.pages.first(where: { $0.value.page === source })?.key {
                self.captureSnapshot(of: id)
            }
            self.quickRail.detach()
            self.immediateOpen?.didReturnHome()
            DispatchQueue.main.async {
                self.syncVisibleSession()
                self.liveSnapshots.reconsider()
                self.syncDiscoveryVisibility()
            }
        }
        shell.onVisibleTerminalChanged = { [weak self] in
            guard let self else { return }
            self.syncVisibleSession(forceProjectionRefresh: true)
            self.syncDiscoveryVisibility()
            self.liveSnapshots.reconsider()
        }
        shell.onSidebarVisibilityChanged = { [weak self] visible in
            guard let self else { return }
            self.quickRail.updateGeometry(coordinator: self, sidebarVisible: visible)
        }
        shell.onPopRecognizer = { page, recognizer in
            (page as? TerminalPageViewController)?.terminalView.coordinateInteractivePop(with: recognizer)
        }
        shell.onInteractivePop = { [weak self] page, frozen in
            (page as? TerminalPageViewController)?.terminalView.setInteractiveTransitionFrozen(frozen)
            if frozen { self?.quickRail.controller.suspend(); self?.immediateOpen?.beginInteractivePop() }
            else { self?.immediateOpen?.endInteractivePop() }
        }
        installImmediateOpen()
        // R7 (#702): the dashboard has no search of its own beside the sidebar.
        HomeListViewController.linkSearch(sidebar: home, dashboard: dashboard)
        themeApplier.coordinator = self
        updateAddButton()
        installSettingsButton()
        installCapsule()
        capsule.onOpen = { [weak self] id in self?.selectNeedsYou(id) }
        capsule.onOpenList = { [weak self] in self?.showList() }
        keyBarObserver = NotificationCenter.default.addObserver(
            forName: .keyBarSettingsChanged, object: nil, queue: .main
        ) { [weak self] note in
            guard let snapshot = note.userInfo?[KeyBarSettingsSnapshot.notificationKey] as? KeyBarSettingsSnapshot else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                self.keyBar = snapshot
                for entry in self.pages.values {
                    entry.page.apply(keyBarSnapshot: snapshot)
                }
            }
        }
    }

    /// #811: the live Home snapshot pipeline. A connected page marks itself dirty on output; the refresher arms one
    /// refresh for the dirty visible cards (1 s, 3 s under Low Power Mode; never while nothing is dirty, #979 PW-C2),
    /// hands the decoded image to the card and encodes JPEG only for the throttled disk write.
    private func installLiveSnapshots() {
        liveSnapshots.isActive = { [weak self] in self?.lifecycleActive ?? false }
        liveSnapshots.isVisible = { [weak self] in
            guard let self else { return false }
            return self.home.viewIfLoaded?.window != nil || self.dashboard.viewIfLoaded?.window != nil
        }
        liveSnapshots.isScrolling = { [weak self] in
            guard let self else { return false }
            return self.homeScrolling || self.dashboard.isUserScrolling
        }
        liveSnapshots.visibleTargets = { [weak self] in self?.liveSnapshotTargets() ?? [] }
        liveSnapshots.capture = { [weak self] target in
            guard let self, let page = self.pages[target.sessionID]?.page else { return nil }
            let capturedAt = Date()
            return await withCheckedContinuation { (continuation: CheckedContinuation<HomeLiveSnapshotRefresher.Captured?, Never>) in
                // #979 PW-C2: no JPEG on the in-memory path; only the throttled disk write encodes.
                page.terminalView.captureThumbnail(
                    targetSize: CGSize(width: 720, height: 450), jpegQuality: 0.85, encodeJPEG: false
                ) { image, _ in
                    guard let image else { continuation.resume(returning: nil); return }
                    continuation.resume(returning: HomeLiveSnapshotRefresher.Captured(
                        image: image, capturedAt: capturedAt, encodeJPEG: { await AppCoordinator.encodeSnapshotJPEG(image) }))
                }
            }
        }
        liveSnapshots.applyMemory = { [weak self] target, object, date in
            guard let self, let image = object as? UIImage else { return }
            // Keep the synchronous snapshotTimes map current, so a later render never clobbers it with the old time.
            self.homeSnapshotCache.touch(key: target.key, shownAt: date)
            self.home.updateLiveSnapshot(key: target.key, image: image, capturedAt: date, now: date)
            self.dashboard.updateLiveSnapshot(key: target.key, image: image, capturedAt: date, now: date)
            // A bare shell's HomeUI card key is the tab-prefixed canonical key ("tab:<id>" -> "tab:tab:<id>").
            if target.key.hasPrefix(HomeSnapshotKey.tabPrefix) {
                let cardKey = "\(HomeSnapshotKey.tabPrefix)\(target.key)"
                self.home.updateLiveSnapshot(key: cardKey, image: image, capturedAt: date, now: date)
                self.dashboard.updateLiveSnapshot(key: cardKey, image: image, capturedAt: date, now: date)
            }
        }
        liveSnapshots.writeDisk = { [weak self] key, data, date in
            guard let self, self.homeSnapshotCache.entry(for: key).map({ $0.capturedAt <= date }) ?? true else { return }
            if let sessionID = self.liveSnapshotTargets().first(where: { $0.key == key })?.sessionID {
                self.homeSnapshotCache.store(data, capturedAt: date, key: key, sessionID: sessionID)
                self.refreshQuickSwitcher()
            }
            await self.snapshotStore.save(data, sessionId: key, capturedAt: date)
        }
    }

    /// The disk copy of a live snapshot, encoded off the main thread (0.85, as every other capture).
    nonisolated static func encodeSnapshotJPEG(_ image: UIImage) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: image.jpegData(compressionQuality: 0.85))
            }
        }
    }

    /// #811: the connected open sessions currently shown on Home, with their canonical snapshot keys.
    private func liveSnapshotTargets() -> [HomeLiveSnapshotRefresher.Target] {
        snapshot.sessions.filter { $0.isConnected && !$0.isPlaceholder && $0.showOnHome }.compactMap { session in
            guard pages[session.id] != nil else { return nil }
            return HomeLiveSnapshotRefresher.Target(sessionID: session.id, key: HomeSnapshotWiring.key(for: session))
        }
    }

    /// #811: the Home/Sidebar tap router. It pushes the terminal page on the tap turn, then runs the Local Network
    /// gate and the connect behind it, and never pushes again when the person has gone back to Home.
    private func installImmediateOpen() {
        let router = ImmediateOpenRouter(dependencies: .init(
            prepareOpen: { [weak self] request in
                guard let self, let registry = self.services?.registry else { return nil }
                var resolved = request
                if resolved.customTitle == nil, let target = resolved.target {
                    resolved.customTitle = self.customTitle(serverID: resolved.serverID, target: target)
                }
                return await registry.prepareOpenWithDisposition(resolved)
            },
            prepareFocus: { [weak self] id in
                guard let registry = self?.services?.registry else { return nil }
                // An explicit tap overrides an earlier Disconnect so the session connects again (#826).
                return await registry.prepareFocus(id, overridesDisconnect: true)
            },
            prepareSwitchFocus: { [weak self] id in
                guard let registry = self?.services?.registry else { return nil }
                return await registry.prepareFocus(id, overridesDisconnect: false)
            },
            gate: { [weak self] host in
                guard let gate = self?.services?.lanGate else { return nil }
                return await gate.connect(host: host) {}
            },
            connectOpened: { [weak self] id, entry in
                guard let registry = self?.services?.registry else { return }
                await registry.connectOpened(id, entry: entry)
            },
            disconnect: { [weak self] id in
                guard let registry = self?.services?.registry else { return }
                await registry.disconnect(id)
            },
            close: { [weak self] id in
                guard let registry = self?.services?.registry else { return }
                await registry.close(id)
                self?.closePage(id)
            },
            cancelPrepared: { [weak self] id, generation, close in
                guard let registry = self?.services?.registry else { return false }
                let closed = await registry.cancelPreparedOpen(id, bindingGeneration: generation, closeIfConnecting: close)
                if closed { self?.closePage(id) }
                return closed
            }
        ))
        router.showTerminal = { [weak self, weak router] session in
            guard let self, let router, let services = self.services else { return }
            self.presentTerminal(session, services: services, origin: router.entryOrigin)
        }
        router.onNavigationChanged = { [weak self] in
            self?.quickRail.controller.suspend()
            self?.m4.answerTask?.cancel()
            self?.pendingParentReturn?.cancel()
            self?.shell.cancelPendingArrivals()
            self?.m4.questionPanel?.refreshAvailability()
        }
        router.onGateBlocked = { [weak self] session, blocked in
            guard let self else { return }
            self.showLocalNetworkDenied(blocked) { [weak self] in
                guard let self, let services = self.services else { return }
                self.open(serverID: session.serverID, target: session.target, services: services)
            }
        }
        // Cancel on a router-opened session closes it; bring Home back before the page is gone.
        router.onDidReturnHomeFromCancel = { [weak self] in self?.leavePage() }
        immediateOpen = router
    }

    func start(
        lifecycle: ShellLifecyclePhaseSource, notifications: AppNotificationCenterDelegate? = nil,
        liveActivity: AppLiveActivityBridge? = nil
    ) {
        m4.notifications = notifications
        m4.liveActivity = liveActivity
        appLifecycle = lifecycle
        installHelperSeeds()
        Task { [weak self, prompts] in
            LaunchTiming.mark("services.begin")
            let services = await AppServices.make(
                lifecycle: lifecycle, prompts: prompts, launchRecovery: launchRecovery)
            guard let self else { return }
            self.services = services
            // R2a: the saved appearance is applied before the recovery page, so it never flips theme on screen.
            await AppLaunchSequence.presentLaunch(
                route: AppLaunchMigration.route(for: services.migrationAudit),
                loadPreferences: { await self.loadPreferences(services) },
                presentMigrationUnreadable: { self.presentMigrationUnreadable(services) })
            LaunchTiming.mark("preferences.loaded")
            var updates: AsyncStream<RegistrySnapshot>?
            await AppLaunchSequence.openHome(
                registry: services.registry,
                loadServers: {
                    servers = await services.catalog.servers() ?? []
                    // The layout is loaded but the restore connect has not started. A disconnected
                    // raw shell cannot be restored; bound tabs need positive remote evidence.
                    await pruneDeadSessions(services)
                    updates = await services.registry.updates()
                },
                seedSnapshot: { [weak self] restored in
                    guard let self else { return }
                    self.snapshot = self.helperTabs.apply(restored)
                },
                showHome: {
                    if let updates {
                        watcher = Task { [weak self] in
                            for await snapshot in updates {
                                self?.applyRegistryUpdate(snapshot)
                            }
                        }
                    }
                    startPushStatus()
                    liveSnapshots.powerState = services.powerState
                    liveSnapshots.start()
                    render()
                    LaunchTiming.mark("home.computers", "n=\(servers.count)")
                })
            startM4(services, lifecycle: lifecycle)
            startM5(services)
            startScreen(services, lifecycle: lifecycle)
            await services.discovery.keep(only: Set(servers.map(\.id)))
            if let savedServers = await services.catalog.servers() {
                let validIDs = Set(savedServers.map(\.id))
                await ServerPlatformStore.keep(only: validIDs, defaults: services.defaults, receipt: services.receipt)
                await SessionCustomTitleStore.keep(only: validIDs, defaults: services.defaults, receipt: services.receipt)
                sessionCustomTitles = sessionCustomTitles.filter { validIDs.contains($0.key) }
            }
            await services.discoveryFeed.setServers(servers)
            await services.discoveryFeed.setActiveServer(snapshot.active?.serverID)
            await services.discoveryFeed.setNeedsYouActive(true)
            await services.discoveryFeed.setLifecycleActive(await lifecycle.currentPhase() == .active)
            await refreshDiscoveryPushReadiness()
            syncDiscoveryVisibility(force: true)
            await services.discoveryFeed.start()
            discoveryWatch = Task { [weak self] in
                for await update in await services.discoveryFeed.updates() {
                    guard let self else { return }
                    await self.applyDiscoveryUpdate(update, services: services)
                }
            }
            liveWatch = Task { [weak self] in
                for await reachability in await services.pool.reachabilityUpdates() {
                    guard let self else { return }
                    let live = LiveConnections.serverIDs(in: reachability)
                    guard live != self.liveServers else { continue }
                    self.liveServers = live
                    self.render()
                }
            }
            retryWatch = Task { [weak self] in
                for await causes in await services.pool.retryUpdates() {
                    guard let self else { return }
                    await services.registry.connectRetrying(causes)
                    let home = HomeConnectStates.retryingComputers(causes)
                    guard home != self.retryingComputers else { continue }
                    self.retryingComputers = home
                    self.render()
                }
            }
            returns = Task { [weak self] in
                for await phase in lifecycle.phases() where phase == .active {
                    await self?.m4.pushStatus?.resumed()
                    await self?.refreshDiscoveryPushReadiness()
                    await self?.services?.discoveryFeed.returnedToForeground()
                }
            }
            keepAliveWatch = Task { [weak self] in
                for await phase in lifecycle.phases() {
                    guard let self else { return }
                    let active = phase == .active
                    self.lifecycleActive = active
                    if !active { self.quickRail.controller.suspend() }
                    self.liveSnapshots.reconsider()
                    await services.discoveryFeed.setLifecycleActive(active)
                }
            }
        }
    }

    private func applyDiscoveryUpdate(_ update: DiscoveryFeedSnapshot, services: AppServices) async {
        discovered = update.discovered
        asksToConnect = update.asksToConnect
        connectFailures = update.failures
        await syncHomePinsFromReads(services)
        await pruneDeadSessions(services)
        render()
        capsule.observe(needsYou.entries(from: tree, now: Date()), foregroundId: frontSessionID)
    }

    private func refreshDiscoveryPushReadiness() async {
        guard let services else { return }
        let push = AppPush.shared
        let status = await push?.registration.status() ?? PushStatus(authorization: .unsupported)
        let deviceConfigured = (try? await push?.client.configured) ?? false
        let state = await DiscoveryPushReadiness.state(
            status: status,
            deviceConfigured: deviceConfigured,
            servers: servers,
            defaults: services.defaults
        )
        await services.discoveryFeed.setPushState(state)
    }

    private func syncDiscoveryVisibility(force: Bool = false) {
        guard let services, !shell.hasPendingTerminalTransition else { return }
        let inWindow = home.viewIfLoaded?.window != nil || dashboard.viewIfLoaded?.window != nil
        let visible = inWindow && (shell.isCollapsed ? frontSessionID == nil : true)
        guard force || visible != sentHomeVisible else { return }
        sentHomeVisible = visible
        Task { [weak self] in
            if !visible { await self?.refreshDiscoveryPushReadiness() }
            guard self?.sentHomeVisible == visible else { return }
            await services.discoveryFeed.setHomeVisible(visible)
        }
    }

    private func takeReads(_ services: AppServices, syncFeedFor readIDs: Set<String> = []) async {
        discovered = await services.discovery.discovered
        asksToConnect = await services.discovery.asksToConnect(servers)
        connectFailures = await services.discovery.failures
        if !readIDs.isEmpty {
            let feedSnap = DiscoveryFeedSnapshot(
                discovered: discovered, asksToConnect: asksToConnect, failures: connectFailures)
            await services.discoveryFeed.recordExternalSnapshot(feedSnap, readServerIDs: readIDs)
        }
        await syncHomePinsFromReads(services)
        await pruneDeadSessions(services)
    }

    /// Only accepted discovery evidence can remove an offscreen bound session. Evaluate against
    /// the registry's current state and let the registry recheck visibility and connection status
    /// before closing any entry.
    private func pruneDeadSessions(_ services: AppServices) async {
        let profiles = servers
        let current = await services.registry.snapshot()
        let proofs = await services.discovery.deadSessionProofs(for: profiles)
        guard servers == profiles, !shell.hasPendingTerminalTransition else { return }
        var protectedIDs = Set([frontSessionID, immediateOpen?.pendingFocusID].compactMap { $0 })
        if case let .terminal(id)? = immediateOpen?.destination { protectedIDs.insert(id) }
        let ids = DeadSessionPruner.deadIDs(
            sessions: current.sessions, visibleSessionID: frontSessionID,
            discoveryProofs: proofs, treeStore: .shared).subtracting(protectedIDs)
        guard !ids.isEmpty else { return }
        let bindings = Dictionary(uniqueKeysWithValues: current.sessions.map { ($0.id, $0.bindingGeneration) })
        let focuses = Dictionary(uniqueKeysWithValues: current.sessions.map { ($0.id, $0.focusGeneration) })
        let pruned = await services.registry.pruneDeadSessions(
            ids, expectedBindingGenerations: bindings, expectedFocusGenerations: focuses)
        for id in pruned where id != frontSessionID {
            closePage(id, pruningDeadSession: true)
        }
    }

    /// Phase 2 (#835): reconcile `hc` host pins from each successful read, then cache the ordered records. A read
    /// whose `hc` provider failed or was not probed passes `nil`, so no local record is removed.
    private func syncHomePinsFromReads(_ services: AppServices) async {
        let statuses = await services.discovery.providerStatus
        railVerifiedTargets = await services.discovery.railVerifiedTargets(for: servers)
        for server in servers {
            guard let read = discovered[server.id] else { continue }
            let hcSucceeded = statuses[server.id]?[.hc] == .succeeded
            let hcTargets = read.targets.filter { $0.manager == .hc }
            let identities: Set<String>? = hcSucceeded
                ? Set(hcTargets.filter { $0.hcPinned == true }.map(\.identity))
                : nil
            let titles = Dictionary(hcTargets.map { ($0.identity, $0.rawTitle) }, uniquingKeysWith: { first, _ in first })
            let observedAt = hcTargets.compactMap(\.observedAt).max() ?? Date()
            await services.homePinService.applyHostRead(
                serverID: server.id, pinnedIdentities: identities, observedAt: observedAt, titles: titles)
        }
        homePinRecords = await services.homePins.records()
    }

    /// Save of a new computer or a tap on a header that says "Tap to connect": one foreground connect (the trust
    /// page or a credential prompt at most once), then the computer's sessions without a relaunch (NR-98c).
    func connectComputer(_ serverID: String) {
        guard let services, let server = servers.first(where: { $0.id == serverID }) else {
            ConnectLog.note("home connect skipped: computer not in the list")
            return
        }
        // #740: a second tap while the connect runs joins it; Home already says "Connecting…".
        guard !connectingComputers.contains(serverID) else {
            ConnectLog.note("home connect joined: already in flight")
            return
        }
        ConnectLog.note("home connect start id=\(LoggedEnsurer.idKind(HomeDiscoveryRead.ensureID(serverID: serverID)))")
        connectingComputers.insert(serverID)
        render()
        Task { [weak self] in
            let blocked = await services.lanGate.connect(host: server.host) {
                let outcome = await services.discovery.connect(server)
                ConnectLog.note("home connect read=\(outcome)")
            }
            guard let self else { return }
            connectingComputers.remove(serverID)
            if let blocked {
                ConnectLog.note("home connect blocked: local network denied")
                showLocalNetworkDenied(blocked) { [weak self] in self?.connectComputer(serverID) }
            }
            await takeReads(services, syncFeedFor: [serverID])
            render()
            capsule.observe(needsYou.entries(from: tree, now: Date()), foregroundId: frontSessionID)
        }
    }

    func render() {
        syncVisibleSession()
        syncDiscoveryVisibility()
        let status = withPushStatus(HomeTree.build(
            servers: servers, snapshot: snapshot, discovered: discovered, live: liveServers,
            customTitles: sessionCustomTitles)
            .markingNeedsUser(asksToConnect)
            .markingConnect(HomeConnectStates.build(
                servers: servers, connecting: connectingComputers, retrying: retryingComputers,
                failures: connectFailures, device: deviceWord)))
        tree = status.tree
        let needsYouIds = Set(status.needsYou.map(\.id))
        self.needsYouIds = needsYouIds
        railUrgentEntries = status.needsYou
        refreshQuickSwitcher()
        var input = HomeListInput(
            entries: status.needsYou, tree: tree,
            recentCandidates: HomeTree.recentCandidates(snapshot: snapshot, tree: tree, needsYouIds: needsYouIds),
            currentId: snapshot.activeID, now: Date(),
            compact: shell.traitCollection.horizontalSizeClass == .compact,
            expandedMachines: homeExpansion?.seed(serverIds: Set(servers.map(\.id))) ?? Set(servers.map(\.id)),
            listNote: m4.listNote, homePinRecords: homePinRecords)
        input.layout = homeLayout?.current ?? .default
        // #811: the synchronous snapshot times and the canonical/legacy registrations, so returning Home draws real
        // terminal cards on frame 0 and a reopened session still finds a pre-#810 file under its UUID.
        input.snapshotTimes = homeSnapshotCache.times
        for session in snapshot.sessions where !session.isPlaceholder {
            snapshots.register(sessionID: session.id, key: HomeSnapshotWiring.key(for: session))
        }
        home.apply(input)
        dashboard.apply(input)
        installHomeMenuProxies()
        updateAddButton()
        updateOnboarding()
        refreshOpenPages()
        refreshQuestionLabels()
        capsule.refreshTitles { entry in tree.location(of: entry.id, serverId: entry.hostId)?.conversation.title }
    }

    func refresh() {
        guard let services else { return }
        Task {
            await reloadServers(services)
            await services.discoveryFeed.refreshNow()
            home.collectionViewRefreshEnded()
            dashboard.collectionViewRefreshEnded()
        }
    }

    private func reloadServers(_ services: AppServices) async {
        await refreshBackgroundScope(services)
        let previous = servers
        let savedServers = await services.catalog.servers()
        servers = savedServers ?? []
        for server in servers {
            if let old = previous.first(where: { $0.id == server.id }), old.host != server.host || old.port != server.port {
                await services.discovery.releaseChannels(for: [server.id])
                await ServerPlatformStore.remove(serverID: server.id, defaults: services.defaults, receipt: services.receipt)
            }
        }
        let invalidatedServers = await SessionCustomTitleStore.invalidateEditedServers(
            previous: previous, current: servers, defaults: services.defaults, receipt: services.receipt)
        for id in invalidatedServers {
            sessionCustomTitles.removeValue(forKey: id)
        }
        await services.discovery.keep(only: Set(servers.map(\.id)))
        if let savedServers {
            let validIDs = Set(savedServers.map(\.id))
            await ServerPlatformStore.keep(only: validIDs, defaults: services.defaults, receipt: services.receipt)
            await SessionCustomTitleStore.keep(only: validIDs, defaults: services.defaults, receipt: services.receipt)
            sessionCustomTitles = sessionCustomTitles.filter { validIDs.contains($0.key) }
        }
        await services.discoveryFeed.setServers(servers)
        await refreshDiscoveryPushReadiness()
        await services.registry.serversChanged()
        await m4.pushStatus?.serversLoaded(Set(servers.map(\.id)))
        render()
    }

    /// The + button. It is replaced only when its kind changes: render runs on every read and poll, and a new bar
    /// item closed the open + menu (NR-98d, B1). The menu builds its items when it opens, from the current servers.
    private func updateAddButton() {
        let kind = HomeRouting.addButton(servers: servers)
        guard kind != addButtonKind || addItem == nil else { return }
        addButtonKind = kind
        func makeItem() -> UIBarButtonItem {
            let item: UIBarButtonItem
            switch kind {
            case .addComputer:
                // NR-99: pairing is the way in; the editor stays one tap away.
                item = UIBarButtonItem(systemItem: .add, menu: UIMenu(children: addComputerActions()))
            case .menu:
                let current = UIDeferredMenuElement.uncached { [weak self] done in done(self?.addMenu().children ?? []) }
                item = UIBarButtonItem(systemItem: .add, menu: UIMenu(children: [current]))
            }
            item.accessibilityIdentifier = AppIdentifiers.add
            item.accessibilityLabel = L10n.Common.add
            return item
        }
        // One item per bar: the phone Home (and the collapsed iPad column) and the iPad dashboard.
        addItem = makeItem()
        dashboardAddItem = makeItem()
        installBarItems()
    }

    private func addMenu() -> UIMenu {
        var top: [UIMenuElement] = []
        var edit: [UIMenuElement] = []
        var duplicate: [UIMenuElement] = []
        var delete: [UIMenuElement] = []
        for entry in HomeRouting.addMenu(servers: servers) {
            switch entry {
            case .addComputer, .addManually, .importSshConfig, .importKey:
                if let action = addAction(entry) { top.append(action) }
            case let .edit(id, name):
                edit.append(UIAction(title: name) { [weak self] _ in self?.editComputer(id) })
            case let .duplicate(id, name):
                duplicate.append(UIAction(title: name) { [weak self] _ in self?.duplicateComputer(id) })
            case let .delete(id, name):
                delete.append(UIAction(title: name, attributes: .destructive) { [weak self] _ in self?.deleteComputer(id) })
            }
        }
        let manage = UIMenu(options: .displayInline, children: [
            UIMenu(title: L10n.App.editComputer, image: UIImage(systemName: "pencil"), children: edit),
            UIMenu(title: L10n.App.duplicateComputer, image: UIImage(systemName: "plus.square.on.square"), children: duplicate),
            UIMenu(title: L10n.App.deleteComputer, image: UIImage(systemName: "trash"), children: delete),
        ])
        let newSession = UIMenu(title: L10n.App.newSession, image: UIImage(systemName: "plus.rectangle.on.rectangle"),
                                children: servers.map { server in
            UIAction(title: server.name) { [weak self] _ in self?.newSession(serverID: server.id) }
        })
        var children: [UIMenuElement] = [newSession] + top + [
            manage, deviceKeyLoginMenu(), hookHostMenu(), connectionDetailsMenu(), hostMonitorMenu()
        ]
        if let screenMenu = remoteScreenMenu() {
            children.insert(screenMenu, at: 1)
        }
        return UIMenu(children: children)
    }

    /// The ways to add a computer (HomeRouting.addComputerMenu): pairing first, then the editor and an SSH config.
    private func addComputerActions() -> [UIMenuElement] {
        HomeRouting.addComputerMenu.compactMap(addAction)
    }

    private func addAction(_ item: HomeAddMenuItem) -> UIAction? {
        switch item {
        case .addComputer:
            let action = UIAction(title: L10n.App.addComputer, image: UIImage(systemName: "desktopcomputer")) { [weak self] _ in
                self?.startPairing()
            }
            action.accessibilityIdentifier = AppIdentifiers.addPairing
            return action
        case .addManually:
            let action = UIAction(title: L10n.App.addManually, image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in
                self?.editComputer(nil)
            }
            action.accessibilityIdentifier = AppIdentifiers.addManually
            return action
        case .importSshConfig:
            return UIAction(title: L10n.App.importSshConfig, image: UIImage(systemName: "doc.text")) { [weak self] _ in
                self?.importSshConfig()
            }
        case .importKey:
            return UIAction(title: L10n.App.importKey, image: UIImage(systemName: "key")) { [weak self] _ in self?.importKey(onSaved: nil) }
        case .edit, .duplicate, .delete:
            return nil
        }
    }

    /// F3b (A3): a Home row is closable when it routes to an open session; it can be kept in the background only
    /// while the background setting looks at pins. `serverId` (#835) resolves two hosts that share a raw id.
    private func openSessionState(ofRow id: String, serverId: String? = nil) -> HomeOpenSessionState? {
        guard case let .focus(sessionID) = HomeRouting.route(
            selection: id, serverID: serverId, tree: tree, sessions: snapshot.sessions, servers: servers),
            let session = snapshot.session(sessionID) else { return nil }
        return HomeOpenSessionState(keptInBackground: keepsPinnedInBackground ? session.isPinnedForBackground : nil)
    }

    /// Tab-level U16 keep-alive only; it never writes a Home pin (#835).
    private func setBackgroundKeepAlive(row id: String, desired: Bool, serverId: String? = nil) {
        guard let services,
              case let .focus(sessionID) = HomeRouting.route(
                selection: id, serverID: serverId, tree: tree, sessions: snapshot.sessions, servers: servers),
              let session = snapshot.session(sessionID) else { return }
        guard session.isPinnedForBackground != desired else { return }
        Task { await services.registry.setPinnedForBackground(sessionID, desired) }
    }

    /// The pin state of one Home row from its target: `hc` reads the host's own label, tmux / Rex read the local list.
    /// With a known computer (`serverId`), the lookup stays inside it.
    private func homePinState(ofRow id: String, serverId: String? = nil) -> HomePinMenuState? {
        func state(machine: TreeMachine, group: TreeGroup, conversation: TreeConversation) -> HomePinMenuState? {
            guard let target = conversation.target, let source = target.homePinSource else { return nil }
            let key = target.homePinKey(serverID: machine.serverId)
            let pinned: Bool
            if source == .hostHC {
                pinned = target.hcPinned ?? false
            } else {
                pinned = homePinRecords.contains { $0.key == key }
            }
            return HomePinMenuState(
                key: key, source: source, isPinned: pinned, hostName: machine.serverName,
                title: conversation.rawTitle, isWindowRow: group.kind == .tmuxSession, address: target.name)
        }
        if let serverId {
            guard let machine = tree.machines.first(where: { $0.serverId == serverId }) else { return nil }
            for group in machine.groups {
                for conversation in group.conversations
                where conversation.id == id || conversation.target?.identity == id {
                    return state(machine: machine, group: group, conversation: conversation)
                }
            }
            return nil
        }
        for machine in tree.machines {
            for group in machine.groups {
                for conversation in group.conversations
                where conversation.id == id || conversation.target?.identity == id {
                    return state(machine: machine, group: group, conversation: conversation)
                }
            }
        }
        return nil
    }

    /// Target-level bookmark (`Pin to Home` / `Unpin from Home`). `hc` writes the host through `HomePinService`
    /// (in-flight dedupe + stale-read protection + an immediate local cache update); tmux / Rex write this device.
    private func setHomePin(_ state: HomePinMenuState, desired: Bool) {
        guard let services else { return }
        switch state.source {
        case .hostHC:
            guard let address = state.address,
                  let server = servers.first(where: { $0.id == state.key.serverID }) else { return }
            let isWindows = discovered[state.key.serverID]?.targets.first(where: { $0.name == address })?.hcWindows ?? false
            let key = state.key
            let title = state.title
            Task { [weak self] in
                guard let self else { return }
                let failed = OSAllocatedUnfairLock(initialState: false)
                let writer: HomePinService.RemoteWriter = { _, desired in
                    _ = try await HomeHerdrActions.setPinned(
                        server: server, address: address, pinned: desired, ensurer: services.ensurer,
                        pins: { id in await services.catalog.hostPins(serverID: id) }, windows: isWindows)
                }
                let blocked = await services.lanGate.connect(host: server.host) {
                    switch await services.homePinService.set(
                        key, source: .hostHC, desired: desired, shortTitle: title, writer: writer) {
                    case .applied, .skipped: break
                    case .failed: failed.withLock { $0 = true }
                    }
                }
                if let blocked {
                    self.showLocalNetworkDenied(blocked) { self.setHomePin(state, desired: desired) }
                    return
                }
                if failed.withLock({ $0 }) {
                    self.showM5Notice(L10n.App.pinFailed(state.hostName), over: nil)
                    return
                }
                _ = await services.discovery.read(server)
                await self.takeReads(services, syncFeedFor: [server.id])
                self.render()
            }
        case .local:
            Task { [weak self] in
                _ = await services.homePinService.set(
                    state.key, source: .local, desired: desired, shortTitle: state.title)
                guard let self else { return }
                self.homePinRecords = await services.homePins.records()
                self.render()
            }
        }
    }

    private func computerAction(_ action: HomeComputerAction, serverID: String) {
        switch action {
        case .newSession: newSession(serverID: serverID)
        case .hostMonitor: showHostMonitor(serverID)
        case .edit: editComputer(serverID)
        case .copyAddress:
            guard let server = servers.first(where: { $0.id == serverID }) else { return }
            UIPasteboard.general.string = "\(server.username)@\(server.host)"
        case .delete: deleteComputer(serverID)
        }
    }

    private func refreshBackgroundScope(_ services: AppServices) async {
        keepsPinnedInBackground = await StoredBackgroundSettings(store: services.defaults).backgroundSettings().scope == .pinned
    }

    func closeSession(_ sessionID: String) {
        guard let services else { return }
        Task {
            await services.registry.close(sessionID)
            closePage(sessionID)
        }
    }

    private func closeRow(_ id: String, serverId: String? = nil) {
        guard let services,
              case let .focus(sessionID) = HomeRouting.route(
                selection: id, serverID: serverId, tree: tree, sessions: snapshot.sessions, servers: servers)
        else { return }
        Task {
            await services.registry.close(sessionID)
            closePage(sessionID)
        }
    }

    private func copyAddress(of id: String) {
        let route = HomeRouting.route(selection: id, tree: tree, sessions: snapshot.sessions, servers: servers)
        let serverID: String?
        let target: RemoteSessionTarget?
        switch route {
        case let .open(server, found):
            serverID = server
            target = found
        case let .focus(sessionID):
            let session = snapshot.session(sessionID)
            serverID = session?.serverID
            target = session?.target
        case let .history(item):
            guard let server = servers.first(where: { $0.id == item.serverID }) else { return }
            UIPasteboard.general.string = "\(item.address) on \(server.username)@\(server.host)"
            return
        case .addComputer, .none:
            return
        }
        guard let server = servers.first(where: { $0.id == serverID }) else { return }
        let host = "\(server.username)@\(server.host)"
        UIPasteboard.general.string = target.map { "\($0.name) on \(host)" } ?? host
    }

    private func duplicateComputer(_ id: String) {
        guard let services else { return }
        let book = ComputerBook(defaults: services.defaults, keychain: services.keychain, receipt: services.receipt)
        Task { [weak self] in
            _ = try? await book.duplicate(id)
            self?.refresh()
        }
    }

    private func deleteComputer(_ id: String) {
        guard let services, let server = servers.first(where: { $0.id == id }) else { return }
        let book = ComputerBook(defaults: services.defaults, keychain: services.keychain, receipt: services.receipt)
        Task { [weak self] in
            let deviceConfigured = (try? await AppPush.shared?.client.configured) ?? false
            let notificationsConfigured = await DeleteComputerWiring.notificationsConfigured(
                hostId: id, deviceConfigured: deviceConfigured, defaults: services.defaults
            )
            guard let self else { return }
            let sheet = SheetHandle()
            let revokedExplicitly = OSAllocatedUnfairLock(initialState: false)
            let revocation = DeleteComputerRevocationAdapter(
                servers: { [weak self] in await self?.servers ?? [] },
                revoker: services.deviceKeySeam,
                onRevokeFailure: { [weak self] error in self?.showSeamRefusal(error, on: nil) }
            )
            let trackedRevocation = TrackedDeleteRevocation(base: revocation) { outcome in
                if outcome == .revoked || outcome == .nothingToRevoke {
                    revokedExplicitly.withLock { $0 = true }
                }
            }
            let page = DeleteComputerViewController(
                theme: theme,
                confirmation: DeleteComputerConfirmation(
                    server: server, hasDeviceKey: DeleteComputerWiring.deviceKeyID(of: server) == nil ? .no : .yes,
                    notificationsConfigured: notificationsConfigured, revokesOnDelete: true),
                serverID: id, revocation: trackedRevocation,
                onDelete: { [weak self] in
                    Task { @MainActor [weak self] in
                        for session in self?.snapshot.sessions ?? [] where session.serverID == id {
                            await services.registry.close(session.id)
                            self?.closePage(session.id)
                        }
                        if let self {
                            if revokedExplicitly.withLock({ $0 }) {
                                if let status = self.m4.liveActivity?.status(),
                                   let activityId = status.activityId, status.hostId == id {
                                    await self.m4.liveActivity?.stop(activityId: activityId)
                                }
                            } else {
                                await self.deleteComputerModel(services).delete(hostId: id)
                            }
                        }
                        // #835: an explicit computer delete is the only path that reclaims its pins.
                        await services.homePinService.deleteServer(id)
                        await MainActor.run { _ = self?.sessionCustomTitles.removeValue(forKey: id) }
                        try? await book.delete(id)
                        sheet.dismiss()
                        self?.refresh()
                    }
                },
                onCancel: { sheet.dismiss() })
            sheet.present(AppSheet(root: page) {}, over: topPresenter())
        }
    }

    func select(_ id: String, serverId: String? = nil) {
        guard let services else { return }
        Task { await services.discoveryFeed.userAction() }
        if selectPushRow(id) { return }
        if let serverID = HomeRouting.newSessionServer(selection: id) {
            newSession(serverID: serverID)
            return
        }
        switch HomeRouting.route(
            selection: id, serverID: serverId, tree: tree, sessions: snapshot.sessions, servers: servers) {
        case let .open(serverID, target):
            if SessionOpening.asksBeforeTakingTheTerminal(target) {
                confirmTakeover { [weak self] in self?.open(serverID: serverID, target: target, services: services) }
            } else {
                open(serverID: serverID, target: target, services: services)
            }
        case let .focus(sessionID):
            focus(sessionID, services: services)
        case let .history(item):
            presentHerdrHistory(item)
        case .addComputer:
            startPairing()
        case .none:
            break
        }
    }

    /// #811: a row/card tap. The router registers the session and pushes the terminal page on the tap turn; the LAN
    /// probe and the connect run behind it, and a Back to Home is never hijacked when they finish.
    func open(serverID: String, target: RemoteSessionTarget?, services: AppServices, origin: TerminalEntryOrigin = .home) {
        guard let immediateOpen else { return }
        ShinHaptics.selection()
        recordHomeTrace("home.tap", data: ["path": .string("open")], services: services)
        let host = servers.first { $0.id == serverID }?.host

        let intent = immediateOpen.beginNavigation()
        Task { [weak self] in
            let shown = await immediateOpen.tapOpen(
                OpenRequest(serverID: serverID, target: target, entry: .tap, focus: true),
                host: host, origin: origin, intent: intent)
            if shown == nil { self?.recordHomeTrace("home.tap_prepare_nil", services: services) }
        }
    }

    private func confirmTakeover(_ proceed: @escaping () -> Void) {
        let alert = UIAlertController(
            title: L10n.App.takeoverTitle,
            message: L10n.App.takeoverBody,
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: L10n.App.openHere, style: .default) { _ in proceed() })
        shell.present(alert, animated: true)
    }


    func showTerminal(_ sessionID: String, origin: TerminalEntryOrigin = .quickSwitch,
                      entry: EnsureEntry = .tap, haptic: Bool = true) {
        guard let services else { return }
        focus(sessionID, services: services, origin: origin, entry: entry, haptic: haptic)
    }

    private func presentTerminal(_ session: OpenSession, services: AppServices, origin: TerminalEntryOrigin) {
        defer {
            DispatchQueue.main.async { [weak self] in
                self?.syncVisibleSession()
                self?.syncDiscoveryVisibility()
            }
        }
        if let leaving = frontSessionID, leaving != session.id {
            quickRail.controller.suspend()
            captureSnapshot(of: leaving)
        }
        history.focused(session.id)
        if let existing = pages[session.id] {
            // #811: re-tapping a disconnected session shows its connecting banner on frame 0.
            existing.page.apply(session: session)
            refreshHelperSlot(sessionID: session.id)
            shell.showPage(existing.page, drawsOwnTopBar: true, animated: true)
            syncVisibleSession()
            refreshQuickSwitcher()
            recordHomeTapShowPage(session, page: existing.page, existed: true, services: services)
            if origin.landsAtBottom(alreadyMounted: true, isFollowingOutput: existing.page.terminalView.isFollowingOutput) {
                landTerminalAtBottom(session.id)
            }
            return
        }
        let server = servers.first { $0.id == session.serverID }
        do {
            let scale = shell.traitCollection.displayScale > 0 ? shell.traitCollection.displayScale : 3
            let terminal = try Terminal(cols: 80, rows: 24)
            let fonts: FontSet
            if let chosen = try? FontSet.forAppearance(appearance.current, scale: scale) {
                fonts = chosen
            } else {
                fonts = try FontSet.bundled(.system, pixelSize: 13 * scale)
            }
            appearance.setDark(theme.isDark)
            let renderer = try TerminalRenderer(fonts: fonts, theme: TerminalTheme(palette: appearance.palette))
            let page = try TerminalPageViewController(
                theme: theme, terminal: terminal, renderer: renderer, session: session,
                header: SessionDisplayProjection.header(for: session, host: server?.name ?? "", treeStore: .shared),
                traits: TerminalSourceTraits(manager: session.target?.manager),
                tools: m5ToolProvider(sessionID: session.id),
                keyBarActions: keyBar.activeActions, customActions: keyBar.customActions,
                keyBarPinnedActions: keyBar.pinnedActions)
            appearance.register(page)
            page.terminalView.powerStateSource = services.powerState
            frameRateFanout.register(page)
            page.apply(peer: server.map { HomeConnectStates.sessionPeer($0, device: deviceWord) })
            let link = TerminalPageLink(registry: services.registry, sessionID: session.id, page: page)
            let linkAction = page.onSessionAction
            page.onSessionAction = { [weak self, weak page] (action: TerminalSessionAction, id: String) in
                switch action {
                case .rename:
                    self?.promptRenameOpenSession(id: id)
                case .details:
                    if self?.snapshot.session(id)?.failure != nil {
                        self?.showFailure(of: id)
                    } else {
                        self?.showConnectionDetails(serverID: session.serverID, sessionID: id)
                    }
                case .appearance:
                    guard let page else { return }
                    self?.presentTerminalAppearance(from: page)
                default: linkAction?(action, id)
                }
                if action == .close { self?.closePage(id) }
            }
            do {
                // #884/#913: the host section lives in the top bar, so a helpers change that rebuilds ⋯ keeps it;
                // Host Monitor leads it (and ⌘⇧I opens it).
                page.setHostMenuActions(hostMenuActions(serverID: session.serverID, sessionID: session.id))
                page.onHostMonitor = { [weak self, weak page] in
                    self?.showHostMonitor(session.serverID, from: page)
                }
            }
            page.onBack = { [weak self] in self?.leavePage() }
            page.onTitle = { [weak self] in self?.showSwitcher() }
            page.onTitleLongPress = { [weak self] in self?.titleLongPress(session.id) }
            page.onCustomizeKeyBar = { [weak self, weak page] in
                guard let page else { return }
                self?.presentKeyBarEditor(from: page)
            }
            // #811: Cancel on the connecting status line; the page's own output marks the live snapshot dirty.
            page.onCancelConnect = { [weak self] in
                Task { @MainActor [weak self] in await self?.immediateOpen?.cancelConnect(session.id) }
            }
            page.onDidReceiveTerminalOutput = { [weak self] in self?.liveSnapshots.markDirty(session.id) }
            let priorInterceptor = page.terminalView.hardwareKeyboard.interceptor
            page.terminalView.hardwareKeyboard.interceptor = { [weak self, weak page] key in
                if key.hidUsage == UIKeyboardHIDUsage.keyboardEscape.rawValue, let page,
                   self?.quickRail.cancelEscape(on: page) == true { return true }
                return priorInterceptor?(key) ?? false
            }
            pages[session.id] = (page, link, terminal, renderer)
            installHelpers(on: page, session: session)
            showConnectingSnapshotPreview(for: session, on: page)
            installM5Overlays(on: page, session: session)
            installKeyBarSwitcherButton(on: page, sessionID: session.id)
            shell.showPage(page, drawsOwnTopBar: true, animated: true)
            syncVisibleSession()
            refreshQuickSwitcher()
            recordHomeTapShowPage(session, page: page, existed: false, services: services)
            // #818: a brand-new page also lands at the bottom once it is pushed and laid out.
            landTerminalAtBottom(session.id)
            Task { await link.start() }
        } catch {
            recordHomeTrace("home.tap_present_error", outcome: .fail, services: services)
            let alert = UIAlertController(title: L10n.App.terminalOpenFailed, message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: L10n.Common.ok, style: .default))
            // Present over whatever is on top, never the shell, so the error is never swallowed (#826).
            topPresenter().present(alert, animated: true)
        }
    }

    /// #826: PII-free breadcrumbs so a Home tap that does not show or errors is visible in the Export tap trace.
    /// `TapTrace` hashes the event id, so the readable name travels in `data.breadcrumb`. Never a title, host,
    /// path or user name.
    private func recordHomeTrace(
        _ breadcrumb: String,
        outcome: TraceOutcome = .ok,
        data: [String: ShinTrace.JSONValue] = [:],
        services: AppServices
    ) {
        var payload = data
        payload["breadcrumb"] = .string(breadcrumb)
        services.trace.record(nil, step: .tap, outcome: outcome, data: payload)
    }

    private func recordHomeTapShowPage(
        _ session: OpenSession, page: UIViewController, existed: Bool, services: AppServices
    ) {
        let navigation = shell.contentNavigationController
        recordHomeTrace("home.tap_show_page", data: [
            "existing": .bool(existed),
            "navCount": .int(navigation.viewControllers.count),
            "topIsPage": .bool(navigation.topViewController === page),
            "status": .string(Self.statusCode(session.status)),
            "userDisconnected": .bool(session.userDisconnected),
        ], services: services)
    }

    private static func statusCode(_ status: SessionStatus) -> String {
        switch status {
        case .disconnected: "disconnected"
        case .connecting: "connecting"
        case .reconnecting: "reconnecting"
        case .connected: "connected"
        case .needsUser: "needs_user"
        case .failed: "failed"
        }
    }

    /// #811/#818: the registry's session updates. A front page that finishes connecting is noted before the new
    /// snapshot is swapped in, so its initial landing can be kept pinned at the bottom (#818).
    private func applyRegistryUpdate(_ newSnapshot: RegistrySnapshot) {
        holdBottomOnConnect(from: snapshot, to: newSnapshot)
        let newlyEnded = newSnapshot.sessions.contains { session in
            guard session.id != frontSessionID,
                  session.status == .disconnected || session.status == .failed,
                  let old = snapshot.session(session.id) else { return false }
            return session.status != old.status || session.failure != old.failure ||
                session.remoteEndConfirmed != old.remoteEndConfirmed
        }
        helperTabs.prune(keeping: Set(newSnapshot.sessions.map(\.id)))
        snapshot = helperTabs.apply(newSnapshot)
        if let services {
            let connectedIDs = Set(snapshot.sessions.filter { $0.status == .connected }.map(\.id))
            let activeServer = snapshot.active?.serverID
            Task {
                await services.tabSideband.retain(connectedSessionIDs: connectedIDs)
                await services.discoveryFeed.setActiveServer(activeServer)
            }
        }
        render()
        completePendingComputers()
        if newlyEnded, let services {
            Task { [weak self] in await self?.pruneDeadSessions(services) }
        }
    }

    /// #818: every explicit entry into a terminal (Home card, Switcher, Notification, History reopen) lands at the
    /// bottom and follows output. The immediate snap covers an already-laid-out page; the post-layout snap covers a
    /// viewport that changes after the push (a keyboard dismissed while on Home, a status bar that settles).
    private func landTerminalAtBottom(_ sessionID: String) {
        guard let page = pages[sessionID]?.page else { return }
        page.terminalView.scrollToBottom(animated: false)
        let token = immediateOpen?.generation
        DispatchQueue.main.async { [weak self, weak page] in
            guard let self, let page, self.frontSessionID == sessionID,
                  self.immediateOpen?.generation == token else { return }
            page.terminalView.scrollToBottom(animated: false)
        }
    }

    /// #818: the front page just connected while the person is looking at it; keep the initial landing at the
    /// bottom unless they are dragging/flinging or had deliberately scrolled up (follow was dropped).
    private func holdBottomOnConnect(from old: RegistrySnapshot, to new: RegistrySnapshot) {
        guard let id = frontSessionID, let page = pages[id]?.page else { return }
        guard old.session(id)?.status != .connected, new.session(id)?.status == .connected else { return }
        guard !page.terminalView.controller.follow.isUserScrolling else { return }
        guard page.terminalView.isFollowingOutput else { return }
        page.terminalView.scrollToBottom(animated: false)
    }

    func showList() {
        if !shell.isCollapsed, let split = shell.splitController {
            split.show(.primary)
        } else {
            leavePage()
        }
    }

    func showPreviousSession() {
        guard let id = history.previous(open: Set(pages.keys)) else { return }
        showTerminal(id, origin: .quickSwitch, entry: .switchTo)
    }

    private func leavePage() {
        // Home is also a navigation intent when there is no page yet (a prepare may still be suspended).
        if !shell.hasTerminalPresentation { immediateOpen?.didReturnHome() }
        shell.returnToList(animated: true)
        DispatchQueue.main.async { [weak self] in self?.syncDiscoveryVisibility() }
    }

    func confirmTerminalArrival(_ sessionID: String) async -> Bool {
        guard let page = pages[sessionID]?.page else { return false }
        return await shell.confirmTerminalArrival(page)
    }

    func closePage(_ id: String, pruningDeadSession: Bool = false) {
        guard let entry = pages[id] else { return }
        let wasFront = frontSessionID == id
        guard !pruningDeadSession || !wasFront else { return }
        quickRail.detachIfAttached(to: entry.page)
        if helpersViewer?.sessionID == id { closeHelpersViewer() }
        closeHcHistory(sessionID: id)
        // #811: keep the closing tab's last frame under its canonical key, so reopening it still shows a card.
        let key = HomeSnapshotWiring.key(for: snapshot.session(id) ?? entry.page.session)
        if !pruningDeadSession,
           let ticket = liveSnapshots.beginDepartureCapture(id, hasCachedSnapshot: homeSnapshotCache.entry(for: key) != nil) {
            let succeeded = captureSnapshotSync(of: id, page: entry.page)
            liveSnapshots.finishDepartureCapture(id, ticket: ticket, succeeded: succeeded)
        }
        liveSnapshots.forget(id)
        pages.removeValue(forKey: id)
        helperLineages[id] = nil
        services?.moshFailures.clear(for: id)
        cleanupM5Overlays(for: entry.page, sessionID: id)
        appearance.unregister(entry.page)
        frameRateFanout.unregister(entry.page)
        entry.link.stop()
        if wasFront {
            leavePage()
        } else {
            shell.closePage(entry.page)
        }
    }

    /// R2c: the page in front, when it is leaving or the app goes to the background.
    func captureFrontSnapshot() {
        guard let id = frontSessionID else { return }
        captureSnapshot(of: id)
    }

    /// #811: the app is suspending. #979 PW-C2: at most one bounded sync capture, of the connected session in front
    /// and only when it produced output since its last capture (no 8x Metal burst on the main thread); every other
    /// card is already current or was captured when it was left. The snapshot index is persisted once (#680).
    func captureActiveSnapshotsForBackground() {
        let front = frontSessionID.flatMap { id in pages[id]?.page.session.isConnected == true ? id : nil }
        liveSnapshots.captureForBackgroundExit(
            front: front,
            captureSync: { [weak self] id in
                guard let self, let page = self.pages[id]?.page else { return false }
                return self.captureSnapshotSync(of: id, page: page)
            },
            flushIndex: { [snapshotStore] in await snapshotStore.flushIndex() })
    }

    /// #811: while a connect is in flight, the last cached frame is drawn dimly behind the terminal (honest history).
    private func showConnectingSnapshotPreview(for session: OpenSession, on page: TerminalPageViewController) {
        let key = HomeSnapshotWiring.key(for: session)
        // #811: the hot cache draws the last frame on frame 0; only a cold session falls back to the async store read.
        if let entry = homeSnapshotCache.entry(for: key), let image = UIImage(data: entry.data) {
            page.setConnectingSnapshotPreview(image: image, capturedAt: entry.capturedAt)
            return
        }
        Task { [weak self, weak page] in
            guard let self, let page else { return }
            var stored = await self.snapshotStore.load(sessionId: key)
            if stored == nil { stored = await self.snapshotStore.load(sessionId: session.id) }
            guard let stored, let image = UIImage(data: stored.data) else { return }
            page.setConnectingSnapshotPreview(image: image, capturedAt: stored.capturedAt)
            if self.homeSnapshotCache.entry(for: key) == nil {
                self.homeSnapshotCache.store(stored.data, capturedAt: stored.capturedAt, key: key, sessionID: session.id)
                self.refreshQuickSwitcher()
            }
        }
    }

    /// Stores the page's visible terminal as a 720 x 450 JPEG under its canonical key, then Home reads its cards.
    private func captureSnapshot(of sessionID: String) {
        guard let entry = pages[sessionID] else { return }
        let session = snapshot.session(sessionID) ?? entry.page.session
        guard DeadSessionPruner.deadIDs(sessions: [session], visibleSessionID: nil,
                                       discoveryProofs: [:], treeStore: .shared).isEmpty else { return }
        let key = HomeSnapshotWiring.key(for: session)
        guard let ticket = liveSnapshots.beginDepartureCapture(sessionID, hasCachedSnapshot: homeSnapshotCache.entry(for: key) != nil) else { return }
        let when = Date()
        entry.page.terminalView.captureThumbnail(
            targetSize: CGSize(width: 720, height: 450), jpegQuality: 0.85
        ) { [weak self] _, jpeg in
            guard let self else { return }
            guard self.liveSnapshots.finishDepartureCapture(sessionID, ticket: ticket, succeeded: jpeg != nil) else { return }
            if self.pages[sessionID] == nil { self.liveSnapshots.forget(sessionID) }
            guard let jpeg else { return }
            guard self.homeSnapshotCache.entry(for: key).map({ $0.capturedAt <= when }) ?? true else { return }
            self.homeSnapshotCache.store(jpeg, capturedAt: when, key: key, sessionID: sessionID)
            self.snapshots.register(sessionID: sessionID, key: key)
            self.refreshQuickSwitcher()
            Task { [weak self] in
                guard let self else { return }
                await self.snapshotStore.save(jpeg, sessionId: key, capturedAt: when)
                self.home.reloadSnapshots()
                self.dashboard.reloadSnapshots()
            }
        }
    }

    /// #811: a bounded synchronous capture for background and tab close. True when a frame was kept.
    @discardableResult
    private func captureSnapshotSync(of sessionID: String, page: TerminalPageViewController) -> Bool {
        let session = snapshot.session(sessionID) ?? page.session
        let key = HomeSnapshotWiring.key(for: session)
        guard let captured = page.terminalView.captureThumbnailSync(
            targetSize: CGSize(width: 720, height: 450), jpegQuality: 0.85, timeout: 0.15
        ) else { return false }
        let when = Date()
        homeSnapshotCache.store(captured.jpeg, capturedAt: when, key: key, sessionID: sessionID)
        snapshots.register(sessionID: sessionID, key: key)
        refreshQuickSwitcher()
        Task { [snapshotStore] in
            await snapshotStore.save(captured.jpeg, sessionId: key, capturedAt: when)
        }
        return true
    }

    func offerCopyLastOutput(_ id: String) {
        guard let entry = pages[id] else { return }
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        switch LastOutputCopy.answer(entry.terminal) {
        case let .copy(text):
            sheet.addAction(UIAlertAction(title: L10n.App.copyLastOutput, style: .default) { _ in UIPasteboard.general.string = text })
        case let .unavailable(reason):
            sheet.message = reason
        }
        sheet.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel))
        sheet.popoverPresentationController?.sourceView = entry.page.topBar
        entry.page.present(sheet, animated: true)
        TerminalCoverTracker.track(sheet)
    }

    private func showFailure(of id: String) {
        guard let services, let session = snapshot.session(id), let failure = session.failure else { return }
        let model: ConnectionFailureModel
        switch failure {
        case let .connect(connect): model = ConnectionFailureModel(failure: connect)
        case let .identity(problem): model = ConnectionFailureModel(identityProblem: problem)
        case .link:
            if let moshFailure = services.moshFailures.failure(for: id) {
                let alert = UIAlertController(
                    title: L10n.App.moshFailed,
                    message: moshFailure.message,
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: L10n.Common.retry, style: .default) { _ in
                    Task { await services.registry.retry(id) }
                })
                alert.addAction(UIAlertAction(title: L10n.Common.close, style: .cancel))
                topPresenter().present(alert, animated: true)
            }
            return
        default: return
        }
        let sheet = SheetHandle()
        let controller = ConnectionFailureViewController(
            theme: theme, model: model,
            onRetry: { await services.registry.retry(id); return nil },
            onSetJumpPassword: { [weak self] in sheet.dismiss { self?.editComputer(session.serverID) } },
            onReviewHostKey: { [weak self] in sheet.dismiss { self?.showKnownHosts() } },
            onEditSignIn: { [weak self] in sheet.dismiss { self?.editComputer(session.serverID) } },
            onClose: { sheet.dismiss() },
            onShowDiagnostics: { [weak self] in self?.showMigrationDiagnostics() })
        sheet.present(AppSheet(root: controller) {}, over: topPresenter())
    }

    /// The trusted host keys: pushed from Settings › Security, a sheet with Done after a host-key failure.
    func showKnownHosts(on navigation: UINavigationController? = nil) {
        guard let services else { return }
        Task {
            let entries = await services.defaults.read(DefaultsKeys.knownHosts).value ?? []
            let page = KnownHostsViewController(theme: theme, model: KnownHostsListModel(entries: entries))
            if let navigation { return navigation.pushViewController(page, animated: true) }
            let sheet = AppSheet(root: page) {}
            page.navigationItem.rightBarButtonItem = UIBarButtonItem(
                systemItem: .done, primaryAction: UIAction { [weak sheet] _ in sheet?.dismiss(animated: true) })
            topPresenter().present(sheet, animated: true)
        }
    }


    func editComputer(_ serverID: String?) {
        guard let services else { return }
        let book = ComputerBook(defaults: services.defaults, keychain: services.keychain, receipt: services.receipt)
        Task { [weak self] in
            guard let self else { return }
            let original = servers.first { $0.id == serverID }
            let keys = await book.keys()
            let saved = (try? await services.keychain.password(forServer: serverID ?? "").value) ?? ""
            let sheet = SheetHandle()
            weak var editorPage: ServerEditorViewController?
            let editor = ServerEditorViewController(
                theme: theme, original: original, storedKeys: keys, defaultUsername: "", savedPassword: saved,
                onSave: { [weak self] save in
                    Task { @MainActor [weak self] in
                        let failure = await book.editorSave(
                            save.profile, password: save.password, jumpPasswords: save.jumpPasswords)
                        guard let self else { return }
                        ConnectLog.note("editor save stored=\(failure == nil) new=\(original == nil)")
                        if let failure {
                            // The sheet stays open and says why (NR-98d); nothing was saved.
                            editorPage?.showSaveFailure(failure)
                            return
                        }
                        await self.dismissed(sheet.sheet)
                        ConnectLog.note("editor dismissed")
                        guard original == nil else { return self.refresh() }
                        await self.reloadServers(services)
                        self.connectComputer(save.profile.id)
                    }
                },
                onCancel: { sheet.dismiss() },
                // #755: Remove Computer did nothing. The editor leaves first; the delete page then confirms.
                onDelete: original == nil ? nil : { [weak self] in
                    guard let id = original?.id else { return }
                    sheet.dismiss { self?.deleteComputer(id) }
                })
            editorPage = editor
            if let original {
                editor.loadViewIfNeeded()
                var optionActions: [UIAction] = [
                    UIAction(title: L10n.App.hookSetup, image: UIImage(systemName: "wrench.and.screwdriver")) { [weak self] _ in
                        sheet.dismiss { self?.showHookHost(original.id) }
                    },
                    UIAction(title: L10n.App.connectionDetails, image: UIImage(systemName: "network")) { [weak self] _ in
                        sheet.dismiss { self?.showConnectionDetails(serverID: original.id) }
                    },
                    UIAction(title: L10n.App.hostMonitor, image: UIImage(systemName: AppHostMonitor.symbol)) { [weak self] _ in
                        sheet.dismiss { self?.showHostMonitor(original.id) }
                    },
                ]
                optionActions.insert(
                    UIAction(title: L10n.App.remoteScreen, image: UIImage(systemName: "display")) { [weak self] _ in
                        sheet.dismiss { self?.openRemoteScreen(serverID: original.id, from: .serverEditor) }
                    },
                    at: 0
                )
                optionActions.append(
                    UIAction(title: L10n.App.remoteScreenSetup, image: UIImage(systemName: "server.rack")) { [weak self] _ in
                        sheet.dismiss { self?.presentScreenHostStatus(for: original) }
                    }
                )
                let extras = UIBarButtonItem(
                    image: UIImage(systemName: "ellipsis.circle"),
                    menu: UIMenu(children: optionActions)
                )
                extras.accessibilityLabel = L10n.App.computerOptions
                if let saveItem = editor.navigationItem.rightBarButtonItem {
                    editor.navigationItem.rightBarButtonItems = [saveItem, extras]
                } else {
                    editor.navigationItem.rightBarButtonItem = extras
                }
            }
            sheet.present(AppSheet(root: editor) {}, over: topPresenter())
        }
    }

    /// Waits until `sheet` is gone: the trust page presents over the top page, so the editor must leave first.
    private func dismissed(_ sheet: UIViewController?) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            if let sheet, sheet.presentingViewController != nil {
                sheet.dismiss(animated: true) { done.resume() }
            } else {
                done.resume()
            }
        }
    }

    /// Import a private key. A saved key closes the sheet and calls `onSaved`; a failed save keeps the sheet and
    /// says so (NR-99 round 2: never a silent no-op).
    func importKey(onSaved: (() -> Void)? = nil) {
        guard let services else { return }
        let book = ComputerBook(defaults: services.defaults, keychain: services.keychain, receipt: services.receipt)
        let sheet = SheetHandle()
        let page = KeyImportViewController(
            theme: theme, model: KeyImportModel(inspector: AppKeyInspector.inspect),
            onImported: { imported in
                Task {
                    let result = await KeyImportSave.run(imported) { key in
                        _ = try await book.importKey(name: key.algorithm, text: key.text, encrypted: key.passphrase != nil)
                    }
                    switch result {
                    case .saved:
                        sheet.dismiss { onSaved?() }
                    case let .failed(message):
                        let alert = UIAlertController(title: L10n.App.keyNotSaved, message: message, preferredStyle: .alert)
                        alert.addAction(UIAlertAction(title: L10n.Common.ok, style: .default))
                        sheet.sheet?.present(alert, animated: true)
                    }
                }
            },
            onCancel: { sheet.dismiss() })
        sheet.present(AppSheet(root: page) {}, over: topPresenter())
    }

    func topPresenter() -> UIViewController {
        if quickRail.controller.isCovering { quickRail.controller.suspend() }
        var top: UIViewController = shell
        while let presented = top.presentedViewController { top = presented }
        // #979 PW-B: whatever is presented from here covers the terminal. Once the caller's `present` has run
        // (next run-loop turn), track the new cover so terminal views re-read presence when it lands and when
        // its dismissal commits. Public UIKit only; no timer.
        let root = shell
        DispatchQueue.main.async { [weak root] in TerminalCoverTracker.trackPresentations(from: root) }
        return top
    }
}

enum AppIdentifiers {
    static let root = "shinphony-root"
    static let home = "home.list"
    static let dashboard = "home.dashboard"
    static let add = "home.add"
}

enum AppKeyInspector {
    static func inspect(_ text: String, passphrase: String?) throws -> InspectedPrivateKey {
        do {
            let info = try KeyInspection.inspect(text, passphrase: passphrase)
            return InspectedPrivateKey(algorithm: info.algorithm, publicKeyBlob: info.publicKeyBlob, isEncrypted: info.isEncrypted)
        } catch let problem as KeyInspectionClass {
            switch problem {
            case .notAKey: throw PrivateKeyInspectionError.notAKey
            case .truncated: throw PrivateKeyInspectionError.truncated
            case .wrongPassphrase: throw PrivateKeyInspectionError.wrongPassphrase
            case .unsupportedFormat: throw PrivateKeyInspectionError.unsupportedFormat
            }
        }
    }
}

private extension HomeListViewController {
    func collectionViewRefreshEnded() {
        for view in view.subviews {
            (view as? UICollectionView)?.refreshControl?.endRefreshing()
        }
    }
}


extension AppCoordinator {
    private func loadPreferences(_ services: AppServices) async {
        keyBar = await services.preferences.keyBar()
        let terminal = TerminalAppearanceSettingsModel(
            store: DefaultsTerminalAppearanceStore(store: services.defaults), applier: appearance)
        await terminal.load()
        appearance.applyTerminalAppearance(terminal.current)
        terminalSettings = terminal
        let app = AppearanceSettingsModel(store: DefaultsAppearanceStore(store: services.defaults), applier: themeApplier)
        await app.load()
        appSettings = app
        if app.current != .system { applyAppearance(app.current) }
        renamer = AppSessionRenamer { [weak self] id, name in
            self?.renameOpenSession(id: id, to: name)
        }
        let layout = HomeLayoutSettingsModel(store: DefaultsHomeLayoutStore(store: services.defaults)) { [weak self] _ in
            self?.render()
        }
        await layout.load()
        homeLayout = layout
        let language = LanguageSettingsModel(
            store: DefaultsAppLanguageStore(store: services.defaults, preferences: SystemAppLanguagePreferences()),
            applier: self)
        await language.load()
        languageSettings = language
        // #835: load the local Home pins before the first render, so tmux / Rex (and last-confirmed hc) pins show
        // immediately at startup instead of waiting for the first discovery round.
        homePinRecords = await services.homePins.records()
        sessionCustomTitles = await SessionCustomTitleStore.readAll(defaults: services.defaults)
        // #748: read the stored collapsed computers once, before the first render; a toggle writes them back.
        let expansion = HomeExpansionModel(store: DefaultsCollapsedGroupsStore(store: services.defaults))
        await expansion.load()
        homeExpansion = expansion
        for list in [home, dashboard] {
            list.onCollapsedMachinesChanged = { [weak self] ids in self?.homeExpansion?.update(ids) }
        }
        let keepAlive = BackgroundKeepAliveSettingsModel(
            store: DefaultsBackgroundKeepAliveStore(store: services.defaults)
        )
        await keepAlive.load()
        keepAlive.observe { [weak self] settings in
            self?.keepsPinnedInBackground = settings.scope == .pinned
        }
        keepsPinnedInBackground = keepAlive.current.scope == .pinned
        backgroundKeepAliveSettings = keepAlive

        let preview = NotificationPreviewSettingsModel(
            store: KeychainNotificationPreviewStore(store: services.keychain)
        )
        await preview.load()
        preview.observe { [weak self, weak preview] _ in
            Task { @MainActor [weak self, weak preview] in
                await preview?.flush()
                self?.flushWidgetPulseForBackground()
            }
        }
        notificationPreviewSettings = preview

        let frameRate = TerminalFrameRateSettingsModel(
            store: DefaultsTerminalFrameRateStore(store: services.defaults)
        )
        await frameRate.load()
        frameRate.observe { [weak self] setting in
            self?.frameRateFanout.apply(setting)
        }
        frameRateFanout.apply(frameRate.current)
        terminalFrameRateSettings = frameRate
    }

    /// "iPad" or "iPhone", for copy that names this device.
    private var deviceWord: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

    /// PW-D2 / PW-D5 (#979): tells the pool's liveness governor which tab the person sees (30/60 s keepalive) and
    /// which are behind (120 s), and forwards visibility to the registry so hidden Mosh sessions quiesce. Sent only on
    /// change.
    func syncVisibleSession(forceProjectionRefresh: Bool = false) {
        if shell.hasPendingTerminalTransition {
            quickRail.controller.suspend()
            return
        }
        let front = frontSessionID
        if let front, let page = pages[front]?.page {
            quickRail.attach(to: page, coordinator: self)
        } else {
            quickRail.detach()
        }
        if forceProjectionRefresh || front != sentVisibleSession { refreshQuickSwitcher() }
        guard let services else { return }
        guard front != sentVisibleSession else {
            if forceProjectionRefresh {
                Task { [weak self] in await self?.pruneDeadSessions(services) }
            }
            return
        }
        sentVisibleSession = front
        let pool = services.pool
        let registry = services.registry
        Task { [weak self] in
            guard self?.sentVisibleSession == front else { return }
            await registry.setVisibleSession(front)
            guard self?.sentVisibleSession == front else { return }
            await pool.setVisibleSession(front)
            guard self?.sentVisibleSession == front else { return }
            await self?.pruneDeadSessions(services)
        }
    }

    /// The session whose page is in front, if a terminal page is showing.
    var frontSessionID: String? {
        guard let id = history.current, let page = pages[id]?.page, shell.isPresentingTerminal(page) else { return nil }
        return id
    }

    /// A rename lands in the page title and the open switcher with the same snapshot (NR-46).
    func refreshOpenPages() {
        for (id, entry) in pages {
            guard let session = snapshot.session(id) else { continue }
            let server = servers.first { $0.id == session.serverID }
            let header = SessionDisplayProjection.header(for: session, host: server?.name ?? "", treeStore: .shared)
            if header != entry.page.header { entry.page.apply(header: header) }
        }
        refreshHelperSlots()
    }

    /// #811: a tap on an already open session. Same immediate push, then `connectOpened` behind it.
    func focus(_ sessionID: String, services: AppServices, origin: TerminalEntryOrigin = .home,
               entry: EnsureEntry = .tap, haptic: Bool = true) {
        guard let immediateOpen else { return }
        if haptic { ShinHaptics.selection() }
        recordHomeTrace("home.tap", data: ["path": .string("focus")], services: services)
        let host = snapshot.session(sessionID).flatMap { session in
            servers.first { $0.id == session.serverID }?.host
        }
        let intent = immediateOpen.beginNavigation(focusing: sessionID)
        Task { [weak self] in
            let shown = await immediateOpen.tapFocus(sessionID, host: host, origin: origin, entry: entry, intent: intent)
            if shown == nil { self?.recordHomeTrace("home.tap_prepare_nil", services: services) }
        }
    }


    /// R3b: each row carries its agent, status word and tone, last-focus time and Needs You for Recent.
    private func switcherSessions(currentID: String? = nil) -> [SwitcherSession] {
        let now = Date()
        let rows = snapshot.sessions.filter { !$0.isPlaceholder }.map { session in
            let conversation = SessionDisplayProjection.conversation(for: session, tree: tree)
            let needsYou = needsYouIds.contains(conversation?.id ?? "tab:\(session.id)")
            let (word, tone) = Self.switcherStatus(session.status, activity: conversation, needsYou: needsYou)
            let focused = session.lastOpenedAt.timeIntervalSince1970 > 0 ? session.lastOpenedAt : nil
            var row = quickSwitcher.switcherSession(
                for: session, hostTitle: servers.first { $0.id == session.serverID }?.name ?? "",
                sessions: snapshot.sessions, treeStore: .shared)
            row.isCurrent = session.id == (currentID ?? snapshot.activeID)
            row.agent = conversation?.agent ?? session.target?.agent
            row.statusWord = word
            row.tone = tone
            row.timeText = focused.map { homeRelativeTime($0, now: now) }
            row.needsYou = needsYou
            row.focusedAt = focused
            return row
        }
        let display = SessionDisplayTitle.disambiguate(rows.map {
            .init(id: $0.id, title: .init(primary: $0.name, harness: SessionDisplayTitle.harnessAliases($0.agent).first),
                  host: $0.hostName, address: $0.address ?? "")
        })
        return rows.map { row in
            var result = row
            result.disambiguator = display[row.id]?.disambiguator
            return result
        }
    }

    /// Passive registry, discovery/Needs You, tree, focus and cache events all
    /// update the same working set. Decoded previews are reused until their bytes change.
    func refreshQuickSwitcher() {
        let openSessions = snapshot.sessions.filter { !$0.isPlaceholder }
        let openIDs = Set(openSessions.map(\.id))
        let front = frontSessionID ?? snapshot.activeID
        let frontServer = front.flatMap { snapshot.session($0)?.serverID }
        let serverIDs = Set(servers.map(\.id))
        var urgentIDs = Set<String>()
        var additionalUrgentIDs = Set<String>()
        for entry in railUrgentEntries where entry.hostId == frontServer {
            if let target = tree.location(of: entry.id, serverId: entry.hostId)?.conversation.target, !target.isHcFinished {
                if let match = openSessions.first(where: {
                    $0.serverID == entry.hostId && $0.target?.sameIdentity(target) == true &&
                        $0.target?.hcCoreId == target.hcCoreId
                }) {
                    urgentIDs.insert(match.id)
                } else if target.manager == .hc,
                          QuickSwitcherLiveness.evaluate(OpenSession(id: entry.id, serverID: entry.hostId,
                              title: entry.title, target: target), serverIDs: serverIDs,
                              treeStore: .shared) == .verifiedLiveRemote {
                    // An unopened, verified helper is informational; it is not an actionable tab.
                    additionalUrgentIDs.insert(target.identity)
                }
            } else {
                let id = HomeTree.openSessionId(cardId: entry.id)
                if openSessions.contains(where: { $0.id == id && $0.serverID == entry.hostId }) {
                    urgentIDs.insert(id)
                }
            }
        }
        let projection = quickSwitcher.project(sessions: snapshot.sessions, currentID: front,
                                                previousID: history.previous(open: openIDs), treeStore: .shared,
                                                needsYouIDs: urgentIDs, serverIDs: serverIDs,
                                                verifiedTargets: railVerifiedTargets, additionalScopedUrgentIDs: additionalUrgentIDs,
                                                hostTitles: Dictionary(uniqueKeysWithValues: servers.map { ($0.id, $0.name) }))
        let newEnds = projection.confirmedEndedBindings.filter { id, generation in
            railReportedEnds[id] != generation && snapshot.session(id)?.remoteEndConfirmed != true
        }
        railReportedEnds = projection.confirmedEndedBindings
        if !newEnds.isEmpty, let services {
            Task { await services.registry.recordRailRemoteEnds(newEnds) }
        }
        let primaryIDs = Set(projection.switchableSlots.map(\.sessionID))
        railPreviewEntries = railPreviewEntries.filter { primaryIDs.contains($0.key) }
        railPreviews = railPreviews.filter { primaryIDs.contains($0.key) }
        railPreviewGenerations = railPreviewGenerations.filter { openIDs.contains($0.key) }
        for session in openSessions where primaryIDs.contains(session.id) {
            if railPreviewGenerations[session.id] != session.bindingGeneration {
                railPreviewEntries[session.id] = nil
                railPreviews[session.id] = nil
                railPreviewGenerations[session.id] = session.bindingGeneration
            }
            guard let entry = QuickSwitcherAppWiring.previewEntry(for: session, cache: homeSnapshotCache) else {
                railPreviewEntries[session.id] = nil
                railPreviews[session.id] = nil
                continue
            }
            if let previous = railPreviewEntries[session.id], previous.data == entry.data,
               previous.capturedAt == entry.capturedAt, var preview = railPreviews[session.id] {
                preview.isOffline = !session.isConnected
                railPreviews[session.id] = preview
            } else if let image = UIImage(data: entry.data) {
                railPreviewEntries[session.id] = entry
                railPreviews[session.id] = QuickSwitcherRailPreview(
                    image: image, capturedAt: entry.capturedAt, isOffline: !session.isConnected)
            } else {
                railPreviewEntries[session.id] = nil
                railPreviews[session.id] = nil
            }
        }
        quickRail.controller.update(projection: projection, previews: railPreviews, now: Date())
        let badgeCount = QuickSwitcherAppWiring.switcherBadgeCount(projection: projection, urgentIDs: urgentIDs)
        for (id, entry) in pages {
            if let button = entry.page.keyBar.switcherButton as? KeyBarSwitcherButton {
                button.needsYouCount = (id == front) ? badgeCount : 0
            }
        }
        switcher?.applySessions(switcherSessions(), currentID: snapshot.activeID)
    }

    private static func switcherStatus(
        _ status: SessionStatus, activity conversation: TreeConversation?, needsYou: Bool
    ) -> (String, HomeStatusTone) {
        if needsYou { return (L10n.Home.needsYouState, .warning) }
        switch status {
        case .connected:
            let label = conversation?.activityLabel ?? ""
            return label.isEmpty ? (L10n.Home.connected, .success) : (label, HomeStatusTone.forActivity(conversation?.activity))
        case .connecting: return (L10n.App.statusConnecting, .warning)
        case .reconnecting: return (L10n.App.statusReconnecting, .warning)
        case .needsUser: return (L10n.Home.needsYouState, .warning)
        case .failed: return (L10n.Home.failed, .danger)
        case .disconnected: return (L10n.App.statusOffline, .idle)
        }
    }

    func showSwitcher(currentID: String? = nil) {
        guard let services, switcher == nil else { return }
        let current = currentID ?? snapshot.activeID
        let panel = SessionSwitcherViewController(
            theme: theme, sessions: switcherSessions(currentID: current), currentID: current, renamer: renamer)
        panel.tracker = PreviousSessionTracker(currentID: current, previousID: history.previous(open: Set(pages.keys)))
        panel.view.accessibilityIdentifier = AppIdentifiers.switcher
        panel.onSelect = { [weak self, weak panel] id in
            panel?.dismiss(animated: true)
            self?.focus(id, services: services, origin: .quickSwitch)
        }
        panel.onPreviousSession = { [weak self, weak panel] id in
            panel?.dismiss(animated: true)
            self?.focus(id, services: services, origin: .quickSwitch)
        }
        // F3b (A6): a titled sheet with Close; rows can be closed or have their address copied.
        panel.onClose = { [weak self] id in self?.closeSession(id) }
        panel.onCopyAddress = { [weak self] id in self?.copyAddress(of: id) }
        switcher = panel
        let sheet = panel.makeSheet(regularWidth: shell.traitCollection.horizontalSizeClass == .regular)
        if let id = frontSessionID, let page = pages[id]?.page, let height = lowerHalfHeight(for: page) {
            sheet.modalPresentationStyle = .pageSheet
            sheet.sheetPresentationController?.detents = [.custom(identifier: .init("lower-half")) {
                min(height, $0.maximumDetentValue)
            }]
            sheet.sheetPresentationController?.prefersGrabberVisible = true
        }
        topPresenter().present(sheet, animated: true)
    }

    /// Long press on the title: back to the previous session; with none, the last output can be copied.
    private func titleLongPress(_ id: String) {
        if history.previous(open: Set(pages.keys)) != nil {
            showPreviousSession()
        } else {
            offerCopyLastOutput(id)
        }
    }


    private func installCapsule() {
        let overlay = CapsuleOverlayView()
        overlay.accessibilityIdentifier = AppIdentifiers.capsule
        overlay.translatesAutoresizingMaskIntoConstraints = false
        shell.view.addSubview(overlay)
        shell.addChild(capsule)
        capsule.view.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(capsule.view)
        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: shell.view.safeAreaLayoutGuide.topAnchor),
            overlay.leadingAnchor.constraint(equalTo: shell.view.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: shell.view.trailingAnchor),
            // F3b (A4): no fixed height (it was 96 pt and cut the capsule's touches at accessibility sizes); the
            // capsule's own view says how tall it is.
            capsule.view.topAnchor.constraint(equalTo: overlay.topAnchor),
            capsule.view.leadingAnchor.constraint(equalTo: overlay.leadingAnchor),
            capsule.view.trailingAnchor.constraint(equalTo: overlay.trailingAnchor),
            capsule.view.bottomAnchor.constraint(equalTo: overlay.bottomAnchor),
        ])
        capsule.didMove(toParent: shell)
    }


    func newSession(serverID: String, initialDirectory: String? = nil, permitsPresentation: (() -> Bool)? = nil) {
        guard let services, let server = servers.first(where: { $0.id == serverID }),
              let plan = try? ConnectionPlan(profile: server), permitsPresentation?() != false else { return }
        Task { [weak self] in
            guard let self, permitsPresentation?() != false else { return }
            let ensuredResult = OSAllocatedUnfairLock(initialState: Optional<EnsuredConnection>.none)
            let page = await services.lanGate.connect(host: server.host) {
                let target = EnsureTarget(
                    role: HomeDiscoveryRead.role(serverID: serverID), plan: plan, attach: nil,
                    hostPins: await services.catalog.hostPins(serverID: serverID))
                if case let .connected(connection) = await services.ensurer.ensureConnected(
                    target, intent: .interactive, entry: .foreground) {
                    ensuredResult.withLock { $0 = connection }
                }
            }
            guard permitsPresentation?() != false else { return }
            if let page {
                showLocalNetworkDenied(page) { [weak self] in
                    self?.newSession(serverID: serverID, initialDirectory: initialDirectory, permitsPresentation: permitsPresentation)
                }
                return
            }
            guard let ensured = ensuredResult.withLock({ $0 }) else {
                let alert = UIAlertController(title: L10n.App.cantReach(server.name), message: nil, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: L10n.Common.ok, style: .default))
                topPresenter().present(alert, animated: true)
                return
            }
            if await services.discovery.managers[serverID] == nil, permitsPresentation?() != false { _ = await services.discovery.read(server) }
            guard permitsPresentation?() != false else { return }
            let managers = await services.discovery.managers[serverID] ?? []
            guard permitsPresentation?() != false else { return }
            await takeReads(services)
            guard permitsPresentation?() != false else { return }
            presentNewSession(
                server: server, connection: ensured.connection, managers: managers, services: services,
                initialDirectory: initialDirectory
            )
        }
    }

    private func presentNewSession(
        server: ServerProfile, connection: any ChainConnection, managers: Set<RemoteSessionManager>,
        services: AppServices, initialDirectory: String? = nil
    ) {
        let picker = ExecDirectoryBackend.over(connection).server(id: server.id)
        let probe = NewSessionProbes.probe(
            managers: managers, targets: discovered[server.id]?.targets ?? [], picker: picker)
        let creator = ChainNewSessionCreator(
            serverID: server.id, created: services.created, tmux: ChainTmux.runner(connection),
            hc: { request in try await HcCall.create(request, on: connection) },
            rex: AppRexCreate.make(connection))
        let recents = DefaultsDirectoryRecents(defaults: services.defaults)
        let theme = theme
        let model = NewSessionModel(probe: probe)
        if let dir = initialDirectory?.trimmingCharacters(in: .whitespacesAndNewlines), !dir.isEmpty {
            model.folder = dir
        }
        let panel = NewSessionViewController(
            theme: theme, model: model, creator: creator,
            presentFolderPicker: { from, start, completion in
                DirectoryPicker.present(
                    from: from, server: picker, start: start,
                    options: DirectoryPickerOptions(recentsStore: recents, theme: theme), completion: completion)
            }, computerName: server.name)
        panel.onCreated = { [weak self, weak panel] (reference: String) in
            panel?.dismiss(animated: true)
            Task { [weak self] in
                guard let self, let made = await services.created.take(reference) else { return }
                switch SessionRouting.pick(serverID: made.serverID, target: made.target, snapshot: snapshot) {
                case let .focus(id): focus(id, services: services)
                case let .open(serverID, target): open(serverID: serverID, target: target, services: services)
                case .history, .addComputer, .none: break
                }
            }
        }
        let navigation = UINavigationController(rootViewController: panel)
        let regular = shell.traitCollection.horizontalSizeClass == .regular
        NewSessionViewController.configurePresentation(of: navigation, regularWidth: regular)
        topPresenter().present(navigation, animated: true) { [weak panel] in
            if !regular { panel?.configureSheetPresentation() }
        }
    }


    func showLocalNetworkDenied(_ model: ConnectionFailureModel, retry: @escaping () -> Void) {
        let sheet = SheetHandle()
        let controller = ConnectionFailureViewController(
            theme: theme, model: model,
            onRetry: {
                sheet.dismiss { retry() }
                return nil
            },
            onClose: { sheet.dismiss() })
        sheet.present(AppSheet(root: controller) {}, over: topPresenter())
    }


    private func installSettingsButton() {
        func makeItem() -> UIBarButtonItem {
            let item = UIBarButtonItem(
                image: UIImage(systemName: "gearshape"),
                primaryAction: UIAction { [weak self] _ in self?.showSettings() })
            item.accessibilityIdentifier = AppIdentifiers.settings
            item.accessibilityLabel = L10n.Settings.title
            return item
        }
        settingsItems = (makeItem(), makeItem())
        installBarItems()
    }

    /// #882 (D4 nav): Settings and + share one trailing Liquid Glass pill ("Group, Don't Scatter").
    /// In split view the primary sidebar owns them so they stay reachable while Terminal/Files/Git is open;
    /// `dashboard` hides them beside the sidebar (`HomeListViewController`).
    private func installBarItems() {
        func groups(settings: UIBarButtonItem?, add: UIBarButtonItem?) -> [UIBarButtonItemGroup] {
            let items = [settings, add].compactMap { $0 }
            guard !items.isEmpty else { return [] }
            return [ShellBarItems.group(items, priority: .high)]
        }
        home.barItemGroups = groups(settings: settingsItems?.home, add: addItem)
        dashboard.barItemGroups = groups(settings: settingsItems?.dashboard, add: dashboardAddItem)
    }

    /// ⌘N on Home: a new session on the computer in front, else the first connected one, else add a computer.
    func newSessionFromKeyboard() {
        let connected = tree.machines.filter(\.connected).map(\.serverId)
        let front = snapshot.active?.serverID
        if let id = front.flatMap({ id in connected.contains(id) ? id : nil }) ?? connected.first {
            newSession(serverID: id)
        } else if servers.isEmpty {
            startPairing()
        } else if let first = servers.first {
            newSession(serverID: first.id)
        }
    }

    /// NR-80 (data_migration.md §5.3): never an empty Home when U1 as a whole could not be read.
    private func presentMigrationUnreadable(_ services: AppServices) {
        guard migrationPage == nil else { return }
        let page = MigrationUnreadableViewController(
            theme: theme, diagnostic: services.migrationAudit.diagnostic,
            onSendDiagnostics: { [weak self] _ in self?.showMigrationDiagnostics() },
            onAddComputer: { [weak self] in self?.startPairing() })
        migrationPage = page
        shell.showPage(page, drawsOwnTopBar: false, animated: false)
    }

    private func showMigrationDiagnostics() {
        guard let services else { return }
        let support = SupportDiagnosticsViewController(
            theme: theme, diagnostics: services.diagnostics, trace: services.trace)
        let navigation = UINavigationController(rootViewController: support)
        topPresenter().present(navigation, animated: true)
    }

    func showSettings() {
        guard let appSettings, let terminalSettings else { return }
        let root = SettingsRootViewController(
            theme: theme, model: appSettings, appVersion: AppInfo.version, appBuild: AppInfo.build,
            terminal: terminalSettings, terminalFonts: AppInfo.terminalFonts)
        root.language = languageSettings
        root.homeLayout = homeLayout
        root.backgroundKeepAlive = backgroundKeepAliveSettings
        root.terminalFrameRate = terminalFrameRateSettings
        root.onCustomizeKeyBar = { [weak self] page in self?.pushKeyBarEditor(on: page.navigationController) }
        installM4Settings(on: root)
        installM5Settings(on: root)
        let navigation = UINavigationController(rootViewController: root)
        let done = UIBarButtonItem(
            title: L10n.Common.done,
            primaryAction: UIAction { [weak navigation] _ in navigation?.dismiss(animated: true) })
        done.style = .done
        root.navigationItem.rightBarButtonItem = done
        settingsNavigation = navigation
        topPresenter().present(navigation, animated: true)
    }

    private func pushKeyBarEditor(on navigation: UINavigationController?) {
        guard let services, let navigation else { return }
        Task {
            let model = await services.preferences.keyBarModel()
            let editor = KeyBarSettingsViewController(theme: theme, model: model)
            navigation.pushViewController(editor, animated: true)
        }
    }

    private func presentKeyBarEditor(from page: UIViewController) {
        guard let services else { return }
        Task {
            let model = await services.preferences.keyBarModel()
            let editor = KeyBarSettingsViewController(theme: theme, model: model)
            let navigation = UINavigationController(rootViewController: editor)
            page.present(navigation, animated: true)
            TerminalCoverTracker.track(navigation)
        }
    }

    private func presentTerminalAppearance(from page: UIViewController) {
        guard let terminalSettings else { return }
        if quickRail.controller.isCovering { quickRail.controller.suspend() }
        let settings = TerminalSettingsViewController(
            theme: theme,
            model: terminalSettings,
            fonts: AppInfo.terminalFonts,
            frameRateModel: terminalFrameRateSettings)
        settings.onCustomizeKeyBar = { [weak self] viewController in
            self?.pushKeyBarEditor(on: viewController.navigationController)
        }
        let navigation = UINavigationController(rootViewController: settings)
        let done = UIBarButtonItem(
            title: L10n.Common.done,
            primaryAction: UIAction { [weak navigation] _ in navigation?.dismiss(animated: true) })
        done.style = .done
        settings.navigationItem.rightBarButtonItem = done
        settings.navigationItem.shinNeverMinimizeBar()
        let presenter = topPresenter()
        presenter.present(navigation, animated: true)
        TerminalCoverTracker.track(navigation)
    }

    private func customTitle(serverID: String, target: RemoteSessionTarget) -> String? {
        guard let serverMap = sessionCustomTitles[serverID] else { return nil }
        return SessionTitleSanitizer.customTitle(for: target, in: serverMap)
    }

    private func saveCustomTitle(_ clean: String, serverID: String, target: RemoteSessionTarget, services: AppServices) {
        let exact = SessionTitleSanitizer.targetKey(for: target)
        var serverMap = sessionCustomTitles[serverID] ?? [:]
        for stale in SessionTitleSanitizer.matchingPartialKeys(for: target, in: serverMap.keys) {
            serverMap.removeValue(forKey: stale)
        }
        serverMap[exact] = clean
        sessionCustomTitles[serverID] = serverMap
        let defaults = services.defaults
        let receipt = services.receipt
        Task {
            await SessionCustomTitleStore.set(
                title: clean, serverID: serverID, target: target, defaults: defaults, receipt: receipt)
        }
    }

    private func renameAgentEntries() -> [AgentEntry] {
        var entries = railUrgentEntries
        var seen = Set(entries.map { "\($0.hostId)/\($0.id)" })
        if let views = m4.pushStatus?.views(servers.map(\.id)) {
            for server in servers {
                guard let view = views[server.id] else { continue }
                for conversation in view.conversations {
                    let key = "\(server.id)/\(conversation.id)"
                    guard seen.insert(key).inserted else { continue }
                    entries.append(AgentEntry(conversation: conversation, hostId: server.id, hostName: server.name))
                }
            }
        }
        return entries
    }

    private func presentRenameAlert(
        title currentTitle: String,
        message: String? = nil,
        onConfirm: @escaping (String) -> Void
    ) {
        if quickRail.controller.isCovering { quickRail.controller.suspend() }
        let alert = UIAlertController(title: L10n.Home.renameSession, message: message, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = currentTitle
            field.autocapitalizationType = .sentences
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: L10n.Common.rename, style: .default) { [weak alert] _ in
            guard let raw = alert?.textFields?.first?.text,
                  let clean = SessionTitleSanitizer.sanitize(raw) else { return }
            onConfirm(clean)
        })
        topPresenter().present(alert, animated: true)
        TerminalCoverTracker.track(alert)
    }

    private func promptRenameOpenSession(id: String) {
        guard let session = snapshot.session(id) else { return }
        let current = HomeRenameResolver.prefillTitle(
            target: .openSession(id: id), fallbackTitle: session.title,
            sessions: snapshot.sessions, customTitles: sessionCustomTitles)
        let host = servers.first { $0.id == session.serverID }?.name
        presentRenameAlert(title: current, message: host) { [weak self] clean in
            self?.renameOpenSession(id: id, to: clean)
        }
    }

    func renameOpenSession(id: String, to rawTitle: String) {
        guard let services, let clean = SessionTitleSanitizer.sanitize(rawTitle) else { return }
        if let session = snapshot.session(id), let target = session.target {
            saveCustomTitle(clean, serverID: session.serverID, target: target, services: services)
        }
        Task { @MainActor [weak self] in
            _ = await services.registry.rename(id, to: clean)
            guard let self else { return }
            self.refreshOpenPages()
            self.render()
            self.refreshQuickSwitcher()
        }
    }

    private func promptRenameHomeRow(rowId: String, serverId: String?, currentTitle: String) {
        guard let resolved = HomeRenameResolver.resolve(
            rowId: rowId, serverId: serverId, tree: tree,
            sessions: snapshot.sessions, servers: servers,
            agentEntries: renameAgentEntries()
        ) else { return }
        let resolvedServerId: String?
        switch resolved {
        case let .openSession(id): resolvedServerId = snapshot.session(id)?.serverID
        case let .target(targetServerID, _): resolvedServerId = targetServerID
        }
        let prefill = HomeRenameResolver.prefillTitle(
            target: resolved, fallbackTitle: currentTitle,
            sessions: snapshot.sessions, customTitles: sessionCustomTitles)
        let host = resolvedServerId.flatMap { id in servers.first { $0.id == id }?.name }
        presentRenameAlert(title: prefill, message: host) { [weak self] clean in
            self?.renameHomeRow(target: resolved, to: clean)
        }
    }

    private func renameHomeRow(target resolved: HomeRenameTarget, to rawTitle: String) {
        guard let services, let clean = SessionTitleSanitizer.sanitize(rawTitle) else { return }
        switch resolved {
        case let .openSession(sessionID):
            renameOpenSession(id: sessionID, to: clean)
        case let .target(targetServerID, target):
            saveCustomTitle(clean, serverID: targetServerID, target: target, services: services)
            render()
            refreshOpenPages()
            refreshQuickSwitcher()
        }
    }

    private func installKeyBarSwitcherButton(on page: TerminalPageViewController, sessionID: String) {
        guard page.keyBar.switcherButton == nil else { return }
        let button = KeyBarSwitcherButton(theme: theme)
        button.hostCoordinateView = { [weak page] in page?.view }
        button.canBeginInteraction = { [weak self, weak page] in
            guard let self, let page else { return false }
            if self.m5.voiceFlows.overlay(for: sessionID)?.controller.busy == true { return false }
            return self.quickRail.permitsButtonInteraction(on: page, coordinator: self)
        }
        button.onTap = { [weak self, weak page, weak button] in
            guard let self, let page, let button else { return }
            self.handleKeyBarSwitcherTap(from: button, on: page)
        }
        button.onScrubBegan = { [weak self, weak page, weak button] point in
            guard let self, let page, let button else { return }
            self.handleKeyBarSwitcherScrubBegan(from: button, at: point, on: page)
        }
        button.onScrubChanged = { [weak self, weak page] point in
            guard let self, let page, self.quickRail.isAttached(to: page) else { return }
            self.quickRail.controller.updateScrub(at: point)
        }
        button.onScrubEnded = { [weak self, weak page] point in
            guard let self, let page, self.quickRail.isAttached(to: page) else { return }
            self.quickRail.controller.endScrub(at: point)
        }
        button.onScrubCancelled = { [weak self, weak page] in
            guard let self, let page, self.quickRail.isAttached(to: page) else { return }
            self.quickRail.controller.cancelScrub(animated: false)
        }
        button.onPreviousSessionAction = { [weak self] in self?.showPreviousSession() }
        button.onAllSessionsAction = { [weak self, weak page] in
            self?.showSwitcher(currentID: page?.session.id)
        }
        page.keyBar.setSwitcherButton(button)
    }

    private func anchorRect(for button: KeyBarSwitcherButton, on page: TerminalPageViewController) -> CGRect {
        let barRect = page.keyBar.convert(page.keyBar.bounds, to: page.view)
        let raw = button.convert(button.bounds, to: page.view)
        let clipped = raw.intersection(barRect)
        return clipped.isNull ? raw : clipped
    }

    private func handleKeyBarSwitcherTap(from button: KeyBarSwitcherButton, on page: TerminalPageViewController) {
        // M06 Duo Laptop: horizontal fold -> route safely to lower-half switcher sheet (never cross fold).
        if lowerHalfHeight(for: page) != nil {
            showSwitcher(currentID: page.session.id)
            return
        }
        quickRail.attach(to: page, coordinator: self)
        quickRail.updateGeometry(coordinator: self)
        refreshQuickSwitcher()
        let rect = anchorRect(for: button, on: page)
        quickRail.controller.reveal(from: rect, accessibilityReturnView: button, animated: true)
    }

    private func handleKeyBarSwitcherScrubBegan(
        from button: KeyBarSwitcherButton,
        at point: CGPoint,
        on page: TerminalPageViewController
    ) {
        if lowerHalfHeight(for: page) != nil {
            button.cancelInteraction()
            showSwitcher(currentID: page.session.id)
            return
        }
        quickRail.attach(to: page, coordinator: self)
        quickRail.updateGeometry(coordinator: self)
        refreshQuickSwitcher()
        let rect = anchorRect(for: button, on: page)
        quickRail.controller.beginScrub(from: rect, at: point, accessibilityReturnView: button, animated: true)
    }

    /// Settings ▸ Appearance: the window style, the shell and every open terminal's colours, on the next frame.
    func applyAppearance(_ mode: AppColorMode) {
        guard let window else { return }
        switch mode {
        case .system: window.overrideUserInterfaceStyle = .unspecified
        case .dark: window.overrideUserInterfaceStyle = .dark
        case .light: window.overrideUserInterfaceStyle = .light
        }
        let dark: Bool
        switch mode {
        case .dark: dark = true
        case .light: dark = false
        case .system: dark = window.traitCollection.userInterfaceStyle != .light
        }
        // D3 (R1b): the UI gets the App appearance; terminals draw the palette chosen in Settings ▸ Terminal ▸ Colors.
        let next = ShellAppearance.uiTheme(dark: dark)
        theme = next
        quickRail.detach()
        quickRail = AppQuickSwitcherRail(theme: next)
        if let id = frontSessionID, let page = pages[id]?.page {
            quickRail.attach(to: page, coordinator: self)
        }
        refreshQuickSwitcher()
        shell.apply(theme: next)
        home.apply(theme: next)
        dashboard.apply(theme: next)
        migrationPage?.apply(theme: next)
        resetOnboardingStart() // F3 (A1): the start section is built for one theme; the next render rebuilds it
        prompts.theme = next
        capsule.theme = next
        // F2b (#752): Settings is open when Appearance changes; its pages were built with the old theme.
        if let settingsNavigation { SettingsThemeRefresh.apply(next, to: settingsNavigation) }
        // #721: an Automatic palette follows Light/Dark; a chosen palette stays. The fanout recolours open terminals.
        appearance.setDark(dark)
        applyScreenAppearance(next)
    }

    func installHomeMenuProxies() {
        for list in [home, dashboard] {
            guard list.isViewLoaded else { continue }
            let key = ObjectIdentifier(list)
            let proxy: HomeComputerMenuProxy
            if let existing = homeMenuProxies[key] {
                proxy = existing
            } else {
                proxy = HomeComputerMenuProxy(
                    list: list,
                    onConnectionDetails: { [weak self] serverID in self?.showConnectionDetails(serverID: serverID) },
                    onHookHost: { [weak self] serverID in self?.showHookHost(serverID) },
                    onRemoteScreen: { [weak self] serverID in
                        self?.openRemoteScreen(serverID: serverID, from: .computerContextMenu)
                    }
                )
                homeMenuProxies[key] = proxy
            }
            if list.collectionView.delegate !== proxy {
                list.collectionView.delegate = proxy
            }
        }
    }

    func presentHerdrHistory(_ item: HomeHistorySelection) {
        guard let services, let server = servers.first(where: { $0.id == item.serverID }) else { return }
        let sheet = SheetHandle()
        let viewer = HerdrHistoryViewController(
            theme: theme,
            selection: item,
            computerName: server.name,
            loadOutput: {
                try await HomeHerdrActions.readHistory(
                    server: server, selection: item, lines: 200,
                    ensurer: services.ensurer,
                    pins: { id in await services.catalog.hostPins(serverID: id) }
                )
            },
            onNewSession: { [weak self] in
                sheet.dismiss {
                    self?.newSession(serverID: item.serverID, initialDirectory: item.directory)
                }
            },
            onClose: { sheet.dismiss() }
        )
        sheet.present(AppSheet(root: viewer) {}, over: topPresenter())
    }

    func showConnectionDetails(serverID: String, sessionID: String? = nil) {
        guard let server = servers.first(where: { $0.id == serverID }) else { return }
        let session = sessionID.flatMap { snapshot.session($0) }
        let summary = ConnectionDetailsSummary.build(server: server, session: session)
        let sheet = SheetHandle()
        weak var pageRef: ConnectionDetailsViewController?
        let page = ConnectionDetailsViewController(
            theme: theme,
            summary: summary,
            onOpenHook: { [weak self] in
                self?.showHookHost(server.id, on: pageRef?.navigationController)
            },
            onClose: { sheet.dismiss() }
        )
        pageRef = page
        sheet.present(AppSheet(root: page) {}, over: topPresenter())
    }
}

private final class TrackedDeleteRevocation: RevocationEntry, @unchecked Sendable {
    private let base: any RevocationEntry
    private let onOutcome: @Sendable (RevocationOutcome) -> Void

    init(base: any RevocationEntry, onOutcome: @escaping @Sendable (RevocationOutcome) -> Void) {
        self.base = base
        self.onOutcome = onOutcome
    }

    func hasDeviceKey(serverID: String) async -> Tri {
        await base.hasDeviceKey(serverID: serverID)
    }

    func revoke(serverID: String) async -> RevocationOutcome {
        let outcome = await base.revoke(serverID: serverID)
        onOutcome(outcome)
        return outcome
    }
}

/// #906: a language switch relabels the app in place. Settings refreshes its own stack; Home, open terminal pages,
/// the helpers viewer, the switcher, the capsule and an open remote screen relabel without reconnecting.
extension AppCoordinator: LanguageApplying {
    func applyLanguage(_ language: AppLanguage) {
        home.applyLanguage()
        dashboard.applyLanguage()
        addItem?.accessibilityLabel = L10n.Common.add
        dashboardAddItem?.accessibilityLabel = L10n.Common.add
        settingsItems?.home.accessibilityLabel = L10n.Settings.title
        settingsItems?.dashboard.accessibilityLabel = L10n.Settings.title
        for (id, entry) in pages {
            entry.page.applyLanguage()
            if let session = snapshot.session(id) {
                entry.page.setHostMenuActions(hostMenuActions(serverID: session.serverID, sessionID: id))
            }
        }
        helpersViewer?.controller?.applyLanguage()
        switcher?.applyLanguage()
        quickRail.controller.applyLanguage()
        capsule.applyLanguage()
        applyScreenLanguage()
        resetOnboardingStart()
        render()
    }

    /// The host section of a terminal page's top-bar menu, in the current UI language.
    func hostMenuActions(serverID: String, sessionID: String) -> [UIAction] {
        [
            UIAction(title: L10n.App.connectionDetails, image: UIImage(systemName: "network")) { [weak self] _ in
                self?.showConnectionDetails(serverID: serverID, sessionID: sessionID)
            },
            UIAction(title: L10n.App.remoteScreen, image: UIImage(systemName: "display")) { [weak self] _ in
                self?.openRemoteScreen(serverID: serverID, from: .terminalMenu)
            },
        ]
    }
}

/// A transparent Auto Layout observer of the terminal canvas. Its frame changes
/// when the bars, keyboard, safe area, or page geometry change.
@MainActor
final class RailLayoutObserver: UIView {
    var onGeometry: (() -> Void)?
    var onEscape: (() -> Void)?
    private var scheduled = false

    override var frame: CGRect {
        didSet { if frame != oldValue { geometryChanged() } }
    }

    override var bounds: CGRect {
        didSet { if bounds != oldValue { geometryChanged() } }
    }

    override var center: CGPoint {
        didSet { if center != oldValue { geometryChanged() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        geometryChanged()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        geometryChanged()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        geometryChanged()
    }

    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape))]
    }

    @objc private func escape() { onEscape?() }

    private func geometryChanged() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.onGeometry?()
        }
    }
}

@MainActor
final class AppQuickSwitcherRail {
    let controller: QuickSwitcherRailOverlayController
    private weak var page: TerminalPageViewController?
    private var observer: RailLayoutObserver?
    private var action: UIAccessibilityCustomAction?
    private var coverObservation: NSObjectProtocol?
    private var operationTask: Task<Void, Never>?

    init(theme: ShinTheme) {
        controller = QuickSwitcherRailOverlayController(theme: theme)
    }

    func attach(to page: TerminalPageViewController, coordinator: AppCoordinator) {
        guard self.page !== page else {
            updateGeometry(coordinator: coordinator)
            return
        }
        detach()
        self.page = page

        let title = page.topBar.titleButton
        let observer = RailLayoutObserver()
        self.observer = observer
        observer.translatesAutoresizingMaskIntoConstraints = false
        observer.isUserInteractionEnabled = false
        observer.isAccessibilityElement = false
        page.view.addSubview(observer)
        NSLayoutConstraint.activate([
            observer.topAnchor.constraint(equalTo: page.canvas.topAnchor),
            observer.bottomAnchor.constraint(equalTo: page.canvas.bottomAnchor),
            observer.leadingAnchor.constraint(equalTo: page.canvas.leadingAnchor),
            observer.trailingAnchor.constraint(equalTo: page.canvas.trailingAnchor)
        ])
        observer.registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self,
                                          UITraitUserInterfaceIdiom.self, UITraitLayoutDirection.self]) { [weak self, weak coordinator]
            (_: RailLayoutObserver, _: UITraitCollection) in
            guard let coordinator else { return }
            self?.updateGeometry(coordinator: coordinator)
        }
        observer.onGeometry = { [weak self, weak coordinator] in
            guard let coordinator else { return }
            self?.updateGeometry(coordinator: coordinator)
        }
        observer.onEscape = { [weak controller] in controller?.cancel() }
        controller.powerStateSource = coordinator.services?.powerState
        controller.onPresentationGenerationChanged = { [weak self] in self?.operationTask?.cancel() }
        controller.permitsPresentation = { [weak page, weak coordinator] in
            guard let page, let coordinator, let id = coordinator.frontSessionID,
                  coordinator.pages[id]?.page === page, coordinator.lifecycleActive,
                  !coordinator.shell.hasPendingTerminalTransition, page.selectedTool == .terminal,
                  page.voiceCapsule?.isHidden != false,
                  page.viewIfLoaded?.window != nil else { return false }
            var owner: UIViewController? = page
            while let visible = owner {
                if visible.presentedViewController != nil { return false }
                owner = visible.parent
            }
            return true
        }
        coverObservation = NotificationCenter.default.addObserver(
            forName: TerminalCoverTracker.coverDidChangeNotification, object: nil, queue: .main) { [weak controller] _ in
                MainActor.assumeIsolated {
                    if controller?.permitsPresentation?() == false { controller?.suspend() }
                }
            }
        controller.onSelectDestination = { [weak self, weak coordinator] slot in
            if let coordinator { self?.consume(.destination(slot, confirm: nil), coordinator: coordinator) }
        }
        controller.onSelectScrubDestination = { [weak self, weak coordinator] slot, confirm in
            if let coordinator {
                self?.consume(.destination(slot, confirm: confirm), coordinator: coordinator)
            } else {
                confirm(false)
            }
        }
        controller.onOpenAllSessions = { [weak self, weak coordinator] in
            if let coordinator { self?.consume(.allSessions, coordinator: coordinator) }
        }
        controller.onNewSession = { [weak self, weak coordinator] in
            if let coordinator { self?.consume(.newSession, coordinator: coordinator) }
        }
        controller.onOverlayCoverChange = { [weak page, weak observer] presented in
            guard let page else { return }
            page.terminalView.overlayCover = presented ? .partial : .none
            if !presented, observer?.isFirstResponder == true {
                observer?.resignFirstResponder()
            }
        }
        controller.onPresentationSettled = { [weak page, weak observer] in
            guard let page, !page.terminalView.isFirstResponder, page.terminalView.markedTextRange == nil,
                  page.composerView.isHidden else { return }
            observer?.becomeFirstResponder()
        }
        controller.attach(to: page, host: page.view, accessibilityReturnView: title)
        page.onTerminalCanvasVisibilityChanged = { [weak self, weak coordinator] in
            guard let coordinator else { return }
            self?.updateGeometry(coordinator: coordinator)
        }
        let action = controller.accessibilityAction()
        self.action = action
        title.accessibilityCustomActions = (title.accessibilityCustomActions ?? []) + [action]
        updateGeometry(coordinator: coordinator)
    }

    func isAttached(to page: TerminalPageViewController) -> Bool {
        self.page === page
    }

    func permitsButtonInteraction(on page: TerminalPageViewController, coordinator: AppCoordinator) -> Bool {
        guard let id = coordinator.frontSessionID,
              coordinator.pages[id]?.page === page,
              coordinator.lifecycleActive,
              !coordinator.shell.hasPendingTerminalTransition,
              page.selectedTool == .terminal,
              page.voiceCapsule?.isHidden != false,
              page.viewIfLoaded?.window != nil else { return false }
        var owner: UIViewController? = page
        while let visible = owner {
            if visible.presentedViewController != nil { return false }
            owner = visible.parent
        }
        return true
    }

    private enum Operation {
        case destination(QuickSwitcherRailProjection.PrimarySlot, confirm: (@MainActor (Bool) -> Void)?)
        case allSessions
        case newSession
    }

    private func consume(_ operation: Operation, coordinator: AppCoordinator) {
        guard let source = controller.projection?.current, let page, let services = coordinator.services,
              let router = coordinator.immediateOpen,
              controller.permitsPresentation?() == true,
              page.terminalView.markedTextRange == nil, !page.composerView.hasMarkedText else {
            if case let .destination(_, confirm) = operation { confirm?(false) }
            return
        }
        let intent = router.beginNavigation()
        let presentation = controller.presentationGeneration
        let valid = { [weak self, weak coordinator, weak page, weak router] in
            guard let self, let coordinator, let page, let router else { return false }
            return self.page === page && coordinator.quickRail === self &&
                router.generation == intent && self.controller.presentationGeneration == presentation &&
                self.controller.permitsPresentation?() == true &&
                coordinator.frontSessionID == source.id &&
                coordinator.snapshot.session(source.id)?.bindingGeneration == source.bindingGeneration &&
                page.terminalView.markedTextRange == nil && !page.composerView.hasMarkedText
        }
        operationTask = Task { @MainActor [weak coordinator] in
            let latest = await services.registry.snapshot()
            guard !Task.isCancelled, let coordinator, valid(), let current = latest.session(source.id),
                  current.bindingGeneration == source.bindingGeneration else {
                if case let .destination(_, confirm) = operation { confirm?(false) }
                return
            }
            switch operation {
            case let .destination(slot, confirm):
                let serverIDs = Set(coordinator.servers.map(\.id))
                let projection = coordinator.quickSwitcher.project(sessions: latest.sessions,
                    currentID: source.id, previousID: nil, treeStore: .shared, needsYouIDs: [],
                    serverIDs: serverIDs, verifiedTargets: coordinator.railVerifiedTargets)
                guard QuickSwitcherAppWiring.canSelect(slot, sessions: latest.sessions, projection: projection),
                      let destination = latest.session(slot.id) else {
                    confirm?(false)
                    return
                }
                let host = coordinator.servers.first { $0.id == destination.serverID }?.host
                let verified = coordinator.railVerifiedTargets[destination.serverID] ?? []
                let shown = await router.quickSwitch(host: host, intent: intent, prepare: {
                    await services.registry.prepareQuickSwitch(sourceID: source.id,
                        sourceGeneration: source.bindingGeneration, destinationID: slot.id,
                        destinationGeneration: slot.bindingGeneration, serverIDs: serverIDs,
                        treeStore: .shared, verifiedTargets: verified)
                }, permitsCommit: valid)
                if let confirm {
                    confirm(shown != nil)
                } else if shown != nil {
                    ShinHaptics.selection()
                }
            case .allSessions:
                coordinator.showSwitcher(currentID: current.id)
            case .newSession:
                coordinator.newSession(serverID: current.serverID, permitsPresentation: valid)
            }
        }
    }

    func detachIfAttached(to page: TerminalPageViewController) {
        if self.page === page { detach() }
    }

    func detach() {
        guard let page else { return }
        page.onTerminalCanvasVisibilityChanged = nil
        if let coverObservation { NotificationCenter.default.removeObserver(coverObservation) }
        coverObservation = nil
        controller.detach()
        operationTask?.cancel()
        operationTask = nil
        controller.onPresentationGenerationChanged = nil
        controller.powerStateSource = nil
        controller.permitsPresentation = nil
        controller.onSelectDestination = nil
        controller.onSelectScrubDestination = nil
        controller.onOpenAllSessions = nil
        controller.onNewSession = nil
        controller.onPresentationSettled = nil
        page.terminalView.overlayCover = .none
        controller.onOverlayCoverChange = nil
        observer?.removeFromSuperview()
        observer = nil
        if let action {
            let title = page.topBar.titleButton
            title.accessibilityCustomActions = title.accessibilityCustomActions?.filter { $0 !== action }
        }
        action = nil
        self.page = nil
    }

    func cancelEscape(on page: TerminalPageViewController) -> Bool {
        guard self.page === page, controller.isCovering else { return false }
        controller.cancel(animated: false)
        return true
    }

    func updateGeometry(coordinator: AppCoordinator, sidebarVisible: Bool? = nil) {
        guard let page, page.isViewLoaded else { return }
        let host = page.view!
        let canvas = page.canvas.convert(page.canvas.bounds, to: host)
        let safe = host.safeAreaLayoutGuide.layoutFrame
        let keyTop = page.keyBar.isHidden ? canvas.maxY : page.keyBar.convert(page.keyBar.bounds, to: host).minY
        let terminal = page.terminalView.convert(page.terminalView.bounds, to: host)
        let touchable = canvas.intersection(terminal).intersection(host.bounds)
        let usable = touchable.intersection(safe)
        let rtl = host.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let trailing = rtl ? usable.minX - host.bounds.minX : host.bounds.maxX - usable.maxX
        let leading = rtl ? host.bounds.maxX - usable.maxX : usable.minX - host.bounds.minX
        let visible = !usable.isNull && !usable.isEmpty && page.selectedTool == .terminal
        let configuration = QuickSwitcherRailConfiguration(
            topExclusion: visible ? max(0, usable.minY - host.bounds.minY) : 0,
            bottomExclusion: visible ? max(0, host.bounds.maxY - min(keyTop, usable.maxY)) : 0,
            trailingSafeInset: visible ? max(0, trailing) : 0,
            sidebarVisible: sidebarVisible ?? coordinator.shell.isSidebarVisible,
            isDuoLaptop: coordinator.lowerHalfHeight(for: page) != nil,
            isPad: page.traitCollection.userInterfaceIdiom == .pad,
            isLandscape: host.bounds.width > host.bounds.height,
            isTerminalVisible: visible,
            leadingExclusion: visible ? max(0, leading) : 0)
        if controller.configuration != configuration { controller.configuration = configuration }
        if controller.permitsPresentation?() == false { controller.suspend() }
    }

}

extension AppCoordinator {
    /// Fold rectangles are supplied by the existing scene geometry path in window
    /// coordinates. The lower sheet uses the usable region below the horizontal hinge.
    func lowerHalfHeight(for page: TerminalPageViewController) -> CGFloat? {
        guard let window = page.viewIfLoaded?.window else { return nil }
        let local = screen.windowFolds.map { ShellRect(page.view.convert($0, from: window)) }
        guard let top = ShellFold.topRegionHeight(height: page.view.bounds.height, folds: local),
              let hinge = local.first(where: { !$0.isVertical && $0.y == top }) else { return nil }
        return max(0, page.view.bounds.maxY - CGFloat(hinge.maxY) - page.view.safeAreaInsets.bottom)
    }
}
