#if canImport(UIKit)
import Foundation
import GitUI
import HostRender
import ShinDesign
import ShinGit
import UIKit
import XCTest
@testable import GitUI

private final class R2GitService: GitServicing, @unchecked Sendable {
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
final class GitReviewRound2Tests: XCTestCase {
    private let opaqueFallback = ShinGlassEnvironment(
        glassAvailable: false, reduceTransparency: false, increaseContrast: false)

    private func sampleDiff() -> String {
        """
        diff --git a/README.md b/README.md
        index 1111111..2222222 100644
        --- a/README.md
        +++ b/README.md
        @@ -1,3 +1,4 @@
         # Shinphony
        -old line
        +new line
        +added line
         context line
        """
    }

    private func threeChanges() -> [GitFileChange] {
        [
            GitFileChange(path: "README.md", index: " ", worktree: "M", diff: sampleDiff()),
            GitFileChange(path: "src/new file.swift", index: " ", worktree: "A"),
            GitFileChange(path: "docs/removed.md", index: " ", worktree: "D"),
        ]
    }

    private func twoCommits() -> [GitCommit] {
        [
            GitCommit(hash: "abcdef1234567890abcdef1234567890abcdef12", author: "Tester", date: "2026-05-28",
                      subject: "Add commit detail", decorations: "HEAD -> main", graph: "* "),
            GitCommit(hash: "bbbbbb1234567890abcdef1234567890abcdef12", author: "Other", date: "2026-05-27",
                      subject: "Refine the Git diff view", graph: "* "),
        ]
    }

    private func makeVC(
        changes: [GitFileChange] = [], commits: [GitCommit] = [], diff: String = "",
        theme: ShinTheme = .appDark,
        select: ((GitWorkspaceModel) async -> Void)? = nil
    ) async -> GitWorkspaceViewController {
        let service = R2GitService()
        service.changes = changes
        service.commits = commits
        service.diff = diff
        let model = GitWorkspaceModel(service: service, root: "/Users/tester/project")
        await model.loadWorkspace()
        if let select { await select(model) }
        let vc = GitWorkspaceViewController(model: model, theme: theme)
        vc.glassEnvironment = opaqueFallback
        return vc
    }

    private func layout(
        _ vc: UIViewController, size: CGSize = HostRender.Device.iPhone.size,
        theme: HostRender.Theme = .dark, category: UIContentSizeCategory = .large
    ) {
        _ = HostRender.host(vc, size: size, theme: theme, contentSizeCategory: category)
    }

    private func allViews(in root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap { allViews(in: $0) }
    }

    private func find<T: UIView>(_ id: String, in root: UIView, as _: T.Type = UIView.self) -> T? {
        allViews(in: root).first { $0.accessibilityIdentifier == id } as? T
    }

    private func ancestorCell(of view: UIView) -> UITableViewCell? {
        var node = view.superview
        while let current = node {
            if let cell = current as? UITableViewCell { return cell }
            node = current.superview
        }
        return nil
    }

    func testListsUseOneGroupedSectionAndOnlyFirstLastCellsAreRounded() async throws {
        let vc = await makeVC(changes: threeChanges(), commits: twoCommits(), diff: sampleDiff())
        layout(vc, theme: .light)
        XCTAssertEqual(vc.tableView.numberOfSections, 1, "changes use one continuous grouped section")
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: 0), 3)

        func assertRoundedOnlyEnds() throws {
            var cells: [UITableViewCell] = []
            for row in 0..<3 {
                let cell = try XCTUnwrap(vc.tableView.cellForRow(at: IndexPath(row: row, section: 0)))
                XCTAssertNotNil(cell.backgroundConfiguration, "grouped cell uses UIBackgroundConfiguration")
                cells.append(cell)
            }
            XCTAssertEqual(cells[0].layer.maskedCorners, [.layerMinXMinYCorner, .layerMaxXMinYCorner],
                           "first cell rounds top corners")
            XCTAssertEqual(cells[1].layer.maskedCorners, [], "middle cell has no corner rounding")
            XCTAssertEqual(cells[2].layer.maskedCorners, [.layerMinXMaxYCorner, .layerMaxXMaxYCorner],
                           "last cell rounds bottom corners")
        }
        try assertRoundedOnlyEnds()

        vc.modeControl.selectedSegmentIndex = 1
        vc.modeControl.sendActions(for: .valueChanged)
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()
        XCTAssertEqual(vc.tableView.numberOfSections, 1, "history uses one continuous grouped section")
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: 0), 2)
        let first = try XCTUnwrap(vc.tableView.cellForRow(at: IndexPath(row: 0, section: 0)))
        let last = try XCTUnwrap(vc.tableView.cellForRow(at: IndexPath(row: 1, section: 0)))
        XCTAssertEqual(first.layer.maskedCorners, [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        XCTAssertEqual(last.layer.maskedCorners, [.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
    }

    func testZeroCountsAreHiddenForAddedDeletedAndRenamedRows() async throws {
        let changes = [
            GitFileChange(path: "README.md", index: " ", worktree: "M", diff: sampleDiff()),
            GitFileChange(path: "src/new file.swift", index: " ", worktree: "A"),
            GitFileChange(path: "docs/removed.md", index: " ", worktree: "D"),
            GitFileChange(path: "src/renamed.swift", index: " ", worktree: "R", originalPath: "src/old.swift"),
        ]
        let vc = await makeVC(changes: changes, diff: sampleDiff())
        layout(vc, theme: .light)
        let first = try XCTUnwrap(vc.tableView.cellForRow(at: IndexPath(row: 0, section: 0)) as? GitChangeCell)
        XCTAssertTrue((first.summaryLabel.text ?? "").contains("+2"), "diff row keeps counts")
        for row in 1..<4 {
            let cell = try XCTUnwrap(vc.tableView.cellForRow(at: IndexPath(row: row, section: 0)) as? GitChangeCell)
            XCTAssertTrue(cell.summaryLabel.isHidden || (cell.summaryLabel.text ?? "").isEmpty,
                          "zero counts hidden on row \(row)")
        }
    }

    func testStageIsOnFileNameRowOnIPadAndInNavBarOnIPhone() async throws {
        let wide = await makeVC(changes: threeChanges(), diff: sampleDiff())
        layout(wide, size: CGSize(width: 1366, height: 1024), theme: .light)
        XCTAssertTrue(wide.detailNavBar.isHidden, "two-column keeps the shared header")
        XCTAssertFalse(wide.stageButton.isHidden)
        let header = try XCTUnwrap(find("git.detail.fileHeader", in: wide.view, as: UILabel.self))
        XCTAssertEqual(header.text, "README.md")
        let headerFrame = header.convert(header.bounds, to: wide.view)
        let stageFrame = wide.stageButton.convert(wide.stageButton.bounds, to: wide.view)
        XCTAssertLessThan(abs(headerFrame.midY - stageFrame.midY), 12, "Stage shares the file-name header row")
        XCTAssertGreaterThanOrEqual(stageFrame.minX, headerFrame.maxX - 1, "Stage trails the file name")

        let phone = await makeVC(changes: threeChanges(), diff: sampleDiff()) { model in
            await model.selectChange(GitFileChange(path: "README.md", index: " ", worktree: "M"), presentDetail: true)
        }
        layout(phone, theme: .light)
        XCTAssertFalse(phone.detailNavBar.isHidden, "iPhone diff page shows its nav bar")
        XCTAssertEqual(phone.detailNavBar.titleLabel.text, "README.md")
        XCTAssertEqual(phone.detailNavBar.closeButton.title(for: .normal), "Close")
        XCTAssertEqual(phone.detailNavBar.stageButton.title(for: .normal), "Stage")
        XCTAssertFalse(phone.detailNavBar.stageButton.isHidden)
        XCTAssertTrue(phone.stageButton.isHidden, "no floating Stage button under the segments")
        let navFrame = phone.detailNavBar.convert(phone.detailNavBar.bounds, to: phone.view)
        let detailFrame = phone.detailView.convert(phone.detailView.bounds, to: phone.view)
        XCTAssertLessThanOrEqual(navFrame.maxY, detailFrame.minY + 1, "nav bar sits above the diff content")
    }

    func testStatusIsTableFooterSingleLineMiddleTruncatingAndDoesNotCoverRows() async throws {
        let vc = await makeVC(changes: threeChanges(), commits: twoCommits(), diff: sampleDiff())
        layout(vc, theme: .dark)
        var node: UIView? = vc.statusLabel
        var insideTable = false
        while let current = node {
            if current === vc.tableView { insideTable = true; break }
            node = current.superview
        }
        XCTAssertTrue(insideTable, "status label is the table footer")
        XCTAssertEqual(vc.statusLabel.numberOfLines, 1)
        XCTAssertEqual(vc.statusLabel.lineBreakMode, .byTruncatingMiddle)

        let ax = await makeVC(changes: threeChanges(), commits: twoCommits(), diff: sampleDiff())
        layout(ax, theme: .light, category: .accessibilityExtraLarge)
        let statusFrame = ax.statusLabel.convert(ax.statusLabel.bounds, to: ax.view)
        for row in 0..<3 {
            if let cell = ax.tableView.cellForRow(at: IndexPath(row: row, section: 0)) {
                let cellFrame = cell.convert(cell.bounds, to: ax.view)
                XCTAssertFalse(statusFrame.intersects(cellFrame), "footer does not cover row \(row)")
            }
        }
        XCTAssertEqual(ax.statusLabel.numberOfLines, 1)
        XCTAssertEqual(ax.statusLabel.lineBreakMode, .byTruncatingMiddle)
    }

    func testHistoryRefsAreMainCapsuleAndCopyButtonStaysTrailingNextToHash() async throws {
        let theme = ShinTheme.appLight
        let vc = await makeVC(changes: threeChanges(), commits: twoCommits(), diff: sampleDiff(), theme: theme)
        layout(vc, theme: .light)
        vc.modeControl.selectedSegmentIndex = 1
        vc.modeControl.sendActions(for: .valueChanged)
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()
        let cell = try XCTUnwrap(vc.tableView.cellForRow(at: IndexPath(row: 0, section: 0)) as? GitCommitCell)
        let labels = allViews(in: cell).compactMap { $0 as? UILabel }
        XCTAssertTrue(labels.contains { $0.text == "main" }, "HEAD -> main becomes a main capsule")
        XCTAssertFalse(labels.contains { ($0.text ?? "").contains("HEAD ->") }, "raw HEAD -> text is gone")
        let mainLabel = try XCTUnwrap(labels.first { $0.text == "main" })
        let capsule = try XCTUnwrap(mainLabel.superview)
        XCTAssertEqual(capsule.backgroundColor, theme.surfaceRaised.uiColor)
        XCTAssertGreaterThan(capsule.layer.cornerRadius, 0)

        let copy = try XCTUnwrap(allViews(in: cell).compactMap { $0 as? UIButton }
            .first { $0.accessibilityLabel == "Copy abcdef12" })
        let copyFrame = copy.convert(copy.bounds, to: cell)
        let shaFrame = cell.shaLabel.convert(cell.shaLabel.bounds, to: cell)
        XCTAssertLessThanOrEqual(copyFrame.width, 48, "copy button keeps its 44pt size, not a full-width row")
        XCTAssertGreaterThanOrEqual(copyFrame.minX, shaFrame.maxX - 1, "copy is trailing next to the hash")
        XCTAssertGreaterThan(copyFrame.midX, cell.bounds.midX, "copy is trailing, not centred alone")

        let axVC = await makeVC(changes: threeChanges(), commits: twoCommits(), diff: sampleDiff(), theme: theme)
        layout(axVC, size: CGSize(width: 320, height: 852), theme: .light, category: .accessibilityExtraLarge)
        axVC.modeControl.selectedSegmentIndex = 1
        axVC.modeControl.sendActions(for: .valueChanged)
        axVC.view.setNeedsLayout()
        axVC.view.layoutIfNeeded()
        let axCell = try XCTUnwrap(axVC.tableView.cellForRow(at: IndexPath(row: 0, section: 0)) as? GitCommitCell)
        let axCopy = try XCTUnwrap(allViews(in: axCell).compactMap { $0 as? UIButton }
            .first { $0.accessibilityLabel == "Copy abcdef12" })
        let axCopyFrame = axCopy.convert(axCopy.bounds, to: axCell)
        XCTAssertLessThanOrEqual(axCopyFrame.width, 48, "AX copy stays 44pt wide, not centred alone")
        XCTAssertGreaterThan(axCopyFrame.midX, axCell.bounds.midX, "AX copy stays trailing next to the hash")
    }
}
#endif
