import AppCore
import AppWiring
import Foundation
import GitUI
import Sessions
import ShinGit
import XCTest

/// Records every command and answers from a script; one instance stands for the one persistent sideband channel.
private final class ScriptedGitChannel: GitCommandChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var _commands: [String] = []
    private let answer: @Sendable (String) throws -> SidebandCommandResult

    init(answer: @escaping @Sendable (String) throws -> SidebandCommandResult) { self.answer = answer }

    var commands: [String] { lock.withLock { _commands } }

    func run(_ command: String, timeout: Double?) async throws -> SidebandCommandResult {
        lock.withLock { _commands.append(command) }
        return try answer(command)
    }
}

/// R6 (#699) item 3: the production Git workspace gets a `GitRemoteServicing` adapter over the same persistent channel,
/// so the branch capsule and Fetch/Pull/Push work (STATE-R4b "Exact wiring needed").
@MainActor
final class GitRemoteWiringTests: XCTestCase {
    func testPlatformGitChannelUsesDirectExecOnWindowsWithoutOpeningBinSh() async throws {
        let persistent = ScriptedGitChannel { _ in throw SidebandError.openFailed("missing") }
        let direct = ScriptedGitChannel { _ in SidebandCommandResult(output: "main", status: 0, stderr: "") }
        let channel = M5PlatformGitChannel(persistent: persistent, platform: { .windows }, direct: { command, timeout in
            try await direct.run(command, timeout: timeout)
        })
        let client = M5GitRemoteClient(channel: channel, platform: { .windows })
        _ = try await client.currentBranch(root: "C:/repo")
        _ = try await client.fetch(root: "C:/repo")
        let git = GitClient(channel: channel, preferWindows: { true })
        _ = try await git.status(root: "C:/repo")
        XCTAssertEqual(persistent.commands, [])
        XCTAssertEqual(direct.commands.count, 3)
        XCTAssertTrue(direct.commands.allSatisfy { $0.hasPrefix("powershell") })
    }

    func testPlatformGitChannelFallsBackToDirectExecWhenBinShDiesOnUnknownWindowsHost() async throws {
        let persistent = ScriptedGitChannel { _ in throw SidebandError.channelDied("ended") }
        let direct = ScriptedGitChannel { _ in SidebandCommandResult(output: "main", status: 0, stderr: "") }
        let channel = M5PlatformGitChannel(persistent: persistent, platform: { nil }, direct: { command, timeout in
            try await direct.run(command, timeout: timeout)
        })
        let result = try await channel.run("git --version", timeout: 5)
        XCTAssertEqual(result.output, "main")
        XCTAssertEqual(direct.commands, ["git --version"])
        XCTAssertEqual(persistent.commands, ["git --version"])
        _ = try await channel.run("git status", timeout: 5)
        XCTAssertEqual(persistent.commands, ["git --version"])
        XCTAssertEqual(direct.commands, ["git --version", "git status"])
    }

    func testUnknownWindowsGitWorkspaceLatchesShellFailureAcrossBranchAndStatus() async {
        let root = "C:/repo"
        let failures: [(SidebandError, Bool)] = [(.openFailed("missing"), true), (.channelDied("ended"), false)]
        for (failure, branchFirst) in failures {
            let persistent = ScriptedGitChannel { _ in throw failure }
            let direct = ScriptedGitChannel { command in
                guard command.hasPrefix("powershell") else {
                    return SidebandCommandResult(output: "", status: 1, stderr: "Die Syntax für den Dateinamen, Verzeichnisnamen oder die Datenträgerbezeichnung ist falsch.")
                }
                let script = GitQuoting.decodePowerShell(command)
                if script.contains("rev-parse --abbrev-ref HEAD") {
                    return SidebandCommandResult(output: "feature/windows\r\n", status: 0, stderr: "")
                }
                if script.contains("status --porcelain") {
                    return SidebandCommandResult(output: "?? fixture.txt\u{0}", status: 0, stderr: "")
                }
                return SidebandCommandResult(output: "", status: 0, stderr: "")
            }
            let channel = M5PlatformGitChannel(persistent: persistent, platform: { nil }, direct: { command, timeout in
                try await direct.run(command, timeout: timeout)
            })
            let model = M5GitWiring.model(channel: channel, root: root)
            if branchFirst {
                await model.refreshBranch()
                XCTAssertEqual(model.branchName, "feature/windows")
                await model.loadStatus()
            } else {
                await model.loadStatus()
                await model.refreshBranch()
                XCTAssertEqual(model.branchName, "feature/windows")
            }
            XCTAssertEqual(model.changes.map(\.path), ["fixture.txt"])
            XCTAssertEqual(persistent.commands.count, 1, "the missing POSIX shell is attempted once")
            XCTAssertTrue(direct.commands.first?.hasPrefix("cd 'C:/repo'") == true)
            XCTAssertTrue(direct.commands.dropFirst().allSatisfy { $0.hasPrefix("powershell") })
            XCTAssertTrue(direct.commands.contains(GitCommands.windowsStatus(root: root)))

            let baseline = direct.commands.count
            await model.refreshBranch()
            await model.loadStatus()
            await model.performRemote(.fetch)
            XCTAssertEqual(model.branchName, "feature/windows")
            XCTAssertEqual(persistent.commands.count, 1)
            let subsequent = direct.commands.dropFirst(baseline)
            XCTAssertTrue(subsequent.allSatisfy { $0.hasPrefix("powershell") })
            XCTAssertTrue(subsequent.contains { GitQuoting.decodePowerShell($0).contains("fetch 2>&1") })
        }
    }

    func testWiredModelShowsTheBranchAndRunsFetchPullPushOnTheSameChannel() async {
        let channel = ScriptedGitChannel { command in
            if command.contains("rev-parse --abbrev-ref HEAD") { return SidebandCommandResult(output: "main\n", status: 0, stderr: "") }
            if command.contains("git fetch") { return SidebandCommandResult(output: "", status: 0, stderr: "") }
            if command.contains("git pull") { return SidebandCommandResult(output: "Already up to date.\n", status: 0, stderr: "") }
            if command.contains("git push") { return SidebandCommandResult(output: "Everything up to date.\n", status: 0, stderr: "") }
            return SidebandCommandResult(output: "", status: 0, stderr: "")
        }
        let model = M5GitWiring.model(channel: channel, root: "/srv/my app")
        await model.refreshBranch()
        XCTAssertEqual(model.branchName, "main", "the branch capsule shows the checked-out branch")

        await model.performRemote(.fetch)
        await model.performRemote(.pull)
        await model.performRemote(.push)
        let commands = channel.commands
        for verb in ["git fetch", "git pull", "git push"] {
            let command = commands.first { $0.contains(verb) }
            XCTAssertNotNil(command, verb)
            XCTAssertTrue(command?.contains("'/srv/my app'") ?? false, "\(verb) runs in the quoted root")
            XCTAssertTrue(command?.contains("GIT_TERMINAL_PROMPT=0") ?? false, "\(verb) never waits for a credential prompt")
        }
        XCTAssertFalse(model.remoteStatus.contains("unavailable"), model.remoteStatus)
        XCTAssertNil(model.remoteBusy)
    }

    /// Astra R6 review P1: a POSIX host's own git error must reach the user; no second (PowerShell) attempt.
    func testPosixRejectedPushSurfacesGitsErrorAndRunsOnce() async throws {
        let rejected = "To example:repo.git\n ! [rejected]        main -> main (non-fast-forward)\nerror: failed to push some refs"
        let channel = ScriptedGitChannel { command in
            if command.hasPrefix("powershell") {
                throw SidebandError.commandFailed(status: 127, output: "", stderr: "sh: powershell: command not found")
            }
            throw SidebandError.commandFailed(status: 1, output: rejected, stderr: "")
        }
        let remote = M5GitRemoteClient(channel: channel)
        do {
            _ = try await remote.push(root: "/srv/app")
            XCTFail("a rejected push fails")
        } catch let error as GitCommandError {
            XCTAssertTrue(error.message.contains("non-fast-forward"), error.message)
            XCTAssertFalse(error.message.contains("powershell"), error.message)
        }
        XCTAssertEqual(channel.commands.count, 1, "git returned a status: no PowerShell retry")
    }

    func testNetworkVerbRunsExactlyOnceOnTimeout() async {
        let channel = ScriptedGitChannel { _ in throw SidebandError.timeout }
        let remote = M5GitRemoteClient(channel: channel)
        do {
            _ = try await remote.fetch(root: "/srv/app")
            XCTFail("a timed-out fetch fails")
        } catch {}
        XCTAssertEqual(channel.commands.count, 1, "a timeout is never retried in the other shell")
    }

    func testKnownPlatformPicksTheShellWithoutFallback() async throws {
        let windows = ScriptedGitChannel { command in
            guard command.hasPrefix("powershell") else { throw SidebandError.commandFailed(status: 1, output: "", stderr: "unexpected") }
            return SidebandCommandResult(output: "main\r\n", status: 0, stderr: "")
        }
        let onWindows = M5GitRemoteClient(channel: windows, platform: { .windows })
        let branch = try await onWindows.currentBranch(root: #"C:\repo"#)
        XCTAssertEqual(branch, "main")
        XCTAssertEqual(windows.commands.count, 1)
        XCTAssertTrue(windows.commands[0].hasPrefix("powershell"), "a known Windows host runs PowerShell first and only")

        let posix = ScriptedGitChannel { _ in
            throw SidebandError.commandFailed(status: 127, output: "", stderr: "sh: git: command not found")
        }
        let onPosix = M5GitRemoteClient(channel: posix, platform: { .posix })
        do {
            _ = try await onPosix.fetch(root: "/srv/app")
            XCTFail("no git on the host")
        } catch let error as GitCommandError {
            XCTAssertTrue(error.message.contains("git: command not found"), error.message)
        }
        XCTAssertEqual(posix.commands.count, 1, "a known POSIX host never tries PowerShell")
    }

    func testRemoteClientFallsBackToPowerShellOnWindowsAndReportsFailures() async throws {
        let channel = ScriptedGitChannel { command in
            if command.hasPrefix("powershell") {
                let script = GitQuoting.decodePowerShell(command)
                if script.contains("rev-parse --abbrev-ref HEAD") { return SidebandCommandResult(output: "feature/x\r\n", status: 0, stderr: "") }
                if script.contains(" push 2>&1") {
                    throw SidebandError.commandFailed(status: 1, output: "", stderr: "fatal: The current branch has no upstream branch.")
                }
                return SidebandCommandResult(output: "", status: 0, stderr: "")
            }
            throw SidebandError.commandFailed(status: 127, output: "", stderr: "'cd' is not recognized")
        }
        let remote = M5GitRemoteClient(channel: channel)
        let branch = try await remote.currentBranch(root: #"C:\Users\Example\repo"#)
        XCTAssertEqual(branch, "feature/x")
        let windows = channel.commands.filter { $0.hasPrefix("powershell") }.map(GitQuoting.decodePowerShell)
        XCTAssertTrue(windows.contains { $0.contains(#"git -C 'C:\Users\Example\repo' rev-parse --abbrev-ref HEAD"#) }, "\(windows)")
        do {
            _ = try await remote.push(root: #"C:\Users\Example\repo"#)
            XCTFail("push without an upstream fails")
        } catch let error as GitCommandError {
            XCTAssertTrue(error.message.contains("no upstream"), error.message)
        }
    }
}
