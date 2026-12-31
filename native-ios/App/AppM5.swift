import AppCore
import AppShell
import AppWiring
import FilesUI
import Foundation
import GitUI
import PhotosUI
import SettingsUI
import ShinFiles
import ShinConnect
import ShinDesign
import ShinL10n
import ShinModels
import ShinSSH
import ShinStore
import ShinVoice
import TerminalScreen
import TerminalUI
import UIKit
import UniformTypeIdentifiers

/// NR-100: the coordinator's M5 state: overlay stores, the Files→Git root handoff and the Live Activity center.
@MainActor
final class AppM5State {
    var services: M5Services?
    let voiceFlows = M5SessionOverlayStore<TerminalVoiceFlow>()
    let attachmentFlows = M5SessionOverlayStore<TerminalAttachmentFlow>()
    var filesRoots: [String: String] = [:]
    /// #958: per-session Files roots (a tap-time `cwd` fallback), pending link targets and the link generation
    /// (a late `stat` for an older tap does nothing); cleaned with the page.
    let sessionFiles = M5SessionFilesState()
    let liveCenter = LiveTaskStatusCenter()
    /// SR-A4: keyed by computer, resolved path, size and date, 32 MiB / 24 pictures (shared by every preview).
    let imagePreviewCache = ImagePreviewCache()
}

/// The first answer of `work` within `budget`, else nil; `work` is never cancelled (it may hold a shared channel).
@MainActor
enum M5Race {
    static func first<T: Sendable>(
        within budget: Duration, _ work: @escaping @Sendable () async -> T?
    ) async -> T? {
        let box = M5RaceBox<T>()
        return await withCheckedContinuation { continuation in
            box.arm(continuation)
            Task.detached { box.answer(await work()) }
            Task.detached {
                try? await Task.sleep(for: budget)
                box.answer(nil)
            }
        }
    }
}

private final class M5RaceBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?
    private var done = false

    func arm(_ continuation: CheckedContinuation<T?, Never>) {
        lock.withLock { self.continuation = continuation }
    }

    func answer(_ value: T?) {
        let waiting: CheckedContinuation<T?, Never>? = lock.withLock {
            guard !done, let continuation else { return nil }
            done = true
            self.continuation = nil
            return continuation
        }
        waiting?.resume(returning: value)
    }
}

extension AppIdentifiers {
    static let attach = "terminal.attach"
    static let voiceSettings = "voiceSettings.list"
    static let helpPage = "help.page"
    static let supportPage = "support.page"
    static let serverInfoPage = "serverInfo.page"
}

private final class M5WeakBox<Value: AnyObject>: @unchecked Sendable {
    weak var value: Value?
    init(_ value: Value?) { self.value = value }
}

/// Per-attach local thumbnail bytes, captured when the picker returns so the
/// upload capsule and the composer chip can show them with 0 network latency.
/// `stagedForComposer` remembers that the pick belongs to the composer, so
/// hiding the composer mid-upload still completes the chip (never the terminal).
@MainActor
private final class M5PickedThumbnailBox {
    var data: Data?
    var stagedForComposer = false
}

@MainActor
private final class AppLiveTaskBridgeAdapter: LiveTaskActivityBridging {
    private let bridge: AppLiveActivityBridge

    init(bridge: AppLiveActivityBridge) {
        self.bridge = bridge
    }

    func status() async throws -> LiveTaskActivityState {
        let status = bridge.status()
        return LiveTaskActivityState(
            supported: status.supported, enabled: status.enabled, activityId: status.activityId,
            hostId: status.hostId, hostName: nil, phase: status.phase, pushToStart: status.pushToStart,
            startToken: status.startToken, build: status.build)
    }

    func start(hostId: String, hostName: String) async throws -> String {
        try bridge.start(hostId: hostId, name: hostName)
    }

    func bind(activityId: String, ticket: String, prefix: String) async throws {
        try bridge.bind(activityId: activityId, ticket: ticket, prefix: prefix)
    }

    func stop(activityId: String) async throws {
        await bridge.stop(activityId: activityId)
    }

    func openSettings() async throws {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            _ = await UIApplication.shared.open(url)
        }
    }
}

@MainActor
final class AppM5ToolHostViewController: UIViewController {
    private let theme: ShinTheme
    private let spinner = UIActivityIndicatorView(style: .medium)
    let label = UILabel()
    private var loadTask: Task<Void, Never>?
    private var embedded: UIViewController?
    private var embeddedTop: NSLayoutConstraint?
    /// #958: "Showing <hub> — this terminal runs on <peer>" for an unpaired federated terminal (non-blocking).
    let banner = UILabel()

    /// The mounted Files browser, driven live by terminal links.
    var embeddedBrowser: FileBrowserViewController? { embedded as? FileBrowserViewController }

    init(theme: ShinTheme) {
        self.theme = theme
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.canvas.uiColor
        spinner.color = theme.textSecondary.uiColor
        spinner.translatesAutoresizingMaskIntoConstraints = false
        label.font = ShinTypography.font(for: .secondary)
        label.textColor = theme.textSecondary.uiColor
        label.numberOfLines = 0
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView(arrangedSubviews: [spinner, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = ShinSpacing.sm
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        banner.font = ShinTypography.font(for: .footnote)
        banner.textColor = theme.textSecondary.uiColor
        banner.backgroundColor = theme.raised.uiColor
        banner.numberOfLines = 0
        banner.textAlignment = .center
        banner.isHidden = true
        banner.accessibilityIdentifier = "tools.federatedBanner"
        banner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(banner)
        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: view.topAnchor),
            banner.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.layoutMarginsGuide.trailingAnchor),
        ])
        spinner.startAnimating()
    }

    func cancelLoading() {
        loadTask?.cancel()
        loadTask = nil
    }

    func load(tool: TerminalTool, sessionID: String, coordinator: AppCoordinator) {
        cancelLoading()
        label.text = L10n.App.openingTool(tool.label)
        loadTask = Task { [weak self, weak coordinator] in
            guard let self, let coordinator else { return }
            let content = await coordinator.buildM5ToolContent(
                tool: tool, sessionID: sessionID, theme: self.theme)
            guard !Task.isCancelled else { return }
            guard let content else {
                self.spinner.stopAnimating()
                self.label.text = L10n.App.toolUnavailable(tool.label)
                return
            }
            self.embed(content)
            self.showBanner(await coordinator.m5ToolBanner(sessionID: sessionID))
        }
    }

    /// Shows (or hides, for nil) the federated banner above the tool.
    func showBanner(_ text: String?) {
        loadViewIfNeeded()
        banner.text = text.map { "  \($0)  " }
        banner.isHidden = text == nil
        embeddedTop?.isActive = false
        if let child = embedded?.view {
            embeddedTop = text == nil
                ? child.topAnchor.constraint(equalTo: view.topAnchor)
                : child.topAnchor.constraint(equalTo: banner.bottomAnchor, constant: ShinSpacing.xs)
            embeddedTop?.isActive = true
        }
        view.bringSubviewToFront(banner)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || navigationController?.isMovingFromParent == true {
            cancelLoading()
        }
    }

    private func embed(_ child: UIViewController) {
        guard embedded == nil else { return }
        spinner.stopAnimating()
        label.isHidden = true
        addChild(child)
        child.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(child.view)
        let top = child.view.topAnchor.constraint(equalTo: view.topAnchor)
        embeddedTop = top
        NSLayoutConstraint.activate([
            top,
            child.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            child.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            child.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        child.didMove(toParent: self)
        embedded = child
    }
}

@MainActor
final class AppM5ToolProvider: TerminalToolProvider {
    let tools: [TerminalTool] = [.files, .git]
    weak var coordinator: AppCoordinator?
    let sessionID: String

    init(coordinator: AppCoordinator, sessionID: String) {
        self.coordinator = coordinator
        self.sessionID = sessionID
    }

    func makeContent(for tool: TerminalTool, theme: ShinTheme) -> UIViewController {
        let host = AppM5ToolHostViewController(theme: theme)
        if let coordinator {
            host.load(tool: tool, sessionID: sessionID, coordinator: coordinator)
        } else {
            host.loadViewIfNeeded()
            host.label.text = L10n.App.toolUnavailable(tool.label)
        }
        return host
    }
}

extension AppCoordinator {
    // MARK: - Start

    func startM5(_ services: AppServices) {
        m5.services = services.m5
    }

    // MARK: - Settings & server actions

    func installM5Settings(on root: SettingsRootViewController) {
        root.onVoice = { [weak self] navigation in self?.pushVoiceSettings(on: navigation) }
        root.onHelp = { [weak self] navigation in self?.pushHelpAndPrivacy(on: navigation) }
    }

    private func pushVoiceSettings(on navigation: UINavigationController) {
        guard let services else { return }
        Task { [weak self, weak navigation] in
            let model = await services.m5.voiceSettingsModel()
            guard let self, let navigation else { return }
            let page = VoiceSettingsViewController(theme: self.theme, model: model)
            navigation.pushViewController(page, animated: true)
        }
    }

    private func pushHelpAndPrivacy(on navigation: UINavigationController) {
        let page = HelpAndPrivacyViewController(theme: theme, appVersion: AppInfo.version, appBuild: AppInfo.build)
        page.onOpenDiagnostics = { [weak self, weak navigation] in
            guard let self, let services = self.services, let navigation else { return }
            let support = SupportDiagnosticsViewController(
                theme: self.theme, diagnostics: services.diagnostics, trace: services.trace)
            navigation.pushViewController(support, animated: true)
        }
        page.onOpenLicences = { [weak self, weak navigation] in
            guard let self, let navigation else { return }
            navigation.pushViewController(
                LicencesViewController(theme: self.theme, licences: LicenceCatalog.load()), animated: true)
        }
        navigation.pushViewController(page, animated: true)
    }

    func showServerInfo(_ serverID: String) {
        guard let services, let server = servers.first(where: { $0.id == serverID }) else { return }
        let collector = services.m5.serverInfoCollector(serverID: server.id)
        let gate = M5BiometricStatusGate(gate: services.biometrics)
        let model = M5ServerInfoWiring.model(server: server, collector: collector, gate: gate)
        var live: LiveTaskStatusModel?
        if let push = AppPush.shared, let bridge = m4.liveActivity {
            let adapter = AppLiveTaskBridgeAdapter(bridge: bridge)
            let relay = NotificationClientLiveTaskRelay(client: push.client)
            live = LiveTaskStatusModel(
                hostId: server.id, hostName: server.name, canStart: true, bridge: adapter, relay: relay,
                store: DefaultsLiveTaskStatusStore(store: services.defaults, receipt: services.receipt),
                center: m5.liveCenter,
                hasPro: { true })
        }
        let page = ServerInfoViewController(theme: theme, model: model, liveModel: live)
        let sheet = SheetHandle()
        page.onClose = { sheet.dismiss() }
        let hookButton = UIBarButtonItem(
            title: "Hook",
            primaryAction: UIAction { [weak self, weak page] _ in
                self?.showHookHost(server.id, on: page?.navigationController)
            }
        )
        hookButton.accessibilityIdentifier = AppIdentifiers.hookHost
        page.navigationItem.leftBarButtonItem = hookButton
        sheet.present(AppSheet(root: page) {}, over: topPresenter())
    }

    // MARK: - #884 Host Monitor

    /// Home's `+` menu: one computer → a direct action; several → a submenu (replaces Server Info).
    func hostMonitorMenu() -> UIMenu {
        let image = UIImage(systemName: AppHostMonitor.symbol)
        if servers.count == 1, let only = servers.first {
            return UIMenu(options: .displayInline, children: [
                UIAction(title: L10n.App.hostMonitor, image: image) { [weak self] _ in self?.showHostMonitor(only.id) }
            ])
        }
        return UIMenu(title: L10n.App.hostMonitor, image: image, children: servers.map { server in
            UIAction(title: server.name) { [weak self] _ in self?.showHostMonitor(server.id) }
        })
    }

    /// Host Monitor for `serverID`. From a terminal page: a `.medium`/`.large` sheet on compact width, a 420 × 600
    /// popover anchored to ⋯ on regular width. From Home: the same sheet on compact width, a centred 520 × 680 form
    /// sheet otherwise. The poller runs only while the sheet is up, and follows the app lifecycle (NR05).
    func showHostMonitor(_ serverID: String, from page: TerminalPageViewController? = nil) {
        guard let services, let server = servers.first(where: { $0.id == serverID }) else { return }
        let collector = services.m5.hostMonitorCollector(serverID: server.id)
        let poller = M5HostMonitorWiring.poller(server: server, collector: collector)
        var live: LiveTaskStatusModel?
        if let push = AppPush.shared, let bridge = m4.liveActivity {
            let adapter = AppLiveTaskBridgeAdapter(bridge: bridge)
            let relay = NotificationClientLiveTaskRelay(client: push.client)
            live = LiveTaskStatusModel(
                hostId: server.id, hostName: server.name, canStart: true, bridge: adapter, relay: relay,
                store: DefaultsLiveTaskStatusStore(store: services.defaults, receipt: services.receipt),
                center: m5.liveCenter,
                hasPro: { true })
        }
        let monitor = HostMonitorViewController(theme: theme, poller: poller, liveModel: live)
        let lifecycleTask = appLifecycle.map { M5HostMonitorWiring.bindLifecycle(poller, source: $0) }
        let navigation = AppSheet(root: monitor) { lifecycleTask?.cancel() }
        func close(then next: (() -> Void)? = nil) {
            lifecycleTask?.cancel()
            navigation.dismiss(animated: true) { next?() }
        }
        monitor.onClose = { close() }
        monitor.onConnectionDetails = { [weak self] in
            close { self?.showConnectionDetails(serverID: serverID) }
        }
        monitor.onHookSetup = { [weak self] in close { self?.showHookHost(serverID) } }
        monitor.onOpenTopInTerminal = { [weak self] in close { self?.openTopInTerminal(serverID) } }
        if let page, page.viewIfLoaded?.window != nil {
            page.configureHostMonitorPresentation(navigation, folds: [])
            navigation.presentationController?.delegate = navigation
            page.present(navigation, animated: true)
            TerminalCoverTracker.track(navigation)
            return
        }
        if shell.traitCollection.horizontalSizeClass == .regular {
            navigation.modalPresentationStyle = .formSheet
            navigation.preferredContentSize = AppHostMonitor.formSheetSize
        } else {
            navigation.modalPresentationStyle = .pageSheet
            if let sheet = navigation.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.selectedDetentIdentifier = .medium
                sheet.prefersGrabberVisible = true
                sheet.prefersScrollingExpandsWhenScrolledToEdge = true
            }
        }
        navigation.presentationController?.delegate = navigation
        topPresenter().present(navigation, animated: true)
    }

    /// `Open top in Terminal`: a new plain shell on the computer that starts `top` (a process list on Windows)
    /// once it is connected.
    func openTopInTerminal(_ serverID: String) {
        guard let services, let immediateOpen, let server = servers.first(where: { $0.id == serverID }) else { return }
        Task { [weak self] in
            guard let shown = await immediateOpen.tapOpen(
                OpenRequest(serverID: serverID, target: nil, entry: .tap, focus: true), host: server.host)
            else { return }
            let platform = await M5RootHistory.serverPlatform(serverID: serverID, defaults: services.defaults)
            let command = AppHostMonitor.topCommand(platformName: platform)
            for await update in await services.registry.updates() {
                guard let session = update.session(shown.id) else { return }
                if session.isConnected { break }
                if case .failed = session.status { return }
            }
            guard self != nil else { return }
            await services.registry.terminal(of: shown.id)?.send(command)
        }
    }

    // MARK: - Workspace tools

    func m5ToolProvider(sessionID: String) -> TerminalToolProvider {
        AppM5ToolProvider(coordinator: self, sessionID: sessionID)
    }

    func buildM5ToolContent(tool: TerminalTool, sessionID: String, theme: ShinTheme) async -> UIViewController? {
        guard let services, let session = snapshot.session(sessionID),
              servers.contains(where: { $0.id == session.serverID }) else { return nil }
        let router = M5ToolCoordinator(
            frontSession: { [weak self] in self?.snapshot.session(sessionID) },
            servers: { [weak self] in self?.servers ?? [] }, defaults: services.defaults)
        let destination = await router.destination(for: tool)
        switch destination {
        case .terminal, .unavailable:
            return nil
        case let .files(serverID, historyStart):
            // #960: self-healing SFTP seams (a dead channel is replaced; Retry re-dials).
            guard let backends = try? await services.m5.filesBackends(serverID: serverID) else { return nil }
            // #958: a link that arrived before the tool was mounted names the folder (and the file to select).
            let pending = m5.sessionFiles.takePending(for: sessionID)
            let startPath = pending?.path ?? historyStart
            m5.filesRoots[serverID] = startPath
            m5.sessionFiles.setRoot(startPath, for: sessionID)
            let model = FileBrowserModel(backend: backends.browser, startPath: startPath)
            // #958: iPad two-column preview needs the preview seam.
            let vc = FileBrowserViewController(model: model, theme: theme, previewBackend: backends.preview)
            if let highlight = pending?.highlight { vc.navigateTo(path: startPath, highlightFile: highlight) }
            vc.onPathChange = { [weak self, weak vc] path in
                guard let self else { return }
                self.m5.filesRoots[serverID] = path
                self.m5.sessionFiles.setRoot(path, for: sessionID)
                Task { await M5RootHistory.record(defaults: services.defaults, serverID: serverID, path: path) }
                vc?.view.setNeedsLayout()
            }
            vc.onOpenFile = { [weak self, weak vc] entry in
                guard let self else { return }
                self.openM5FilePreview(
                    entry: entry, backend: backends.preview, directory: vc?.model.currentPath ?? startPath,
                    serverID: serverID, presenter: vc ?? self.topPresenter())
            }
            return vc
        case let .git(serverID, root):
            let model = services.m5.gitModel(serverID: serverID, root: root)
            let vc = GitWorkspaceViewController(model: model, theme: theme)
            m5.filesRoots[serverID] = root
            model.onRootChosen = { [weak self] path in self?.m5.filesRoots[serverID] = path }
            Task { await model.loadWorkspace() }
            return vc
        }
    }

    /// The preview sheet. `link` previews (terminal links) never edit a Not Found or Too Large file and never create
    /// one; `notFound` shows the read-only Not Found state for that resolved path without any read.
    @discardableResult
    private func openM5FilePreview(
        entry: RemoteEntry, backend: any FilePreviewBackend, directory: String, serverID: String,
        presenter: UIViewController, preload: Bool = false, lineTarget: FilePreviewLineTarget? = nil,
        link: Bool = false, notFound: String? = nil, onDirectory: ((RemoteEntry) -> Void)? = nil
    ) -> UINavigationController {
        let model = FilePreviewModel(
            backend: backend, directory: directory, imageCache: m5.imagePreviewCache, serverID: serverID)
        model.allowsEditing = !link || notFound == nil
        model.onDirectory = onDirectory
        if let notFound {
            model.showNotFound(path: notFound)
        } else if preload {
            model.beginLoading(entry, lineTarget: lineTarget)
        }
        let preview = FilePreviewViewController(model: model, theme: theme)
        let editor = FilePreviewEditorViewController(model: model, theme: theme)
        let navigation = UINavigationController(rootViewController: preview)
        navigation.modalPresentationStyle = .pageSheet
        let sheet = SheetHandle()
        preview.navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .close, primaryAction: UIAction { _ in sheet.dismiss() })
        preview.onEdit = { [weak navigation] in
            navigation?.pushViewController(editor, animated: true)
        }
        editor.onDone = { [weak navigation] in
            navigation?.popViewController(animated: true)
        }
        if presenter.viewIfLoaded?.window != nil {
            sheet.present(navigation, over: presenter)
        } else {
            sheet.present(navigation, over: topPresenter())
        }
        if notFound == nil {
            Task { await model.open(entry, lineTarget: lineTarget) }
        }
        return navigation
    }

    func cleanupM5Overlays(for page: TerminalPageViewController, sessionID: String) {
        if let flow = m5.attachmentFlows.overlay(for: sessionID) {
            flow.leaveWorkspace()
            m5.attachmentFlows.remove(sessionID)
        }
        if let flow = m5.voiceFlows.overlay(for: sessionID) {
            flow.uninstall()
            m5.voiceFlows.remove(sessionID)
        }
        for host in page.toolContent.values.compactMap({ $0 as? AppM5ToolHostViewController }) {
            host.cancelLoading()
        }
        // #958: the page's tap-time state goes with it; a link still resolving for it presents nothing.
        m5.sessionFiles.cleanup(sessionID: sessionID)
    }

    // MARK: - Terminal overlays

    func installM5Overlays(on page: TerminalPageViewController, session: OpenSession) {
        guard let services else { return }
        if m5.voiceFlows.overlay(for: session.id) == nil {
            let sheetHandle = SheetHandle()
            let controller = services.m5.voiceInputController()
            let flow = TerminalVoiceFlow(
                page: page, controller: controller, service: VoiceCloudClient(),
                target: { [weak self] in self?.snapshot.session(session.id)?.title ?? session.title },
                present: { [weak page] sheet in
                    guard let page else { return }
                    sheetHandle.attach(sheet)
                    page.present(sheet, animated: page.view.window != nil)
                    TerminalCoverTracker.track(sheet)
                })
            flow.onError = { [weak self, weak page] message in
                self?.showM5Notice(message, over: page)
            }
            flow.onBusyStateChanged = { [weak self, weak page] busy in
                guard busy else { return }
                (page?.keyBar.switcherButton as? KeyBarSwitcherButton)?.cancelInteraction()
                if let page, self?.quickRail.isAttached(to: page) == true {
                    self?.quickRail.controller.suspend()
                }
            }
            flow.install()
            m5.voiceFlows.put(flow, for: session.id)
        }
        if page.keyBar.attachButton == nil {
            let button = UIButton(type: .system)
            button.setImage(UIImage(systemName: "paperclip"), for: .normal)
            // DESIGN.md Key Bar: VoiceMicButton is the sole accent control; Attach is monochrome textSecondary.
            button.tintColor = theme.textSecondary.uiColor
            button.accessibilityIdentifier = AppIdentifiers.attach
            button.accessibilityLabel = L10n.App.attach
            button.showsLargeContentViewer = true
            button.largeContentTitle = L10n.App.attach
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            ])
            button.addAction(UIAction { [weak self, weak page] _ in
                Task { @MainActor [weak self, weak page] in
                    await self?.attachToTerminal(sessionID: session.id, page: page)
                }
            }, for: .touchUpInside)
            page.keyBar.setAttachButton(button)
        }
        page.onAttachmentCancel = { [weak self] in
            self?.m5.attachmentFlows.overlay(for: session.id)?.cancel()
        }
        page.onComposerAttach = { [weak self, weak page] in
            guard let page else { return }
            Task { @MainActor [weak self] in await self?.attachToTerminal(sessionID: session.id, page: page) }
        }
        page.onComposerAttachmentRemove = { [weak self] _ in
            self?.m5.attachmentFlows.overlay(for: session.id)?.cancel()
        }
        // TF237: a tap on a terminal file link opens the preview sheet at once for image paths; other paths switch
        // to Files. `onDidFeedOutput` stays owned by the page (it feeds the Home refresher and preview dismissal),
        // so nothing here replaces it.
        // SR-A1: capture the id and read the session at tap time, never the struct captured at install.
        let sessionID = session.id
        page.terminalView.onLinkAction = { [weak self, weak page] result in
            guard let self, let page else { return }
            self.handleM5TerminalLink(result, session: self.snapshot.session(sessionID) ?? page.session, page: page)
        }
        // #958: file links (relative ones too) resolve at tap time and are stat'ed before anything shows.
        page.terminalView.onStructuredLinkAction = { [weak self, weak page] request in
            guard let self, let page else { return }
            self.handleM5FileLink(request, sessionID: sessionID, page: page)
        }
    }

    /// Routes a terminal link outcome: image paths preview immediately (haptic + frame-0 sheet), other file links
    /// go to the Files tool, and URLs open in the system browser.
    private func handleM5TerminalLink(
        _ result: TerminalLinkActionResult, session: OpenSession, page: TerminalPageViewController
    ) {
        let linkAction: TerminalImageLinkAction
        switch result {
        case let .showInFiles(path): linkAction = .showInFiles(path)
        case let .openExternally(url): linkAction = .openURL(url)
        case .preview, .copied, .sourceUnavailable, .unavailable: return
        }
        switch TerminalImagePathWiring.route(linkAction: linkAction) {
        case let .previewImage(path):
            presentM5ImagePreview(path: path, session: session, page: page)
        case let .openInFiles(path):
            openM5PathInFiles(path: path, session: session, page: page)
        case let .openURL(url):
            UIApplication.shared.open(url)
        }
    }

    // MARK: - #958 terminal file links (tap-time cwd, stat first)

    /// A file link: resolve the tap-time `cwd` and the computer, `stat` the path, then route with nothing shown
    /// until the answer is in (a directory goes to Files with 0 sheets, a file previews, a missing one shows Not
    /// Found). A late answer for an older tap, or for a closed page, does nothing.
    private func handleM5FileLink(_ request: TerminalFileLinkRequest, sessionID: String, page: TerminalPageViewController) {
        guard let services else { return }
        let target: TerminalFileLinkTarget
        let intent: M5FileLinkRequest.Intent
        switch request {
        case let .open(value): target = value; intent = .open
        case let .showInFiles(value): target = value; intent = .showInFiles
        }
        let routed = M5FileLinkRequest(
            printed: target.path,
            lineRange: target.lineRange.map { TerminalPathLineRange(start: $0.start, end: $0.end, column: $0.column) },
            isDirectoryHint: target.isDirectoryHint, intent: intent)
        ShinHaptics.selection()
        let m5Services: M5Services = services.m5
        let flow = m5.sessionFiles.linkFlow
        Task { [weak self, weak page] in
            guard let outcome = await flow.resolve(
                routed,
                context: { [weak self, weak page] in
                    guard let self, let page else { return (.unknownRemoteJump(program: nil), .local(serverID: "")) }
                    return await self.m5LinkContext(sessionID: sessionID, page: page)
                },
                stat: { serverID, path in
                    try await m5Services.filesBackends(serverID: serverID).preview.stat(path: path)
                })
            else { return }
            guard let self, let page, page.viewIfLoaded?.window != nil,
                  self.snapshot.session(sessionID) != nil || page.session.id == sessionID else { return }
            self.applyM5LinkOutcome(outcome, sessionID: sessionID, page: page)
        }
    }

    /// The tap-time `cwd` (live hc / tmux foreground within 400 ms, OSC 7, cached state) and the computer the
    /// terminal's files are on (exact `core.id` only).
    private func m5LinkContext(
        sessionID: String, page: TerminalPageViewController
    ) async -> (cwd: TerminalCwdResolution, routing: FederatedServerResolution) {
        let session = snapshot.session(sessionID) ?? page.session
        guard let services, let server = servers.first(where: { $0.id == session.serverID }) else {
            return (.unknownRemoteJump(program: nil), .local(serverID: session.serverID))
        }
        let target = session.target
        let routing = await m5LinkRouting(target: target, session: session, services: services)
        let live = await m5LiveForeground(target: target, serverID: server.id, services: services)
        let cwd = TerminalPathResolver.resolveCwd(TerminalCwdInputs(
            target: target, liveForeground: live, osc7Directory: page.bridge.currentDirectory,
            osc7HostMismatch: page.bridge.hasOsc7HostMismatch,
            sessionFilesRoot: m5.sessionFiles.root(for: sessionID), workspacePath: server.workspacePath))
        return (cwd, routing)
    }

    private func m5LinkRouting(
        target: RemoteSessionTarget?, session: OpenSession, services: AppServices
    ) async -> FederatedServerResolution {
        let discovery = services.discovery
        let saved = servers
        let first = await discovery.federatedServer(for: target, sessionServerID: session.serverID, servers: saved)
        guard case let .needsCoreIdRead(_, _, unread) = first else { return first }
        // One silent read of the computers never read (400 ms cap) may name the peer; never a host or name match.
        let toRead = saved.filter { unread.contains($0.id) }
        _ = await M5Race.first(within: .milliseconds(400)) { @Sendable in
            for server in toRead { _ = await discovery.read(server) }
            return true
        }
        return await discovery.federatedServer(for: target, sessionServerID: session.serverID, servers: saved)
    }

    /// The multiplexer's foreground `(cwd, program)` now, or nil after 400 ms (the read itself is never cancelled,
    /// so a slow hc answer never resets a shared channel).
    private func m5LiveForeground(
        target: RemoteSessionTarget?, serverID: String, services: AppServices
    ) async -> TerminalForegroundSnapshot? {
        guard let target else { return nil }
        let connections = services.m5.connections
        switch target.manager {
        case .hc:
            guard let address = HerdrPutAttachmentBackend.terminalAddress(manager: target.manager, name: target.name)
            else { return nil }
            let stream = HerdrHelpersStream(
                windows: target.hcWindows, session: target.hcSession, socket: target.hcSocket
            ) { try await connections.ensured(serverID: serverID, tool: "herdr-links", intent: .silent,
                                              entry: .foreground).connection }
            let fetch = TerminalForegroundProbe.hc(stream: stream, address: address)
            return await TerminalForegroundProbe.probe { @Sendable in
                let snapshot = await fetch()
                stream.close()
                return snapshot
            }
        case .tmux:
            let command = M5TmuxForegroundProbe.command(session: target.name)
            return await TerminalForegroundProbe.probe { @Sendable in
                guard let output = try? await connections.echo(
                    serverID: serverID, tool: "tmux-links", command: command, intent: .silent, entry: .foreground)
                else { return nil }
                return M5TmuxForegroundProbe.parse(output)
            }
        default:
            return nil
        }
    }

    private func applyM5LinkOutcome(_ outcome: M5FileLinkOutcome, sessionID: String, page: TerminalPageViewController) {
        guard let services else { return }
        let session = snapshot.session(sessionID) ?? page.session
        let computer = servers.first { $0.id == session.serverID }?.name ?? ""
        switch outcome {
        case let .remoteJump(printed):
            presentM5LinkChoice(
                title: L10n.App.linkRemoteJumpTitle, message: L10n.App.linkRemoteJumpMessage(computer),
                printed: printed, browse: L10n.App.linkBrowseFilesOn(computer), page: page)
        case let .unpaired(machine, hubID, printed):
            let hub = servers.first { $0.id == hubID }?.name ?? computer
            presentM5LinkChoice(
                title: L10n.App.linkFederatedTitle, message: L10n.App.linkFederatedMessage(machine: machine, hub: hub),
                printed: printed, browse: nil, page: page)
        case let .directory(serverID, path, highlight):
            if serverID == session.serverID {
                navigateM5Files(sessionID: sessionID, serverID: serverID, path: path, highlight: highlight, page: page)
            } else {
                // A paired peer: its own Files sheet (the session's Files tool browses the hub).
                let backend = M5ReconnectingFileBackend(tool: services.m5.filesTool(serverID: serverID))
                FileBrowser.show(from: page, backend: backend, startPath: path, theme: theme)
            }
        case let .file(serverID, entry, lineTarget):
            let parent = RemotePath.parent(entry.path)
            if serverID == session.serverID { syncM5Files(sessionID: sessionID, path: parent, highlight: entry.path, page: page) }
            let backend = M5ReconnectingFileBackend(tool: services.m5.filesTool(serverID: serverID))
            var preview: UINavigationController?
            preview = openM5FilePreview(
                entry: entry, backend: backend, directory: parent, serverID: serverID, presenter: page,
                preload: true, lineTarget: lineTarget, link: true,
                onDirectory: { [weak self, weak page] found in
                    guard let self, let page, let shown = preview, page.presentedViewController === shown else { return }
                    shown.dismiss(animated: false)
                    self.navigateM5Files(
                        sessionID: sessionID, serverID: serverID, path: found.path, highlight: nil, page: page)
                })
        case let .notFound(serverID, path):
            let backend = M5ReconnectingFileBackend(tool: services.m5.filesTool(serverID: serverID))
            openM5FilePreview(
                entry: RemoteEntry(name: RemotePath.fileName(path), path: path, kind: .file), backend: backend,
                directory: RemotePath.parent(path), serverID: serverID, presenter: page, link: true, notFound: path)
        case let .failed(serverID, path, _):
            // Not a missing file (permission, connection): the preview shows the error with Retry semantics.
            let backend = M5ReconnectingFileBackend(tool: services.m5.filesTool(serverID: serverID))
            openM5FilePreview(
                entry: RemoteEntry(name: RemotePath.fileName(path), path: path, kind: .file), backend: backend,
                directory: RemotePath.parent(path), serverID: serverID, presenter: page, preload: true, link: true)
        }
    }

    /// Copy Path (and Browse Files on <Computer>… when given) for a path that is not opened here.
    private func presentM5LinkChoice(
        title: String, message: String, printed: String, browse: String?, page: TerminalPageViewController
    ) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Files.copyPath, style: .default) { _ in
            UIPasteboard.general.string = printed
        })
        if let browse {
            alert.addAction(UIAlertAction(title: browse, style: .default) { [weak page] _ in
                page?.selectTool(.files)
            })
        }
        alert.addAction(UIAlertAction(title: L10n.Common.ok, style: .cancel))
        page.present(alert, animated: true)
        TerminalCoverTracker.track(alert)
    }

    /// Switches to Files at `path` (selecting `highlight`): the mounted browser is driven live; one that is not
    /// built yet starts there. No preview sheet is shown.
    func navigateM5Files(
        sessionID: String, serverID: String, path: String, highlight: String?, page: TerminalPageViewController
    ) {
        m5.filesRoots[serverID] = path
        m5.sessionFiles.setRoot(path, for: sessionID)
        if let browser = (page.toolContent[.files] as? AppM5ToolHostViewController)?.embeddedBrowser {
            browser.navigateTo(path: path, highlightFile: highlight)
        } else {
            m5.sessionFiles.setPending(M5FilesTarget(path: path, highlight: highlight), for: sessionID)
        }
        page.selectTool(.files)
    }

    /// A previewed link file also moves a mounted Files browser to its folder (without switching tools).
    private func syncM5Files(sessionID: String, path: String, highlight: String, page: TerminalPageViewController) {
        m5.sessionFiles.setRoot(path, for: sessionID)
        if let browser = (page.toolContent[.files] as? AppM5ToolHostViewController)?.embeddedBrowser {
            browser.navigateTo(path: path, highlightFile: highlight)
        }
    }

    /// The Files / Git banner for an unpaired federated terminal: the tool browses the hub, which is said plainly.
    func m5ToolBanner(sessionID: String) async -> String? {
        guard let services, let session = snapshot.session(sessionID), let target = session.target,
              let machine = target.hcMachinePrefix else { return nil }
        let routing = await services.discovery.federatedServer(
            for: target, sessionServerID: session.serverID, servers: servers)
        switch routing {
        case .unpaired, .needsCoreIdRead:
            let hub = servers.first { $0.id == session.serverID }?.name ?? session.serverID
            return L10n.App.filesFederatedBanner(hub: hub, machine: machine)
        case .local, .peer:
            return nil
        }
    }

    /// Immediately presents a `.loading` `FilePreviewViewController` — no network awaits before the sheet — then
    /// resolves the SFTP backend and reads inside the already-presented sheet, so any error shows there.
    private func presentM5ImagePreview(
        path: String, session: OpenSession, page: TerminalPageViewController
    ) {
        guard let services else { return }
        ShinHaptics.selection()
        let entry = TerminalImagePathWiring.remoteEntry(forPath: path)
        let directory = TerminalImagePathWiring.parentDirectory(ofPath: path)
        let serverID = session.serverID
        let backend = M5ReconnectingFileBackend(tool: services.m5.filesTool(serverID: serverID))
        openM5FilePreview(
            entry: entry, backend: backend, directory: directory, serverID: serverID, presenter: page,
            preload: true, link: true)
    }

    /// Other terminal file links: switch to the Files tool at the link's directory.
    private func openM5PathInFiles(
        path: String, session: OpenSession, page: TerminalPageViewController
    ) {
        let directory = TerminalImagePathWiring.parentDirectory(ofPath: path)
        if !directory.isEmpty { m5.filesRoots[session.serverID] = directory }
        page.selectTool(.files)
    }

    private func attachToTerminal(sessionID: String, page: TerminalPageViewController?) async {
        guard let services, let page, let session = snapshot.session(sessionID),
              let server = servers.first(where: { $0.id == session.serverID }) else { return }
        guard session.isConnected else {
            showM5Notice(L10n.App.attachConnectFirst, over: page)
            return
        }
        let quality = await services.m5.attachmentQualityStore()
        let flow = makeAttachmentFlow(
            session: session, server: server, page: page, quality: quality, services: services)
        m5.attachmentFlows.put(flow, for: sessionID)
        let root = m5.filesRoots[server.id] ?? server.workspacePath ?? "~"
        await flow.attach(root: root, hostName: server.name)
    }

    private func makeAttachmentFlow(
        session: OpenSession, server: ServerProfile, page: TerminalPageViewController,
        quality: M5AttachmentQualityStore, services: AppServices
    ) -> TerminalAttachmentFlow {
        let thumbnailBox = M5PickedThumbnailBox()
        let deps = TerminalAttachmentFlow.Dependencies(
            requestAccess: { true },
            presentPicker: { [weak self, weak page] hasClipboardImage in
                guard let self, let page else { return nil }
                return await self.presentAttachmentPicker(hasClipboardImage: hasClipboardImage, over: page)
            },
            pick: { [weak self, weak page] source in
                guard let self, let page else { return [] }
                return await self.pickAttachments(source: source, over: page)
            },
            didPickFiles: { [weak self, weak page] files in
                thumbnailBox.data = self?.attachmentThumbnail(for: files.first)
                guard let page else { return }
                thumbnailBox.stagedForComposer = page.isComposerVisible
                guard let self else { return }
                self.stageComposerAttachments(files, page: page)
            },
            completeStaged: { [weak self, weak page] remotePaths in
                guard let self, let page, thumbnailBox.stagedForComposer else { return }
                self.completeComposerStaged(remotePaths, page: page)
            },
            hasClipboardImage: { UIPasteboard.general.image != nil },
            presentQuality: { [weak self, weak page] offer in
                guard let self, let page else { return nil }
                return await self.presentAttachmentQuality(offer: offer, over: page)
            },
            editImage: { [weak self, weak page] input in
                guard let self, let page else { return nil }
                return await self.presentImageEditor(for: input, hostName: server.name, over: page)
            },
            runUpload: { [weak self, weak page] plan, batch in
                guard let self else { return .failed(detail: L10n.App.uploadCancelled) }
                return await self.runAttachmentUpload(
                    plan: plan, batch: batch, server: server, sessionID: session.id, page: page)
            },
            insert: { [weak page] reference in
                // A composer-staged upload completes its chip even if the
                // composer was hidden mid-upload; it never leaks into the terminal.
                guard let page, !thumbnailBox.stagedForComposer, !page.isComposerVisible else { return }
                page.insertAttachmentReference(reference)
            },
            sendRemoteControlV: { [weak page] in
                page?.terminalView.controller.onSend?(Data([0x16]))
            },
            showCapsule: { [weak page] state in
                guard let page else { return }
                var shown = state
                shown.thumbnailData = thumbnailBox.data
                if thumbnailBox.stagedForComposer {
                    if state.stage == .uploading, let progress = state.progress {
                        page.updateComposerUploadingProgress(progress)
                    } else if state.stage == .failed {
                        page.failComposerUploadingAttachments(message: state.detail ?? state.primary)
                    } else if state.stage == .cancelled {
                        page.removeComposerUploadingAttachments()
                    }
                }
                page.showAttachmentCapsule(shown)
            },
            hideCapsule: { [weak page] in page?.hideAttachmentCapsule(animated: true) },
            notice: { [weak self, weak page] message in self?.showM5Notice(message, over: page) },
            qualityStore: quality.store(),
            trace: { _ in })
        return TerminalAttachmentFlow(dependencies: deps)
    }

    /// Stages the picked files into the open composer with their local
    /// thumbnails, so the chips appear before a single byte travels.
    private func stageComposerAttachments(_ files: [AttachmentInput], page: TerminalPageViewController) {
        guard page.isComposerVisible else { return }
        for input in files {
            page.stageComposerAttachment(
                id: UUID().uuidString, displayName: input.name,
                thumbnailData: attachmentThumbnail(for: input))
        }
    }

    /// Marks the still-uploading chips ready, in pick order, with the remote
    /// paths that landed.
    private func completeComposerStaged(_ remotePaths: [String], page: TerminalPageViewController) {
        // No visibility guard: the upload may finish after the composer is hidden.
        let uploading = page.composerStagedAttachments.filter(\.isUploading)
        for (index, path) in remotePaths.enumerated() where index < uploading.count {
            page.completeComposerAttachment(
                id: uploading[index].id,
                remoteReference: AttachmentUploadPipeline.references(for: [path]))
        }
    }

    /// A local thumbnail (at most 960pt on its long edge, scale 1) from the
    /// picked image bytes: crisp enough for the full-screen preview and Share,
    /// small enough to stage instantly; nil for videos and unreadable files.
    private func attachmentThumbnail(for input: AttachmentInput?) -> Data? {
        guard let input, Self.isImageAttachment(input) else { return nil }
        let bytes: Data?
        if let data = input.data {
            bytes = data
        } else if let url = input.url {
            bytes = try? Data(contentsOf: url, options: .mappedIfSafe)
        } else {
            bytes = nil
        }
        guard let bytes, let image = UIImage(data: bytes) else { return nil }
        let longEdge = max(image.size.width, image.size.height)
        guard longEdge > 0 else { return nil }
        let scale = min(1, 960 / longEdge)
        let target = CGSize(width: max(1, image.size.width * scale),
                            height: max(1, image.size.height * scale))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let thumbnail = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return thumbnail.jpegData(compressionQuality: 0.82)
    }

    private static func isImageAttachment(_ input: AttachmentInput) -> Bool {
        if input.mimeType?.lowercased().hasPrefix("image/") == true { return true }
        let lower = input.name.lowercased()
        return [".jpg", ".jpeg", ".png", ".heic", ".heif", ".gif", ".webp", ".bmp", ".tif", ".tiff"]
            .contains { lower.hasSuffix($0) }
    }

    private func presentAttachmentPicker(hasClipboardImage: Bool, over page: UIViewController) async -> AttachmentPickerSource? {
        let picker = AttachmentPickerSheetViewController(theme: theme, hasClipboardImage: hasClipboardImage)
        let sheet = SheetHandle()
        return await withCheckedContinuation { continuation in
            var answered = false
            picker.onSelect = { source in
                guard !answered else { return }
                answered = true
                continuation.resume(returning: source)
            }
            picker.onDismiss = {
                guard !answered else { return }
                answered = true
                continuation.resume(returning: nil)
            }
            sheet.present(picker.makePresentation(), over: page)
        }
    }

    private func presentAttachmentQuality(offer: AttachmentQualityOffer, over page: UIViewController) async -> ShinFiles.AttachmentQuality? {
        let picker = AttachmentQualitySheetViewController(theme: theme, offer: offer)
        let sheet = SheetHandle()
        return await withCheckedContinuation { continuation in
            var answered = false
            picker.onChoose = { quality in
                guard !answered else { return }
                answered = true
                continuation.resume(returning: quality)
            }
            picker.onDismiss = {
                guard !answered else { return }
                answered = true
                continuation.resume(returning: nil)
            }
            sheet.present(picker.makePresentation(), over: page)
        }
    }

    /// The image editor, full screen over the terminal: the edited PNG, or nil when cancelled.
    private func presentImageEditor(
        for input: AttachmentInput, hostName: String, over page: UIViewController
    ) async -> AttachmentInput? {
        let data: Data?
        if let bytes = input.data {
            data = bytes
        } else if let url = input.url {
            data = try? Data(contentsOf: url, options: .mappedIfSafe)
        } else {
            data = nil
        }
        let editor = ImageEditorViewController(
            theme: theme, data: data ?? Data(), name: input.name, hostName: hostName)
        let navigation = editor.makePresentation()
        return await withCheckedContinuation { continuation in
            editor.onFinish = { [weak navigation] result in
                navigation?.dismiss(animated: true) { continuation.resume(returning: result) }
            }
            page.present(navigation, animated: true)
            TerminalCoverTracker.track(navigation)
        }
    }

    private func pickAttachments(source: AttachmentPickerSource, over page: UIViewController) async -> [AttachmentInput] {
        switch source {
        case .clipboardImage:
            guard let image = UIPasteboard.general.image,
                  let data = image.pngData() ?? image.jpegData(compressionQuality: 0.9) else { return [] }
            let stamp = Int(Date().timeIntervalSince1970 * 1000)
            return [AttachmentInput(data: data, name: "clipboard-\(stamp).png", mimeType: "image/png")]
        case .photos, .editImage:
            return await withCheckedContinuation { continuation in
                var config = PHPickerConfiguration()
                // "Edit an image" takes one still image; the editor opens it next.
                config.filter = source == .editImage ? .images : .any(of: [.images, .videos])
                config.selectionLimit = source == .editImage ? 1 : 0
                let picker = PHPickerViewController(configuration: config)
                let delegate = PhotosPickDelegate(continuation: continuation)
                objc_setAssociatedObject(picker, &photosPickKey, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                picker.delegate = delegate
                page.present(picker, animated: true)
                TerminalCoverTracker.track(picker)
            }
        case .files:
            return await withCheckedContinuation { continuation in
                let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
                picker.allowsMultipleSelection = true
                let delegate = FilesPickDelegate(continuation: continuation)
                objc_setAssociatedObject(picker, &filesPickKey, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                picker.delegate = delegate
                page.present(picker, animated: true)
                TerminalCoverTracker.track(picker)
            }
        }
    }

    private func runAttachmentUpload(
        plan: AttachmentUploadPlan, batch: AttachmentUploadBatch,
        server: ServerProfile, sessionID: String, page: TerminalPageViewController?
    ) async -> AttachmentUploadResult {
        guard let services else { return .failed(detail: L10n.App.notReady) }
        // #940: an hc terminal gets its files through herdr's `terminal.put`, beside the live terminal on its own
        // machine (a federated `devbox/t7` lands on devbox, which SFTP to this computer could not reach). A local
        // terminal falls back to SFTP for >8 MB or an older hc; every other session keeps SFTP unchanged.
        var putBackend: HerdrPutAttachmentBackend?
        var putStream: HerdrHelpersStream?
        if let target = snapshot.session(sessionID)?.target,
           let address = HerdrPutAttachmentBackend.terminalAddress(manager: target.manager, name: target.name) {
            let connections = services.m5.connections
            let serverID = server.id
            let stream = HerdrHelpersStream(
                windows: target.hcWindows, session: target.hcSession, socket: target.hcSocket
            ) { try await connections.ensured(serverID: serverID, tool: "herdr-attachments").connection }
            let m5: M5Services = services.m5
            let sftp: HerdrPutAttachmentBackend.Fallback? = target.hcMachinePrefix == nil
                ? { @Sendable in try await m5.attachmentBackend(serverID: serverID) } : nil
            putStream = stream
            putBackend = HerdrPutAttachmentBackend(
                terminal: address,
                exchange: { method, params in try await stream.exchange(method, params, timeout: 60) },
                fallback: sftp)
        }
        defer { putStream?.close() }
        let backend: any AttachmentUploadBackend
        if let putBackend {
            backend = putBackend
        } else {
            do {
                backend = try await services.m5.attachmentBackend(serverID: server.id)
            } catch {
                return .failed(detail: L10n.App.uploadUnreachable(server.name))
            }
        }
        let pageBox = M5WeakBox(page)
        let coordinatorBox = M5WeakBox(self)
        let pipeline = plan.makePipeline(
            fetchCredential: { "" },
            backend: backend,
            preparer: .platform(),
            batch: batch,
            confirmLargeVideo: { [weak self] bytes in
                guard let self else { return false }
                let page = await MainActor.run { pageBox.value }
                return await self.confirmLargeVideo(bytes: bytes, over: page)
            },
            isTargetValid: {
                Self.m5UploadTargetIsValid(
                    pageBox: pageBox, coordinatorBox: coordinatorBox, sessionID: sessionID)
            },
            trace: { _ in },
            insert: { _, _ in },
            stamp: "\(Int(Date().timeIntervalSince1970 * 1000))")
        let result = await pipeline.run()
        return putBackend?.remap(result) ?? result
    }

    private func confirmLargeVideo(bytes: Int, over page: TerminalPageViewController?) async -> Bool {
        await withCheckedContinuation { continuation in
            var answered = false
            let sheet = SheetHandle()
            let alert = UIAlertController(
                title: L10n.App.largeVideoTitle,
                message: L10n.App.largeVideoBody(AttachmentMediaRules.bytesLabel(bytes)),
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel) { _ in
                guard !answered else { return }
                answered = true
                continuation.resume(returning: false)
            })
            alert.addAction(UIAlertAction(title: L10n.App.upload, style: .default) { _ in
                guard !answered else { return }
                answered = true
                continuation.resume(returning: true)
            })
            sheet.attach(alert)
            let presenter = page?.viewIfLoaded?.window != nil ? page : topPresenter()
            presenter?.present(alert, animated: true)
            if presenter == nil {
                answered = true
                continuation.resume(returning: false)
            }
        }
    }

    fileprivate nonisolated static func m5UploadTargetIsValid(
        pageBox: M5WeakBox<TerminalPageViewController>, coordinatorBox: M5WeakBox<AppCoordinator>,
        sessionID: String
    ) -> Bool {
        let check: @MainActor () -> Bool = {
            guard pageBox.value != nil, let coordinator = coordinatorBox.value else { return false }
            return coordinator.snapshot.session(sessionID) != nil
        }
        if Thread.isMainThread {
            return MainActor.assumeIsolated { check() }
        }
        return DispatchQueue.main.sync { MainActor.assumeIsolated { check() } }
    }

    func showM5Notice(_ message: String, over presenter: UIViewController?) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Common.ok, style: .default))
        let sheet = SheetHandle()
        sheet.attach(alert)
        (presenter ?? topPresenter()).present(alert, animated: true)
    }
}

private final class PhotosPickDelegate: NSObject, PHPickerViewControllerDelegate {
    private let continuation: CheckedContinuation<[AttachmentInput], Never>
    private var finished = false

    init(continuation: CheckedContinuation<[AttachmentInput], Never>) {
        self.continuation = continuation
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard !finished else { return }
        finished = true
        let continuation = self.continuation
        guard !results.isEmpty else {
            continuation.resume(returning: [])
            return
        }
        Task {
            var inputs: [AttachmentInput] = []
            for result in results {
                if let input = await Self.load(result) { inputs.append(input) }
            }
            continuation.resume(returning: inputs)
        }
    }

    private static func load(_ result: PHPickerResult) async -> AttachmentInput? {
        let provider = result.itemProvider
        let imageType = UTType.image.identifier
        let movieType = UTType.movie.identifier
        if provider.hasItemConformingToTypeIdentifier(imageType) {
            let loaded: (Data, String)? = await withCheckedContinuation { continuation in
                provider.loadDataRepresentation(forTypeIdentifier: imageType) { data, _ in
                    let name = provider.suggestedName ?? "photo"
                    continuation.resume(returning: data.map { ($0, name) })
                }
            }
            guard let (data, rawName) = loaded else { return nil }
            let name = rawName.contains(".") ? rawName : "\(rawName).jpg"
            return AttachmentInput(data: data, name: name, mimeType: "image/jpeg")
        }
        guard provider.hasItemConformingToTypeIdentifier(movieType) else { return nil }
        let copied: URL? = await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: movieType) { url, _ in
                guard let url else {
                    continuation.resume(returning: nil)
                    return
                }
                let directory = FileManager.default.temporaryDirectory
                    .appendingPathComponent("shinphony-picker-\(UUID().uuidString)", isDirectory: true)
                let destination = directory.appendingPathComponent(url.lastPathComponent)
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: url, to: destination)
                    continuation.resume(returning: destination)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
        guard let url = copied else { return nil }
        let rawName = provider.suggestedName ?? url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
        let name = rawName.lowercased().hasSuffix(".\(ext.lowercased())") ? rawName : "\(rawName).\(ext)"
        let mime = UTType(filenameExtension: ext)?.preferredMIMEType ?? "video/quicktime"
        return AttachmentInput(fileURL: url, name: name, mimeType: mime)
    }

    deinit {
        if !finished {
            finished = true
            continuation.resume(returning: [])
        }
    }
}

private final class FilesPickDelegate: NSObject, UIDocumentPickerDelegate {
    private let continuation: CheckedContinuation<[AttachmentInput], Never>
    private var finished = false

    init(continuation: CheckedContinuation<[AttachmentInput], Never>) {
        self.continuation = continuation
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard !finished else { return }
        finished = true
        let inputs = urls.map { url in
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
            return AttachmentInput(fileURL: url, name: url.lastPathComponent, mimeType: mime)
        }
        continuation.resume(returning: inputs)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        guard !finished else { return }
        finished = true
        continuation.resume(returning: [])
    }

    deinit {
        if !finished {
            finished = true
            continuation.resume(returning: [])
        }
    }
}

private var photosPickKey: UInt8 = 0
private var filesPickKey: UInt8 = 0

/// #884 Host Monitor constants shared by the Home, terminal and editor entry points.
enum AppHostMonitor {
    static let symbol = "gauge.with.dots.needle.33percent"
    static let formSheetSize = CGSize(width: 520, height: 680)

    static func topCommand(platformName: String?) -> String {
        if platformName?.caseInsensitiveCompare("Windows") == .orderedSame {
            return "Get-Process | Sort-Object CPU -Descending | Select-Object -First 25\r"
        }
        return "top\r"
    }
}
