import Foundation
import ShinModels

/// An open, verified connection whose shell the Hook code may use: the pairing proof connection, or a key route
/// connection (`HookKeyHelperPreparer`). Closing is the owner's job.
public protocol HookShellSession: Sendable {
    var shell: any HookShell { get }
    func close() async
}

/// Pairings whose Hook asked for notifications (`pair-intent-<id>.json`, `{"notify":true}`). The pairing page takes
/// each flag once and starts notification setup.
public actor HookPairNotificationRequests {
    private var ids: Set<String> = []

    public init() {}

    func add(_ id: String) { ids.insert(id) }

    /// True once per verified pairing that asked for notifications.
    public func take(_ id: String) -> Bool { ids.remove(id) != nil }
}

/// The Hook side of finishing a computer pairing (app_controller.dart `_finishComputerSshPairing`): the helper hash
/// the hello names is trusted only when this phone verified it or a signed release carries it, before any connection
/// (R13); then, over the connection whose key login was proven, the platform probe, the one-shot notification intent
/// and the Hook's own status. A running Hook is recorded in the registry and reported once to the check board as
/// "Ready" (never "Up to date": the release was not checked here). The board stays the one status writer (R16).
///
/// The Hook is optional: after the trust check nothing here fails a pairing.
public struct ComputerPairingHook: Sendable {
    private let distribution: HookDistribution
    private let registry: any HookRegistry
    private let client: any HookNotificationClient
    private let board: HookCheckBoard
    private let requests: HookPairNotificationRequests

    public init(distribution: HookDistribution, registry: any HookRegistry, client: any HookNotificationClient,
                board: HookCheckBoard, requests: HookPairNotificationRequests) {
        self.distribution = distribution
        self.registry = registry
        self.client = client
        self.board = board
        self.requests = requests
    }

    /// The hello's helper hash once it is trusted (a known receipt, or a signed target of any platform). Throws
    /// `HookReleaseError.invalid("untrusted_pairing_helper")` for a claim no signed release carries, and a transport
    /// error when the release server cannot be reached. Also used by "save for later".
    public func verifiedHelperHash(_ host: SshPairHost) async throws -> String {
        try await distribution.verifyPairingHelperHash(host.helperHash)
    }

    /// Verifies the helper, connects, reads the intent, saves the computer through `persist` (given the verified
    /// helper hash; returns the saved computer's check target), then records the Hook. The connection is closed on
    /// every path; a failing close never fails a saved pairing.
    public func finish(_ host: SshPairHost, pairingId: String,
                       connect: @Sendable () async throws -> any HookShellSession,
                       persist: @Sendable (_ verifiedHelperHash: String) async throws -> HookCheckTarget) async throws
        -> HookCheckTarget {
        let verified = try await verifiedHelperHash(host)
        let session = try await connect()
        do {
            let shell = session.shell
            let windows = await Self.runsWindows(shell)
            let requested = await Self.takeIntent(shell, pairingId: pairingId, windows: windows)
            let target = try await persist(verified)
            await record(shell, target: target, hash: verified, windows: windows)
            if requested { await requests.add(target.id) }
            await session.close()
            return target
        } catch {
            await session.close()
            throw error
        }
    }

    // MARK: - Steps

    /// A POSIX shell first, then Windows PowerShell when that answers nothing. A probe never fails a pairing: every
    /// failure means "not Windows".
    static func runsWindows(_ shell: any HookShell) async -> Bool {
        do {
            let posix = try await withTimeout(.seconds(8)) { try await shell.run(HookShellSyntax.posixPlatformProbe, input: nil) }
            if posix.code == 0 { return false }
            let windows = try await withTimeout(.seconds(8)) {
                try await shell.run(HookShellSyntax.windowsPlatformProbe, input: nil)
            }
            guard windows.code == 0 else { return false }
            return try HookPlatform.parse(windows.output).windows
        } catch {
            return false
        }
    }

    static let pairIntentID = "^[A-Za-z0-9_-]{1,128}$"

    /// The intent file beside the Hook under the account's home: `$HOME` in a POSIX shell, `$env:USERPROFILE` in
    /// PowerShell (windows-pair H4).
    static func intentCommands(_ pairingId: String, windows: Bool) -> (read: String, remove: String)? {
        guard pairingId.range(of: pairIntentID, options: .regularExpression) != nil else { return nil }
        if windows {
            let file = #"$env:USERPROFILE\.shinphony-agent\pair-intent-"# + pairingId + ".json"
            return (HookShellSyntax.powerShell("Get-Content -LiteralPath \"\(file)\" -Raw"),
                    HookShellSyntax.powerShell("Remove-Item -LiteralPath \"\(file)\" -Force"))
        }
        let file = "$HOME/.shinphony-agent/pair-intent-" + pairingId + ".json"
        return ("cat \"\(file)\" 2>/dev/null", "rm -f \"\(file)\"")
    }

    /// Reads and consumes the Hook's notification intent. Any failure (no file, an older Hook, an unreadable value)
    /// is "no request".
    static func takeIntent(_ shell: any HookShell, pairingId: String, windows: Bool) async -> Bool {
        guard let commands = intentCommands(pairingId, windows: windows) else { return false }
        do {
            let read = try await shell.run(commands.read, input: nil)
            let text = read.output.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, let intent = PairJSON.parse(text)?.objectValue, intent["notify"] == .bool(true) else {
                return false
            }
            // Consume it: the next pairing on this host must ask again.
            _ = try await shell.run(commands.remove, input: nil)
            return true
        } catch {
            return false
        }
    }

    /// Asks the helper the hello named whether its service runs. Only a running service is recorded, and never one
    /// whose `executable` names another helper (R13); a stopped one stays "Not detected · Install" for the installer.
    private func record(_ shell: any HookShell, target: HookCheckTarget, hash: String, windows: Bool) async {
        do {
            let command = try HookBinary.command(hash, "status", windows: windows)
            let result = try await withTimeout(.seconds(4)) {
                try await shell.run(windows ? HookShellSyntax.powerShell(command) : command, input: nil)
            }
            guard result.code == 0,
                  let status = PairJSON.parse(result.output.trimmingCharacters(in: .whitespacesAndNewlines))?.objectValue,
                  status["service"] == .string("running")
            else { return }
            if let named = HookBinary.binary(fromPath: status["executable"]), named != hash { return }
            let supported = status["apiVersion"] == .int(2) && status["setupJobs"] == .bool(true)
            // The installer's own profile, so pairing-status and presence address this device's profile.
            let profile = try await client.installationProfile(target.id)
            try await registry.save(target.id, HookRegistryRow(binary: hash, profile: profile,
                                                               platform: windows ? "windows" : "posix"))
            guard supported else { return }
            _ = try await board.check(target) { HookStatus(.unknown, setupSupported: true) }
        } catch {
            // No receipt, an older Hook, no notification profile: today's state.
        }
    }
}
