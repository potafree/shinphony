import Foundation
import ShinGit
import XCTest
@testable import GitUI

private final class RemoteFakeGitService: GitServicing, GitRemoteServicing, @unchecked Sendable {
    var statusResult: [GitFileChange] = []
    var historyResult: [GitCommit] = []
    var diffResult = ""
    var detailResult = ""
    var branch = "main"
    var fetchMessage = "Fetched origin"
    var fetchError: Error?
    var statusCalls = 0
    var branchCalls = 0
    var fetchCalls = 0
    var pullCalls = 0
    var pushCalls = 0

    func status(root: String) async throws -> [GitFileChange] {
        statusCalls += 1
        return statusResult
    }
    func diff(root: String, path: String) async throws -> String { diffResult }
    func history(root: String, page: Int, pageSize: Int) async throws -> [GitCommit] {
        page == 0 ? historyResult : []
    }
    func showCommit(root: String, hash: String) async throws -> String { detailResult }
    func stage(root: String, path: String) async throws {}
    func unstage(root: String, path: String) async throws {}

    func currentBranch(root: String) async throws -> String {
        branchCalls += 1
        return branch
    }
    func fetch(root: String) async throws -> String {
        fetchCalls += 1
        if let fetchError { throw fetchError }
        return fetchMessage
    }
    func pull(root: String) async throws -> String {
        pullCalls += 1
        return "Pulled origin"
    }
    func push(root: String) async throws -> String {
        pushCalls += 1
        return "Pushed origin"
    }
}

private final class PlainGitService: GitServicing, @unchecked Sendable {
    func status(root: String) async throws -> [GitFileChange] { [] }
    func diff(root: String, path: String) async throws -> String { "" }
    func history(root: String, page: Int, pageSize: Int) async throws -> [GitCommit] { [] }
    func showCommit(root: String, hash: String) async throws -> String { "" }
    func stage(root: String, path: String) async throws {}
    func unstage(root: String, path: String) async throws {}
}

@MainActor
final class GitRedesignModelTests: XCTestCase {
    func testRepoNameExtractsLastComponentForPosixWindowsAndTrailingSlash() {
        let service = PlainGitService()
        XCTAssertEqual(GitWorkspaceModel(service: service, root: "/Users/tester/my-app").repoName, "my-app")
        XCTAssertEqual(GitWorkspaceModel(service: service, root: "/repo/").repoName, "repo")
        XCTAssertEqual(GitWorkspaceModel(service: service, root: #"C:\Users\tester\project"#).repoName, "project")
        XCTAssertFalse(GitWorkspaceModel(service: service, root: "/").repoName.isEmpty)
    }

    func testStatusBadgeMapUsesLettersAndTones() {
        XCTAssertEqual(GitStatusBadge(status: .modified), GitStatusBadge(letter: "M", tone: .warning))
        XCTAssertEqual(GitStatusBadge(status: .added), GitStatusBadge(letter: "A", tone: .success))
        XCTAssertEqual(GitStatusBadge(status: .untracked), GitStatusBadge(letter: "A", tone: .success))
        XCTAssertEqual(GitStatusBadge(status: .deleted), GitStatusBadge(letter: "D", tone: .danger))
        XCTAssertEqual(GitStatusBadge(status: .renamed), GitStatusBadge(letter: "R", tone: .neutral))
        XCTAssertEqual(GitStatusBadge(status: .copied), GitStatusBadge(letter: "R", tone: .neutral))
    }

    func testRelativeTimeDescribesTodayYesterdayAndDaysAgo() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 5, day: 30, hour: 12))!
        XCTAssertEqual(GitRelativeTime.describe("2026-05-30", now: now), "Today")
        XCTAssertEqual(GitRelativeTime.describe("2026-05-29", now: now), "Yesterday")
        XCTAssertEqual(GitRelativeTime.describe("2026-05-27", now: now), "3 days ago")
        XCTAssertEqual(GitRelativeTime.describe("not-a-date", now: now), "not-a-date")
    }

    func testRemoteServiceSuppliesBranchAndRemoteActions() async {
        let service = RemoteFakeGitService()
        service.branch = "feature/capsule"
        service.statusResult = [GitFileChange(path: "README.md", index: " ", worktree: "M")]
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        XCTAssertEqual(model.branchName, "feature/capsule")
        XCTAssertEqual(service.branchCalls, 1)

        let statusCallsBefore = service.statusCalls
        await model.performRemote(.fetch)
        XCTAssertEqual(service.fetchCalls, 1)
        XCTAssertEqual(model.remoteStatus, "Fetched origin")
        XCTAssertEqual(service.statusCalls, statusCallsBefore + 1, "fetch refreshes the workspace")

        await model.performRemote(.pull)
        await model.performRemote(.push)
        XCTAssertEqual(service.pullCalls, 1)
        XCTAssertEqual(service.pushCalls, 1)
        XCTAssertEqual(model.remoteStatus, "Pushed origin")

        service.fetchError = NSError(domain: "git", code: 1, userInfo: [NSLocalizedDescriptionKey: "offline"])
        await model.performRemote(.fetch)
        XCTAssertTrue(model.remoteStatus.contains("offline"), model.remoteStatus)
        XCTAssertNil(model.remoteBusy)
    }

    func testManualBranchFallbackAndRemoteMenuTitles() async {
        let model = GitWorkspaceModel(service: PlainGitService(), root: "/repo")
        model.setBranch("develop")
        XCTAssertEqual(model.branchName, "develop")
        XCTAssertEqual(GitRemoteAction.allCases.map(\.title), ["Fetch", "Pull", "Push"])
    }
    func testRefFormatterStripsHeadAndTagPrefixes() {
        XCTAssertEqual(GitCommitRefs.displayNames(from: ["HEAD -> main"]), ["main"])
        XCTAssertEqual(GitCommitRefs.displayNames(from: ["origin/main", "tag: v1.0"]), ["origin/main", "v1.0"])
        XCTAssertEqual(GitCommitRefs.displayNames(from: ["HEAD -> main", "main"]), ["main"])
    }

}
