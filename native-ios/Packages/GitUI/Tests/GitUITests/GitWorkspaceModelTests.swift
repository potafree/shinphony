import Foundation
import ShinGit
import XCTest
@testable import GitUI

final class FakeGitService: GitServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var statusContinuations: [CheckedContinuation<Void, Never>] = []

    var statusResult: [GitFileChange] = []
    var historyResult: [GitCommit] = []
    var diffResult = ""
    var detailResult = ""
    var statusError: Error?
    var stageError: Error?
    var holdStatus = false
    var statusRoots: [String] = []
    var historyRoots: [String] = []
    var diffPaths: [String] = []
    var shownHashes: [String] = []
    var stagedPaths: [String] = []
    var unstagedPaths: [String] = []
    var statusCalls = 0
    var historyCalls = 0
    var diffCalls = 0

    func releaseStatus() {
        let pending = lock.withLock {
            let values = statusContinuations
            statusContinuations = []
            return values
        }
        pending.forEach { $0.resume() }
    }

    func status(root: String) async throws -> [GitFileChange] {
        lock.withLock {
            statusCalls += 1
            statusRoots.append(root)
        }
        if holdStatus {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lock.withLock { statusContinuations.append(continuation) }
            }
        }
        if let statusError { throw statusError }
        return statusResult
    }

    func diff(root: String, path: String) async throws -> String {
        lock.withLock {
            diffCalls += 1
            diffPaths.append(path)
        }
        return diffResult
    }

    func history(root: String, page: Int, pageSize: Int) async throws -> [GitCommit] {
        lock.withLock {
            historyCalls += 1
            historyRoots.append(root)
        }
        if page == 0 { return Array(historyResult.prefix(pageSize + 1)) }
        let start = page * pageSize
        guard start < historyResult.count else { return [] }
        return Array(historyResult[start..<min(start + pageSize + 1, historyResult.count)])
    }

    func showCommit(root: String, hash: String) async throws -> String {
        lock.withLock { shownHashes.append(hash) }
        return detailResult
    }

    func stage(root: String, path: String) async throws {
        if let stageError { throw stageError }
        lock.withLock { stagedPaths.append(path) }
    }

    func unstage(root: String, path: String) async throws {
        lock.withLock { unstagedPaths.append(path) }
    }
}

@MainActor
final class GitWorkspaceModelTests: XCTestCase {
    private func change(_ path: String, _ index: String = " ", _ worktree: String = "M") -> GitFileChange {
        GitFileChange(path: path, index: index, worktree: worktree)
    }

    private func commit(_ n: Int, subject: String? = nil) -> GitCommit {
        GitCommit(
            hash: String(format: "%040x", n),
            author: "Tester",
            date: "2026-05-28",
            subject: subject ?? "Commit \(n)",
            decorations: n == 0 ? "HEAD -> main" : "",
            graph: "* "
        )
    }

    private func eventually(_ condition: @escaping @MainActor () -> Bool, timeout: TimeInterval = 5) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("condition not met within \(timeout)s")
    }

    func testOpensCommitDetailFromHistory() async {
        let service = FakeGitService()
        let first = commit(1, subject: "Add commit detail")
        service.historyResult = [first]
        service.diffResult = """
        diff --git a/README.md b/README.md
        --- a/README.md
        +++ b/README.md
        @@ -1 +1,2 @@
         # Shinphony
        +detail
        """
        service.detailResult = """
        commit \(first.hash)
        Author: Tester <carol@example.invalid>
        AuthorDate: 2026-05-28

            Add commit detail

         README.md | 2 ++
         1 file changed, 2 insertions(+)

        diff --git a/README.md b/README.md
        --- a/README.md
        +++ b/README.md
        @@ -1 +1,2 @@
         # Shinphony
        +detail
        """
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        model.setMode(.history)
        XCTAssertEqual(model.history.map(\.subject), ["Add commit detail"])
        XCTAssertEqual(model.modeStatus, "1 commits loaded at /repo")
        await model.selectCommit(first)
        XCTAssertEqual(service.shownHashes, [first.hash])
        XCTAssertEqual(model.plainDetailText, service.detailResult)
        XCTAssertEqual(model.diffMessage, "\(first.shortHash) at /repo")
        let lines = GitCommitDetailLine.parse(model.plainDetailText)
        XCTAssertEqual(lines.first?.kind, .commit)
        XCTAssertTrue(lines.contains { $0.kind == .added && $0.text == "+detail" })
    }

    func testCopiesCommitHashFromHistoryActions() async {
        let service = FakeGitService()
        let first = commit(1)
        service.historyResult = [first]
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        let status = model.copyCommitHash(first)
        XCTAssertEqual(status, "Copied \(first.shortHash)")
        XCTAssertEqual(model.selectedCommit?.hash, first.hash)
    }

    func testLoadsMoreCommitHistoryPages() async {
        let service = FakeGitService()
        service.historyResult = (0...80).map { commit($0) }
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        await model.loadHistory(reset: true)
        XCTAssertEqual(model.history.count, 80)
        XCTAssertTrue(model.historyHasMore)
        XCTAssertEqual(model.historyStatus, "80 commits loaded at /repo")
        await model.loadHistory(reset: false)
        XCTAssertEqual(model.history.count, 81)
        XCTAssertFalse(model.historyHasMore)
        XCTAssertEqual(model.historyStatus, "81 commits loaded at /repo")
    }

    func testSwitchesBetweenChangesAndHistoryModes() async {
        let service = FakeGitService()
        service.statusResult = [change("README.md")]
        service.historyResult = [commit(1, subject: "History commit")]
        service.diffResult = "diff --git a/README.md b/README.md\n--- a/README.md\n+++ b/README.md\n@@ -1 +1 @@\n-old\n+new\n"
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        XCTAssertEqual(model.mode, .changes)
        XCTAssertEqual(model.modeStatus, "1 changed files")
        XCTAssertEqual(model.selectedChange?.path, "README.md")

        model.setMode(.history)
        XCTAssertEqual(model.mode, .history)
        XCTAssertNil(model.selectedChange)
        XCTAssertEqual(model.modeStatus, "1 commits loaded at /repo")
        XCTAssertEqual(model.diffMessage, "Select a commit")

        model.setMode(.changes)
        XCTAssertEqual(model.mode, .changes)
        XCTAssertNil(model.selectedCommit)
        XCTAssertEqual(model.changes.first?.path, "README.md")
        XCTAssertEqual(model.diffMessage, "No file selected")
    }

    func testShowsCopiedUnmergedAndIgnoredStatuses() async {
        let service = FakeGitService()
        service.statusResult = [
            change("copied.txt", "C", " "),
            change("conflicted.txt", "U", "U"),
            change("ignored.txt", "!", "!"),
        ]
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        XCTAssertEqual(model.changes.map(\.displayStatus), ["C", "UU", "!!"])
        XCTAssertEqual(model.changes.map(\.status), [.copied, .unmerged, .ignored])
        XCTAssertEqual(model.modeStatus, "3 changed files")
    }

    func testStatusRefreshAlsoRefreshesHistoryInBackground() async {
        let service = FakeGitService()
        service.statusResult = [change("README.md")]
        service.historyResult = [commit(1, subject: "Background refreshed history")]
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        XCTAssertEqual(service.statusRoots, ["/repo"])
        XCTAssertEqual(service.historyRoots, ["/repo"])
        XCTAssertEqual(model.mode, .changes)
        XCTAssertEqual(model.history.first?.subject, "Background refreshed history")
        XCTAssertEqual(model.historyStatus, "1 commits loaded at /repo")
    }

    func testSerializesAutomaticWorkspaceRefresh() async {
        let service = FakeGitService()
        service.holdStatus = true
        service.statusResult = [change("README.md")]
        service.historyResult = []
        service.diffResult = "diff --git a/README.md b/README.md\n--- a/README.md\n+++ b/README.md\n@@ -1 +1 @@\n-old\n+serialized refresh\n"
        let model = GitWorkspaceModel(service: service, root: "/repo")
        let first = Task { await model.loadWorkspace() }
        await eventually { service.statusCalls == 1 }
        let second = Task { await model.loadWorkspace() }
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(service.statusCalls, 1)
        service.releaseStatus()
        await first.value
        await second.value
        XCTAssertEqual(service.statusCalls, 1)
        XCTAssertEqual(service.historyCalls, 1)
        XCTAssertFalse(model.workspaceLoading)
        XCTAssertTrue(model.diff?.files.isEmpty == false)
    }

    func testClearsSelectedDiffAfterStagingRemovesFile() async {
        let service = FakeGitService()
        service.statusResult = [change("README.md")]
        service.diffResult = "diff --git a/README.md b/README.md\n--- a/README.md\n+++ b/README.md\n@@ -1 +1 @@\n-old\n+new\n"
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        service.statusResult = []
        await model.stageSelected()
        XCTAssertEqual(service.stagedPaths, ["README.md"])
        XCTAssertNil(model.selectedChange)
        XCTAssertNil(model.diff)
        XCTAssertEqual(model.modeStatus, "0 changed files")
        XCTAssertEqual(model.diffMessage, "No changed files")
    }

    func testUnstagesAlreadyStagedFile() async {
        let service = FakeGitService()
        service.statusResult = [change("README.md", "M", " ")]
        service.diffResult = "diff --git a/README.md b/README.md\n--- a/README.md\n+++ b/README.md\n@@ -1 +1 @@\n-old\n+new\n"
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        XCTAssertTrue(model.selectedChange?.isStaged == true)
        await model.unstageSelected()
        XCTAssertEqual(service.unstagedPaths, ["README.md"])
    }

    func testReportsStagingProgressAndErrors() async {
        let service = FakeGitService()
        service.statusResult = [change("README.md")]
        service.diffResult = "diff --git a/README.md b/README.md\n--- a/README.md\n+++ b/README.md\n@@ -1 +1 @@\n-old\n+new\n"
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        service.stageError = NSError(domain: "git", code: 1, userInfo: [NSLocalizedDescriptionKey: "git add failed"])
        service.statusResult = []
        await model.stageSelected()
        XCTAssertEqual(service.stagedPaths, [])
        XCTAssertTrue(model.modeStatus.contains("git add failed"), model.modeStatus)
        XCTAssertEqual(model.changes.map(\.path), ["README.md"])
        XCTAssertNotNil(model.selectedChange)
    }

    func testShowsStatusPlaceholderForEmptyFileDiff() async {
        let service = FakeGitService()
        service.statusResult = [change("src/main.dart", "M", " ")]
        service.diffResult = ""
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        XCTAssertNil(model.diff)
        XCTAssertTrue(model.plainDetailText.contains("M  src/main.dart"), model.plainDetailText)
        XCTAssertTrue(model.plainDetailText.contains("No unified diff is available"), model.plainDetailText)
        XCTAssertEqual(model.diffMessage, "")
    }

    func testShowsStatusPlaceholderForModeOnlyDiff() async {
        let service = FakeGitService()
        service.statusResult = [change("script.sh", "M", " ")]
        service.diffResult = "diff --git a/script.sh b/script.sh\nold mode 100644\nnew mode 100755\n"
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        XCTAssertNil(model.diff)
        XCTAssertTrue(model.plainDetailText.contains("M  script.sh"), model.plainDetailText)
        XCTAssertFalse(model.plainDetailText.contains("old mode 100644"))
    }

    func testAutoSelectsFirstChangedFileAfterStatusLoad() async {
        let service = FakeGitService()
        service.statusResult = [change("README.md"), change("notes.txt")]
        service.diffResult = "diff --git a/README.md b/README.md\n--- a/README.md\n+++ b/README.md\n@@ -1 +1 @@\n-old\n+new\n"
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadStatus()
        XCTAssertEqual(service.diffPaths, ["README.md"])
        XCTAssertEqual(model.selectedChange?.path, "README.md")
        XCTAssertEqual(model.changes.first?.changeSummary, "+1 -1")
    }

    func testMissingAuthorizationBlocksStatusLoad() async {
        let service = FakeGitService()
        service.statusResult = [change("README.md")]
        let model = GitWorkspaceModel(service: service, root: "/repo", authorize: { false })
        await model.loadWorkspace()
        XCTAssertEqual(service.statusCalls, 0)
        XCTAssertEqual(service.historyCalls, 0)
        XCTAssertEqual(model.modeStatus, "Load git status.")
    }

    func testOpensDiffAndCommitDetailDetailsOnMobile() async {
        let service = FakeGitService()
        let first = commit(1)
        service.statusResult = [change("README.md")]
        service.historyResult = [first]
        service.diffResult = "diff --git a/README.md b/README.md\n--- a/README.md\n+++ b/README.md\n@@ -1 +1 @@\n-old\n+mobile\n"
        service.detailResult = "commit \(first.hash)\nAuthor: Mobile Tester\n\n    Mobile detail\n"
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        await model.selectChange(change("README.md"), presentDetail: true)
        XCTAssertTrue(model.detailRequested)
        XCTAssertEqual(model.diff?.files.first?.displayPath, "README.md")
        model.dismissDetail()
        XCTAssertFalse(model.detailRequested)
        model.setMode(.history)
        await model.selectCommit(first, presentDetail: true)
        XCTAssertTrue(model.detailRequested)
        XCTAssertTrue(model.plainDetailText.contains("Mobile detail"))
    }

    func testDetectsAndAppliesRemoteRootPresets() async {
        let service = FakeGitService()
        service.statusResult = [change("README.md")]
        let model = GitWorkspaceModel(service: service, root: "/repo")
        model.setPathOptions(GitRootOption.presets(
            tmuxDirectory: "/repo/tmux",
            terminalDirectory: "/repo/terminal",
            workspacePath: "/repo"
        ))
        XCTAssertEqual(model.pathOptions.map(\.label), ["tmux", "Terminal", "Workspace", "Root"])
        await model.applyRootOption(model.pathOptions[1])
        XCTAssertEqual(model.root, "/repo/terminal")
        XCTAssertEqual(service.statusRoots.last, "/repo/terminal")
    }

    func testAppliesWindowsTerminalDirectoryRootPreset() async {
        let service = FakeGitService()
        service.statusResult = [change("README.md")]
        let model = GitWorkspaceModel(service: service, root: #"C:\Users\tester\repo"#)
        model.setPathOptions(GitRootOption.presets(
            terminalDirectory: #"C:\Users\tester\repo\src"#
        ))
        await model.applyRootOption(model.pathOptions[0])
        XCTAssertEqual(model.root, #"C:\Users\tester\repo\src"#)
        XCTAssertEqual(service.statusRoots, [#"C:\Users\tester\repo\src"#])
        XCTAssertEqual(service.historyRoots, [#"C:\Users\tester\repo\src"#])
        XCTAssertEqual(model.parentRoot, #"C:\Users\tester\repo"#)
    }

    func testShowsEmptyHistoryPlaceholder() async {
        let service = FakeGitService()
        service.historyResult = []
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        model.setMode(.history)
        XCTAssertTrue(model.history.isEmpty)
        XCTAssertEqual(model.modeStatus, "No commits found at /repo")
        XCTAssertEqual(model.emptyTitle, "No History")
        XCTAssertEqual(model.diffMessage, "No commit selected")
    }

    func testDirectoryMenuSetsFilesAndGitRoots() {
        let handoff = GitRootHandoff.fromDirectoryMenu(directory: "/home/tester/repo/src", isWindows: false)
        XCTAssertEqual(handoff.filesRoot, "/home/tester/repo/src")
        XCTAssertEqual(handoff.gitRoot, "/home/tester/repo/src")
    }

    func testDirectoryMenuKeepsWindowsGitRootPath() {
        let handoff = GitRootHandoff.fromDirectoryMenu(
            directory: #"C:\Users\tester\repo\src"#,
            isWindows: true
        )
        XCTAssertEqual(handoff.gitRoot, #"C:\Users\tester\repo\src"#)
        XCTAssertFalse(handoff.gitRoot.contains("/"))
    }
}
