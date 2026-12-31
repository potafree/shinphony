import AppCore
import AppShell
import AppWiring
import Foundation
import NotifyUI
import OnboardingUI
import ServerUI
import SettingsUI
import ShinAuth
import ShinAuthShared
import ShinConnect
import ShinDesign
import ShinExtensions
import ShinL10n
import ShinModels
import ShinNotify
import ShinPairing
import HomeUI
import Inventory
import ShinRouting
import ShinStore
import UIKit

/// NR-99: the coordinator's M4 state (pairing, links, notification taps, Live Activity, onboarding).
@MainActor
final class AppM4State {
    var notifications: AppNotificationCenterDelegate?
    var liveActivity: AppLiveActivityBridge?
    var recovery: LiveActivityRecovery?
    var privacy: PrivateNotifications?
    var taps: NotificationTapCoordinator?
    var pendingURLs: [URL] = []
    var start: OnboardingStartViewController?
    var completing: Set<String> = []
    let setupTask = NotificationBackgroundSetupTask()
    var pairingDismissal: PairingDismissal?
    /// One onboarding model per process (NR-63): Home's hero, the connected sheet once per install, the aha moment.
    var onboarding: OnboardingStartModel?
    /// NR-99c: pushes into the Home rows and the delivered sweep; the session-list line of the last list landing.
    var pushStatus: AppPushStatus?
    var listNote: HomeListNote?
    /// F3b (A11): the open question sheet, so a reconnect turns it answerable without reopening it.
    weak var questionPanel: QuestionPanelViewController?
    var questionSessionID: String?
    var questionNavigation: UInt64?
    var answerTask: Task<Void, Never>?
}

/// Swipe-down (or Cancel) on the pairing flow: keep a computer whose key is already installed (NR-62 `leave`).
@MainActor
final class PairingDismissal: NSObject, UIAdaptivePresentationControllerDelegate {
    private let onDismiss: () -> Void

    init(onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        onDismiss()
    }
}

/// NR-99b: the per-key "Always ask" switch waits for Face ID (`AsyncDeviceKeyGate`); the policy changes only after a
/// yes. The synchronous entry refuses, so nothing can change the policy without the prompt.
@MainActor
final class FaceIDDeviceKeyGate: AsyncDeviceKeyGate {
    private let biometrics: BiometricGate
    var onFailed: (() -> Void)?

    init(biometrics: BiometricGate) {
        self.biometrics = biometrics
    }

    func authenticate(reason: String) -> Bool { false }

    func authenticateAsync(reason: String) async -> Bool {
        await biometrics.confirmRelaxing(.alwaysAskOff) == .unlocked
    }

    func setAlwaysAsk(_ value: Bool, forKeyID keyID: String) {
        let biometrics = biometrics
        Task { [weak self] in
            if !(await biometrics.setAlwaysAsk(keyID, value)) { self?.onFailed?() }
        }
    }
}

extension AppIdentifiers {
    static let addPairing = "home.add.pair"
    static let addManually = "home.add.manual"
    static let pairedDevices = "security.pairedDevices"
    static let pairingCancel = "pairing.cancel"
    static let deviceKeys = "settings.deviceKeys"
    static let deviceKeyLogin = "home.add.deviceKeyLogin"
}

extension AppCoordinator {
    // MARK: - Start

    func startM4(_ services: AppServices, lifecycle: ShellLifecyclePhaseSource) {
        let preferences = DefaultsExtensionPreferences(store: services.defaults, receipt: services.receipt)
        m4.privacy = PrivateNotifications(platform: SharedKeychainPrivacyPlatform(), preferences: preferences)
        if let push = AppPush.shared, let bridge = m4.liveActivity {
            let recovery = LiveActivityRecovery(
                bridge: AppLiveActivityPort(bridge: bridge), relay: push.client, preferences: preferences,
                record: { _ in })
            m4.recovery = recovery
            bridge.onChange = { [weak self] in
                guard let hosts = self?.liveActivityHosts else { return }
                Task { await recovery.syncToken(hosts) }
            }
            let hosts = liveActivityHosts
            Task { await recovery.run(hosts) }
            Task { [weak self] in
                for await phase in lifecycle.phases() where phase == .active {
                    guard let hosts = self?.liveActivityHosts else { return }
                    await recovery.run(hosts)
                }
            }
        }
        m4.taps = NotificationTapCoordinator(
            snapshot: { [weak self] in
                guard let self else { return RoutingSnapshot(servers: [], tabs: [], frontTabId: nil) }
                var routing = NotificationRouting.snapshot(
                    registry: snapshot, servers: Set(servers.map(\.id)), frontSessionID: frontSessionID)
                // D12: a route-less tap that names its agent session opens the pane the Agents rows place it in.
                routing.panes = m4.pushStatus?.routingPanes(servers.map(\.id)) ?? [:]
                return routing
            },
            openRoute: { [weak self] hostId, envelope, hostRef in
                await self?.openSealedRoute(hostId: hostId, envelope: envelope, hostRef: hostRef)
            },
            onDestination: { [weak self] destination in self?.performPassiveTap(destination) })
        m4.notifications?.viewedSession = { [weak self] in
            guard let self, let id = frontSessionID, let session = snapshot.session(id) else { return nil }
            return ViewedSession(hostId: session.serverID)
        }
        m4.notifications?.onTap = { [weak self] tap in
            self?.handleTap(tap.tap, question: tap.question, answer: nil, note: tap.note)
        }
        let onboarding = OnboardingStartModel(
            prefs: UserDefaultsOnboardingPrefs(), computers: servers.count, commerce: { nil })
        onboarding.onNotificationSetup = { [weak self] in self?.showSettings(notificationsFor: nil) }
        onboarding.launch()
        m4.onboarding = onboarding
        let urls = m4.pendingURLs
        m4.pendingURLs = []
        urls.forEach(openURL)
        updateOnboarding()
    }

    private var liveActivityHosts: [LiveActivityHost] {
        servers.map { LiveActivityHost(id: $0.id, name: $0.name) }
    }

    /// A pending computer (saved for later) completes on its first connected session (NR-62).
    func completePendingComputers() {
        guard let services else { return }
        let connected = Set(snapshot.sessions.filter { $0.status == .connected }.map(\.serverID))
        let candidates = servers.filter { connected.contains($0.id) && !m4.completing.contains($0.id) }
        guard !candidates.isEmpty else { return }
        Task { [weak self] in
            let pending = Set(await services.paired.pendingVerification())
            for server in candidates where pending.contains(server.id) {
                self?.m4.completing.insert(server.id)
                try? await services.paired.completeAfterConnect(server)
                self?.m4.completing.remove(server.id)
            }
        }
    }

    // MARK: - Links

    func openURL(_ url: URL) {
        guard services != nil else {
            m4.pendingURLs.append(url)
            return
        }
        AppLinkHandler(
            presentPairing: { [weak self] text in self?.startPairing(link: text) },
            openActivity: { [weak self] link in self?.openActivity(link) },
            showUnsupported: { [weak self] in self?.showList() }
        ).open(url)
    }

    private func openActivity(_ link: ActivityLink) {
        guard let payload = m4.liveActivity?.tap(hostId: link.hostId, answer: link.answer),
              let tap = link.tap(payload: payload) else {
            showList()
            return
        }
        handleTap(tap, question: nil, answer: payload["answer"] as? Int)
    }

    // MARK: - Notification taps

    func handleTap(_ tap: PushTap, question: TaskQuestion?, answer: Int?, note: String? = nil) {
        guard let taps = m4.taps, let router = immediateOpen else { return }
        recordPush(tap, note: note, question: question)
        m4.onboarding?.aha()
        let token = router.beginNavigation()
        Task { [weak self] in
            let destination = await taps.resolveDestination(tap)
            guard let self, router.generation == token else { return }
            await self.performPushTap(tap, destination: destination, question: question, answer: answer, token: token)
        }
    }

    /// Enrich a route using the computer's already discovered target. Never guess across ambiguous hc scopes.
    private func resolvedPushTarget(_ target: RemoteSessionTarget, serverID: String) -> RemoteSessionTarget {
        guard target.manager == .hc else { return target }
        let unscopedRoute = target.notificationEvent != nil && target.hcCoreId == nil && target.hcCreatedMs == nil
        let matches = discovered[serverID]?.targets.filter {
            $0.manager == .hc && $0.name == target.name &&
                (unscopedRoute || ($0.hcSession == target.hcSession && $0.hcSocket == target.hcSocket)) && (target.hcCoreId == nil || $0.hcCoreId == target.hcCoreId) &&
                (target.hcCreatedMs == nil || $0.hcCreatedMs == target.hcCreatedMs)
        } ?? []
        guard matches.count == 1, var resolved = matches.first else { return target }
        resolved.notificationEvent = target.notificationEvent
        resolved.notificationBinary = target.notificationBinary
        return resolved
    }

    private func pushTarget(_ destination: RouteDestination) -> (String, RemoteSessionTarget)? {
        switch destination {
        case let .reuseTab(_, id, _):
            guard let session = snapshot.session(id), let target = session.target else { return nil }
            return (session.serverID, resolvedPushTarget(target, serverID: session.serverID))
        case let .attach(spec):
            return (spec.hostId, resolvedPushTarget(spec.target, serverID: spec.hostId))
        default:
            return nil
        }
    }

    /// The in-app notification rows remain passive: focus a parent and peek when no helper tab is open.
    private func performPassiveTap(_ destination: RouteDestination) {
        if let (serverID, target) = pushTarget(destination),
           let peek = HerdrHelpersRouting.peek(helper: target, serverID: serverID, snapshot: snapshot),
           let router = immediateOpen {
            let host = servers.first { $0.id == serverID }?.host
            let token = router.beginNavigation()
            Task { [weak self] in
                guard let self,
                      let shown = await router.tapFocus(peek.parentSessionID, host: host, origin: .needsYou, intent: token),
                      await self.confirmTerminalArrival(shown.id), router.isCurrent(shown.id, generation: token) else { return }
                self.inspectHelpers(sessionID: shown.id, preselect: peek.helperAddress)
            }
            return
        }
        perform(NotificationRouting.action(for: destination))
    }

    private func performPushTap(_ tap: PushTap, destination: RouteDestination, question: TaskQuestion?,
                                answer: Int?, token: UInt64) async {
        guard let router = immediateOpen, router.generation == token else { return }
        let presenter = topPresenter()
        if presenter.presentingViewController != nil {
            await withCheckedContinuation { continuation in
                presenter.dismiss(animated: true) { continuation.resume() }
            }
        }
        guard router.generation == token else { return }
        let action = NotificationRouting.action(for: destination)
        let target = pushTarget(destination)
        let landing = target.map {
            HerdrHelpersRouting.pushLanding(helper: $0.1, serverID: $0.0, status: tap.status,
                                            store: .shared, snapshot: snapshot, eventAt: tap.at)
        } ?? .standard
        if case let .peek(peek) = landing {
            let host = target.flatMap { pair in servers.first { $0.id == pair.0 }?.host }
            guard let shown = await router.tapFocus(peek.parentSessionID, host: host, origin: .push, intent: token),
                  await confirmTerminalArrival(shown.id), router.isCurrent(shown.id, generation: token) else { return }
            inspectHelpers(sessionID: shown.id, preselect: peek.helperAddress)
            return
        }
        var helper: RemoteSessionTarget?
        if case let .direct(verified) = landing { helper = verified }
        let shown: OpenSession?
        switch action {
        case let .focus(id):
            let host = snapshot.session(id).flatMap { session in servers.first { $0.id == session.serverID }?.host }
            shown = await router.tapFocus(id, host: host, origin: .push, intent: token)
        case let .open(serverID, original):
            var opening = helper ?? target?.1 ?? original
            opening.notificationEvent = original.notificationEvent
            opening.notificationBinary = original.notificationBinary
            if helper != nil { helperTabs.expect(opening, serverID: serverID) }
            let host = servers.first { $0.id == serverID }?.host

            shown = await router.tapOpen(OpenRequest(serverID: serverID, target: opening, entry: .tap),
                                         host: host, origin: .push, intent: token)
        default:
            perform(action)
            return
        }
        guard let shown, await confirmTerminalArrival(shown.id), router.isCurrent(shown.id, generation: token) else { return }
        if let helper {
            let parent = HerdrHelpersRouting.parentTab(helper: helper, serverID: shown.serverID, snapshot: snapshot)
            helperTabs.opened(child: shown.id, target: helper, parent: parent, serverID: shown.serverID)
            snapshot = helperTabs.apply(snapshot)
            refreshHelperSlot(sessionID: shown.id)
            render()
        }
        // A question on an unverified helper must not be offered as an answer to a stale blocked turn.
        guard helper != nil || target?.1.hcParent == nil, tapLandsOnAgentPane(destination) else { return }
        if let question { presentQuestion(question, sessionID: shown.id, token: token) }
        if let answer { startAnswer(.option(answer - 1), sessionID: shown.id, token: token) }
    }

    private func perform(_ action: NotificationTapAction) {
        guard let services else { return }
        topPresenter().dismiss(animated: true)
        switch action {
        case let .focus(sessionID):
            focus(sessionID, services: services)
        case let .open(serverID, target):
            open(serverID: serverID, target: target, services: services)
        case let .serverList(spec):
            showListNote(spec)
        case .home:
            showList()
        }
    }

    private func openSealedRoute(hostId: String, envelope: RouteEnvelope, hostRef: String?) async -> [String: Any]? {
        guard let privacy = m4.privacy else { return nil }
        let route: [String: JSONValue] = [
            "v": .int(envelope.v), "epk": .string(envelope.epk), "n": .string(envelope.n), "ct": .string(envelope.ct),
        ]
        guard let opened = await privacy.openRoute(hostId, route: route, hostRef: hostRef),
              let data = try? JSONEncoder().encode(JSONValue.object(opened)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func presentQuestion(_ question: TaskQuestion, sessionID: String, token: UInt64) {
        guard let router = immediateOpen, router.isCurrent(sessionID, generation: token) else { return }
        let sheet = SheetHandle()
        let front = snapshot.session(sessionID) ?? pages[sessionID]?.page.session
        let labels = questionLabels(for: front)
        let target = labels.target
        let context = labels.context
        let panel = QuestionPanelViewController(
            theme: theme, question: question, contextText: context, target: target, eventId: "",
            availability: { [weak self] in
                guard let self, router.isCurrent(sessionID, generation: token), self.frontSessionID == sessionID,
                      let session = self.snapshot.session(sessionID) else { return .reconnect }
                switch session.status {
                case .connected: return .answerable
                case .connecting, .reconnecting: return .connecting
                case .needsUser: return .unlock
                case .failed, .disconnected: return .reconnect
                }
            },
            onSend: { [weak self] _, answer in
                sheet.dismiss()
                self?.startAnswer(answer, sessionID: sessionID, token: token)
            },
            onConnect: { [weak self] in
                guard let self, let services, router.isCurrent(sessionID, generation: token),
                      self.frontSessionID == sessionID else { return }
                Task { await services.registry.retry(sessionID) }
            },
            onCancel: { sheet.dismiss() })
        m4.questionPanel = panel
        m4.questionSessionID = sessionID
        m4.questionNavigation = token
        sheet.present(AppSheet(root: panel) {}, over: topPresenter())
    }

    private func questionLabels(for session: OpenSession?) -> (context: String?, target: String) {
        guard let session else { return (nil, "") }
        let display = SessionDisplayProjection.title(for: session, treeStore: .shared)
        let agent = SessionDisplayProjection.conversation(for: session, tree: tree)?.agent ?? session.target?.agent
        let harness = agentDisplayName(agent)
        let context = [display.primary, SessionDisplayTitle.secondaryHarness(harness, beside: display.primary)].compactMap { $0 }.joined(separator: " · ")
        return (context, display.primary)
    }

    func refreshQuestionLabels() {
        guard let panel = m4.questionPanel else { return }
        if let id = m4.questionSessionID, let token = m4.questionNavigation,
           immediateOpen?.isCurrent(id, generation: token) == true, let session = snapshot.session(id) {
            let labels = questionLabels(for: session)
            panel.updateLabels(contextText: labels.context, target: labels.target)
        }
        panel.refreshAvailability()
    }

    /// Wait for the resolved tab's registry event, bounded by the existing ten-second answer window.
    private func startAnswer(_ answer: TaskQuestionAnswer, sessionID: String, token: UInt64) {
        guard let router = immediateOpen, router.isCurrent(sessionID, generation: token),
              frontSessionID == sessionID, let services else { return }
        m4.answerTask?.cancel()
        let registry = services.registry
        m4.answerTask = Task { [weak self] in
            let ready = await withTaskGroup(of: Bool.self) { group in
                group.addTask {
                    for await state in await registry.updates() {
                        guard !Task.isCancelled, let session = state.session(sessionID) else { return false }
                        if session.status == .connected { return true }
                        if session.status == .failed || session.status == .disconnected { return false }
                    }
                    return false
                }
                group.addTask {
                    try? await Task.sleep(for: .seconds(10), tolerance: .seconds(1))
                    return false
                }
                let first = await group.next() ?? false
                group.cancelAll()
                return first
            }
            guard ready, !Task.isCancelled, let self, router.isCurrent(sessionID, generation: token),
                  self.frontSessionID == sessionID, let page = self.pages[sessionID]?.page else { return }
            let controller = page.terminalView.controller
            answer.typeInto(textInput: { _ = controller.insertText($0) }, paste: { controller.paste($0) })
        }
    }

    // MARK: - Pairing

    /// `startAt`: the regular-width empty Home shows the install command inline, so its Scan code / Paste link
    /// open the sheet at step 2 (F3).
    func startPairing(link: String? = nil, startAt: PairingFlowViewController.Start = .install) {
        guard let services else { return }
        topPresenter().dismiss(animated: false)
        let client = SshPairingClient(
            transport: HTTPPairingTransport(), keychain: services.keychain, deviceKeys: services.deviceKeys,
            clock: services.clock)
        let biometrics = services.biometrics!
        let session = RelayPairingSession(
            client: client, requiresFaceID: { await biometrics.currentSettings().enabled },
            review: { [weak self] key in await self?.reviewPublicKey(key) ?? false })
        let service = AppPairingService(
            session: session, prover: EnsurePairingProver(ensurer: services.ensurer), store: services.paired)
        weak var flowRef: PairingFlowViewController?
        let flow = PairingFlowViewController(
            theme: theme, service: service,
            onOpenSettings: { [weak self] computer in
                flowRef?.dismiss(animated: true) {
                    self?.afterPairing { self?.showSettings(notificationsFor: computer.id) }
                }
            },
            onFinish: { [weak self] _ in
                self?.m4.onboarding?.pairingSucceeded(hookAskedNotifications: false)
                flowRef?.dismiss(animated: true) { self?.afterPairing { self?.presentConnectedSheet() } }
            },
            initialLink: link,
            // F3 (A8①): "Connect with SSH instead" leaves pairing for the computer editor. Without this the link
            // fell through to the paste-a-link page.
            onManualSSH: { [weak self] in
                flowRef?.dismiss(animated: true) {
                    self?.m4.onboarding?.pairingClosed()
                    Task { @MainActor [weak self] in
                        _ = await service.leave()
                        self?.refresh()
                    }
                    self?.editComputer(nil)
                }
            },
            startAt: startAt)
        flowRef = flow
        m4.onboarding?.pairingOpened()
        let dismissal = PairingDismissal { [weak self] in
            self?.m4.onboarding?.pairingClosed()
            Task { @MainActor [weak self] in
                _ = await service.leave()
                self?.refresh()
            }
        }
        m4.pairingDismissal = dismissal
        flow.presentationController?.delegate = dismissal
        let cancel = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak flow, weak self] _ in
            flow?.dismiss(animated: true) {
                self?.m4.onboarding?.pairingClosed()
                Task { @MainActor [weak self] in
                    _ = await service.leave()
                    self?.refresh()
                }
            }
        })
        cancel.accessibilityIdentifier = AppIdentifiers.pairingCancel
        flow.viewControllers.first?.navigationItem.leftBarButtonItem = cancel
        flow.viewControllers.first?.navigationItem.shinNeverMinimizeBar() // R7f: Cancel stays (iOS 27 minimization)
        topPresenter().present(flow, animated: true)
    }

    private func afterPairing(_ next: @escaping () -> Void) {
        guard let services else { return }
        Task { [weak self] in
            await self?.reloadAfterSave(services)
            next()
        }
    }

    func reloadAfterSave(_ services: AppServices) async {
        servers = await services.catalog.servers() ?? []
        await services.registry.serversChanged()
        refresh()
        updateOnboarding()
    }

    /// The exact public key the computer will receive, shown before it is sent (NR-62 consent).
    private func reviewPublicKey(_ key: String) async -> Bool {
        await withCheckedContinuation { continuation in
            let alert = UIAlertController(
                title: L10n.App.sendKeyTitle,
                message: L10n.App.sendKeyBody(key), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel) { _ in continuation.resume(returning: false) })
            alert.addAction(UIAlertAction(title: L10n.Common.send, style: .default) { _ in continuation.resume(returning: true) })
            topPresenter().present(alert, animated: true)
        }
    }

    /// The connected sheet, once per install (NR-63 decides); "Turn on" starts the notification setup.
    private func presentConnectedSheet() {
        guard let onboarding = m4.onboarding else { return }
        guard let primary = onboarding.sheet else {
            onboarding.pairingClosed()
            return
        }
        let sheet = ConnectedSheetViewController(
            theme: theme, primary: primary, liveActivities: m4.liveActivity != nil,
            // F3 (A9①): the sheet dismisses itself and answers once it is gone; dismissing here as well raced it.
            onClose: { turnOn in
                onboarding.sheetClosed(turnOn: turnOn)
                onboarding.pairingClosed()
            })
        topPresenter().present(sheet, animated: true)
    }

    // MARK: - OpenSSH config import

    /// + ▸ Import SSH Config (NR-63 sheet): saves the plan's new and changed computers, then says what it did.
    func importSshConfig() {
        guard let services else { return }
        let book = ComputerBook(defaults: services.defaults, keychain: services.keychain, receipt: services.receipt)
        let existing = servers
        let sheet = SheetHandle()
        let page = OpenSshImportViewController(
            theme: theme, existing: existing,
            onImport: { [weak self] plan in
                Task { @MainActor [weak self] in
                    let before = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    var failed = false
                    for profile in plan.profiles where before[profile.id] != profile {
                        do { try await book.save(profile, password: nil, jumpPasswords: [:]) } catch { failed = true }
                    }
                    sheet.dismiss()
                    guard let self else { return }
                    await self.reloadAfterSave(services)
                    let alert = UIAlertController(
                        title: failed ? L10n.App.someNotSaved : plan.message, message: nil, preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: L10n.Common.ok, style: .default))
                    self.topPresenter().present(alert, animated: true)
                }
            },
            onCancel: { sheet.dismiss() })
        sheet.present(AppSheet(root: page) {}, over: topPresenter())
    }

    // MARK: - Onboarding

    /// Home's onboarding section (D5). Without a computer it is the Welcome Hero over the whole Home; with one it
    /// moves into the slot above Home's list, where it shows the Next Step pill (F3, A7②: it
    /// used to be thrown away with the first computer, so the pill never appeared).
    func updateOnboarding() {
        guard let services, let model = m4.onboarding else { return }
        if model.computers != servers.count { model.computersChanged(servers.count) }
        let ids = servers.map(\.id)
        let stepped = model.progress(
            connected: tree.machines.contains(where: \.connected), hasSession: !pages.isEmpty,
            notificationsReady: m4.pushStatus?.views(ids).values.contains(where: \.hasSnapshot) ?? false)
        let start = m4.start ?? makeOnboardingStart(model, services: services)
        let asAccessory = !servers.isEmpty
        if m4.start == nil || start.isListAccessory != asAccessory || start.view.superview == nil {
            m4.start = start
            placeOnboardingStart(start, asAccessory: asAccessory)
            start.reload()
        } else if stepped {
            start.reload()
        }
    }

    /// Drops the start section so the next `updateOnboarding()` builds it again (a new App appearance).
    func resetOnboardingStart() {
        guard let start = m4.start else { return }
        home.setTopAccessory(nil, height: nil)
        start.willMove(toParent: nil)
        start.view.removeFromSuperview()
        start.removeFromParent()
        m4.start = nil
        updateOnboarding()
    }

    private func makeOnboardingStart(_ model: OnboardingStartModel, services: AppServices) -> OnboardingStartViewController {
        let start = OnboardingStartViewController(theme: theme, model: model, callbacks: .init(
            onAddComputer: { [weak self] in self?.startPairing() },
            onOpenDocs: { url in UIApplication.shared.open(url) },
            onStep: { [weak self] step in self?.onboardingStep(step) },
            onConnectSSH: { [weak self] in self?.editComputer(nil) },
            onScanCode: { [weak self] in self?.startPairing(startAt: .scan) },
            onPasteLink: { [weak self] in self?.startPairing(startAt: .paste) }))
        // D5: the pill counts four steps (computer, connect, session, notifications). The Live Activity step is
        // left out here: nothing tells Home that an activity was followed, so the pill would never finish.
        start.liveActivitiesSupported = false
        start.onContentChanged = { [weak self] in self?.home.view.setNeedsLayout() }
        return start
    }

    /// The pill's one action (the next Getting started step).
    private func onboardingStep(_ step: String) {
        switch step {
        case "server": startPairing()
        case "connect":
            if let id = servers.first?.id { connectComputer(id) }
        case "session": newSessionFromKeyboard()
        case "notifications": showSettings(notificationsFor: nil)
        default: break
        }
    }

    private func placeOnboardingStart(_ start: OnboardingStartViewController, asAccessory: Bool) {
        if start.parent !== home {
            home.addChild(start)
            start.didMove(toParent: home)
        }
        start.view.removeFromSuperview()
        start.isListAccessory = asAccessory
        if asAccessory {
            home.setTopAccessory(start.view) { [weak start] width in start?.fittingHeight(width: width) ?? 0 }
            return
        }
        home.setTopAccessory(nil, height: nil)
        start.view.translatesAutoresizingMaskIntoConstraints = false
        home.view.addSubview(start.view)
        NSLayoutConstraint.activate([
            start.view.topAnchor.constraint(equalTo: home.view.safeAreaLayoutGuide.topAnchor),
            start.view.leadingAnchor.constraint(equalTo: home.view.leadingAnchor),
            start.view.trailingAnchor.constraint(equalTo: home.view.trailingAnchor),
            start.view.bottomAnchor.constraint(equalTo: home.view.bottomAnchor),
        ])
    }

    // MARK: - Settings pages

    func installM4Settings(on root: SettingsRootViewController) {
        root.onNotifications = { [weak self] navigation in self?.pushNotifications(on: navigation, hostId: nil) }
        root.onSecurity = { [weak self] navigation in self?.pushSecurity(on: navigation) }
        root.onDeviceKeys = { [weak self] navigation in self?.pushDeviceKeys(on: navigation) }
    }

    func showSettings(notificationsFor hostId: String?) {
        showSettings()
        guard let navigation = topPresenter() as? UINavigationController else { return }
        pushNotifications(on: navigation, hostId: hostId)
    }

    private func pushNotifications(on navigation: UINavigationController, hostId: String?) {
        guard let services else { return }
        guard let push = AppPush.shared else {
            let alert = UIAlertController(
                title: L10n.App.notificationsOff,
                message: L10n.App.noNotificationLane, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: L10n.Common.ok, style: .default))
            navigation.present(alert, animated: true)
            return
        }
        let actions = NotificationSettingsWiring.actions(
            push: push, hooks: services.deviceKeySeam,
            onOpenSystemSettings: {
                Task { @MainActor in
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        await UIApplication.shared.open(url)
                    }
                }
            },
            onPopHome: {},
            copyPairingCode: { code in Task { @MainActor in UIPasteboard.general.string = code } },
            onOtherPairings: { [weak self, weak navigation] hostId in
                Task { @MainActor in
                    guard let self, let navigation, let server = self.servers.first(where: { $0.id == hostId }) else { return }
                    self.pushPairedDevices(for: server, on: navigation)
                }
            },
            onBuy: {})
        let current = servers
        let setupTask = m4.setupTask
        let previewModel = notificationPreviewSettings
        Task { [weak self] in
            guard let self else { return }
            let model = await NotificationSettingsWiring.model(
                servers: current, push: push, hasPro: false, actions: actions, setupTask: setupTask)
            let page = NotificationsViewController(
                theme: theme, model: model, initialHostId: hostId, previewModel: previewModel)
            navigation.pushViewController(page, animated: true)
        }
    }

    private func pushSecurity(on navigation: UINavigationController) {
        guard let services else { return }
        let authenticator = SystemDeviceAuthenticator()
        let model = SecuritySettingsModel(
            store: BiometricGateSettingsStore(
                base: DefaultsBiometricSettings(store: services.defaults), gate: services.biometrics),
            confirm: {
                if case .unlocked = await authenticator.authenticate(reason: L10n.App.changeFaceId) { return true }
                return false
            })
        let page = SecurityViewController(theme: theme, model: model)
        page.onKnownHosts = { [weak self, weak navigation] in self?.showKnownHosts(on: navigation) }
        let paired = UIBarButtonItem(title: L10n.App.pairedDevices, primaryAction: UIAction { [weak self, weak navigation] _ in
            guard let self, let navigation else { return }
            self.choosePairedComputer(on: navigation)
        })
        paired.accessibilityIdentifier = AppIdentifiers.pairedDevices
        page.navigationItem.rightBarButtonItem = paired
        navigation.pushViewController(page, animated: true)
    }

    /// Paired Devices is per computer: one saved computer opens directly, several ask which.
    private func choosePairedComputer(on navigation: UINavigationController) {
        let current = servers
        if current.count == 1, let only = current.first {
            pushPairedDevices(for: only, on: navigation)
            return
        }
        let sheet = UIAlertController(title: L10n.App.pairedDevices, message: current.isEmpty
            ? L10n.App.addComputerFirst : L10n.App.chooseComputer, preferredStyle: .actionSheet)
        for server in current {
            sheet.addAction(UIAlertAction(title: server.name, style: .default) { [weak self, weak navigation] _ in
                guard let navigation else { return }
                self?.pushPairedDevices(for: server, on: navigation)
            })
        }
        sheet.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel))
        sheet.popoverPresentationController?.barButtonItem = navigation.topViewController?.navigationItem.rightBarButtonItem
        navigation.present(sheet, animated: true)
    }

    private func pushPairedDevices(for server: ServerProfile, on navigation: UINavigationController) {
        guard let services else { return }
        Task { [weak self, weak navigation] in
            let page = await PairedDevicesWiring.page(
                hostId: server.id, hostName: server.name, board: services.pairings,
                read: services.deviceKeyWiring.readPairings, retire: services.deviceKeyWiring.retirePairings)
            guard let self, let navigation else { return }
            let devices = PairedDevicesViewController(theme: theme, model: page.model) { [weak navigation] in
                navigation?.popViewController(animated: true)
            }
            navigation.pushViewController(devices, animated: true)
            if let note = page.note {
                let alert = UIAlertController(title: L10n.App.pairedDevices, message: note, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: L10n.Common.ok, style: .default))
                devices.present(alert, animated: true)
            }
        }
    }

    /// The per-computer device-key page (NR-56c) over the real setup (NR-99b), from Home ▸ Add ▸ Device Key Login.
    func deviceKeyLoginMenu() -> UIMenu {
        UIMenu(title: L10n.App.deviceKeyLogin, image: UIImage(systemName: "key"), children: servers.map { server in
            UIAction(title: server.name) { [weak self] _ in self?.showHostKeySetup(server.id) }
        })
    }

    func hookHostMenu() -> UIMenu {
        UIMenu(title: L10n.App.hookSetup, image: UIImage(systemName: "wrench.and.screwdriver"), children: servers.map { server in
            UIAction(title: server.name) { [weak self] _ in self?.showHookHost(server.id) }
        })
    }

    func connectionDetailsMenu() -> UIMenu {
        UIMenu(title: L10n.App.connectionDetails, image: UIImage(systemName: "network"), children: servers.map { server in
            UIAction(title: server.name) { [weak self] _ in self?.showConnectionDetails(serverID: server.id) }
        })
    }

    /// Presents or pushes the per-computer Hook page (`HookHostViewController`) for checking, installing, or updating Hook.
    func showHookHost(_ serverID: String, on navigation: UINavigationController? = nil) {
        guard let services, let server = servers.first(where: { $0.id == serverID }) else { return }
        let model = HookHostWiring.makeModel(
            hostId: server.id, operations: services.deviceKeyWiring.statusHooks
        )
        let summary = HookHostWiring.makeSecuritySummary(
            server: server, supported: DeviceKeyAvailability.system.supported
        )
        let sheet = SheetHandle()
        let page = HookHostViewController(
            theme: theme,
            model: model,
            summary: summary,
            hostName: server.name,
            onNotifications: { [weak self] in
                if navigation != nil {
                    self?.topPresenter().dismiss(animated: true) {
                        self?.showSettings(notificationsFor: server.id)
                    }
                } else {
                    sheet.dismiss { self?.showSettings(notificationsFor: server.id) }
                }
            },
            onSecureLogin: { [weak self] in
                if navigation != nil {
                    self?.topPresenter().dismiss(animated: true) {
                        self?.showHostKeySetup(server.id)
                    }
                } else {
                    sheet.dismiss { self?.showHostKeySetup(server.id) }
                }
            }
        )
        if let navigation {
            navigation.pushViewController(page, animated: true)
        } else {
            page.navigationItem.leftBarButtonItem = UIBarButtonItem(
                systemItem: .close, primaryAction: UIAction { _ in sheet.dismiss() }
            )
            sheet.present(AppSheet(root: page) {}, over: topPresenter())
        }
        Task { @MainActor [weak page] in
            await model.retry()
            page?.tableView.reloadData()
        }
    }

    func showHostKeySetup(_ serverID: String) {
        guard let services else { return }
        Task { [weak self] in
            let book = ComputerBook(defaults: services.defaults, keychain: services.keychain, receipt: services.receipt)
            var keys = await book.keys()
            let availability = DeviceKeyAvailability.system
            // #723: the page's "Ask for Face ID" switch starts from the Security setting (off by default).
            let requiresFaceID = await services.biometrics.currentSettings().enabled
            guard let self else { return }
            let prompts = self.prompts
            let navigation = UINavigationController()
            let sheet = SheetHandle()
            let controller = HostKeySetupViewController(
                theme: theme,
                snapshot: { [weak self] in
                    let server = self?.servers.first { $0.id == serverID }
                        ?? ServerProfile(id: serverID, name: L10n.Home.computer, host: "", port: 22, username: "")
                    return HostKeySetupWiring.snapshot(server, keys: keys, availability: availability,
                                                       requiresFaceID: requiresFaceID)
                },
                enrollRequiringFaceID: { [weak self] faceID in
                    let coordinator = self
                    try await HostKeySetupWiring.enroll(
                        setup: services.deviceKeyWiring.setup, serverID: serverID, requiresFaceID: faceID,
                        password: { server in
                            await prompts.ask(.password, for: Hop(
                                scope: .target, host: server.host, port: server.port, username: server.username,
                                credential: .password(credentialID: server.id)))?.value
                        },
                        consent: { [weak coordinator] _, preview in await coordinator?.askKeyConsent(preview, on: sheet.sheet) ?? .cancel })
                    keys = await book.keys()
                    self?.refresh()
                },
                onConnectionSettings: { [weak self] in
                    sheet.dismiss { self?.editComputer(serverID) }
                })
            controller.navigationItem.leftBarButtonItem = UIBarButtonItem(
                systemItem: .close, primaryAction: UIAction { _ in sheet.dismiss() })
            navigation.viewControllers = [controller]
            sheet.present(navigation, over: topPresenter())
        }
    }

    /// The exact public-key change, and what happens to a saved password once the key works.
    private func askKeyConsent(_ preview: DeviceKeyInstallPreview, on presenter: UIViewController?) async
        -> DeviceKeyInstallConsent {
        await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: L10n.App.addPhoneKey,
                                          message: HostKeySetupWiring.consentMessage(preview), preferredStyle: .alert)
            if preview.savedPasswordChoiceRequired {
                alert.addAction(UIAlertAction(title: L10n.App.addKeyKeepPassword, style: .default) { _ in
                    continuation.resume(returning: .install(ShinAuth.SavedPasswordChoice.keepProtected))
                })
                alert.addAction(UIAlertAction(title: L10n.App.addKeyRemovePassword, style: .destructive) { _ in
                    continuation.resume(returning: .install(ShinAuth.SavedPasswordChoice.remove))
                })
            } else {
                alert.addAction(UIAlertAction(title: L10n.App.addKey, style: .default) { _ in
                    continuation.resume(returning: .install(nil))
                })
            }
            alert.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel) { _ in
                continuation.resume(returning: .cancel)
            })
            (presenter ?? topPresenter()).present(alert, animated: true)
        }
    }

    private func pushDeviceKeys(on navigation: UINavigationController) {
        Task { [weak self] in
            guard let self, let list = await makeDeviceKeyList(on: navigation) else { return }
            navigation.pushViewController(list, animated: true)
        }
    }

    /// After an import from the list, the list is rebuilt in place so the new key shows at once.
    private func reloadDeviceKeyList(on navigation: UINavigationController) {
        Task { [weak self] in
            guard let self, let list = await makeDeviceKeyList(on: navigation),
                  let index = navigation.viewControllers.lastIndex(where: {
                      $0.view.accessibilityIdentifier == AppIdentifiers.deviceKeys
                  }) else { return }
            var stack = navigation.viewControllers
            stack[index] = list
            navigation.setViewControllers(stack, animated: false)
        }
    }

    private func makeDeviceKeyList(on navigation: UINavigationController) async -> UIViewController? {
        guard let services else { return nil }
        let book = ComputerBook(defaults: services.defaults, keychain: services.keychain, receipt: services.receipt)
        let keys = await book.keys()
        let current = await services.catalog.servers() ?? []
        var lines: [String: String] = [:]
        for key in keys {
            guard let id = DeviceKeyID(key.id) else { continue }
            if case let .success(line) = await services.deviceKeys.publicKey(id) { lines[key.id] = line }
        }
        var alwaysAsk: Set<String> = []
        for key in keys where await services.biometrics.alwaysAsks(key.id) { alwaysAsk.insert(key.id) }
        let details = DeviceKeyRows.details(keys: keys, servers: current, publicKeys: lines, alwaysAsk: alwaysAsk)
        let gate = FaceIDDeviceKeyGate(biometrics: services.biometrics)
        gate.onFailed = { [weak self, weak navigation] in
            self?.showSeamRefusal(.failed(L10n.App.faceIdNotSaved), on: navigation)
        }
        let importAndReload: () -> Void = { [weak self, weak navigation] in
            self?.importKey(onSaved: {
                guard let navigation else { return }
                self?.reloadDeviceKeyList(on: navigation)
            })
        }
        let list = DeviceKeyListViewController(
            theme: theme, keys: details,
            onSelect: { [weak self, weak navigation] detail in
                guard let self else { return }
                let page = DeviceKeyDetailViewController(
                    theme: theme, detail: detail, gate: gate, onImportAgain: importAndReload)
                navigation?.pushViewController(page, animated: true)
            },
            onAdd: importAndReload,
            onDelete: { [weak self, weak navigation] detail in
                self?.deleteKey(detail, servers: current, book: book, services: services, on: navigation)
            })
        list.view.accessibilityIdentifier = AppIdentifiers.deviceKeys
        return list
    }

    private func deleteKey(
        _ detail: DeviceKeyDetail, servers: [ServerProfile], book: ComputerBook, services: AppServices,
        on navigation: UINavigationController?
    ) {
        switch DeviceKeyRows.deleteRoute(detail, servers: servers) {
        case let .importedKey(id):
            Task { [weak self] in
                try? await book.deleteKey(id)
                self?.refresh()
            }
        case let .deviceKey(request):
            Task { [weak self] in
                do {
                    try await services.deviceKeySeam.revoke(request)
                } catch let error as DeviceKeySeamError {
                    self?.showSeamRefusal(error, on: navigation)
                } catch {
                    self?.showSeamRefusal(.failed(L10n.App.deviceKeyNotRemoved), on: navigation)
                }
            }
        }
    }

    func showSeamRefusal(_ error: DeviceKeySeamError, on presenter: UIViewController?) {
        let alert = UIAlertController(title: L10n.App.deviceKeyNotChanged, message: error.message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Common.ok, style: .default))
        (presenter ?? topPresenter()).present(alert, animated: true)
    }

    /// Delete a computer (NR-70): end its Live Activity and revoke its device key through the NR-99b seam first.
    func deleteComputerModel(_ services: AppServices) -> DeleteComputerModel {
        DeleteComputerWiring.model(
            servers: { [weak self] in self?.servers ?? [] }, revoker: services.deviceKeySeam,
            liveActivity: { [weak self] in
                guard let status = self?.m4.liveActivity?.status(), let id = status.activityId, let host = status.hostId
                else { return nil }
                return LiveActivityReference(activityId: id, hostId: host)
            },
            endLiveActivity: { [weak self] id in
                guard let bridge = self?.m4.liveActivity else { return }
                Task { await bridge.stop(activityId: id) }
            },
            onRevokeFailure: { [weak self] error in self?.showSeamRefusal(error, on: nil) })
    }
}
