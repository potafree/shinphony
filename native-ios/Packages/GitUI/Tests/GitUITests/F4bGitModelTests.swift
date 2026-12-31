import Foundation
import ShinGit
import XCTest
@testable import GitUI

private final class F4bGitService: GitServicing, @unchecked Sendable {
    var changes: [GitFileChange] = []
    var statusCalls = 0
    var staged: [String] = []
    var unstaged: [String] = []
    var failOn: String?

    func status(root: String) async throws -> [GitFileChange] {
        statusCalls += 1
        return changes
    }
    func diff(root: String, path: String) async throws -> String { "" }
    func history(root: String, page: Int, pageSize: Int) async throws -> [GitCommit] { [] }
    func showCommit(root: String, hash: String) async throws -> String { "" }
    func stage(root: String, path: String) async throws {
        if path == failOn { throw NSError(domain: "git", code: 1, userInfo: [NSLocalizedDescriptionKey: "locked"]) }
        staged.append(path)
    }
    func unstage(root: String, path: String) async throws { unstaged.append(path) }
}

/// F4b (#754, B11): staged and unstaged changes are separate groups, each with an "all" action.
@MainActor
final class F4bGitModelTests: XCTestCase {
    private func model() async -> (GitWorkspaceModel, F4bGitService) {
        let service = F4bGitService()
        service.changes = [
            GitFileChange(path: "README.md", index: " ", worktree: "M"),
            GitFileChange(path: "src/new.swift", index: "A", worktree: " "),
            GitFileChange(path: "notes.txt", index: "?", worktree: "?"),
            GitFileChange(path: "both.swift", index: "M", worktree: "M"),
        ]
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        return (model, service)
    }

    func testChangesSplitIntoStagedAndUnstaged() async {
        let (model, _) = await model()
        XCTAssertEqual(model.stagedChanges.map(\.path), ["src/new.swift", "both.swift"])
        XCTAssertEqual(model.unstagedChanges.map(\.path), ["README.md", "notes.txt"])
    }

    func testStageAllStagesEveryUnstagedFileAndRefreshesOnce() async {
        let (model, service) = await model()
        let before = service.statusCalls
        await model.stageAll()
        XCTAssertEqual(service.staged, ["README.md", "notes.txt"])
        XCTAssertEqual(service.statusCalls, before + 1, "one status refresh, not one per file")
    }

    func testUnstageAllUnstagesEveryStagedFile() async {
        let (model, service) = await model()
        let before = service.statusCalls
        await model.unstageAll()
        XCTAssertEqual(service.unstaged, ["src/new.swift", "both.swift"])
        XCTAssertEqual(service.statusCalls, before + 1)
    }

    func testStageAllStopsAtTheFirstFailureAndSaysWhy() async {
        let (model, service) = await model()
        service.failOn = "notes.txt"
        await model.stageAll()
        XCTAssertEqual(service.staged, ["README.md"])
        XCTAssertTrue(model.statusLineText.contains("locked"), model.statusLineText)
    }
}
