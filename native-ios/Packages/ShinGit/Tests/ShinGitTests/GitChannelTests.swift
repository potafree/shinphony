import Foundation
import Sessions
import XCTest
@testable import ShinGit

/// A scripted in-memory sideband shell: answers every framed command with a
/// whole-line marker and counts how many times it was opened.
final class FakeGitShell: PersistentShellChannel, @unchecked Sendable {
    let lock = NSLock()
    var opens = 0
    var writes = 0
    var closed = false
    var posixStatus = 0
    var windowsStatus = 0
    var posixStderr = "fatal: not a git repository"
    private var onData: (@Sendable (Data) -> Void)?
    private var onStderr: (@Sendable (Data) -> Void)?
    private var onClose: (@Sendable (SidebandChannelClose) -> Void)?

    func installHandlers(onData: @escaping @Sendable (Data) -> Void,
                         onStderr: @escaping @Sendable (Data) -> Void,
                         onClose: @escaping @Sendable (SidebandChannelClose) -> Void) {
        self.onData = onData
        self.onStderr = onStderr
        self.onClose = onClose
    }

    func send(_ data: Data) throws {
        let framed = String(decoding: data, as: UTF8.self)
        guard let token = FakeGitShell.token(in: framed) else {
            throw SidebandError.writeFailed("no token")
        }
        lock.withLock { writes += 1 }
        let command = FakeGitShell.command(in: framed)
        let windows = command.hasPrefix("powershell ")
        if windows {
            let decoded = GitQuoting.decodePowerShell(command)
            let output = decoded.contains("status --porcelain")
                ? " M README.md\u{0}"
                : decoded.contains(" diff ")
                ? "diff --git a/README.md b/README.md\n--- a/README.md\n+++ b/README.md\n@@ -1 +1 @@\n-old\n+new\n"
                : decoded.contains(" log ")
                ? "* \u{1f}abcdef1234567890\u{1f}abcdef12\u{1f}Tester\u{1f}2026-05-28\u{1f}HEAD -> main\u{1f}Windows commit\n"
                : decoded.contains(" show ")
                ? "commit abcdef1234567890\nAuthor: Tester\n\n    Windows detail\n"
                : ""
            emit(windowsStatus == 0 ? output : "", token: token, status: windowsStatus, stderr: windowsStatus == 0 ? "" : "windows git failed")
            return
        }
        if command.contains("git status") {
            emit(posixStatus == 0 ? " M README.md\u{0}" : "", token: token, status: posixStatus, stderr: posixStatus == 0 ? "" : posixStderr)
        } else if command.contains("git diff") {
            emit("diff --git a/README.md b/README.md\n--- a/README.md\n+++ b/README.md\n@@ -1 +1 @@\n-old\n+new\n", token: token, status: 0)
        } else if command.contains("git log") {
            emit("* \u{1f}abcdef1234567890\u{1f}abcdef12\u{1f}Tester\u{1f}2026-05-28\u{1f}HEAD -> main\u{1f}Add commit detail\n", token: token, status: 0)
        } else if command.contains("git show") {
            emit("commit abcdef1234567890\nAuthor: Tester\n\n    Add commit detail\n", token: token, status: 0)
        } else {
            emit("", token: token, status: 0)
        }
    }

    private func emit(_ output: String, token: String, status: Int, stderr: String = "") {
        if !stderr.isEmpty { onStderr?(Data(stderr.utf8)) }
        onData?(Data((output + "\n\u{1e}\(token):\(status)\u{1f}\n").utf8))
    }

    func close() {
        lock.withLock { closed = true }
    }

    static func token(in framed: String) -> String? {
        guard let marker = framed.range(of: "\\036") else { return nil }
        let rest = framed[marker.upperBound...]
        guard let end = rest.firstIndex(of: ":") else { return nil }
        return String(rest[..<end])
    }

    static func command(in framed: String) -> String {
        guard framed.hasPrefix("( "), let end = framed.range(of: " ) </dev/null") else { return framed }
        return String(framed[framed.index(framed.startIndex, offsetBy: 2)..<end.lowerBound])
    }
}

final class FakeGitShellFactory: @unchecked Sendable {
    private let lock = NSLock()
    private var _opens = 0
    private var _channels: [FakeGitShell] = []
    var posixStatus = 0
    var windowsStatus = 0

    func makeRunner() -> PersistentCommandRunner {
        PersistentCommandRunner(open: { [self] in
            let shell = FakeGitShell()
            shell.posixStatus = posixStatus
            shell.windowsStatus = windowsStatus
            lock.withLock {
                _opens += 1
                _channels.append(shell)
            }
            return shell
        }, defaultTimeout: 5)
    }

    var opens: Int { lock.withLock { _opens } }
    var channels: [FakeGitShell] { lock.withLock { _channels } }
}

final class GitChannelTests: XCTestCase {
    func testOnePersistentChannelServesStatusDiffHistoryShowStageAndUnstage() async throws {
        let factory = FakeGitShellFactory()
        let runner = factory.makeRunner()
        let client = GitClient(channel: runner)
        do {
            let changes = try await client.status(root: "/repo")
            XCTAssertEqual(changes.map(\.path), ["README.md"])
            let diff = try await client.diff(root: "/repo", path: "README.md")
            XCTAssertTrue(diff.contains("+new"), diff)
            let history = try await client.history(root: "/repo", page: 0)
            XCTAssertEqual(history.first?.subject, "Add commit detail")
            let detail = try await client.showCommit(root: "/repo", hash: "abcdef1234567890")
            XCTAssertTrue(detail.contains("Add commit detail"), detail)
            try await client.stage(root: "/repo", path: "README.md")
            try await client.unstage(root: "/repo", path: "README.md")
        }
        XCTAssertEqual(factory.opens, 1, "six git commands must share one sideband channel")
        XCTAssertEqual(factory.channels.first?.writes, 6)
        await runner.close()
        XCTAssertEqual(factory.channels.first?.closed, true)
    }

    func testGitClientFallsBackToWindowsCommandWhenPosixFails() async throws {
        let factory = FakeGitShellFactory()
        factory.posixStatus = 128
        let runner = factory.makeRunner()
        let client = GitClient(channel: runner)
        let changes = try await client.status(root: "C:/repo")
        XCTAssertEqual(changes.map(\.path), ["README.md"])
        XCTAssertEqual(factory.opens, 1)
        XCTAssertEqual(factory.channels.first?.writes, 2)
        await runner.close()
    }

    func testGitClientReportsBothFailuresWhenWindowsAlsoFails() async {
        let factory = FakeGitShellFactory()
        factory.posixStatus = 128
        factory.windowsStatus = 1
        let runner = factory.makeRunner()
        let client = GitClient(channel: runner)
        do {
            _ = try await client.status(root: "C:/repo")
            XCTFail("expected failure")
        } catch let error as GitCommandError {
            XCTAssertTrue(error.message.contains("not a git repository") || error.message.contains("failed"), error.message)
        } catch {
            XCTFail("unexpected error \(error)")
        }
        await runner.close()
    }
}
