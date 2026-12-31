import Foundation

/// `VerifiedHookPreparer` over the signed release (ssh_key_installer.dart `prepare`), for the device key path: POSIX,
/// never root. With a receipt (`previouslyVerifiedHash`) a helper the host proves is the pinned, private, unchanged
/// file runs without the release server (`HookPinnedHelper`, never executed by the check). Anything else (no receipt,
/// a legacy `helperHash` this phone never verified, an unsafe file) needs a signed manifest: the host's copy, or the
/// phone's when the host cannot fetch one; a bad signature, expiry or rollback is fatal. Only then is the target's
/// hash written to the trust store (`HookDistribution`, M29, R13), downloaded on the host if missing, checked again,
/// and asked for `keys list` before it is returned.
///
/// The route connection must also be a `HookShellSession`; its own `hook` runner is never used here.
public struct HookKeyHelperPreparer: VerifiedHookPreparer {
    private let distribution: HookDistribution

    public init(distribution: HookDistribution) {
        self.distribution = distribution
    }

    public func knowsVerifiedHelperHash(_ hash: String) async -> Bool {
        await distribution.knowsVerifiedHelperHash(hash)
    }

    public func prepare(_ connection: any DeviceKeyRouteConnection, previouslyVerifiedHash: String?) async throws
        -> VerifiedHook {
        guard let session = connection as? any HookShellSession else { throw DeviceKeySetupError.hookNotVerified }
        let shell = session.shell
        let probe = try await shell.run(HookShellSyntax.posixPlatformProbe, input: nil)
        guard probe.code == 0, let platform = try? HookPlatform.parse(probe.output), !platform.windows else {
            throw DeviceKeySetupError.hook(code: "keys_platform_not_supported")
        }
        if (try await shell.run("id -u", input: nil)).output.trimmingCharacters(in: .whitespacesAndNewlines) == "0" {
            throw DeviceKeySetupError.hook(code: "keys_root_not_supported")
        }
        if let receipt = previouslyVerifiedHash, HookRelease.isHash(receipt),
           let path = try await HookPinnedHelper.verify(shell, platform: platform, hash: receipt) {
            return try await probed(shell, path: path, hash: receipt)
        }

        let manifest = try await shell.run(HookShellSyntax.manifestDownload(windows: false), input: nil)
        let target = try await distribution.prepare(platform.target,
                                                    manifestBytes: manifest.code == 0 ? Data(manifest.output.utf8) : nil)
        let hash = target.sha256
        let q = HookShellSyntax.quote
        let darwin = platform.os == "darwin"
        let stat = darwin ? "stat -f" : "stat -c", mode = darwin ? "%Lp" : "%a", links = darwin ? "%l" : "%h"
        let digest = darwin ? "shasum -a 256" : "sha256sum"
        let prepareDirectory = "umask 077; d=\(q(platform.stateDirectory)); test ! -L \"$d\" || exit 1; "
            + "if [ ! -e \"$d\" ]; then mkdir \"$d\" || exit 1; fi; "
            + "test -d \"$d\" && test \"$(\(stat) \(mode) \"$d\")\" = 700 && test \"$(\(stat) %u \"$d\")\" = \"$(id -u)\""
        guard (try await shell.run(prepareDirectory, input: nil)).code == 0 else {
            throw DeviceKeySetupError.hook(code: "unsafe_remote_path")
        }
        func verify(_ path: String) -> String {
            "test -f \(q(path)) && test ! -L \(q(path)) && test \"$(\(stat) %u \(q(path)))\" = \"$(id -u)\" && "
                + "test \"$(\(stat) \(links) \(q(path)))\" = 1 && "
                + "test \"$(\(digest) \(q(path)) | cut -d \" \" -f 1)\" = \"\(hash)\" && chmod 700 \(q(path))"
        }
        let binary = HookPinnedHelper.path(platform, hash: hash)
        if (try await shell.run(verify(binary), input: nil)).code != 0 {
            let staging = "\(binary).\(UUID().uuidString.lowercased()).part"
            do {
                try await publish(shell, target: target, staging: staging, binary: binary, verify: verify)
            } catch {
                _ = try? await shell.run("rm -f \(q(staging))", input: nil)
                throw error
            }
            _ = try? await shell.run("rm -f \(q(staging))", input: nil)
        }
        return try await probed(shell, path: binary, hash: hash)
    }

    /// Downloads the signed target on the host into a fresh staging file, checks it, and moves it into place without
    /// replacing anything.
    private func publish(_ shell: any HookShell, target: HookReleaseTarget, staging: String, binary: String,
                         verify: (String) -> String) async throws {
        let q = HookShellSyntax.quote
        let download = try await shell.run(
            "SHINPHONY_DOWNLOAD=1; umask 077; (set -C; : > \(q(staging))) || exit 73; "
                + "curl --fail --silent --show-error --proto '=https' --connect-timeout 15 --max-time 210 "
                + "--max-filesize \(target.length) --output \(q(staging)) \(q(target.url.absoluteString))",
            input: nil)
        guard download.code == 0 else {
            throw DeviceKeySetupError.hook(code: download.code == 73 ? "unsafe_remote_path" : "host_download_failed")
        }
        guard (try await shell.run(verify(staging), input: nil)).code == 0 else {
            throw DeviceKeySetupError.hook(code: "artifact_mismatch")
        }
        guard (try await shell.run("mv -n \(q(staging)) \(q(binary))", input: nil)).code == 0,
              (try await shell.run(verify(binary), input: nil)).code == 0
        else { throw DeviceKeySetupError.hook(code: "artifact_publish_failed") }
    }

    /// An old signed release is safe to run but cannot manage keys: never claim support or fall back to another file.
    private func probed(_ shell: any HookShell, path: String, hash: String) async throws -> VerifiedHook {
        let runner = HookPathCommandRunner(shell: shell, path: path)
        _ = try await DeviceKeyInstaller(runner: runner).precheck()
        return VerifiedHook(runner: runner, helperHash: hash)
    }
}

/// Runs one exact, verified helper file (`'<path>' keys list`); fixed lower-case words stay bare, anything else is
/// quoted.
struct HookPathCommandRunner: HookCommandRunner {
    let shell: any HookShell
    let path: String

    func run(_ command: [String], input: String?) async throws -> HookCommandResult {
        let words = command.map {
            $0.range(of: "^[a-z][a-z0-9-]*$", options: .regularExpression) != nil ? $0 : HookShellSyntax.quote($0)
        }
        let result = try await shell.run(([HookShellSyntax.quote(path)] + words).joined(separator: " "), input: input)
        return HookCommandResult(exitCode: result.code ?? -1, stdout: result.output, stderr: result.error)
    }
}
