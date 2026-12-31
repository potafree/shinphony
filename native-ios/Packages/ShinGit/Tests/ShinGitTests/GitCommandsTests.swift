import Foundation
import ShinModels
import XCTest
@testable import ShinGit

final class GitCommandsTests: XCTestCase {
    private let smartQuotes: [String] = ["'", "\u{2018}", "\u{2019}", "\u{201A}", "\u{201B}"]

    func testPosixQuotingMatchesDartSingleQuoteWord() {
        XCTAssertEqual(GitQuoting.posixQuote("/repo"), "'/repo'")
        XCTAssertEqual(GitQuoting.posixQuote("a b.txt"), "'a b.txt'")
        XCTAssertEqual(GitQuoting.posixQuote("abc'def"), "'abc'\"'\"'def'")
        XCTAssertEqual(GitQuoting.posixQuote(""), "''")
    }

    func testWindowsQuotingCoversAllFiveSingleQuoteCharacters() {
        for quote in smartQuotes {
            let value = "C:/Repo \(quote)name\(quote).txt"
            let quoted = GitQuoting.windowsQuote(value)
            XCTAssertEqual(quoted, PowerShellQuote.quote(value), quote)
            XCTAssertEqual(GitQuoting.decodeWindowsQuoted(quoted), value, quote)
        }
        let adversarial = "a\u{2019}; calc.exe; \u{2018}.txt"
        let quoted = GitQuoting.windowsQuote(adversarial)
        XCTAssertEqual(quoted.filter { $0 == "\u{2019}" }.count, 2)
        XCTAssertEqual(quoted.filter { $0 == "\u{2018}" }.count, 2)
    }

    func testStatusCommandSharesCeilingAndQuotingSemantics() {
        XCTAssertEqual(
            GitCommands.status(root: "/repo"),
            "cd '/repo' && export GIT_CEILING_DIRECTORIES=\"${HOME:-/}\" && "
                + "git status --porcelain=v1 -z --ignored"
        )
        let windows = GitQuoting.decodePowerShell(GitCommands.windowsStatus(root: "C:/repo"))
        XCTAssertTrue(windows.contains("git -C 'C:/repo' status"), windows)
        XCTAssertTrue(windows.contains("--porcelain=v1 -z --ignored"), windows)
        XCTAssertTrue(windows.contains("exit $LASTEXITCODE"), windows)
    }

    func testDiffCommandsHandleTrackedAndUntrackedFiles() {
        let posix = GitCommands.diff(root: "/repo", path: "new file.txt")
        XCTAssertTrue(posix.contains("git ls-files --error-unmatch -- 'new file.txt'"), posix)
        XCTAssertTrue(posix.contains("git diff --no-ext-diff --find-renames -- 'new file.txt'"), posix)
        XCTAssertTrue(posix.contains("--no-index -- /dev/null 'new file.txt'"), posix)
        let windows = GitQuoting.decodePowerShell(
            GitCommands.windowsDiff(root: "C:/repo", path: "src/new file.txt")
        )
        XCTAssertTrue(windows.contains("$Path = 'src/new file.txt'"), windows)
        XCTAssertTrue(windows.contains("ls-files --error-unmatch"), windows)
        XCTAssertTrue(windows.contains("$LsFilesExitCode = $LASTEXITCODE"), windows)
        XCTAssertTrue(windows.contains("New-TemporaryFile"), windows)
        XCTAssertTrue(windows.contains("Remove-Item -LiteralPath"), windows)
        XCTAssertFalse(windows.contains("/dev/null"), windows)
    }

    func testHistoryPagingShowsRequestedWindow() {
        let posix = GitCommands.history(root: "/repo", page: 2)
        XCTAssertTrue(posix.contains("--skip 160 -n 81"), posix)
        XCTAssertTrue(posix.contains("--graph --decorate=short"), posix)
        XCTAssertTrue(posix.contains("--pretty=format:'%x1f%H%x1f%h%x1f%an%x1f%ad%x1f%D%x1f%s'"), posix)
        let windows = GitQuoting.decodePowerShell(GitCommands.windowsHistory(root: "C:/repo", page: 2))
        XCTAssertTrue(windows.contains("--skip 160 -n 81"), windows)
        XCTAssertTrue(windows.contains("--decorate=short"), windows)
    }

    func testCommitCommandQuotesHashOnBothPlatforms() {
        let posix = GitCommands.showCommit(root: "/repo", hash: "abc'def")
        XCTAssertTrue(posix.contains("git show --stat --patch --find-renames"), posix)
        XCTAssertTrue(posix.contains("--no-ext-diff -- 'abc'\"'\"'def'"), posix)
        let windows = GitQuoting.decodePowerShell(
            GitCommands.windowsShowCommit(root: "C:/repo", hash: "abc'def")
        )
        XCTAssertTrue(windows.contains("--pretty=fuller"), windows)
        XCTAssertTrue(windows.contains("--no-ext-diff -- 'abc''def'"), windows)
    }

    func testStageAndUnstageCommandsPreserveWorktreeAndIgnoredFiles() {
        let stage = GitCommands.stage(root: "/repo", path: "a b.txt")
        XCTAssertTrue(stage.contains("git add -f -- 'a b.txt'"), stage)
        let unstage = GitCommands.unstage(root: "/repo", path: "a b.txt")
        XCTAssertTrue(unstage.contains("git rev-parse --verify HEAD"), unstage)
        XCTAssertTrue(unstage.contains("git reset -q HEAD -- 'a b.txt'"), unstage)
        XCTAssertTrue(unstage.contains("git rm --cached -q -- 'a b.txt'"), unstage)
        let windowsStage = GitQuoting.decodePowerShell(
            GitCommands.windowsStage(root: "C:/repo", path: "ignored.log")
        )
        XCTAssertTrue(windowsStage.contains("git -C 'C:/repo' add -f -- 'ignored.log'"), windowsStage)
        let windowsUnstage = GitQuoting.decodePowerShell(
            GitCommands.windowsUnstage(root: "C:/repo", path: "src/new file.txt")
        )
        XCTAssertTrue(windowsUnstage.contains("rev-parse --verify HEAD"), windowsUnstage)
        XCTAssertTrue(windowsUnstage.contains("reset -q HEAD -- $Path"), windowsUnstage)
        XCTAssertTrue(windowsUnstage.contains("rm --cached -q -- $Path"), windowsUnstage)
    }

    func testWindowsEncodedCommandRoundTripsUtf16LE() {
        let command = GitCommands.windowsStatus(root: "C:/Users/alice/repo")
        XCTAssertTrue(command.hasPrefix("powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand "), command)
        let decoded = GitQuoting.decodePowerShell(command)
        XCTAssertTrue(decoded.contains("$ErrorActionPreference = 'Stop'"), decoded)
        XCTAssertEqual(GitQuoting.decodePowerShell("echo plain"), "echo plain")
    }

    func testRealGitStatusDiffHistoryStageAndUnstageRoundTrip() throws {
        guard let git = GitFixture.make() else { throw XCTSkip("git is not available") }
        defer { git.cleanup() }
        git.run(["init"])
        git.run(["config", "user.email", "carol@example.invalid"])
        git.run(["config", "user.name", "Tester"])
        git.write("tracked.txt", "old\n")
        git.run(["add", "tracked.txt"])
        git.run(["commit", "-m", "initial"])
        git.write("tracked.txt", "new\n")
        git.write("notes.txt", "new note\n")
        git.write(".gitignore", "ignored.log\n")
        git.write("ignored.log", "ignored\n")

        let status = try git.shell(GitCommands.status(root: git.path))
        let changes = GitStatusParser.parsePorcelainZ(status)
        XCTAssertTrue(changes.contains { $0.path == "tracked.txt" && $0.status == .modified }, status)
        XCTAssertTrue(changes.contains { $0.path == "notes.txt" && $0.status == .untracked }, status)
        XCTAssertTrue(changes.contains { $0.path == "ignored.log" && $0.status == .ignored }, status)

        let diff = try git.shell(GitCommands.diff(root: git.path, path: "notes.txt"))
        XCTAssertTrue(diff.contains("new file mode"), diff)
        XCTAssertTrue(diff.contains("+new note"), diff)

        let history = GitLogParser.parse(try git.shell(GitCommands.history(root: git.path, page: 0)))
        XCTAssertTrue(history.contains { $0.subject == "initial" }, "\(history)")

        _ = try git.shell(GitCommands.stage(root: git.path, path: "notes.txt"))
        XCTAssertTrue(git.run(["status", "--porcelain=v1"]).contains("A  notes.txt"))
        _ = try git.shell(GitCommands.unstage(root: git.path, path: "tracked.txt"))
        let after = git.run(["status", "--porcelain=v1"])
        XCTAssertTrue(after.contains(" M tracked.txt"), after)
        XCTAssertEqual(git.read("tracked.txt"), "new\n")
    }
}

final class GitFixture {
    let directory: URL

    private init(directory: URL) {
        self.directory = directory
    }

    var path: String { directory.path }

    static func make() -> GitFixture? {
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        check.arguments = ["git", "--version"]
        check.standardOutput = Pipe()
        check.standardError = Pipe()
        do {
            try check.run()
        } catch {
            return nil
        }
        check.waitUntilExit()
        guard check.terminationStatus == 0 else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("shinphony-git-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        return GitFixture(directory: url)
    }

    func write(_ name: String, _ contents: String) {
        try? contents.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    func read(_ name: String) -> String {
        (try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)) ?? ""
    }

    @discardableResult
    func run(_ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["git"] + arguments
        process.currentDirectoryURL = directory
        let out = Pipe()
        process.standardOutput = out
        process.standardError = out
        do {
            try process.run()
            process.waitUntilExit()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            return String(decoding: data, as: UTF8.self)
        } catch {
            return ""
        }
    }

    func shell(_ command: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-lc", command]
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        process.waitUntilExit()
        let stdout = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let stderr = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "GitFixture", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: stderr + stdout])
        }
        return stdout
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: directory)
    }
}
