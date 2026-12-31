import Foundation
import ShinModels

/// The copied `curl … | sh` setup command (computer_installation.dart). It trusts hashes already verified on the
/// phone, and pins the bootstrap script independently of the download server: the server's own key would not
/// protect an unverified bootstrap from a CDN compromise.
public actor ComputerInstallation {
    /// Pins the reviewed `tool/fixtures/pairing_install.sh`; the script itself is not in the App bundle.
    public static let reviewedBootstrapHash = "9f85a34ca9eeacf2e857ac19e302f66d80e018c58ac5832f5835374d584de31b"

    public enum Failure: Error, Equatable, Sendable {
        /// The signed catalog names another bootstrap: this build cannot vouch for it.
        case installerChanged
        /// `command` before a successful `prepare`, or for an invitation that is not a command invitation.
        case notPrepared
        case invalidTarget
    }

    /// The signed catalog as the command needs it.
    public protocol Catalog: Sendable {
        func computerPairingTargets() async throws -> [String: HookReleaseTarget]
        var computerPairingBootstrapHash: String? { get async }
    }

    private let catalog: any Catalog
    public private(set) var targets: [String: HookReleaseTarget]?
    public private(set) var bootstrapHash: String?

    public init(catalog: any Catalog) {
        self.catalog = catalog
    }

    /// Verifies the catalog again. Any failure clears the previously prepared command first.
    public func prepare() async throws {
        targets = nil
        bootstrapHash = nil
        let verified = try await catalog.computerPairingTargets()
        guard await catalog.computerPairingBootstrapHash == Self.reviewedBootstrapHash else { throw Failure.installerChanged }
        targets = verified
        bootstrapHash = Self.reviewedBootstrapHash
    }

    public func command(_ invitation: SshPairInvitation, dryRun: Bool = false, offlineFile: String? = nil) throws -> String {
        guard let targets, let bootstrapHash, invitation.mode == .command else { throw Failure.notPrepared }
        var args: [String] = []
        for platform in targets.keys.sorted() {
            let hash = targets[platform]!.sha256
            guard HookRelease.isHash(hash) else { throw Failure.invalidTarget }
            args.append("--\(platform) \(hash)")
        }
        let verify = #"if [ "$(uname -s)" = Darwin ]; then h=$(shasum -a 256 "$s" | cut -d " " -f 1); else h=$(sha256sum "$s" | cut -d " " -f 1); fi"#
        var command = #"( set -eu; umask 077; s=$(mktemp "${TMPDIR:-/tmp}/shinphony-bootstrap.XXXXXXXX"); "#
            + #"trap 'rm -f -- "$s"' EXIT HUP INT TERM; "#
            + "curl --fail --silent --show-error --proto '=https' --connect-timeout 15 --max-time 30 --max-filesize 65536 "
            + "\(HookRelease.origin)/agent/bootstrap/\(bootstrapHash).sh -o \"$s\"; "
            + "\(verify); [ \"$h\" = \"\(bootstrapHash)\" ] || exit 3; "
            + "printf %s \(HookShellSyntax.quote(PairJSON.encode(.object(invitation.jsonObject)))) | sh \"$s\" --pair --expires \(invitation.expires) \(args.joined(separator: " "))"
        if dryRun { command += " --dry-run" }
        if let offlineFile { command += " --offline \(HookShellSyntax.quote(offlineFile))" }
        return command + " )"
    }
}

extension HookDistribution: ComputerInstallation.Catalog {}

/// Fixed local copy only: remote `diagnose-codex` output is never rendered.
public func codexBackendGuidance(_ diagnostic: [String: JSONValue]) -> String {
    let code = diagnostic["code"]
    let risk = diagnostic["schema"] == .int(1)
        && (code == .string("codex_shared_backend_running") || code == .string("codex_shared_backend_enabled"))
    return risk
        ? "Codex shared background server detected or enabled. Setup files are installed, but task-to-terminal routing is not ready. Start or resume Codex with --no-daemon in the intended tmux pane. Changing the host-wide setting or stopping its shared server requires your confirmation and may interrupt other sessions. No settings were changed."
        : "Codex backend could not be fully verified. For reliable task-to-terminal routing, start or resume Codex with --no-daemon in the intended tmux pane. No settings were changed."
}
