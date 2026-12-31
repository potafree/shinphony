import Foundation
import ShinAuth

/// Install (or update) the Hook, then an independent read-only check (M37): the status shown after an install is
/// what `HookHostCheck` finds, never what the installer claimed, and a failing check keeps its stage in
/// `HookStatus.diagnostic`. An installer failure keeps its stage in the host journal and reaches the caller.
public struct HookSetupOperation: Sendable {
    private let installer: HookInstaller
    private let check: HookHostCheck

    public init(installer: HookInstaller, check: HookHostCheck) {
        self.installer = installer
        self.check = check
    }

    public func installAndCheck(_ hostId: String, progress: HookInstaller.Progress? = nil) async throws -> HookStatus {
        _ = try await installer.install(HookInstallRequest(hostId: hostId, helperOnly: true), progress: progress)
        return await check.check(hostId)
    }
}

/// The logic of the per-computer Hook page (host_helper_page.dart) without the view (NR-70 draws it): which action
/// is offered, the install confirmation, the Face ID flow each action runs in, and the post-install state.
@MainActor
public final class HookSetupModel {
    public enum Action: Equatable, Sendable {
        case install, update, retry
    }

    public typealias Check = @Sendable () async throws -> HookStatus
    public typealias Install = @Sendable (@escaping HookInstaller.Progress) async throws -> HookStatus

    public let prerequisite: Bool
    public private(set) var status: HookStatus
    public private(set) var busy = false
    public private(set) var installedThisVisit = false
    public private(set) var confirmingInstall = false
    public private(set) var showingDetails = false
    public private(set) var progress: String?
    public private(set) var errorMessage: String?
    public private(set) var outcome: String?
    private let check: Check
    private let install: Install

    public init(prerequisite: Bool = false, initialStatus: HookStatus = HookStatus(.unknown),
                check: @escaping Check, install: @escaping Install) {
        self.prerequisite = prerequisite
        status = initialStatus
        self.check = check
        self.install = install
    }

    /// `Continue` back to the caller, only for a prerequisite and a usable Hook.
    public var offersContinue: Bool { prerequisite && status.usable }

    /// The main action. An unknown state only retries the read-only check; installing then lives in Details.
    public var primaryAction: Action? {
        if offersContinue { return nil }
        guard !status.usable || status.state == .updateAvailable else { return nil }
        switch status.state {
        case .unknown: return .retry
        case .notDetected: return .install
        case .updateAvailable, .ready: return .update
        }
    }

    /// Details offers the explicit install for a state the check could not settle.
    public var detailsOffersInstall: Bool { showingDetails && status.state == .unknown }

    /// The status caption under the row.
    public var caption: String? {
        if let failure = status.failure {
            return failure == .updateNetwork && !status.usable
                ? "Could not check for updates. Hook compatibility is not confirmed."
                : status.causeText ?? failure.message
        }
        if status.state == .unknown, status.usable {
            return "The installed Hook is compatible. You can continue; updates could not be checked."
        }
        return nil
    }

    /// An install that finished while the independent check still says not ready (M37).
    public var notReadyAfterInstall: String? {
        installedThisVisit && !status.usable
            ? "Installation finished, but Hook is not ready yet. Retry the check before continuing." : nil
    }

    public func showDetails() {
        showingDetails = true
    }

    /// The read-only check (`retry`), in its own `check` flow.
    public func retry() async {
        await run(install: false)
    }

    /// Asks before installing; nothing runs until `confirmInstall`.
    public func requestInstall() {
        guard !busy else { return }
        confirmingInstall = true
    }

    public func cancelInstall() {
        confirmingInstall = false
    }

    /// Installs in a `setup` flow, or `update` when an update was offered.
    public func confirmInstall() async {
        guard confirmingInstall else { return }
        confirmingInstall = false
        await run(install: true)
    }

    private func run(install: Bool) async {
        guard !busy else { return }
        busy = true
        errorMessage = nil
        outcome = nil
        progress = install ? "Installing Hook…" : "Checking Hook…"
        let flow: UnlockFlow = !install ? .check : status.state == .updateAvailable ? .update : .setup
        var line = "failed"
        do {
            let result: HookStatus
            if install {
                let operation = self.install
                let report: HookInstaller.Progress = { [weak self] message in Task { @MainActor [weak self] in self?.progress = message } }
                result = try await Self.inFlow(flow) { try await operation(report) }
                installedThisVisit = true
            } else {
                let operation = check
                result = try await Self.inFlow(flow, operation)
            }
            status = result
            line = result.usable && result.failure == nil ? result.label : result.causeText ?? result.failure?.message ?? result.label
        } catch {
            if !install { status = HookStatus(.unknown, running: status.running) }
            errorMessage = Self.message(for: error)
        }
        busy = false
        progress = nil
        outcome = "\(install ? "Installation finished" : "Checked again") · \(line)"
    }

    nonisolated static func inFlow(_ flow: UnlockFlow, _ operation: @escaping @Sendable () async throws -> HookStatus) async throws -> HookStatus {
        try await UnlockScope.flow(flow) { try await operation() }
    }

    /// Fixed copy per installer code.
    public static func message(for error: any Error) -> String {
        guard let error = error as? HookInstallError else {
            return "The connection to this computer dropped. Retry."
        }
        switch error.code {
        case "cancelled": return "Installation cancelled. You can retry."
        case "host_download_failed": return "This computer could not download Hook. Check its network and retry."
        case "helper_update_not_running": return "The new Hook is not running yet. Check again before retrying setup."
        case "unsafe_remote_path": return "The Hook directory is not safe to update. Check its permissions before retrying."
        case let code where code.hasPrefix("unsafe_remote_path_"): return hookUnsafePathMessage(code)
        case "helper_check_stale": return "This check is no longer current. Check the host again."
        case "local_network_denied":
            return "Local Network access is off\nAllow Shinphony under Settings > Privacy & Security > Local Network."
        default: return "Hook installation failed (\(error.code)). Retry or check host settings."
        }
    }
}
