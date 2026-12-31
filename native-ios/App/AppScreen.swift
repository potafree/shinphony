import AppCore
import AppShell
import AppWiring
import Foundation
import ScreenUI
import Sessions
import ShinPairing
import ShinStore
import SettingsUI
import ShinConnect
import ShinConnectSSH
import ShinDesign
import ShinKit
import ShinL10n
import ShinModels
import ShinVoice
import TerminalScreen
import UIKit

/// Coordinator state for NR-87/88/89 Remote screen (three platforms, U24 restored).
@MainActor
final class AppScreenState {
    var lifecycleManager: ScreenSessionLifecycleManager?
    var lifecycleWatch: Task<Void, Never>?
    weak var activeScreenVC: ScreenViewController?
    weak var activeScreenNavigation: UINavigationController?
    var dismissDelegate: ScreenPresentationDismissDelegate?
    var voiceController: VoiceInputController?
    var voiceCapsule: VoiceCapsuleView?
    /// The window's fold (hinge) rectangles in window coordinates, kept from the scene's geometry updates. The
    /// Remote screen is presented full screen, so these are also its view-local folds (Duo hinge clearance).
    var windowFolds: [CGRect] = []
}

extension AppIdentifiers {
    static let remoteScreen = "screen.view"
}

/// PW-D2 (#979): the `.screen` transport leases a Remote Screen session (and its setup sheet) holds. The pool closes the
/// screen transport as soon as the last one is released (no idle time), so closing the screen ends its socket.
final class ScreenLeaseBook: @unchecked Sendable {
    static let shared = ScreenLeaseBook()
    private let lock = NSLock()
    private var held: [ServiceLease] = []

    func keep(_ lease: ServiceLease) {
        lock.withLock { held.append(lease) }
    }

    func releaseAll() async {
        let leases = lock.withLock { () -> [ServiceLease] in
            defer { held = [] }
            return held
        }
        for lease in leases { await lease.release() }
    }
}

@MainActor
final class ScreenPresentationDismissDelegate: NSObject, UIAdaptivePresentationControllerDelegate {
    private let onDismiss: () -> Void

    init(onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        onDismiss()
    }
}

extension AppCoordinator {
    func startScreen(_ services: AppServices, lifecycle: ShellLifecyclePhaseSource) {
        let manager = ScreenSessionLifecycleManager(
            entitlementAllowed: { true },
            dial: { [weak self] server, ticket, maxWidth, maxHeight in
                let currentServices = await self?.services
                guard let self, let currentServices else {
                    throw ScreenHostHandoffError(L10n.App.notReady)
                }
                return try await self.dialRemoteScreen(
                    server: server,
                    services: currentServices,
                    ticket: ticket,
                    maxWidth: maxWidth,
                    maxHeight: maxHeight
                )
            },
            controlSettings: services.screenControls
        )
        screen.lifecycleManager = manager
        screen.lifecycleWatch?.cancel()
        screen.lifecycleWatch = Task { [weak self] in
            for await phase in lifecycle.phases() {
                guard let self, !Task.isCancelled else { return }
                let visible = self.screen.activeScreenVC?.viewIfLoaded?.window != nil
                self.screen.lifecycleManager?.applyLifecyclePhase(phase, isVisible: visible)
                self.screen.activeScreenVC?.applyLifecyclePhase(phase)
            }
        }
    }

    func applyScreenAppearance(_ next: ShinTheme) {
        screen.activeScreenVC?.apply(theme: next)
    }

    /// Home top menu: one `Remote screen` submenu listing the saved computers (none when there are none).
    func remoteScreenMenu() -> UIMenu? {
        guard !servers.isEmpty else { return nil }
        return UIMenu(
            title: L10n.App.remoteScreen,
            image: UIImage(systemName: "display"),
            children: servers.map { server in
                UIAction(title: server.name) { [weak self] _ in
                    self?.openRemoteScreen(serverID: server.id, from: .homeMenu)
                }
            }
        )
    }

    /// Opens a live Remote screen session; restores the computer's U24 controls before it dials.
    func openRemoteScreen(serverID: String, from entry: RemoteScreenEntryPoint) {
        guard let services,
              let server = servers.first(where: { $0.id == serverID }) else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let blocked = await services.lanGate.connect(host: server.host) {}
            if let blocked {
                self.showLocalNetworkDenied(blocked) { [weak self] in
                    self?.openRemoteScreen(serverID: serverID, from: entry)
                }
                return
            }
            guard let manager = self.screen.lifecycleManager else { return }
            let platform = await M5RootHistory.serverPlatform(serverID: server.id, defaults: services.defaults)
            let scale = max(1.0, self.shell.traitCollection.displayScale)
            let bounds = self.shell.view.bounds.size
            let maxSide = max(720, Int(max(bounds.width, bounds.height) * scale))
            guard let controller = await manager.openRestoringControls(
                server: server,
                hostPlatform: platform,
                maxScreenSidePixels: maxSide
            ) else { return }
            let restored = manager.activeControlSettings

            let screenVC = ScreenViewController(
                controller: controller,
                theme: self.theme,
                clipboard: SystemScreenClipboard(),
                initialInputMode: restored.inputMode
            )
            screenVC.powerStateSource = services.powerState
            screenVC.folds = self.screen.windowFolds
            screenVC.setupHostPlatform = ScreenHostPlatform(uname: platform)
            let hostPlatform = ScreenHostPlatform(uname: platform)
            screenVC.makeOnboarding = { [weak screenVC, weak controller] requirement, onReady in
                self.makeScreenOnboarding(
                    server: server, platform: hostPlatform, requirement: requirement, onReady: onReady,
                    platformProvider: { screenVC?.setupHostPlatform ?? controller?.platform ?? .unknown }
                )
            }
            screenVC.title = L10n.App.screenTitle(server.name)
            screenVC.view.accessibilityIdentifier = AppIdentifiers.remoteScreen
            screenVC.navigationItem.largeTitleDisplayMode = .never
            screenVC.navigationItem.leftBarButtonItem = UIBarButtonItem(
                systemItem: .close,
                primaryAction: UIAction { [weak self] _ in
                    self?.closeActiveRemoteScreen(dismiss: true)
                }
            )
            screenVC.onControlsChanged = { [weak manager] mode, quality in
                guard let manager else { return }
                var next = manager.activeControlSettings
                next.inputMode = mode
                next.qualityChoice = quality
                Task { @MainActor in await manager.updateActiveControlSettings(next) }
            }
            screenVC.onUDPAccelerationChanged = { [weak manager] on in
                guard let manager else { return }
                var next = manager.activeControlSettings
                next.udpAcceleration = on
                Task { @MainActor in await manager.updateActiveControlSettings(next) }
            }
            screenVC.controlsController.onClipboardSent = { _ in
                ShinHaptics.selection()
            }
            screenVC.controlsController.onRemoteClipboardReceived = { _ in
                ShinHaptics.selection()
            }
            screenVC.controlsController.onVoiceRequested = { [weak self, weak screenVC] deliver in
                self?.handleScreenVoiceRequest(server: server, screenVC: screenVC, deliver: deliver)
            }
            screenVC.controlsController.onDisconnectRequested = { [weak self] in
                self?.closeActiveRemoteScreen(dismiss: true)
            }
            screenVC.onShowHostStatus = { [weak self, weak screenVC] in
                self?.presentScreenHostStatus(for: server, from: screenVC)
            }

            let navigation = UINavigationController(rootViewController: screenVC)
            navigation.modalPresentationStyle = .fullScreen
            let delegate = ScreenPresentationDismissDelegate { [weak self] in
                self?.closeActiveRemoteScreen(dismiss: false)
            }
            navigation.presentationController?.delegate = delegate

            self.screen.activeScreenVC = screenVC
            self.screen.activeScreenNavigation = navigation
            self.screen.dismissDelegate = delegate
            self.topPresenter().present(navigation, animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }

    /// The Hook status / setup sheet. Free to open without Pro (D7), so people and App Review can check the
    /// Hook App and its permissions before a trial.
    func presentScreenHostStatus(for server: ServerProfile, from screenVC: ScreenViewController? = nil) {
        guard let services else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let uname = await M5RootHistory.serverPlatform(serverID: server.id, defaults: services.defaults)
            let platform = ScreenHostPlatform(uname: uname)
            let refresh: () async throws -> HookAppStatus = {
                try await self.loadScreenHostStatus(server: server, services: services)
            }
            let installOrUpdate: (Bool) async throws -> HookAppInstallOutcome = { isUpdate in
                try await self.installOrUpdateScreenHost(server: server, isUpdate: isUpdate, services: services)
            }
            let updateHookFirst: () -> Void = { [weak self] in
                self?.topPresenter().dismiss(animated: true) {
                    self?.showHookHost(server.id)
                }
            }

            let statusVC: ScreenHostStatusViewController
            if let screenVC {
                statusVC = screenVC.presentHostStatusSheet(
                    status: HookAppStatus(state: .unknown),
                    platform: platform,
                    onRefreshStatus: refresh,
                    onInstallOrUpdate: installOrUpdate,
                    onUpdateHookFirst: updateHookFirst
                )
            } else {
                let sheet = SheetHandle()
                let vc = ScreenHostStatusViewController(
                    hostName: server.name,
                    platform: platform,
                    status: HookAppStatus(state: .unknown),
                    theme: self.theme
                )
                vc.onRefreshStatus = refresh
                vc.onInstallOrUpdate = installOrUpdate
                vc.onUpdateHookFirst = { sheet.dismiss { self.showHookHost(server.id) } }
                vc.onDone = { sheet.dismiss() }
                sheet.present(AppSheet(root: vc) {}, over: self.topPresenter())
                statusVC = vc
            }
            @MainActor func syncPlatform(_ statusVC: ScreenHostStatusViewController?) async {
                let uname = await ServerPlatformStore.read(serverID: server.id, defaults: services.defaults)
                statusVC?.updatePlatform(ScreenHostPlatform(uname: uname))
            }

            statusVC.onRefreshStatus = { [weak statusVC] in
                do {
                    let status = try await refresh()
                    await syncPlatform(statusVC)
                    return status
                } catch {
                    await syncPlatform(statusVC)
                    throw error
                }
            }
            statusVC.onInstallOrUpdate = { [weak statusVC] isUpdate in
                do {
                    let result = try await installOrUpdate(isUpdate)
                    await syncPlatform(statusVC)
                    return result
                } catch {
                    await syncPlatform(statusVC)
                    throw error
                }
            }
            statusVC.onSetupAction = { [weak statusVC] action in
                do {
                    let result = try await self.runScreenSetupAction(server: server, action: action, services: services)
                    await syncPlatform(statusVC)
                    return result
                } catch {
                    await syncPlatform(statusVC)
                    throw error
                }
            }
            await statusVC.performCheckAgain()
        }
    }

    /// One-tap setup for a host gap: Hook helper install (`HookInstaller(helperOnly: true)` through the Hook
    /// operations), then `app ensure --enable`, the permission prompt and the 1 Hz watch (`ScreenOnboardingCoordinator`).
    func makeScreenOnboarding(
        server: ServerProfile,
        platform: ScreenHostPlatform,
        requirement: ScreenSetupRequirement,
        onReady: @escaping @MainActor () -> Void,
        platformProvider: (@MainActor () -> ScreenHostPlatform)? = nil
    ) -> ScreenOnboardingCoordinator {
        let services = self.services
        return ScreenOnboardingCoordinator(
            hostName: server.name,
            platform: platform,
            requirement: requirement,
            clock: SystemOnboardingClock(),
            remote: { [weak self] in
                guard let self, let services else { throw ScreenHostHandoffError(L10n.App.notReady) }
                let ensured = try await self.ensuredScreenRemote(server: server, services: services)
                ScreenLeaseBook.shared.keep(ensured.lease)
                return ensured.remote
            },
            installHook: {
                guard let services else { throw ScreenHostHandoffError(L10n.App.notReady) }
                _ = try await services.deviceKeyWiring.statusHooks.installHookStatus(hostId: server.id, progress: { _ in })
            },
            onReady: onReady, platformProvider: platformProvider
        )
    }

    func closeActiveRemoteScreen(dismiss: Bool) {
        cancelScreenVoiceIfNeeded()
        screen.lifecycleManager?.closeActive()
        Task { await ScreenLeaseBook.shared.releaseAll() }
        let navigation = screen.activeScreenNavigation
        screen.activeScreenVC = nil
        screen.activeScreenNavigation = nil
        screen.dismissDelegate = nil
        if dismiss, let navigation, navigation.presentingViewController != nil {
            navigation.dismiss(animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }

    // MARK: - Voice to Screen

    private func handleScreenVoiceRequest(
        server: ServerProfile,
        screenVC: ScreenViewController?,
        deliver: @escaping @MainActor (String) -> Void
    ) {
        guard let services, let screenVC else { return }
        let controller: VoiceInputController
        if let existing = screen.voiceController {
            controller = existing
        } else {
            let created = services.m5.voiceInputController()
            screen.voiceController = created
            controller = created
        }

        if controller.busy {
            Task { @MainActor [weak self, weak screenVC] in
                await self?.finishScreenVoice(
                    controller: controller, server: server, screenVC: screenVC, deliver: deliver
                )
            }
            return
        }

        let capsule = VoiceCapsuleView(theme: theme, controller: controller)
        capsule.translatesAutoresizingMaskIntoConstraints = false
        capsule.onCancel = { [weak self] in
            self?.cancelScreenVoiceIfNeeded()
        }
        capsule.onDone = { [weak self, weak screenVC] in
            Task { @MainActor in
                await self?.finishScreenVoice(
                    controller: controller, server: server, screenVC: screenVC, deliver: deliver
                )
            }
        }
        controller.onChange = { [weak capsule] in
            capsule?.refresh()
        }

        screen.voiceCapsule?.removeFromSuperview()
        screenVC.view.addSubview(capsule)
        NSLayoutConstraint.activate([
            capsule.centerXAnchor.constraint(equalTo: screenVC.view.safeAreaLayoutGuide.centerXAnchor),
            capsule.topAnchor.constraint(equalTo: screenVC.view.safeAreaLayoutGuide.topAnchor, constant: 60),
            capsule.leadingAnchor.constraint(greaterThanOrEqualTo: screenVC.view.safeAreaLayoutGuide.leadingAnchor, constant: CGFloat(ShinSpacing.md)),
            capsule.trailingAnchor.constraint(lessThanOrEqualTo: screenVC.view.safeAreaLayoutGuide.trailingAnchor, constant: -CGFloat(ShinSpacing.md)),
        ])
        screen.voiceCapsule = capsule

        Task { @MainActor [weak self, weak screenVC] in
            do {
                try await controller.begin(hold: false)
                capsule.refresh()
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            } catch {
                self?.removeScreenVoiceCapsule()
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self?.showM5Notice(message, over: screenVC)
            }
        }
    }

    private func finishScreenVoice(
        controller: VoiceInputController,
        server: ServerProfile,
        screenVC: ScreenViewController?,
        deliver: @escaping @MainActor (String) -> Void
    ) async {
        do {
            let result = try await controller.finish()
            removeScreenVoiceCapsule()
            guard let result, let screenVC else { return }
            if result.settings.skipPreview && result.note.isEmpty {
                deliver(result.text)
                return
            }
            let sheet = VoicePreviewSheetViewController(
                theme: theme,
                result: result,
                service: VoiceCloudClient(),
                target: L10n.App.screenTitle(server.name),
                onInsert: { [weak screenVC] text, action in
                    guard let screenVC else {
                        return L10n.App.screenClosed
                    }
                    deliver(text)
                    if action == .insertAndEnter {
                        screenVC.controller.sendKey(keysym: 0xFF0D, down: true)
                        screenVC.controller.sendKey(keysym: 0xFF0D, down: false)
                    }
                    return nil
                }
            )
            screenVC.present(sheet.makePresentation(), animated: !UIAccessibility.isReduceMotionEnabled)
        } catch {
            removeScreenVoiceCapsule()
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            showM5Notice(message, over: screenVC)
        }
    }

    private func cancelScreenVoiceIfNeeded() {
        let controller = screen.voiceController
        screen.voiceController = nil
        removeScreenVoiceCapsule()
        if let controller {
            Task { @MainActor in
                await controller.cancel()
            }
        }
    }

    private func removeScreenVoiceCapsule() {
        screen.voiceController?.onChange = nil
        screen.voiceCapsule?.removeFromSuperview()
        screen.voiceCapsule = nil
    }

    // MARK: - Remote Screen SSH Dial & Hook Status

    private func ensuredScreenRemote(
        server: ServerProfile,
        services: AppServices
    ) async throws -> (remote: ChainScreenHostRemoteTransport, platform: ScreenHostPlatform, lease: ServiceLease) {
        let (remote, platform, _, lease) = try await ensuredScreen(server: server, services: services)
        return (remote, platform, lease)
    }

    /// One setup or status command on the screen transport; its lease ends with the command.
    private func withScreenRemote<T: Sendable>(
        server: ServerProfile, services: AppServices,
        _ body: (ChainScreenHostRemoteTransport, ScreenHostPlatform) async throws -> T
    ) async throws -> T {
        let (remote, platform, lease) = try await ensuredScreenRemote(server: server, services: services)
        do {
            let value = try await body(remote, platform)
            await lease.release()
            return value
        } catch {
            await lease.release()
            throw error
        }
    }

    private func ensuredScreen(
        server: ServerProfile,
        services: AppServices
    ) async throws -> (
        remote: ChainScreenHostRemoteTransport, platform: ScreenHostPlatform, connection: any ChainConnection,
        lease: ServiceLease
    ) {
        let plan: ConnectionPlan
        do {
            plan = try ConnectionPlan(profile: server)
        } catch {
            throw ScreenHostHandoffError(L10n.App.screenNoRoute(server.name))
        }
        let pins = await services.catalog.hostPins(serverID: server.id)
        // PW-D2: Remote Screen's own `.screen` transport, under a lease the session (or setup command) holds.
        let target = EnsureTarget(role: .screen(serverID: server.id), plan: plan, attach: nil, hostPins: pins)
        guard let lease = await services.ensurer.lease(target, intent: .interactive, entry: .tap).lease else {
            throw ScreenHostHandoffError(L10n.Screen.sshUnreachable(server.name))
        }
        let ensured = lease.ensured
        var uname = await ServerPlatformStore.read(serverID: server.id, defaults: services.defaults)
        let hookRow = await DefaultsHookRegistry(defaults: services.defaults, receipt: services.receipt).read(server.id)
        if uname == nil {
            if hookRow?.windows == true { uname = "Windows" }
            else { uname = await Self.probeScreenPlatform(on: ensured.connection) }
            await ServerPlatformStore.record(serverID: server.id, platform: uname, defaults: services.defaults, receipt: services.receipt)
        }
        let platform = ScreenHostPlatform(uname: uname)
        updateScreenPlatform(uname, serverID: server.id)
        let remote = ChainScreenHostRemoteTransport(connection: ensured.connection, isWindows: platform == .windows, registryBinary: hookRow?.binary)
        return (remote, platform, ensured.connection, lease)
    }

    private func updateScreenPlatform(_ uname: String?, serverID: String) {
        guard let uname, screen.lifecycleManager?.activeServerID == serverID else { return }
        screen.lifecycleManager?.activeController?.updateHostPlatform(uname)
        screen.activeScreenVC?.setupHostPlatform = ScreenHostPlatform(uname: uname)
    }

    private nonisolated static func probeScreenPlatform(on connection: any ChainConnection) async -> String? {
        await withTaskGroup(of: String?.self) { group in
            group.addTask {
                let result = await RemoteShellCapabilities.detectWithCertainty { command in
                    let output = try await ChainExec.run(command, on: connection, limit: 64 * 1024)
                    return RemotePlatformCommandResult(exitCode: Int(output.status ?? -1), stdout: output.output)
                }
                return ServerPlatformStore.normalize(result.capabilities.platform)
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(4))
                return nil
            }
            let result = await group.next() ?? nil
            group.cancelAll()
            return result
        }
    }

    private func screenStatusCommand(
        _ command: [String], server: ServerProfile, services: AppServices,
        remote: ChainScreenHostRemoteTransport, platform: ScreenHostPlatform, cachedUname: String?
    ) async throws -> (ChainScreenHostRemoteTransport, ScreenHostPlatform, String) {
        let stdout = try await remote.runHookCommand(command, stdin: nil)
        guard let cachedUname, stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              case .oldHook = HookScreenAnswer.parse(stdout: stdout),
              let detected = await Self.probeScreenPlatform(on: remote.connection), detected != cachedUname
        else { return (remote, platform, stdout) }
        try Task.checkCancellation()
        await ServerPlatformStore.record(serverID: server.id, platform: detected, defaults: services.defaults, receipt: services.receipt)
        updateScreenPlatform(detected, serverID: server.id)
        let corrected = ScreenHostPlatform(uname: detected)
        let transport = ChainScreenHostRemoteTransport(connection: remote.connection, isWindows: corrected == .windows, registryBinary: remote.registryBinary)
        return (transport, corrected, try await transport.runHookCommand(command, stdin: nil))
    }

    private func dialRemoteScreen(
        server: ServerProfile,
        services: AppServices,
        ticket: ScreenHostHandoffTicket?,
        maxWidth: Int,
        maxHeight: Int
    ) async throws -> ScreenDialEndpoint {
        let cachedUname = await ServerPlatformStore.read(serverID: server.id, defaults: services.defaults)
        let (initial, initialPlatform, connection, lease) = try await ensuredScreen(server: server, services: services)
        ScreenLeaseBook.shared.keep(lease)
        let (remote, platform, status) = try await screenStatusCommand(["screen", "status", "--json"],
            server: server, services: services, remote: initial, platform: initialPlatform, cachedUname: cachedUname)
        let handoff = ScreenHostHandoffController(platform: platform)
        let dialed = try await handoff.handoffAndDial(
            using: remote,
            ticket: ticket ?? .generate(),
            maxWidth: maxWidth,
            maxHeight: maxHeight,
            statusOutput: status
        )
        let endpoint = dialed.endpoint
        return ScreenDialEndpoint(
            transport: endpoint.transport,
            token: endpoint.token,
            helloSent: endpoint.helloSent,
            maxWidth: endpoint.maxWidth,
            maxHeight: endpoint.maxHeight,
            udpRoute: await Self.screenUDPRoute(server: server, connection: connection)
        )
    }

    /// The UDP pre-flight (#939, L1-7): ProxyJump never probes, loopback tunnels never probe, and the peer is the
    /// exact address the target SSH socket is connected to (`getpeername` through the pooled `ChainConnection`, never a
    /// fresh DNS answer; ProxyJump chains report none and are skipped before any lookup). The user's U24 switch is
    /// checked by the session itself.
    private static func screenUDPRoute(server: ServerProfile, connection: any ChainConnection) async -> ScreenUDPRoute {
        guard let plan = try? ConnectionPlan(profile: server) else { return ScreenUDPRoute(skip: .noPeerAddress) }
        let decision = await ScreenUDPPreFlight.decide(plan: plan, udpEnabled: true, connection: connection)
        switch decision {
        case let .allow(peer):
            return ScreenUDPRoute(peerAddress: peer.bytes, scopeID: peer.scopeID)
        case .skip(.userDisabled):
            return ScreenUDPRoute(skip: .userDisabled)
        case .skip(.proxyJump):
            return ScreenUDPRoute(skip: .proxyJump)
        case .skip(.noPeerAddress):
            return ScreenUDPRoute(skip: .noPeerAddress)
        case .skip(.loopback):
            return ScreenUDPRoute(skip: .loopback)
        }
    }

    private func loadScreenHostStatus(
        server: ServerProfile,
        services: AppServices
    ) async throws -> HookAppStatus {
        let cachedUname = await ServerPlatformStore.read(serverID: server.id, defaults: services.defaults)
        return try await withScreenRemote(server: server, services: services) { remote, platform in
            let (corrected, resolved, status) = try await screenStatusCommand(["app", "status", "--json"],
                server: server, services: services, remote: remote, platform: platform, cachedUname: cachedUname)
            return try await ScreenHostHandoffController(platform: resolved).loadAppStatus(using: corrected, statusOutput: status)
        }
    }

    private func runScreenSetupAction(
        server: ServerProfile,
        action: ScreenSetupAction,
        services: AppServices
    ) async throws -> HookAppInstallOutcome {
        if action == .installHookAndApp {
            _ = try await services.deviceKeyWiring.statusHooks.installHookStatus(hostId: server.id, progress: { _ in })
        }
        let cachedUname = await ServerPlatformStore.read(serverID: server.id, defaults: services.defaults)
        let command: [String]
        let success: String
        switch action {
        case .installHookAndApp:
            command = ["app", "ensure", "--enable", "--json"]
            success = L10n.Screen.setupStateAppRunning
        case .turnOn:
            command = ["screen", "enable", "--json"]
            success = L10n.Screen.setupStateAppRunning
        case .showPermissionPrompt:
            command = ["screen", "prompt-permissions", "--json"]
            success = L10n.Screen.statusPromptSent(server.name)
        }
        let stdout = try await withScreenRemote(server: server, services: services) { remote, platform in
            let (_, _, status) = try await screenStatusCommand(command,
                server: server, services: services, remote: remote, platform: platform, cachedUname: cachedUname)
            return status
        }
        switch HookScreenAnswer.parse(stdout: stdout) {
        case .noHook:
            return HookAppInstallOutcome(ok: false, message: L10n.Screen.reasonNoHook)
        case .oldHook:
            return HookAppInstallOutcome(ok: false, message: L10n.Screen.setupOldHook(server.name))
        case let .jsonData(data):
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if let code = json["error"] as? String {
                return HookAppInstallOutcome(ok: false, message: HookAppInstallOutcome.errorMessage(for: code))
            }
            if (json["ok"] as? Bool) == false {
                let platform = ScreenHostPlatform(uname: await M5RootHistory.serverPlatform(serverID: server.id, defaults: services.defaults))
                let reason = (json["reason"] as? String) ?? ""
                return HookAppInstallOutcome(ok: false, message: HookScreenStatus.reasonMessage(reason, platform: platform))
            }
            return HookAppInstallOutcome(ok: true, message: success)
        }
    }

    private func installOrUpdateScreenHost(
        server: ServerProfile,
        isUpdate: Bool,
        services: AppServices
    ) async throws -> HookAppInstallOutcome {
        let cachedUname = await ServerPlatformStore.read(serverID: server.id, defaults: services.defaults)
        return try await withScreenRemote(server: server, services: services) { remote, platform in
            let (_, _, status) = try await screenStatusCommand(["app", isUpdate ? "update" : "install", "--json"],
                server: server, services: services, remote: remote, platform: platform, cachedUname: cachedUname)
            return HookAppInstallOutcome.parse(stdout: status)
        }
    }
}

/// `ContinuousClock`-backed `AppClock` for the setup watcher.
struct SystemOnboardingClock: AppClock {
    private let origin = ContinuousClock.now
    var uptime: Duration { origin.duration(to: ContinuousClock.now) }
    var wallTime: Date { Date() }
    func sleep(for duration: Duration) async throws { try await Task.sleep(for: duration) }
}

extension AppCoordinator {
    /// The scene's current fold rectangles (window coordinates): an open Remote screen re-clears the HUD, banner and
    /// controls at once, and a screen opened later starts with them.
    func updateScreenFolds(_ folds: [ShellRect]) {
        screen.windowFolds = folds.map(\.cgRect)
        screen.activeScreenVC?.folds = screen.windowFolds
    }
}

extension AppCoordinator {
    /// #906: relabels an open remote screen in place; its session and transport stay open.
    func applyScreenLanguage() {
        guard let screenVC = screen.activeScreenVC else { return }
        screenVC.title = L10n.App.screenTitle(screenVC.controller.serverName)
        screenVC.applyLanguage()
    }
}
