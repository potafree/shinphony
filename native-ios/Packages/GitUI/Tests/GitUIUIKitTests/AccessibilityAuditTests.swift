#if canImport(UIKit)
import Foundation
import GitUI
import HostRender
import ShinDesign
import ShinGit
import UIKit
import XCTest
@testable import GitUI

private final class AuditGitService: GitServicing, @unchecked Sendable {
    var changes: [GitFileChange] = []
    var commits: [GitCommit] = []
    var diff = ""
    var detail = ""

    func status(root: String) async throws -> [GitFileChange] { changes }
    func diff(root: String, path: String) async throws -> String { diff }
    func history(root: String, page: Int, pageSize: Int) async throws -> [GitCommit] {
        page == 0 ? commits : []
    }
    func showCommit(root: String, hash: String) async throws -> String { detail }
    func stage(root: String, path: String) async throws {}
    func unstage(root: String, path: String) async throws {}
}

@MainActor
final class AccessibilityAuditTests: XCTestCase {
    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    private func diff(_ path: String = "README.md") -> String {
        """
        diff --git a/\(path) b/\(path)
        index 1111111..2222222 100644
        --- a/\(path)
        +++ b/\(path)
        @@ -1,3 +1,4 @@
         # Shinphony
        -old line
        +new line
        +added line
         context line
        """
    }

    private func detail() -> String {
        """
        commit abcdef1234567890abcdef1234567890abcdef12
        Author: Tester <carol@example.invalid>
        AuthorDate: 2026-05-28

            Add commit detail

         README.md | 4 ++--
         1 file changed, 2 insertions(+), 2 deletions(-)

        diff --git a/README.md b/README.md
        index 1111111..2222222 100644
        --- a/README.md
        +++ b/README.md
        @@ -1 +1,3 @@
         # Shinphony
        +detail
        +more
        """
    }

    private func changes() -> [GitFileChange] {
        [
            GitFileChange(path: "README.md", index: " ", worktree: "M", diff: diff()),
            GitFileChange(path: "src/new file.swift", index: "A", worktree: " "),
            GitFileChange(path: "ignored.log", index: "!", worktree: "!"),
        ]
    }

    private func commits() -> [GitCommit] {
        [
            GitCommit(hash: "abcdef1234567890abcdef1234567890abcdef12", author: "Tester", date: "2026-05-28",
                     subject: "Add commit detail", decorations: "HEAD -> main, tag: v1.0", graph: "* "),
            GitCommit(hash: "bbbbbb1234567890abcdef1234567890abcdef12", author: "Tester", date: "2026-05-27",
                     subject: "Refine the Git diff view with a longer subject", graph: "* "),
            GitCommit(hash: "cccccc1234567890abcdef1234567890abcdef12", author: "Other", date: "2026-05-26",
                     subject: "Initial import", decorations: "origin/main", graph: "* "),
        ]
    }

    private func makeVC(
        changes: [GitFileChange] = [],
        commits: [GitCommit] = [],
        diff: String = "",
        detail: String = "",
        theme: ShinTheme = .appDark,
        select: ((GitWorkspaceModel) async -> Void)? = nil
    ) async -> GitWorkspaceViewController {
        let service = AuditGitService()
        service.changes = changes
        service.commits = commits
        service.diff = diff
        service.detail = detail
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        if let select { await select(model) }
        return GitWorkspaceViewController(model: model, theme: theme)
    }

    private func audit(
        _ name: String,
        build: @escaping @MainActor () async -> UIViewController
    ) async {
        for category in [UIContentSizeCategory.accessibilityExtraLarge, .accessibilityExtraExtraExtraLarge] {
            for size in [CGSize(width: 320, height: 852), HostRender.Device.iPhone.size] {
                let report = AccessibilityAudit.run(
                    await build(), screen: name, size: size, theme: .dark, category: category)
                print(report.summary)
                if !report.isClean { print(report.detail()) }
                XCTAssertTrue(report.isClean, report.detail())
            }
        }
    }

    func testGitScenesHaveNoAX3OrAX5Violations() async {
        await audit("git-changes") {
            await self.makeVC(changes: self.changes(), commits: self.commits(), diff: self.diff())
        }
        await audit("git-diff") {
            await self.makeVC(changes: self.changes(), diff: self.diff()) { model in
                await model.selectChange(
                    GitFileChange(path: "README.md", index: " ", worktree: "M"), presentDetail: true)
            }
        }
        await audit("git-history") {
            await self.makeVC(changes: self.changes(), commits: self.commits(), diff: self.diff()) { model in
                model.setMode(.history)
            }
        }
        await audit("git-commit-detail") {
            await self.makeVC(changes: self.changes(), commits: self.commits(), detail: self.detail()) { model in
                model.setMode(.history)
                if let commit = model.history.first {
                    await model.selectCommit(commit, presentDetail: false)
                }
            }
        }
        await audit("git-empty") {
            await self.makeVC()
        }
    }

    func testHostRendersNR78AX3GitScenes() async throws {
        for (name, theme, hostTheme) in [
            ("dark", ShinTheme.appDark, HostRender.Theme.dark),
            ("light", ShinTheme.appLight, HostRender.Theme.light),
        ] {
            let vc = await makeVC(changes: changes(), commits: commits(), diff: diff(), theme: theme)
            let png = try HostRender.png(
                of: vc, size: HostRender.Device.iPhone.size, theme: hostTheme,
                contentSizeCategory: .accessibilityExtraLarge)
            XCTAssertGreaterThan(png.count, 3000, name)
        }
    }
}
#endif
