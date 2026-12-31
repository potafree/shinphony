import Foundation
import ShinModels

/// The Hook on one computer, as the read-only check sees it.
public enum HookState: String, Equatable, Sendable {
    /// The check could not finish; `HookStatus.usable` says whether an earlier observation still holds.
    case unknown
    case notDetected
    /// Up to date.
    case ready
    case updateAvailable
}

/// The stage a check failed at. Copy is fixed text; remote output never reaches it.
public enum HookFailure: String, Equatable, Sendable, CaseIterable {
    case connection, command, service, response, platform, updateNetwork, verification, stateDirectory

    public var message: String {
        switch self {
        case .connection: return "The connection to this computer dropped during the check. Retry the check."
        case .command: return "Hook could not run. Retry the check or review the installation."
        case .service: return "Hook is not running. Start it on this computer, then retry."
        case .response: return "Hook returned an invalid status. Retry or review the installation."
        case .platform: return "Could not identify this computer’s platform. Retry the check."
        case .updateNetwork: return "Could not check for updates. The installed Hook is compatible."
        case .verification: return "The update could not be verified. Retry before continuing."
        case .stateDirectory:
            return "The installed Hook cannot use its folder because its permissions changed. Set up Hook to install the current Hook, which repairs the folder."
        }
    }
}

/// One check's result. `diagnostic` is a fixed local stage and code only.
public struct HookStatus: Equatable, Sendable {
    public let state: HookState
    public let running: Int?
    public let latest: Int?
    public let setupSupported: Bool
    public let failure: HookFailure?
    public let diagnostic: String?
    public let causeText: String?

    public init(_ state: HookState, running: Int? = nil, latest: Int? = nil, setupSupported: Bool = false,
                failure: HookFailure? = nil, diagnostic: String? = nil, causeText: String? = nil) {
        self.state = state
        self.running = running
        self.latest = latest
        self.setupSupported = setupSupported
        self.failure = failure
        self.diagnostic = diagnostic
        self.causeText = causeText
    }

    /// The Hook can be used for setup now: up to date, or a compatible one whose update could not be checked (M36).
    public var usable: Bool {
        state == .ready || (state == .updateAvailable || state == .unknown) && setupSupported
    }

    public var shortLabel: String {
        switch state {
        case .unknown: return usable ? "Ready" : "Check failed"
        case .notDetected: return "Not detected"
        case .ready: return "Up to date"
        case .updateAvailable: return "Update available"
        }
    }

    public var label: String {
        switch state {
        case .unknown: return "Unable to check Hook"
        case .notDetected: return "Hook not detected"
        case .ready: return "Hook up to date"
        case .updateAvailable: return "Hook update available"
        }
    }
}

/// The read-only Hook check (host_helper.dart). It never installs, uploads or writes the registry; a missing local
/// row means "not detected", not proof the host has none. A transport failure of the signed catalog keeps the
/// capabilities the host just reported (M36) but claims no latest version; any verification failure fails closed.
public struct HookHostCheck: Sendable {
    private let shell: any HookShell
    private let catalog: any HookReleaseCatalog
    private let registry: any HookRegistry
    private let catalogTimeout: Duration
    private let onPlatform: (@Sendable (String, HookPlatform) async -> Void)?

    public init(shell: any HookShell, catalog: any HookReleaseCatalog, registry: any HookRegistry,
                catalogTimeout: Duration = .seconds(8), onPlatform: (@Sendable (String, HookPlatform) async -> Void)? = nil) {
        self.shell = shell
        self.catalog = catalog
        self.registry = registry
        self.catalogTimeout = catalogTimeout
        self.onPlatform = onPlatform
    }

    public func check(_ hostId: String) async -> HookStatus {
        var stage = "receipt"
        var running: Int?
        func failed(_ failure: HookFailure, _ code: String? = nil, _ cause: String? = nil) -> HookStatus {
            HookStatus(.unknown, running: running, failure: failure,
                       diagnostic: stage + (code.map { " · \($0)" } ?? ""), causeText: cause)
        }
        guard let saved = await registry.read(hostId), !saved.binary.isEmpty else { return HookStatus(.notDetected) }
        let windows = saved.windows
        do {
            let command = try HookBinary.command(saved.binary, "status", windows: windows)
            stage = "service_status"
            let result = try await shell.run(windows ? HookShellSyntax.powerShell(command) : command, input: nil)
            guard result.code == 0 else {
                // Only recognised protocol words are kept; remote text may hold secrets.
                let lines = result.error.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                if lines.contains("service_unavailable") { return failed(.service, "service_unavailable") }
                if let word = lines.first(where: { $0.range(of: "^unsafe_state_directory(_[a-z]{1,16})?$", options: .regularExpression) != nil }) {
                    return failed(.stateDirectory, word)
                }
                return failed(.command, "exit_\(result.code.map(String.init) ?? "unknown")")
            }
            guard case let .object(status)? = try? JSONValue(parsingJSON: result.output),
                  case let .int(sequence)? = status["releaseSequence"], sequence > 0
            else { return failed(.response, "invalid_status") }
            running = sequence
            guard status["service"] == .string("running") else { return failed(.service, "not_running") }
            let supported = status["apiVersion"] == .int(2) && status["setupJobs"] == .bool(true)
            stage = "platform_probe"
            let probe = try await shell.run(windows ? HookShellSyntax.windowsPlatformProbe : HookShellSyntax.posixPlatformProbe, input: nil)
            guard probe.code == 0 else { return failed(.platform, "exit_\(probe.code.map(String.init) ?? "unknown")") }
            guard let platform = try? HookPlatform.parse(probe.output) else { return failed(.platform, "invalid_platform") }
            await onPlatform?(hostId, platform)
            stage = "signed_update"
            let catalog = self.catalog
            do {
                _ = try await withTimeout(catalogTimeout) { try await catalog.prepare(platform.target, manifestBytes: nil) }
            } catch let error where Self.isTransport(error) {
                return HookStatus(.unknown, running: running, setupSupported: supported, failure: .updateNetwork,
                                  diagnostic: "\(stage) · transport_unavailable")
            } catch {
                return failed(.verification, "verification_failed")
            }
            guard let latest = await catalog.releaseSequence else { return failed(.verification, "verification_failed") }
            return HookStatus(sequence < latest || !supported ? .updateAvailable : .ready,
                              running: running, latest: latest, setupSupported: supported)
        } catch HookShellError.connection {
            return failed(.connection, "connection_lost",
                          "The connection dropped while Hook was being checked (connection_lost). Retry the check.")
        } catch {
            switch stage {
            case "receipt": return failed(.command, "invalid_local_identity")
            case "service_status": return failed(.connection, "status_failed")
            case "platform_probe": return failed(.platform, "invalid_platform")
            default: return failed(.verification, "verification_failed")
            }
        }
    }

    static func isTransport(_ error: any Error) -> Bool {
        if let release = error as? HookReleaseError { return release.isTransport }
        return error is HookShellError && (error as? HookShellError) == .connection
    }
}

/// A read-only `HookShell` over the terminal's own sideband: no stdin, no upload, 4 s per command.
public struct HookSidebandShell: HookShell {
    public typealias Execute = @Sendable (String) async throws -> String?
    private let execute: Execute

    public init(_ execute: @escaping Execute) {
        self.execute = execute
    }

    public func run(_ command: String, input: String?) async throws -> HookShellResult {
        guard input == nil else { throw HookShellError.readOnly }
        let execute = self.execute
        let output = try await withTimeout(.seconds(4)) { try await execute(command) }
        return HookShellResult(code: output == nil ? 1 : 0, output: output ?? "", error: "")
    }

    public func upload(_ path: String, _ bytes: Data) async throws {
        throw HookShellError.readOnly
    }
}
