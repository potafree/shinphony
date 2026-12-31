#if canImport(UIKit)
import Foundation
import GitUI
import HostRender
import ShinDesign
import ShinGit
import UIKit
import XCTest
@testable import GitUI

private final class R4bGitService: GitServicing, GitRemoteServicing, @unchecked Sendable {
    var changes: [GitFileChange] = []
    var commits: [GitCommit] = []
    var diff = ""
    var detail = ""
    var branch = "main"

    func status(root: String) async throws -> [GitFileChange] { changes }
    func diff(root: String, path: String) async throws -> String { diff }
    func history(root: String, page: Int, pageSize: Int) async throws -> [GitCommit] {
        page == 0 ? commits : []
    }
    func showCommit(root: String, hash: String) async throws -> String { detail }
    func stage(root: String, path: String) async throws {}
    func unstage(root: String, path: String) async throws {}
    func currentBranch(root: String) async throws -> String { branch }
    func fetch(root: String) async throws -> String { "Fetched origin" }
    func pull(root: String) async throws -> String { "Pulled origin" }
    func push(root: String) async throws -> String { "Pushed origin" }
}

@MainActor
final class GitRedesignR4bTests: XCTestCase {
    private let opaqueFallback = ShinGlassEnvironment(
        glassAvailable: false, reduceTransparency: false, increaseContrast: false)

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
        """
    }

    private func sampleChanges() -> [GitFileChange] {
        [
            GitFileChange(path: "src/features/very_long_directory_name/README.md", index: " ", worktree: "M",
                          diff: sampleDiff()),
            GitFileChange(path: "src/new file.swift", index: " ", worktree: "A"),
            GitFileChange(path: "docs/removed.md", index: " ", worktree: "D"),
            GitFileChange(path: "src/renamed.swift", index: " ", worktree: "R", originalPath: "src/old.swift"),
        ]
    }

    private func sampleCommit(daysAgo: Int, subject: String = "Add commit detail") -> GitCommit {
        let calendar = Calendar(identifier: .gregorian)
        let utc = TimeZone(identifier: "UTC")!
        var cal = calendar
        cal.timeZone = utc
        let date = cal.date(byAdding: .day, value: -daysAgo, to: Date())!
        let parts = cal.dateComponents([.year, .month, .day], from: date)
        let text = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        return GitCommit(
            hash: "abcdef1234567890abcdef1234567890abcdef12", author: "Tester", date: text,
            subject: subject, decorations: "HEAD -> main", graph: "* ")
    }

    private func commits() -> [GitCommit] {
        [
            sampleCommit(daysAgo: 0, subject: "Add commit detail"),
            GitCommit(hash: "bbbbbb1234567890abcdef1234567890abcdef12", author: "Other", date: "2020-05-27",
                      subject: "Refine the Git diff view", graph: "* "),
        ]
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

    private func allViews(in root: UIView) -> [UIView] {
        var out: [UIView] = []
        var stack: [UIView] = [root]
        while let v = stack.popLast() {
            out.append(v)
            stack.append(contentsOf: v.subviews)
        }
        return out
    }

    private func find<T: UIView>(_ id: String, in root: UIView, as _: T.Type = UIView.self) -> T? {
        allViews(in: root).first { $0.accessibilityIdentifier == id } as? T
    }

    private func makeVC(
        root: String = "/Users/tester/project",
        changes: [GitFileChange] = [],
        commits: [GitCommit] = [],
        diff: String = "",
        detail: String = "",
        theme: ShinTheme = .appDark,
        select: ((GitWorkspaceModel) async -> Void)? = nil
    ) async -> GitWorkspaceViewController {
        let service = R4bGitService()
        service.changes = changes
        service.commits = commits
        service.diff = diff
        service.detail = detail
        let model = GitWorkspaceModel(service: service, root: root)
        await model.loadWorkspace()
        if let select { await select(model) }
        let vc = GitWorkspaceViewController(model: model, theme: theme)
        vc.glassEnvironment = opaqueFallback
        return vc
    }

    private func layout(_ vc: UIViewController, size: CGSize, theme: HostRender.Theme = .dark,
                        category: UIContentSizeCategory = .large) -> UIViewController {
        HostRender.host(vc, size: size, theme: theme, contentSizeCategory: category)
    }

    func testHeaderShowsRepoAndBranchCapsulesWithMoreMenuAndNoRawRootField() async throws {
        let vc = await makeVC(changes: sampleChanges(), diff: sampleDiff())
        layout(vc, size: HostRender.Device.iPhone.size)

        XCTAssertNil(find("git.root", in: vc.view), "raw Git root field is gone")
        XCTAssertFalse(allViews(in: vc.view).contains { $0 is ShinTextField }, "no raw root text field")
        XCTAssertEqual(vc.repoLabel.text, "project")
        XCTAssertEqual(vc.branchLabel.text, "main")
        XCTAssertNotNil(vc.branchIconView.image, "branch glyph present")
        XCTAssertTrue((vc.branchCapsule.accessibilityLabel ?? "").contains("main"))
        XCTAssertTrue((vc.repoCapsule.accessibilityLabel ?? "").contains("project"))
        XCTAssertNotNil(find("git.header", in: vc.view))
        XCTAssertNotNil(find("git.repoCapsule", in: vc.view))
        XCTAssertNotNil(find("git.branchCapsule", in: vc.view))
        XCTAssertTrue(ShinGlass.isOpaqueFallback(vc.headerBar), "header uses the glass fallback")
        XCTAssertGreaterThanOrEqual(vc.moreButton.bounds.height, ShinHitSize.touch)
        XCTAssertGreaterThanOrEqual(vc.repoCapsule.bounds.height, 40)

        let titles = (vc.moreButton.menu?.children ?? []).compactMap { ($0 as? UIAction)?.title }
        XCTAssertTrue(titles.contains("Fetch"), "menu has Fetch: \(titles)")
        XCTAssertTrue(titles.contains("Pull"), "menu has Pull: \(titles)")
        XCTAssertTrue(titles.contains("Push"), "menu has Push: \(titles)")
        XCTAssertTrue(titles.contains("Refresh"), "menu has Refresh: \(titles)")
        let repoActions = (vc.repoCapsule.menu?.children ?? []).compactMap { ($0 as? UIAction)?.title }
        XCTAssertTrue(repoActions.contains("Parent folder"), "repo capsule menu has Parent folder: \(repoActions)")
    }

    func testModeControlIsNativeSegmentedControlAndUpdatesModelOnce() async {
        let vc = await makeVC(changes: sampleChanges(), commits: commits(), diff: sampleDiff())
        layout(vc, size: HostRender.Device.iPhone.size)
        XCTAssertFalse(allViews(in: vc.view).contains { $0 is ShinToolSegmented },
                       "old custom tool segment is gone")
        let control = vc.modeControl
        XCTAssertEqual(control.numberOfSegments, 2)
        XCTAssertEqual(control.titleForSegment(at: 0), "Changes")
        XCTAssertEqual(control.titleForSegment(at: 1), "History")
        XCTAssertGreaterThanOrEqual(control.bounds.height, ShinHitSize.touch)
        XCTAssertEqual(control.selectedSegmentIndex, 0)

        var notifications = 0
        vc.model.onChange = { notifications += 1 }
        control.selectedSegmentIndex = 1
        control.sendActions(for: .valueChanged)
        XCTAssertEqual(vc.model.mode, .history)
        XCTAssertEqual(notifications, 1, "one segment change updates the model once")
        XCTAssertEqual(control.selectedSegmentIndex, 1)
    }

    func testChangeRowsUseMADRBadgeLettersAndSemanticColors() async throws {
        let theme = ShinTheme.appLight
        let vc = await makeVC(changes: sampleChanges(), diff: sampleDiff(), theme: theme)
        layout(vc, size: HostRender.Device.iPhone.size, theme: .light)
        XCTAssertEqual(vc.tableView.numberOfSections, 1, "one continuous insetGrouped section")
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: 0), 4)
        XCTAssertTrue(vc.tableView.style == .insetGrouped, "changes list is insetGrouped")

        let expected: [(String, ShinColor)] = [
            ("M", theme.warning),
            ("A", theme.success),
            ("D", theme.danger),
            ("R", theme.textSecondary),
        ]
        for (index, pair) in expected.enumerated() {
            let cell = try XCTUnwrap(vc.tableView.cellForRow(at: IndexPath(row: index, section: 0)) as? GitChangeCell)
            XCTAssertEqual(cell.badgeLabel.text, pair.0, "badge \(index)")
            XCTAssertEqual(cell.badgeLabel.textColor, pair.1.uiColor, "badge \(pair.0) uses semantic role")
            XCTAssertEqual(cell.badgeBackground.layer.cornerCurve, .continuous)
            XCTAssertEqual(cell.badgeBackground.bounds.width, cell.badgeBackground.bounds.height, accuracy: 0.5,
                           "badge is a square")
            XCTAssertFalse((cell.badgeLabel.text ?? "").isEmpty, "badge always shows the letter")
        }
        let first = try XCTUnwrap(vc.tableView.cellForRow(at: IndexPath(row: 0, section: 0)) as? GitChangeCell)
        XCTAssertTrue(first.summaryLabel.text?.contains("+") == true, "monospaced +N -M present")
        XCTAssertTrue(first.summaryLabel.text?.contains("−") == true || first.summaryLabel.text?.contains("-") == true)
    }

    func testRegularIPadUsesTwoColumnsListLeftDiffRight() async throws {
        let vc = await makeVC(changes: sampleChanges(), commits: commits(), diff: sampleDiff())
        layout(vc, size: CGSize(width: 1366, height: 1024), theme: .light)
        XCTAssertTrue(vc.isTwoColumnLayout)
        XCTAssertFalse(vc.detailView.isHidden)
        let listFrame = vc.tableView.convert(vc.tableView.bounds, to: vc.view)
        let detailFrame = vc.detailView.convert(vc.detailView.bounds, to: vc.view)
        XCTAssertLessThanOrEqual(listFrame.maxX, detailFrame.minX + 1)
        XCTAssertGreaterThan(listFrame.width, 200)
        XCTAssertGreaterThan(detailFrame.width, 500)
        XCTAssertTrue(vc.tableView.frame.height > 200)

        let portrait = await makeVC(changes: sampleChanges(), diff: sampleDiff())
        layout(portrait, size: CGSize(width: 834, height: 1194), theme: .light)
        XCTAssertTrue(portrait.isTwoColumnLayout)
        XCTAssertFalse(portrait.detailView.isHidden)
        let listP = portrait.tableView.convert(portrait.tableView.bounds, to: portrait.view)
        let detailP = portrait.detailView.convert(portrait.detailView.bounds, to: portrait.view)
        XCTAssertLessThanOrEqual(listP.maxX, detailP.minX + 1)
        XCTAssertGreaterThan(detailP.width, 400)

        let boundaryWide = await makeVC(changes: sampleChanges(), diff: sampleDiff())
        layout(boundaryWide, size: CGSize(width: 700, height: 900), theme: .light)
        XCTAssertTrue(boundaryWide.isTwoColumnLayout, "700pt regular uses two columns")
        let boundaryNarrow = await makeVC(changes: sampleChanges(), diff: sampleDiff())
        layout(boundaryNarrow, size: CGSize(width: 699, height: 900), theme: .light)
        XCTAssertFalse(boundaryNarrow.isTwoColumnLayout)

        let phone = await makeVC(changes: sampleChanges(), diff: sampleDiff())
        layout(phone, size: HostRender.Device.iPhone.size)
        XCTAssertFalse(phone.isTwoColumnLayout)
        XCTAssertTrue(phone.detailView.isHidden, "narrow starts on the list")
        await phone.model.selectChange(sampleChanges()[0], presentDetail: true)
        phone.view.setNeedsLayout()
        phone.view.layoutIfNeeded()
        XCTAssertFalse(phone.detailView.isHidden, "narrow shows the diff overlay")
    }

    func testDiffUsesTertiaryLineNumbersAndTwelvePercentTints() async throws {
        let theme = ShinTheme.appDark
        let vc = await makeVC(changes: sampleChanges(), diff: sampleDiff(), theme: theme) { model in
            await model.selectChange(GitFileChange(path: "README.md", index: " ", worktree: "M"), presentDetail: true)
        }
        layout(vc, size: HostRender.Device.iPhone.size)
        let added = try XCTUnwrap(find("git.diff.line.added", in: vc.view))
        let removed = try XCTUnwrap(find("git.diff.line.removed", in: vc.view))
        XCTAssertEqual(added.backgroundColor?.cgColor.alpha ?? 0, 0.12, accuracy: 0.01,
                       "added line uses 12% success tint")
        XCTAssertEqual(removed.backgroundColor?.cgColor.alpha ?? 0, 0.12, accuracy: 0.01,
                       "removed line uses 12% danger tint")
        let number = try XCTUnwrap(find("git.diff.lineNumber", in: vc.view, as: UILabel.self))
        XCTAssertEqual(number.textColor, theme.textTertiary.uiColor)
        let content = try XCTUnwrap(find("git.diff.lineContent", in: vc.view, as: UILabel.self))
        let mono = content.font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace)
            || content.font.fontName.lowercased().contains("mono")
        XCTAssertTrue(mono, "diff content uses a monospaced font: \(content.font.fontName)")
    }

    func testHistoryRowsShowSubjectShortShaAuthorAndRelativeTime() async throws {
        let vc = await makeVC(changes: sampleChanges(), commits: commits(), diff: sampleDiff())
        layout(vc, size: HostRender.Device.iPhone.size)
        vc.modeControl.selectedSegmentIndex = 1
        vc.modeControl.sendActions(for: .valueChanged)
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()
        XCTAssertEqual(vc.model.mode, .history)
        XCTAssertTrue(vc.tableView.style == .insetGrouped)
        let cell = try XCTUnwrap(vc.tableView.cellForRow(at: IndexPath(row: 0, section: 0)) as? GitCommitCell)
        XCTAssertEqual(cell.subjectLabel.text, "Add commit detail")
        XCTAssertEqual(cell.shaLabel.text, "abcdef12")
        let meta = cell.metaLabel.text ?? ""
        XCTAssertTrue(meta.contains("Tester"), "author shown: \(meta)")
        XCTAssertTrue(meta.contains("Today"), "relative time shown: \(meta)")
    }

    func testRendersRound02HostScenesIPhoneAndIPadLightDarkDefaultAX3() async throws {
        var written = 0
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("light", .appLight, .light),
            ("dark", .appDark, .dark),
        ]
        let categories: [(String, UIContentSizeCategory)] = [
            ("default", .large),
            ("ax3", .accessibilityExtraLarge),
        ]
        let devices: [(String, CGSize)] = [
            ("iphone", HostRender.Device.iPhone.size),
            ("ipad-portrait", CGSize(width: 834, height: 1194)),
            ("ipad-landscape", CGSize(width: 1366, height: 1024)),
        ]
        for (themeName, theme, hostTheme) in themes {
            for (categoryName, category) in categories {
                for (deviceName, size) in devices {
                    let scenes: [(String, (() async -> GitWorkspaceViewController))] = [
                        ("changes", {
                            await self.makeVC(changes: self.sampleChanges(), commits: self.commits(),
                                              diff: self.sampleDiff(), theme: theme)
                        }),
                        ("history", {
                            await self.makeVC(changes: self.sampleChanges(), commits: self.commits(),
                                              diff: self.sampleDiff(), detail: self.sampleDetail(), theme: theme) { model in
                                model.setMode(.history)
                                if let commit = model.history.first { await model.selectCommit(commit, presentDetail: false) }
                            }
                        }),
                    ]
                    var allScenes = scenes
                    if deviceName == "iphone" {
                        allScenes.append(("diff", {
                            await self.makeVC(changes: self.sampleChanges(), diff: self.sampleDiff(), theme: theme) { model in
                                await model.selectChange(
                                    GitFileChange(path: "README.md", index: " ", worktree: "M"), presentDetail: true)
                            }
                        }))
                    }
                    for (sceneName, build) in allScenes {
                        let vc = await build()
                        let data = try HostRender.png(of: vc, size: size, theme: hostTheme, contentSizeCategory: category)
                        XCTAssertGreaterThan(data.count, 3_000, "\(sceneName)-\(deviceName)-\(themeName)-\(categoryName)")
                        if let directory = HostRender.outputDirectory {
                            try HostRender.write(
                                data, name: "git-\(sceneName)-\(deviceName)-\(themeName)-\(categoryName)", to: directory)
                            written += 1
                        }
                    }
                }
            }
        }
        if HostRender.outputDirectory != nil {
            XCTAssertEqual(written, 28)
        }
    }
}
#endif
