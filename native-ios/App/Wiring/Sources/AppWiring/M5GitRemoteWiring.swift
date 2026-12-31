import Foundation
import GitUI
import Sessions
import ShinGit
import ShinL10n

/// The shell a host runs remote commands in, from the stored server platform (`DefaultsKeys.serverPlatforms`).
public enum M5RemoteShellPlatform: Sendable, Equatable {
    case posix
    case windows

    public init(platformName: String) {
        self = platformName.caseInsensitiveCompare("Windows") == .orderedSame ? .windows : .posix
    }
}

/// The Git channel chooses the pooled POSIX shell or a leased one-shot command by host platform.
public final class M5PlatformGitChannel: GitCommandChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var persistentShellUnavailable = false
    private let persistent: any GitCommandChannel
    private let platform: M5GitRemoteClient.PlatformProvider
    private let direct: @Sendable (String, Double?) async throws -> SidebandCommandResult

    public init(persistent: any GitCommandChannel, platform: @escaping M5GitRemoteClient.PlatformProvider,
                direct: @escaping @Sendable (String, Double?) async throws -> SidebandCommandResult) {
        self.persistent = persistent
        self.platform = platform
        self.direct = direct
    }

    public func effectivePlatform() async -> M5RemoteShellPlatform? {
        if let known = await platform() { return known }
        return lock.withLock { persistentShellUnavailable ? .windows : nil }
    }

    public func run(_ command: String, timeout: Double?) async throws -> SidebandCommandResult {
        let known = await effectivePlatform()
        if known != .windows {
            do {
                return try await persistent.run(command, timeout: timeout)
            } catch let failure as SidebandError {
                guard known == nil else { throw failure }
                switch failure {
                case .openFailed, .channelDied:
                    lock.withLock { persistentShellUnavailable = true }
                default: throw failure
                }
            }
        }
        let result = try await direct(command, timeout)
        guard result.status == 0 else {
            throw SidebandError.commandFailed(status: result.status, output: result.output, stderr: result.stderr)
        }
        return result
    }
}

/// R6 (#699): the Git workspace's remote verbs — the branch capsule and Fetch / Pull / Push — over the same persistent
/// sideband channel as `GitClient`. Remote verbs never wait for a credential prompt (`GIT_TERMINAL_PROMPT=0`) and get a
/// longer timeout than local commands, because they talk to the network.
///
/// Shell choice (Astra R6 review): a host whose platform is known runs only its own form. An unknown host runs POSIX
/// first and falls back to PowerShell **only** when the POSIX attempt failed as a shell (the shell could not run the
/// command at all), never after git itself returned a status and never after a timeout — so a rejected push shows git's
/// own error, and a network verb is never sent twice.
public final class M5GitRemoteClient: GitRemoteServicing, @unchecked Sendable {
    public typealias PlatformProvider = @Sendable () async -> M5RemoteShellPlatform?
    public static let remoteTimeout: Double = 120

    private let channel: any GitCommandChannel
    private let timeout: Double?
    private let platform: PlatformProvider

    public init(channel: any GitCommandChannel, timeout: Double? = nil, platform: @escaping PlatformProvider = { nil }) {
        self.channel = channel
        self.timeout = timeout
        self.platform = platform
    }

    public func currentBranch(root: String) async throws -> String {
        let output = try await run(root: root, verb: "rev-parse --abbrev-ref HEAD", network: false)
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func fetch(root: String) async throws -> String {
        try await run(root: root, verb: "fetch", network: true)
    }

    public func pull(root: String) async throws -> String {
        try await run(root: root, verb: "pull --ff-only", network: true)
    }

    public func push(root: String) async throws -> String {
        try await run(root: root, verb: "push", network: true)
    }

    static func posixCommand(root: String, verb: String) -> String {
        // git writes progress and results to stderr; fold it into the output the status line shows.
        GitCommands.inRoot(root, "GIT_TERMINAL_PROMPT=0 git \(verb) 2>&1")
    }

    static func windowsCommand(root: String, verb: String) -> String {
        GitQuoting.powerShellEncodedCommand(
            // Continue, not Stop: Windows PowerShell turns a native command's redirected stderr (git's progress
            // lines) into terminating errors under Stop.
            "$ErrorActionPreference = 'Continue'\n"
                + "$env:GIT_TERMINAL_PROMPT = '0'\n"
                + "git -C \(GitQuoting.windowsQuote(root)) \(verb) 2>&1 | ForEach-Object { \"$_\" }\n"
                + "exit $LASTEXITCODE\n"
        )
    }

    /// Messages a shell (sh, cmd.exe, PowerShell) prints when it cannot run the command at all, as opposed to git
    /// running and failing.
    static let shellFailureMarkers = [
        "is not recognized as", "is not a valid statement separator", "syntax error", "unexpected token",
    ]

    /// True when the POSIX form never reached git: the shell could not parse or run it.
    static func isShellFailure(_ error: Error) -> Bool {
        guard case let SidebandError.commandFailed(status, output, stderr)? = error as? SidebandError else { return false }
        if status == 127 { return true }
        let text = "\(stderr)\n\(output)"
        return shellFailureMarkers.contains { text.localizedCaseInsensitiveContains($0) }
    }

    private func run(root: String, verb: String, network: Bool) async throws -> String {
        let limit = network ? Self.remoteTimeout : timeout
        let posix = Self.posixCommand(root: root, verb: verb)
        let windows = Self.windowsCommand(root: root, verb: verb)
        switch await platform() {
        case .windows?:
            do { return try await channel.run(windows, timeout: limit).output } catch { throw Self.reported(error) }
        case .posix?:
            do { return try await channel.run(posix, timeout: limit).output } catch { throw Self.reported(error) }
        case nil:
            do {
                return try await channel.run(posix, timeout: limit).output
            } catch let posixError {
                let effective = await platform()
                let failedCommand: Bool
                if case .commandFailed? = posixError as? SidebandError {
                    failedCommand = true
                } else {
                    failedCommand = false
                }
                guard Self.isShellFailure(posixError) || (effective == .windows && failedCommand) else {
                    throw Self.reported(posixError)
                }
                do {
                    return try await channel.run(windows, timeout: limit).output
                } catch let windowsError {
                    // The POSIX shell could not run the command, so the PowerShell answer is the host's real one.
                    throw Self.reported(windowsError)
                }
            }
        }
    }

    private static func reported(_ error: Error) -> GitCommandError {
        if let error = error as? GitCommandError { return error }
        if case let SidebandError.commandFailed(status, output, stderr)? = error as? SidebandError {
            return .failed(status: status, output: output, stderr: stderr)
        }
        if case SidebandError.timeout? = error as? SidebandError {
            return .remote(L10n.Wiring.gitRemoteTimedOut)
        }
        return .remote("\(error)")
    }
}

extension M5GitWiring {
    public static func model(channel: M5PlatformGitChannel, root: String) -> GitWorkspaceModel {
        model(channel: channel, root: root, platform: { await channel.effectivePlatform() })
    }

    /// The production Git workspace over one persistent channel: `GitClient` for status/diff/history/stage and
    /// `M5GitRemoteClient` for the branch capsule and Fetch / Pull / Push.
    public static func model(
        channel: any GitCommandChannel, root: String,
        platform: @escaping M5GitRemoteClient.PlatformProvider = { nil }
    ) -> GitWorkspaceModel {
        GitWorkspaceModel(
            service: GitClient(channel: channel, preferWindows: { await platform() == .windows }), root: root,
            authorize: { true },
            remote: M5GitRemoteClient(channel: channel, platform: platform))
    }
}
