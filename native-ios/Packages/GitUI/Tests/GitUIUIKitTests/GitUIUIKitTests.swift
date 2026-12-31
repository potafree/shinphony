#if canImport(UIKit)
import Foundation
import GitUI
import HostRender
import ShinDesign
import ShinGit
import UIKit
import XCTest
@testable import GitUI

private final class RenderGitService: GitServicing, @unchecked Sendable {
    var changes: [GitFileChange] = []
    var commits: [GitCommit] = []
    var diff = ""
    var detail = ""
    var statusCalls = 0
    var stageCalls = 0
    var stagedPaths: [String] = []
    var changesAfterStage: [GitFileChange]?

    func status(root: String) async throws -> [GitFileChange] {
        statusCalls += 1
        return changes
    }
    func diff(root: String, path: String) async throws -> String { diff }
    func history(root: String, page: Int, pageSize: Int) async throws -> [GitCommit] {
        page == 0 ? commits : []
    }
    func showCommit(root: String, hash: String) async throws -> String { detail }
    func stage(root: String, path: String) async throws {
        stageCalls += 1
        stagedPaths.append(path)
        if let changesAfterStage { changes = changesAfterStage }
    }
    func unstage(root: String, path: String) async throws {}
}

@MainActor
final class GitUIUIKitTests: XCTestCase {
    private func sampleDiff(path: String = "README.md") -> String {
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
        @@ -10,2 +11,2 @@ struct Demo {
        -let name = "old"
        +let name = "new"
         }
        """
    }

    private func sampleDetail() -> String {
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

    private func samples() -> [GitFileChange] {
        [
            GitFileChange(path: "README.md", index: " ", worktree: "M", diff: sampleDiff()),
            GitFileChange(path: "src/new file.swift", index: " ", worktree: "A"),
            GitFileChange(path: "ignored.log", index: "!", worktree: "!"),
        ]
    }

    private func commits() -> [GitCommit] {
        [
            GitCommit(hash: "abcdef1234567890abcdef1234567890abcdef12", author: "Tester", date: "2026-05-28",
                     subject: "Add commit detail", decorations: "HEAD -> main, tag: v1.0", graph: "* "),
            GitCommit(hash: "bbbbbb1234567890abcdef1234567890abcdef12", author: "Tester", date: "2026-05-27",
                     subject: "Refine the Git diff view", graph: "* "),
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
        let service = RenderGitService()
        service.changes = changes
        service.commits = commits
        service.diff = diff
        service.detail = detail
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        if let select { await select(model) }
        return GitWorkspaceViewController(model: model, theme: theme)
    }

    private func layout(_ vc: UIViewController, size: CGSize) -> UIViewController {
        vc.loadViewIfNeeded()
        vc.view.frame = CGRect(origin: .zero, size: size)
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()
        return vc
    }

    private func find(_ root: UIView, _ identifier: String) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        for child in root.subviews {
            if let found = find(child, identifier) { return found }
        }
        return nil
    }

    func testHostRendersFiveScenesBothThemes() async throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .appDark, .dark),
            ("light", .appLight, .light),
        ]
        for (themeName, theme, hostTheme) in themes {
            let changesVC = await makeVC(changes: samples(), commits: commits(), diff: sampleDiff(), theme: theme)
            try checkRender("changes", changesVC, themeName, hostTheme, size: HostRender.Device.iPhone.size)

            let diffVC = await makeVC(changes: samples(), diff: sampleDiff(), theme: theme) { model in
                await model.selectChange(GitFileChange(path: "README.md", index: " ", worktree: "M"), presentDetail: true)
            }
            try checkRender("diff", diffVC, themeName, hostTheme, size: HostRender.Device.iPhone.size)

            let historyVC = await makeVC(changes: samples(), commits: commits(), diff: sampleDiff(), theme: theme) { model in
                model.setMode(.history)
            }
            try checkRender("history", historyVC, themeName, hostTheme, size: CGSize(width: 900, height: 900))

            let detailVC = await makeVC(changes: samples(), commits: commits(), detail: sampleDetail(), theme: theme) { model in
                model.setMode(.history)
                if let commit = model.history.first {
                    await model.selectCommit(commit, presentDetail: false)
                }
            }
            try checkRender("commit-detail", detailVC, themeName, hostTheme, size: CGSize(width: 900, height: 900))

            let emptyVC = await makeVC(theme: theme)
            try checkRender("empty", emptyVC, themeName, hostTheme, size: HostRender.Device.iPhone.size)
        }
    }

    private func checkRender(
        _ scene: String,
        _ vc: UIViewController,
        _ themeName: String,
        _ hostTheme: HostRender.Theme,
        size: CGSize
    ) throws {
        let data = try HostRender.png(of: vc, size: size, theme: hostTheme, contentSizeCategory: .large)
        XCTAssertGreaterThan(data.count, 3_000, "\(scene)-\(themeName)")
    }

    func testWorkspaceGitResponsiveRowsLaterDetailModesAndRootControls() async {
        let vc = await makeVC(changes: samples(), commits: commits(), diff: sampleDiff())
        layout(vc, size: CGSize(width: 1200, height: 900))
        XCTAssertEqual(vc.repoLabel.text, "repo")
        XCTAssertEqual(vc.branchLabel.text, "—")
        XCTAssertEqual(vc.modeControl.selectedSegmentIndex, 0)
        XCTAssertFalse(vc.detailView.isHidden, "wide layout shows detail inline")
        XCTAssertFalse(vc.tableView.isHidden)
        XCTAssertEqual(vc.tableView.numberOfSections, 1)
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: 0), 3)
        XCTAssertEqual(vc.statusLabel.text, "3 changed files")
        XCTAssertEqual(vc.tableView.cellForRow(at: IndexPath(row: 0, section: 0))?.accessibilityLabel, "M README.md, +3 −2")
        let repoMenu = (vc.repoCapsule.menu?.children ?? []).compactMap { ($0 as? UIAction)?.title }
        XCTAssertTrue(repoMenu.contains("Parent folder"))
        let moreMenu = (vc.moreButton.menu?.children ?? []).compactMap { ($0 as? UIAction)?.title }
        XCTAssertTrue(moreMenu.contains("Refresh"))
        XCTAssertNotNil(find(vc.view, "git.table"))
        XCTAssertNotNil(find(vc.view, "git.status"))

        vc.modeControl.selectedSegmentIndex = 1
        vc.modeControl.sendActions(for: .valueChanged)
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()
        XCTAssertEqual(vc.model.mode, .history)
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: 0), 3)
        XCTAssertEqual(vc.statusLabel.text, "3 commits loaded at /repo")

        vc.modeControl.selectedSegmentIndex = 0
        vc.modeControl.sendActions(for: .valueChanged)
        XCTAssertEqual(vc.model.mode, .changes)
        let narrow = await makeVC(changes: samples(), diff: sampleDiff())
        layout(narrow, size: CGSize(width: 390, height: 844))
        XCTAssertTrue(narrow.detailView.isHidden, "narrow starts on the list")
        await narrow.model.selectChange(GitFileChange(path: "README.md", index: " ", worktree: "M"), presentDetail: true)
        narrow.view.setNeedsLayout()
        narrow.view.layoutIfNeeded()
        XCTAssertFalse(narrow.detailView.isHidden, "narrow shows the detail overlay")
        narrow.model.dismissDetail()
        XCTAssertTrue(narrow.detailView.isHidden)
    }

    /// #633 cleanup: the segment workaround in `viewDidLoad` duplicated the
    /// component's own `onSelect`, so one tap updated the model twice.
    func testSegmentTapUpdatesTheModelOnce() async {
        let vc = await makeVC(changes: samples(), commits: commits(), diff: sampleDiff())
        layout(vc, size: CGSize(width: 1200, height: 900))
        var notifications = 0
        vc.model.onChange = { notifications += 1 }

        vc.modeControl.selectedSegmentIndex = 1
        vc.modeControl.sendActions(for: .valueChanged)
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()
        XCTAssertEqual(vc.model.mode, .history)
        XCTAssertEqual(notifications, 1, "one tap must update the model once")

        notifications = 0
        vc.modeControl.selectedSegmentIndex = 0
        vc.modeControl.sendActions(for: .valueChanged)
        XCTAssertEqual(vc.model.mode, .changes)
        XCTAssertEqual(notifications, 1)
    }

    func testWideWindowNarrowGitPanelLayout() async {
        let vc = await makeVC(changes: samples(), commits: commits(), diff: sampleDiff())
        layout(vc, size: CGSize(width: 915, height: 412))
        XCTAssertFalse(vc.tableView.isHidden)
        XCTAssertGreaterThan(vc.tableView.frame.height, 0)
        XCTAssertGreaterThan(vc.statusLabel.frame.height, 0)
        XCTAssertGreaterThan(vc.repoCapsule.frame.height, 0)
        XCTAssertGreaterThan(vc.headerBar.frame.height, 0)
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: 0), 3)
        let data = try? HostRender.png(
            of: vc,
            size: CGSize(width: 915, height: 412),
            theme: .dark,
            contentSizeCategory: .large
        )
        XCTAssertGreaterThan(data?.count ?? 0, 3_000)
    }

    func testStageActionInvokesServiceAndRefreshesStatus() async {
        let service = RenderGitService()
        service.changes = [GitFileChange(path: "README.md", index: " ", worktree: "M")]
        service.diff = sampleDiff()
        service.changesAfterStage = [GitFileChange(path: "README.md", index: "M", worktree: " ")]
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        let vc = GitWorkspaceViewController(model: model, theme: .appDark)
        layout(vc, size: CGSize(width: 1200, height: 900))
        guard let button = find(vc.view, "git.stageAction") as? UIButton else {
            return XCTFail("stage action missing")
        }
        XCTAssertFalse(button.isHidden)
        XCTAssertEqual(button.configuration?.title, "Stage")
        button.sendActions(for: .touchUpInside)
        for _ in 0..<300 where service.stageCalls == 0 || service.statusCalls < 2 {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(service.stageCalls, 1)
        XCTAssertEqual(service.stagedPaths, ["README.md"])
        XCTAssertEqual(service.statusCalls, 2, "stage refreshes git status")
        XCTAssertEqual(button.configuration?.title, "Unstage")
        XCTAssertEqual(vc.statusLabel.text, "1 changed files")
    }

    func testViewControllersDeallocateWhenReleased() async {
        weak var weakVC: GitWorkspaceViewController?
        do {
            let vc = await makeVC(changes: samples(), commits: commits(), diff: sampleDiff(), detail: sampleDetail()) { model in
                model.setMode(.history)
                if let commit = model.history.first { await model.selectCommit(commit, presentDetail: true) }
            }
            layout(vc, size: HostRender.Device.iPhone.size)
            XCTAssertFalse(vc.detailView.isHidden)
            weakVC = vc
            XCTAssertNotNil(weakVC)
        }
        for _ in 0..<200 where weakVC != nil {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNil(weakVC, "GitWorkspaceViewController leaked after release")
    }

    /// #870 P0: on iPad split view the detail column's view spans under the 320pt sidebar, so the column's
    /// `view.safeAreaLayoutGuide` is inset by 320pt on the leading edge. Pinning the chrome/list to
    /// `view.leadingAnchor` hid the repo title, the Changes|History control and part of the list behind the
    /// sidebar. The chrome and content stacks must be pinned to the safe-area guide and sized from its layout
    /// frame. A Catalyst host test cannot give an off-window controller real safe-area insets (`additionalSafeArea-
    /// Insets` is a no-op without a window), so this asserts the pinning that produces the split-view geometry.
    func testGitWorkspacePinsChromeAndContentToTheSafeAreaGuide() async {
        let vc = await makeVC(changes: samples(), commits: commits(), diff: sampleDiff())
        layout(vc, size: CGSize(width: 1032, height: 1376))
        let guide = vc.view.safeAreaLayoutGuide
        XCTAssertTrue(guide.owningView === vc.view)
        let chrome = topLevelSubview(of: vc.headerBar, in: vc.view)
        let content = topLevelSubview(of: vc.detailView, in: vc.view)
        for (name, stack) in [("chrome", chrome), ("content", content)] {
            XCTAssertTrue(pinned(stack, edge: .leading, to: guide, in: vc.view),
                          "\(name) leading anchor clears the split-view sidebar (safe-area guide)")
            XCTAssertTrue(pinned(stack, edge: .trailing, to: guide, in: vc.view),
                          "\(name) trailing anchor uses the safe-area guide")
            XCTAssertFalse(pinned(stack, edge: .leading, to: vc.view, in: vc.view),
                           "\(name) must not pin to the raw view edge")
            XCTAssertFalse(pinned(stack, edge: .trailing, to: vc.view, in: vc.view),
                           "\(name) must not pin to the raw view edge")
        }
    }

    /// The direct child of `root` that contains `view`.
    private func topLevelSubview(of view: UIView, in root: UIView) -> UIView {
        var current = view
        while let superview = current.superview, superview !== root { current = superview }
        return current
    }

    /// Whether `view` has an active constraint on `edge` against `item` in `root`.
    private func pinned(_ view: UIView, edge: NSLayoutConstraint.Attribute, to item: AnyObject, in root: UIView) -> Bool {
        root.constraints.contains { constraint in
            let first = constraint.firstItem as AnyObject?
            let second = constraint.secondItem as AnyObject?
            return (first === view as AnyObject && constraint.firstAttribute == edge && second === item)
                || (second === view as AnyObject && constraint.secondAttribute == edge && first === item)
        }
    }
}
#endif
