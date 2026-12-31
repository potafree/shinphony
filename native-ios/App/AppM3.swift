import AppCore
import AppWiring
import FilesUI
import Foundation
import HomeUI
import Sessions
import ServerUI
import SettingsUI
import ShinConnect
import ShinDesign
import ShinL10n
import ShinModels
import TerminalRenderer
import TerminalScreen
import TerminalUI
import UIKit

/// An open terminal page hears Settings ▸ Terminal on its next frame (NR-69b, NR-22).
extension TerminalPageViewController: TerminalAppearanceTarget {
    public func applyTerminalAppearance(_ appearance: TerminalAppearance) {
        guard terminalView.configuration.appearance != appearance else { return }
        terminalView.configuration.appearance = appearance
    }

    public func prepareTerminalAppearances(_ appearances: [TerminalAppearance]) {
        terminalView.prepareAppearances(appearances)
    }

    /// #721: the chosen colours (or Automatic for the App appearance) on the renderer; the keyboard and system
    /// controls over the terminal follow the palette's own brightness.
    public func applyTerminalPalette(_ palette: ShinTerminalPalette) {
        terminalView.applyTheme(TerminalTheme(palette: palette))
        terminalView.overrideUserInterfaceStyle = palette.background.luminance < 0.2 ? .dark : .light
    }
}

/// Settings ▸ Terminal ▸ Frame rate fanout target.
extension TerminalPageViewController: TerminalFrameRateTarget {
    public func applyTerminalFrameRate(_ setting: TerminalFrameRateSetting) {
        // #979 PW-B (#802): the setting caps this view's display link through its `FrameBudget`.
        terminalView.frameRateSetting = setting
        if let range = TerminalFrameRateFanout.range(for: setting) {
            terminalView.accessibilityValue = "\(Int(range.preferred)) fps"
        } else {
            terminalView.accessibilityValue = nil
        }
    }
}

final class AppSessionRenamer: SessionRenaming {
    private let handler: (String, String) -> Void

    init(handler: @escaping (String, String) -> Void) {
        self.handler = handler
    }

    func renameSession(id: String, to name: String) {
        handler(id, name)
    }
}

/// Settings ▸ Appearance: System, Dark or Light for the whole app, on the next frame.
final class AppThemeApplier: ThemeApplying {
    weak var coordinator: AppCoordinator?

    func applyAppearance(_ mode: AppColorMode) {
        coordinator?.applyAppearance(mode)
    }
}

/// Lets touches through everywhere except the visible capsule (NR-47 hosts it above home and terminal pages).
final class CapsuleOverlayView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if hit === self || hit === subviews.first { return nil }
        return hit
    }
}

enum AppRexCreate {
    /// Rex `session.create` (NR-32 / NR-90) over one dial-stdio control stream with automatic Windows detection.
    static func make(_ connection: any ChainConnection) -> ChainNewSessionCreator.RexCreate {
        { request in
            let probed = try await RexChainWiring.probe(expectedSocket: nil, on: connection)
            let dial = try RexChainWiring.dialCommand(for: probed)
            let stream = ChannelRexStream(channel: try await connection.exec(dial))
            let control = try await RexControl.connect(over: stream)
            do {
                let target = try await RexProvider.create(request, control: control, server: probed.server, markSent: {})
                await control.close()
                return target
            } catch {
                await control.close()
                throw error
            }
        }
    }
}

@MainActor
enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }

    static var terminalFonts: TerminalFontProvider {
        TerminalFontProvider(fontDirectory: TerminalFontCatalog.fontURL(for: .jetBrainsMono)?.deletingLastPathComponent())
    }
}

extension AppIdentifiers {
    static let settings = "home.settings"
    static let capsule = "needsYou.overlay"
    static let switcher = "switcher.sheet"
    static let herdrHistory = "home.herdrHistory"
    static let connectionDetails = "connection.details"
    static let hookHost = "server.hookHost"
}

/// Pure UIKit sheet showing the captured output of a finished herdr session with a CTA to start a new session in the same directory.
@MainActor
final class HerdrHistoryViewController: UIViewController {
    private let theme: ShinTheme
    private let selection: HomeHistorySelection
    private let computerName: String
    private let loadOutput: () async throws -> String
    private let onNewSession: () -> Void
    private let onClose: () -> Void

    private let subtitleLabel = UILabel()
    private let outputView = UITextView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let statusLabel = UILabel()
    private var retryButton: ShinPrimaryButton?
    private var loadTask: Task<Void, Never>?

    init(
        theme: ShinTheme,
        selection: HomeHistorySelection,
        computerName: String,
        loadOutput: @escaping () async throws -> String,
        onNewSession: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.theme = theme
        self.selection = selection
        self.computerName = computerName
        self.loadOutput = loadOutput
        self.onNewSession = onNewSession
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = selection.title.isEmpty ? selection.address : selection.title
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.onClose() }
        )
        view.accessibilityIdentifier = AppIdentifiers.herdrHistory
        view.backgroundColor = theme.canvas.uiColor

        subtitleLabel.font = ShinTypography.font(for: .monoMeta, category: traitCollection.preferredContentSizeCategory)
        subtitleLabel.textColor = theme.textSecondary.uiColor
        subtitleLabel.numberOfLines = 0
        subtitleLabel.adjustsFontForContentSizeCategory = true
        var meta: [String] = [computerName]
        if let dir = selection.directory, !dir.isEmpty { meta.append(dir) }
        if let code = selection.exitCode {
            meta.append(L10n.App.exited(code))
        } else if let reason = selection.reason, !reason.isEmpty {
            meta.append(reason)
        }
        subtitleLabel.text = meta.joined(separator: " · ")
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        outputView.isEditable = false
        outputView.isSelectable = true
        outputView.backgroundColor = theme.raised.uiColor
        outputView.textColor = theme.text.uiColor
        outputView.font = ShinTypography.font(for: .monoMeta, category: traitCollection.preferredContentSizeCategory)
        outputView.layer.cornerRadius = ShinRadius.control
        outputView.textContainerInset = UIEdgeInsets(
            top: CGFloat(ShinSpacing.md), left: CGFloat(ShinSpacing.md),
            bottom: CGFloat(ShinSpacing.md), right: CGFloat(ShinSpacing.md)
        )
        outputView.translatesAutoresizingMaskIntoConstraints = false

        spinner.color = theme.textSecondary.uiColor
        spinner.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = ShinTypography.font(for: .secondary, category: traitCollection.preferredContentSizeCategory)
        statusLabel.textColor = theme.textSecondary.uiColor
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        let retry = ShinPrimaryButton(theme: theme, title: L10n.Common.tryAgain, systemImage: "arrow.clockwise") { [weak self] in
            self?.beginLoad()
        }
        retry.isHidden = true
        retry.translatesAutoresizingMaskIntoConstraints = false
        retryButton = retry

        let ctaTitle = (selection.directory?.isEmpty == false) ? L10n.App.newSessionSameDirectory : L10n.App.newSessionLower
        let ctaButton = ShinPrimaryButton(theme: theme, title: ctaTitle, systemImage: "plus.rectangle.on.rectangle") { [weak self] in
            self?.onNewSession()
        }
        ctaButton.accessibilityIdentifier = "herdrHistory.newSession"
        ctaButton.translatesAutoresizingMaskIntoConstraints = false

        let overlayStack = UIStackView(arrangedSubviews: [spinner, statusLabel, retry])
        overlayStack.axis = .vertical
        overlayStack.alignment = .center
        overlayStack.spacing = CGFloat(ShinSpacing.sm)
        overlayStack.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(subtitleLabel)
        view.addSubview(outputView)
        view.addSubview(overlayStack)
        view.addSubview(ctaButton)

        let pad = CGFloat(ShinSpacing.lg)
        NSLayoutConstraint.activate([
            subtitleLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            subtitleLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: pad),
            subtitleLabel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -pad),

            outputView.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: CGFloat(ShinSpacing.md)),
            outputView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: pad),
            outputView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -pad),
            outputView.bottomAnchor.constraint(equalTo: ctaButton.topAnchor, constant: -pad),

            overlayStack.centerXAnchor.constraint(equalTo: outputView.centerXAnchor),
            overlayStack.centerYAnchor.constraint(equalTo: outputView.centerYAnchor),
            overlayStack.leadingAnchor.constraint(greaterThanOrEqualTo: outputView.leadingAnchor, constant: pad),
            overlayStack.trailingAnchor.constraint(lessThanOrEqualTo: outputView.trailingAnchor, constant: -pad),

            ctaButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: pad),
            ctaButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -pad),
            ctaButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -pad),
            ctaButton.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
        ])

        beginLoad()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        loadTask?.cancel()
    }

    private func beginLoad() {
        loadTask?.cancel()
        outputView.text = ""
        spinner.startAnimating()
        statusLabel.text = L10n.App.historyLoading
        statusLabel.isHidden = false
        retryButton?.isHidden = true
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let text = try await self.loadOutput()
                guard !Task.isCancelled else { return }
                self.spinner.stopAnimating()
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.statusLabel.text = L10n.App.historyEmpty
                    self.statusLabel.isHidden = false
                } else {
                    self.statusLabel.isHidden = true
                    self.outputView.text = text
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.spinner.stopAnimating()
                self.statusLabel.text = L10n.App.historyFailed(self.computerName)
                self.statusLabel.isHidden = false
                self.retryButton?.isHidden = false
            }
        }
    }
}

/// Pure UIKit grouped sheet displaying host, port, authentication, jump chain, and transport details.
@MainActor
final class ConnectionDetailsViewController: UITableViewController {
    private let theme: ShinTheme
    private let summary: ConnectionDetailsSummary
    private let onOpenHook: (() -> Void)?
    private let onClose: () -> Void
    private var copiedIndex: Int?

    init(
        theme: ShinTheme,
        summary: ConnectionDetailsSummary,
        onOpenHook: (() -> Void)? = nil,
        onClose: @escaping () -> Void
    ) {
        self.theme = theme
        self.summary = summary
        self.onOpenHook = onOpenHook
        self.onClose = onClose
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.App.connectionDetailsLower
        navigationItem.largeTitleDisplayMode = .never
        view.accessibilityIdentifier = AppIdentifiers.connectionDetails
        view.backgroundColor = theme.canvas.uiColor
        tableView.backgroundColor = theme.canvas.uiColor
        tableView.tintColor = theme.accent.uiColor
        tableView.separatorColor = theme.hairline.uiColor
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.onClose() }
        )
        if let onOpenHook {
            let hookItem = UIBarButtonItem(
                title: "Hook",
                primaryAction: UIAction { _ in onOpenHook() }
            )
            hookItem.accessibilityIdentifier = AppIdentifiers.hookHost
            navigationItem.leftBarButtonItem = hookItem
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 1 }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        summary.title
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        summary.rows.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "connection.row")
            ?? UITableViewCell(style: .value1, reuseIdentifier: "connection.row")
        let row = summary.rows[indexPath.row]
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = theme.raised.uiColor
        cell.backgroundConfiguration = background
        cell.textLabel?.text = row.title
        cell.textLabel?.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        cell.textLabel?.textColor = theme.text.uiColor
        cell.textLabel?.numberOfLines = 0
        cell.detailTextLabel?.text = copiedIndex == indexPath.row ? L10n.Common.copied : row.value
        cell.detailTextLabel?.font = ShinTypography.font(
            for: row.monospaced ? .monoMeta : .subheadline,
            category: traitCollection.preferredContentSizeCategory
        )
        cell.detailTextLabel?.textColor = theme.textSecondary.uiColor
        cell.detailTextLabel?.numberOfLines = 0
        cell.accessibilityLabel = "\(row.title), \(row.value)"
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard summary.rows.indices.contains(indexPath.row) else { return }
        UIPasteboard.general.string = summary.rows[indexPath.row].value
        copiedIndex = indexPath.row
        tableView.reloadData()
        UIAccessibility.post(notification: .announcement, argument: L10n.Common.copied)
    }
}

/// Augments Home's computer header context menu with Connection Details and Hook Setup actions (#884: Host Monitor
/// is the header menu's own item #2, so Server info is no longer added here).
@MainActor
final class HomeComputerMenuProxy: NSObject, UICollectionViewDelegate {
    private weak var list: HomeListViewController?
    private let onConnectionDetails: (String) -> Void
    private let onHookHost: (String) -> Void
    private let onRemoteScreen: ((String) -> Void)?

    init(
        list: HomeListViewController,
        onConnectionDetails: @escaping (String) -> Void,
        onHookHost: @escaping (String) -> Void,
        onRemoteScreen: ((String) -> Void)? = nil
    ) {
        self.list = list
        self.onConnectionDetails = onConnectionDetails
        self.onHookHost = onHookHost
        self.onRemoteScreen = onRemoteScreen
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        list?.collectionView(collectionView, didSelectItemAt: indexPath)
    }

    // #826: this proxy replaces `home.collectionView.delegate`, so it must forward the scroll callbacks to the
    // list. Without them `HomeListViewController.isUserScrolling` never changed and the 1 Hz live snapshots kept
    // running while the person scrolled Home.
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        list?.scrollViewWillBeginDragging(scrollView)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        list?.scrollViewDidEndDragging(scrollView, willDecelerate: decelerate)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        list?.scrollViewDidEndDecelerating(scrollView)
    }

    func collectionView(
        _ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let list, let item = list.item(at: indexPath) else { return nil }
        guard item.kind == .computerHeader else {
            return list.contextMenuConfiguration(indexPath: indexPath)
        }
        let serverID = String(item.id.dropFirst("computer:".count))
        var actions = list.contextMenuActions(indexPath: indexPath)
        var extras: [UIAction] = []
        if let onRemoteScreen {
            extras.append(
                UIAction(title: L10n.App.remoteScreen, image: UIImage(systemName: "display")) { _ in
                    onRemoteScreen(serverID)
                }
            )
        }
        extras.append(contentsOf: [
            UIAction(title: L10n.App.connectionDetailsLower, image: UIImage(systemName: "network")) { [onConnectionDetails] _ in
                onConnectionDetails(serverID)
            },
            UIAction(title: L10n.App.hookSetupLower, image: UIImage(systemName: "wrench.and.screwdriver")) { [onHookHost] _ in
                onHookHost(serverID)
            },
        ])
        if let deleteIndex = actions.firstIndex(where: { $0.attributes.contains(.destructive) }) {
            actions.insert(contentsOf: extras, at: deleteIndex)
        } else {
            actions.append(contentsOf: extras)
        }
        guard !actions.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(title: "", children: actions)
        }
    }

    func collectionView(
        _ collectionView: UICollectionView, trailingSwipeActionsConfigurationForItemAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        list?.trailingSwipeActions(indexPath: indexPath)
    }

    // #884: the `Monitor` swipe on a connected computer header (the proxy replaces the list's delegate).
    func collectionView(
        _ collectionView: UICollectionView, leadingSwipeActionsConfigurationForItemAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        list?.leadingSwipeActions(indexPath: indexPath)
    }
}

// MARK: - #913 Herdr helpers viewer

/// The open helpers viewer: its page, poller and lifecycle binding. Dropping it stops the poller (0 bytes closed).
@MainActor
final class AppHelpersViewer: NSObject, UIAdaptivePresentationControllerDelegate, UIPopoverPresentationControllerDelegate {
    let sessionID: String
    let rootAddress: String
    let poller: HerdrHelpersPoller
    let rpc: HerdrHelpersChainRPC
    weak var controller: HerdrHelpersViewController?
    var lifecycleTask: Task<Void, Never>?
    var onGone: (() -> Void)?

    init(sessionID: String, rootAddress: String, poller: HerdrHelpersPoller, rpc: HerdrHelpersChainRPC) {
        self.sessionID = sessionID
        self.rootAddress = rootAddress
        self.poller = poller
        self.rpc = rpc
    }

    func stop() {
        poller.stop()
        lifecycleTask?.cancel()
        lifecycleTask = nil
        rpc.close()
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        stop()
        onGone?()
    }

    func adaptivePresentationStyle(for controller: UIPresentationController,
                                   traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }
}

extension AppCoordinator {
    /// OD-2: every recorded `hc ls` (the attach check's, 0 extra commands) refreshes the open pages' slots.
    func installHelperSeeds() {
        HerdrTreeStore.shared.onChange = { [weak self] scope in
            DispatchQueue.main.async {
                guard let self else { return }
                for (id, entry) in self.pages {
                    let session = self.snapshot.session(id) ?? entry.page.session
                    guard session.serverID == scope.serverID, let target = session.target,
                          target.hcSession == scope.session, target.hcSocket == scope.socket,
                          target.hcCoreId == nil || scope.coreID == nil || target.hcCoreId == scope.coreID else { continue }
                    self.refreshHelperSlot(sessionID: id)
                }
                self.refreshOpenPages()
                self.refreshQuickSwitcher()
                self.refreshQuestionLabels()
                if let registry = self.services?.registry {
                    Task { await registry.refreshDisplayFacts(serverID: scope.serverID, treeStore: .shared) }
                }
            }
        }
    }

    func installHelpers(on page: TerminalPageViewController, session: OpenSession) {
        let sessionID = session.id
        page.onInspectHelpers = { [weak self] in self?.inspectHelpers(sessionID: sessionID) }
        page.onReturnToParent = { [weak self] in self?.returnToParent(from: sessionID, closeChild: false) }
        page.onReturnAndCloseHelper = { [weak self] in self?.returnToParent(from: sessionID, closeChild: true) }
        page.topBar.onOwnHelpers = { [weak self] in self?.inspectHelpers(sessionID: sessionID, ownHelpers: true) }
        installHcHistory(on: page, session: session)
        refreshHelperSlot(sessionID: sessionID)
    }

    func refreshHelperSlots() {
        for id in pages.keys { refreshHelperSlot(sessionID: id) }
    }

    /// The slot of one hc page: `[↩ Parent]` when its parent tab is open (or the host lists the parent), else the
    /// open viewer's live subtree, else the attach check's seed. Unknown keeps what the page shows.
    func refreshHelperSlot(sessionID: String) {
        guard let page = pages[sessionID]?.page else { return }
        let session = snapshot.session(sessionID) ?? page.session
        let store = HerdrTreeStore.shared
        guard let target = session.target, target.manager == .hc else {
            if helperLineages.removeValue(forKey: sessionID) != nil { page.topBar.setLineage(nil) }
            if page.topBar.ownHelpersButton.mode != .none { page.topBar.setOwnHelpersBadge(nil) }
            if page.topBar.onHelperContext != nil { page.topBar.onHelperContext = nil }
            if page.topBar.onPinHelper != nil { page.topBar.onPinHelper = nil }
            return
        }
        let ancestry = store.ancestry(for: target, serverID: session.serverID)
        let parent = ancestry.first.flatMap {
            QuickSwitcherAppWiring.openTab(address: $0.address, of: session, sessions: snapshot.sessions, treeStore: store)
        }
        if let slot = store.slot(for: target, serverID: session.serverID, parentTitle: parent.map { SessionDisplayProjection.title(for: $0, treeStore: store).primary }) {
            page.setHelpers(slot.barMode)
        } else if let parentID = helperTabs.parent(of: sessionID, in: snapshot),
                  let parent = snapshot.session(parentID), let address = parent.target?.name,
                  QuickSwitcherAppWiring.openTab(address: address, of: session, sessions: snapshot.sessions,
                                                  treeStore: store)?.id == parentID {
            page.setHelpers(.parentBreadcrumb(parentTitle: SessionDisplayProjection.title(for: parent, treeStore: store).primary, parentAddress: address, blockedSiblings: 0))
        }
        let host = servers.first { $0.id == session.serverID }?.name ?? page.header.computer
        let lineage = QuickSwitcherAppWiring.lineage(for: session, hostTitle: host, treeStore: store, sessions: snapshot.sessions)
        if helperLineages[sessionID] != lineage {
            helperLineages[sessionID] = lineage
            page.topBar.setLineage(lineage)
        }
        let badge = QuickSwitcherAppWiring.ownHelpers(for: session, treeStore: store).map {
            HerdrHelpersBadge(count: $0.count, blocked: $0.blocked, working: $0.working)
        }
        if page.topBar.ownHelpersButton.mode != (badge.map(HerdrHelpersBarMode.helpers) ?? .none) {
            page.topBar.setOwnHelpersBadge(badge)
            page.view.setNeedsLayout()
        }
        if lineage != nil {
            if page.topBar.onHelperContext == nil {
                page.topBar.onHelperContext = { [weak self] in self?.presentHelperContext(sessionID: sessionID) }
                page.topBar.onPinHelper = { [weak self] in self?.toggleHelperPin(sessionID: sessionID) }
            }
        } else if page.topBar.onHelperContext != nil || page.topBar.onPinHelper != nil {
            page.topBar.onHelperContext = nil
            page.topBar.onPinHelper = nil
        }
    }

    private func toggleHelperPin(sessionID: String) {
        guard let session = snapshot.session(sessionID) else { return }
        quickSwitcher.togglePin(for: session, treeStore: .shared)
        refreshQuickSwitcher()
    }

    private func presentHelperContext(sessionID: String) {
        guard let page = pages[sessionID]?.page, let session = snapshot.session(sessionID),
              let target = session.target, page.presentedViewController == nil else { return }
        let context = HerdrOrientationContext(target: target, serverID: session.serverID, treeStore: .shared)
        guard !context.ancestry.isEmpty else { return }
        let controller = HerdrOrientationPopoverController(context: context, theme: theme)
        let anchor = page.topBar.helpersButton
        controller.configurePresentation(anchor: anchor, isPad: page.traitCollection.userInterfaceIdiom == .pad,
                                         lowerHalfHeight: lowerHalfHeight(for: page))
        controller.onPeek = { [weak self] in self?.inspectHelpers(sessionID: sessionID, preselect: target.name) }
        controller.onReturn = { [weak self] in self?.returnToParent(from: sessionID, closeChild: false) }
        controller.onReturnAndClose = { [weak self] in self?.returnToParent(from: sessionID, closeChild: true) }
        controller.onPin = { [weak self] in self?.toggleHelperPin(sessionID: sessionID) }
        controller.onSibling = { [weak self] address in
            guard let self, let current = self.snapshot.session(sessionID),
                  let currentTarget = current.target, currentTarget.sameIdentity(target) else { return }
            let store = HerdrTreeStore.shared
            guard store.siblings(of: currentTarget, serverID: current.serverID).contains(where: { $0.address == address && $0.isLive }) else { return }
            if let sibling = QuickSwitcherAppWiring.openTab(address: address, of: current, sessions: self.snapshot.sessions, treeStore: store) {
                self.showTerminal(sibling.id, origin: .quickSwitch)
            } else if let sibling = store.snapshot(for: currentTarget, serverID: current.serverID)?.entries[address]?.target,
                      let parent = store.ancestry(for: currentTarget, serverID: current.serverID).first,
                      let parentTab = QuickSwitcherAppWiring.openTab(address: parent.address, of: current,
                                                                     sessions: self.snapshot.sessions, treeStore: store) {
                self.openHelper(sibling, fromParent: parentTab.id, origin: .quickSwitch)
            } else if let sibling = store.snapshot(for: currentTarget, serverID: current.serverID)?.entries[address]?.target,
                      let services = self.services {
                self.open(serverID: current.serverID, target: sibling, services: services, origin: .quickSwitch)
            }
        }
        controller.onEscape = { [weak anchor] in
            UIAccessibility.post(notification: .layoutChanged, argument: anchor)
        }
        page.present(controller, animated: true)
        TerminalCoverTracker.track(controller)
    }

    /// Opens the helpers viewer over the hc page `sessionID` (pill, ⋯ → Helpers, ⌘⇧H, or a Needs You peek).
    func inspectHelpers(sessionID: String, preselect: String? = nil, ownHelpers: Bool = false) {
        let current: OpenSession? = pages[sessionID].map { snapshot.session(sessionID) ?? $0.page.session }
        guard let services, let page = pages[sessionID]?.page, let session = current,
              let target = session.target, target.manager == .hc, let coreId = target.hcCoreId else { return }
        let root: String
        if !ownHelpers, case let .parentBreadcrumb(_, parentAddress, _) = page.helpersMode,
           RemoteSessionTarget.isValidHcAddress(parentAddress) {
            root = parentAddress
        } else {
            root = target.name
        }
        if let viewer = helpersViewer, viewer.sessionID == sessionID, viewer.rootAddress == root,
           let open = viewer.controller, open.presentingViewController != nil {
            if let preselect { open.select(preselect) }
            return
        }
        closeHelpersViewer()
        let serverID = session.serverID
        let connections = services.m5.connections
        let rpc = HerdrHelpersChainRPC(windows: target.hcWindows, session: target.hcSession, socket: target.hcSocket,
                                       serverID: serverID) {
            try await connections.ensured(serverID: serverID, tool: "herdr-helpers").connection
        }
        let poller = HerdrHelpersPoller(
            rootAddress: root, rpc: rpc, clock: HerdrMainQueueClock(), coreId: coreId, windows: target.hcWindows,
            session: target.hcSession, socket: target.hcSocket, initialSelection: preselect)
        poller.seed((discovered[serverID]?.targets ?? []).filter {
            $0.manager == .hc && $0.hcCoreId == coreId && $0.hcSession == target.hcSession && $0.hcSocket == target.hcSocket
        })
        let viewer = AppHelpersViewer(sessionID: sessionID, rootAddress: root, poller: poller, rpc: rpc)
        let controller = HerdrHelpersViewController(theme: theme, rootAddress: root, initialSelection: preselect)
        controller.apply(poller.snapshot)
        viewer.controller = controller
        poller.onUpdate = { [weak self, weak controller, weak rpc] update in
            controller?.apply(update)
            controller?.capabilities = rpc?.capabilities ?? []
            self?.refreshHelperSlot(sessionID: sessionID)
        }
        controller.onSelect = { [weak poller] address in poller?.select(address) }
        controller.onInteraction = { [weak poller] in poller?.noteInteraction() }
        controller.onRefresh = { [weak poller] in
            guard let poller else { return }
            poller.noteInteraction()
            poller.select(poller.selected)
        }
        // OD-4: `herdr.seen` after 1 s on a non-working helper; never `caller` on reads (M-HC-CALLER).
        controller.onMarkSeen = { [weak rpc] address, turn in
            guard let params = try? HcProvider.seenParams(address: address, turn: turn) else { return }
            _ = rpc?.call(HcProvider.labelMethod, params: params) { _ in }
        }
        controller.onOpenTerminal = { [weak self, weak controller] node in
            controller?.dismiss(animated: true)
            self?.closeHelpersViewer()
            self?.openHelper(node.target, fromParent: sessionID)
        }
        controller.onNewSessionInFolder = { [weak self, weak controller] node in
            controller?.dismiss(animated: true)
            self?.closeHelpersViewer()
            self?.newSession(serverID: serverID, initialDirectory: node.target.directory)
        }
        // #913 PR 3: Quick Send / Interrupt / Kill / Remove ride the same multiplexed `hc connect` stream.
        controller.onSend = { [weak rpc] address, text, force, done in
            rpc?.send(address: address, text: text, force: force, completion: done)
        }
        controller.onInterrupt = { [weak rpc] address, done in rpc?.interrupt(address: address, completion: done) }
        controller.onKill = { [weak rpc] address, done in rpc?.kill(address: address, completion: done) }
        controller.onRemove = { [weak rpc] address, done in rpc?.remove(address: address, completion: done) }
        controller.onClose = { [weak self] in self?.closeHelpersViewer() }
        viewer.onGone = { [weak self, weak viewer] in
            guard let self, let viewer, self.helpersViewer === viewer else { return }
            self.helpersViewer = nil
            self.refreshHelperSlot(sessionID: sessionID)
        }
        helpersViewer = viewer
        page.configureHelpersPresentation(controller, folds: screen.windowFolds)
        if let height = lowerHalfHeight(for: page) {
            controller.modalPresentationStyle = .pageSheet
            controller.sheetPresentationController?.detents = [.custom(identifier: .init("lower-half")) {
                min(height, $0.maximumDetentValue)
            }]
            controller.sheetPresentationController?.prefersGrabberVisible = true
        } else if ownHelpers, let popover = controller.popoverPresentationController {
            popover.sourceView = page.topBar.ownHelpersButton
            popover.sourceRect = page.topBar.ownHelpersButton.bounds
        }
        controller.presentationController?.delegate = viewer
        if let lifecycle = appLifecycle { viewer.lifecycleTask = HerdrHelpersLifecycle.bind(poller, source: lifecycle) }
        page.present(controller, animated: true)
        TerminalCoverTracker.track(controller)
        poller.start()
    }

    func closeHelpersViewer() {
        guard let viewer = helpersViewer else { return }
        helpersViewer = nil
        viewer.stop()
        refreshHelperSlot(sessionID: viewer.sessionID)
        if let controller = viewer.controller, controller.presentingViewController != nil, !controller.isBeingDismissed {
            controller.dismiss(animated: true)
        }
    }

    /// Open Terminal / Open Terminal to Respond (§2.3): the helper's own tab (D13: one tab per target), off Home
    /// while unpinned (OD-3), with `[↩ Parent]` back to `parentID`.
    func openHelper(_ target: RemoteSessionTarget, fromParent parentID: String, origin: TerminalEntryOrigin = .home) {
        guard let services, let immediateOpen, let parent = snapshot.session(parentID) else { return }
        let host = servers.first { $0.id == parent.serverID }?.host
        let actualParentID = target.hcParent.flatMap {
            QuickSwitcherAppWiring.openTab(address: $0, of: parent, sessions: snapshot.sessions, treeStore: .shared)?.id
        }
        switch SessionRouting.pick(serverID: parent.serverID, target: target, snapshot: snapshot) {
        case let .focus(id):
            helperTabs.opened(child: id, target: target, parent: actualParentID, serverID: parent.serverID)
            snapshot = helperTabs.apply(snapshot)
            focus(id, services: services, origin: origin)
            refreshHelperSlot(sessionID: id)
        case let .open(serverID, opening):
            helperTabs.expect(opening ?? target, serverID: serverID)
            let intent = immediateOpen.beginNavigation()
            Task { [weak self] in
                guard let shown = await immediateOpen.tapOpen(
                    OpenRequest(serverID: serverID, target: opening, entry: .tap, focus: true),
                    host: host, origin: origin, intent: intent) else { return }
                guard let self else { return }
                self.helperTabs.opened(child: shown.id, target: opening ?? target, parent: actualParentID, serverID: serverID)
                self.snapshot = self.helperTabs.apply(self.snapshot)
                self.render()
                self.refreshHelperSlot(sessionID: shown.id)
            }
        case .history, .addComputer, .none:
            break
        }
    }

    /// `[↩ Parent]` / ⌘⌥↑ (1 tap back to the coordinator); `Return & Close Helper Tab` also closes this tab (herdr-core
    /// keeps the helper running).
    func returnToParent(from childID: String, closeChild: Bool) {
        guard let services, let router = immediateOpen, let child = snapshot.session(childID) else { return }
        let host = servers.first { $0.id == child.serverID }?.host
        guard let target = child.target else { return }
        let store = HerdrTreeStore.shared
        let scope = store.snapshot(for: target, serverID: child.serverID)
        let parentAddress: String?
        if case let .parentBreadcrumb(_, address, _) = store.slot(for: target, serverID: child.serverID) {
            parentAddress = address
        } else {
            parentAddress = scope == nil ? target.hcParent : store.ancestry(for: target, serverID: child.serverID).first?.address
        }
        let parentID = parentAddress.flatMap {
            QuickSwitcherAppWiring.openTab(address: $0, of: child, sessions: snapshot.sessions, treeStore: store)?.id
        }
        let parentTarget: RemoteSessionTarget? = {
            guard parentID == nil, let address = parentAddress else { return nil }
            return scope?.entries[address]?.target ?? discovered[child.serverID]?.targets.first(where: {
                $0.manager == .hc && $0.name == address && $0.hcCoreId == target.hcCoreId &&
                    $0.hcSession == target.hcSession && $0.hcSocket == target.hcSocket
            })
        }()
        guard parentID != nil || parentTarget != nil else { return }
        let intent = router.beginNavigation()
        pendingParentReturn = Task { [weak self] in
            guard let self else { return }
            await router.returnToParent(childID: childID, prepare: {
                if let parentID {
                    return await router.tapFocus(parentID, host: host, origin: .quickSwitch, intent: intent)
                }
                return await router.tapOpen(OpenRequest(serverID: child.serverID, target: parentTarget, entry: .tap),
                                            host: host, origin: .quickSwitch, intent: intent)
            }, arrived: { id in
                guard await self.confirmTerminalArrival(id) else { return false }
                if !closeChild { return true }
                for await state in await services.registry.updates() {
                    guard !Task.isCancelled, router.isCurrent(id, generation: intent),
                          self.frontSessionID == id, let parent = state.session(id) else { return false }
                    switch parent.status {
                    case .connected: return true
                    case .connecting, .reconnecting: continue
                    case .needsUser, .failed, .disconnected: return false
                    }
                }
                return false
            }, close: { id in
                guard closeChild, !Task.isCancelled, router.generation == intent,
                      let current = await services.registry.snapshot().session(id),
                      current.serverID == child.serverID, current.target?.identity == child.target?.identity,
                      router.generation == intent else { return }
                await services.registry.close(id)
                self.closePage(id)
            })
        }
    }

    /// §1.4.3: a Needs You tap on a helper whose parent tab is open shows the parent with the viewer pre-selected
    /// to that helper; anything else takes the usual route.
    func selectNeedsYou(_ id: String) {
        guard services != nil, let location = tree.location(of: id),
              let peek = HerdrHelpersRouting.peek(
                  helper: location.conversation.target, serverID: location.machine.server.id, snapshot: snapshot)
        else { return select(id) }
        if frontSessionID == peek.parentSessionID {
            inspectHelpers(sessionID: peek.parentSessionID, preselect: peek.helperAddress)
            return
        }
        let host = servers.first { $0.id == location.machine.server.id }?.host
        guard let router = immediateOpen else { return }
        let intent = router.beginNavigation()
        Task { [weak self] in
            guard let self else { return }
            guard let shown = await router.tapFocus(peek.parentSessionID, host: host, origin: .needsYou, intent: intent) else {
                if router.generation == intent { self.select(id) }
                return
            }
            guard await self.confirmTerminalArrival(shown.id), router.isCurrent(shown.id, generation: intent) else { return }
            self.inspectHelpers(sessionID: shown.id, preselect: peek.helperAddress)
        }
    }
}

// MARK: - #898 Lazy hc history

/// The open lazy-history overlay of one hc page: the hookup (coordinator + live counter) and its view controller.
@MainActor
final class AppHcHistory {
    let hookup: HcHistoryHookup
    weak var controller: HcHistoryViewController?
    var task: Task<Void, Never>?

    init(hookup: HcHistoryHookup) { self.hookup = hookup }

    func stop() {
        task?.cancel()
        task = nil
        hookup.close()
    }
}

extension AppCoordinator {
    /// Scrolling to the top of an hc terminal's local scrollback opens the history overlay (200 lines first, then
    /// older pages on request). Reads are `hc read --lines N` execs on an ensured connection: no interactive PTY.
    func installHcHistory(on page: TerminalPageViewController, session: OpenSession) {
        guard let target = session.target, target.manager == .hc else { return }
        let sessionID = session.id
        page.onLoadOlderHistory = { [weak self] in self?.openHcHistory(sessionID: sessionID) }
        let existing = page.onDidReceiveTerminalOutput
        page.onDidReceiveTerminalOutput = { [weak self] in
            existing?()
            self?.hcHistories[sessionID]?.hookup.noteLiveOutput()
        }
    }

    func openHcHistory(sessionID: String) {
        guard hcHistories[sessionID] == nil, let services, let page = pages[sessionID]?.page,
              let session = snapshot.session(sessionID) ?? Optional(page.session),
              let target = session.target, target.manager == .hc else { return }
        let serverID = session.serverID
        let connections = services.m5.connections
        let hookup = HcHistoryHookup(target: target) { command in
            try await connections.echo(serverID: serverID, tool: "hc-history", command: command)
        }
        let history = AppHcHistory(hookup: hookup)
        let controller = HcHistoryViewController(theme: theme)
        controller.modalPresentationStyle = .fullScreen
        history.controller = controller
        hookup.onState = { [weak controller] state in controller?.apply(state) }
        controller.onLoadOlder = { [weak history] in
            guard let history else { return }
            history.task = Task { await history.hookup.loadOlder() }
        }
        controller.onBackToLive = { [weak self, weak page] in
            self?.closeHcHistory(sessionID: sessionID)
            page?.terminalView.scrollToBottom(animated: false)
        }
        hcHistories[sessionID] = history
        page.present(controller, animated: true)
        TerminalCoverTracker.track(controller)
        history.task = Task { await hookup.start() }
    }

    func closeHcHistory(sessionID: String) {
        guard let history = hcHistories.removeValue(forKey: sessionID) else { return }
        history.stop()
        if let controller = history.controller, controller.presentingViewController != nil, !controller.isBeingDismissed {
            controller.dismiss(animated: true)
        }
    }
}
