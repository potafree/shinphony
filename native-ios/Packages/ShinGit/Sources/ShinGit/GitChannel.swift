import Foundation
import Sessions

/// The one long-lived sideband command channel a `GitClient` runs on.
/// `PersistentCommandRunner` (NR-36) is the production implementation; a
/// command never opens or closes a channel by itself.
public protocol GitCommandChannel: AnyObject, Sendable {
    func run(_ command: String, timeout: Double?) async throws -> SidebandCommandResult
}

extension PersistentCommandRunner: GitCommandChannel {}

public enum GitCommandError: Error, Equatable, Sendable {
    case failed(status: Int, output: String, stderr: String)
    case remote(String)

    public var message: String {
        switch self {
        case .failed(_, let output, let stderr):
            let text = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
            let out = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if !out.isEmpty { return out }
            return "remote git command failed"
        case .remote(let message):
            return message
        }
    }
}

public enum GitCommandKind: Sendable, Equatable {
    case status
    case diff
    case history(page: Int, pageSize: Int)
    case showCommit(hash: String)
    case stage(path: String)
    case unstage(path: String)
}

/// The Git verbs used by the panel, over one shared sideband channel
/// (port of the `SSHService` git methods minus connection handling).
public final class GitClient: @unchecked Sendable {
    private let channel: any GitCommandChannel
    private let timeout: Double?
    private let preferWindows: @Sendable () async -> Bool

    public init(channel: any GitCommandChannel, timeout: Double? = nil, preferWindows: @escaping @Sendable () async -> Bool = { false }) {
        self.channel = channel
        self.timeout = timeout
        self.preferWindows = preferWindows
    }

    public func status(root: String) async throws -> [GitFileChange] {
        let output = try await run(.status, root: root, posix: GitCommands.status(root: root), windows: GitCommands.windowsStatus(root: root))
        return GitStatusParser.parsePorcelainZ(output)
    }

    public func diff(root: String, path: String) async throws -> String {
        try await run(.diff, root: root, posix: GitCommands.diff(root: root, path: path), windows: GitCommands.windowsDiff(root: root, path: path))
    }

    public func history(root: String, page: Int = 0, pageSize: Int = 80) async throws -> [GitCommit] {
        let output = try await run(
            .history(page: page, pageSize: pageSize),
            root: root,
            posix: GitCommands.history(root: root, page: page, pageSize: pageSize),
            windows: GitCommands.windowsHistory(root: root, page: page, pageSize: pageSize)
        )
        return GitLogParser.parse(output)
    }

    public func showCommit(root: String, hash: String) async throws -> String {
        try await run(.showCommit(hash: hash), root: root, posix: GitCommands.showCommit(root: root, hash: hash), windows: GitCommands.windowsShowCommit(root: root, hash: hash))
    }

    public func stage(root: String, path: String) async throws {
        _ = try await run(.stage(path: path), root: root, posix: GitCommands.stage(root: root, path: path), windows: GitCommands.windowsStage(root: root, path: path))
    }

    public func unstage(root: String, path: String) async throws {
        _ = try await run(.unstage(path: path), root: root, posix: GitCommands.unstage(root: root, path: path), windows: GitCommands.windowsUnstage(root: root, path: path))
    }

    /// Runs POSIX first and falls back to the Windows command, like the Dart
    /// `_runGitBytesWithFallback`. Both failures are reported; the Windows
    /// message wins when it has one.
    private func run(_ kind: GitCommandKind, root: String, posix: String, windows: String) async throws -> String {
        if await preferWindows() {
            do {
                return try await channel.run(windows, timeout: timeout).output
            } catch let failure as SidebandError {
                if case let .commandFailed(status, output, stderr) = failure {
                    throw GitCommandError.failed(status: status, output: output, stderr: stderr)
                }
                throw GitCommandError.remote("\(failure)")
            }
        }
        do {
            return try await channel.run(posix, timeout: timeout).output
        } catch let posixError {
            do {
                return try await channel.run(windows, timeout: timeout).output
            } catch let windowsError {
                if let failed = windowsError as? SidebandError, case .commandFailed(_, _, let stderr) = failed,
                   !stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    throw GitCommandError.failed(status: 0, output: "", stderr: stderr)
                }
                if let failed = posixError as? SidebandError, case .commandFailed(let status, let output, let stderr) = failed {
                    let windowsText: String
                    if let windowsFailed = windowsError as? SidebandError,
                       case .commandFailed(_, let windowsOutput, let windowsStderr) = windowsFailed {
                        windowsText = windowsStderr.isEmpty ? windowsOutput : windowsStderr
                    } else {
                        windowsText = "\(windowsError)"
                    }
                    if !windowsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        throw GitCommandError.failed(status: status, output: output, stderr: windowsText)
                    }
                    throw GitCommandError.failed(status: status, output: output, stderr: stderr)
                }
                throw GitCommandError.remote("\(windowsError)")
            }
        }
    }
}
