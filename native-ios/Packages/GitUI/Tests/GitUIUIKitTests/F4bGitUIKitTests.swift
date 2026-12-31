#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinGit
import UIKit
import XCTest
@testable import GitUI

private final class F4bRenderGitService: GitServicing, @unchecked Sendable {
    var changes: [GitFileChange] = []
    var commits: [GitCommit] = []
    var diff = ""
    var detail = ""
    var staged: [String] = []

    func status(root: String) async throws -> [GitFileChange] { changes }
    func diff(root: String, path: String) async throws -> String { diff }
    func history(root: String, page: Int, pageSize: Int) async throws -> [GitCommit] { page == 0 ? commits : [] }
    func showCommit(root: String, hash: String) async throws -> String { detail }
    func stage(root: String, path: String) async throws { staged.append(path) }
    func unstage(root: String, path: String) async throws {}
}

/// F4b (#754, B11): readable swipe actions, Staged / Changes sections with Stage All / Unstage All,
/// a diff that can be copied and follows the text size.
@MainActor
final class F4bGitUIKitTests: XCTestCase {
    private static let opaque = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)

    private let diff = """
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

    private let detail = """
    commit abcdef1234567890abcdef1234567890abcdef12
    Author: Tester <carol@example.invalid>
    AuthorDate: 2026-05-28

        Add commit detail

        The body explains why.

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

    private func changes() -> [GitFileChange] {
        [
            GitFileChange(path: "README.md", index: " ", worktree: "M"),
            GitFileChange(path: "src/new file.swift", index: "A", worktree: " "),
            GitFileChange(path: "notes.txt", index: "?", worktree: "?"),
        ]
    }

    private func makeVC(
        changes: [GitFileChange], commits: [GitCommit] = [], theme: ShinTheme = .appDark,
        size: CGSize = CGSize(width: 393, height: 852), category: UIContentSizeCategory = .large,
        select: ((GitWorkspaceModel) async -> Void)? = nil
    ) async -> (GitWorkspaceViewController, F4bRenderGitService) {
        let service = F4bRenderGitService()
        service.changes = changes
        service.commits = commits
        service.diff = diff
        service.detail = detail
        let model = GitWorkspaceModel(service: service, root: "/repo")
        await model.loadWorkspace()
        if let select { await select(model) }
        let vc = GitWorkspaceViewController(model: model, theme: theme)
        vc.glassEnvironment = Self.opaque
        HostRender.host(vc, size: size, theme: theme.isDark ? .dark : .light, contentSizeCategory: category)
        vc.view.layoutIfNeeded()
        return (vc, service)
    }

    private func views(in root: UIView) -> [UIView] { [root] + root.subviews.flatMap { views(in: $0) } }

    private func all(_ identifier: String, in root: UIView) -> [UIView] {
        views(in: root).filter { $0.accessibilityIdentifier == identifier }
    }

    // MARK: - Swipe colour

    func testSwipeStageIsReadableInBothThemes() async throws {
        for theme in [ShinTheme.appDark, ShinTheme.appLight] {
            let (vc, _) = await makeVC(changes: changes(), theme: theme)
            for section in 0..<vc.numberOfSections(in: vc.tableView) {
                let config = try XCTUnwrap(vc.tableView(
                    vc.tableView, trailingSwipeActionsConfigurationForRowAt: IndexPath(row: 0, section: section)))
                let action = try XCTUnwrap(config.actions.first)
                XCTAssertEqual(action.backgroundColor, theme.swipeNeutral.uiColor)
                XCTAssertNotEqual(action.backgroundColor, theme.accent.uiColor, "white title on a white accent in Dark")
            }
        }
    }

    // MARK: - Sections

    func testChangesAreSplitIntoStagedAndChangesWithAnAllAction() async throws {
        let (vc, _) = await makeVC(changes: changes())
        XCTAssertEqual(vc.numberOfSections(in: vc.tableView), 2)
        XCTAssertEqual(vc.tableView(vc.tableView, numberOfRowsInSection: 0), 1)
        XCTAssertEqual(vc.tableView(vc.tableView, numberOfRowsInSection: 1), 2)
        XCTAssertEqual(vc.tableRowCount(), 3)

        let staged = try XCTUnwrap(vc.tableView(vc.tableView, viewForHeaderInSection: 0) as? GitChangesHeaderView)
        XCTAssertEqual(staged.titleLabel.text, "Staged")
        XCTAssertEqual(staged.titleLabel.textColor, ShinTheme.appDark.textSecondary.uiColor)
        XCTAssertEqual(staged.actionButton.accessibilityIdentifier, "git.unstageAll")
        XCTAssertEqual(staged.actionButton.accessibilityLabel, "Unstage All")

        let unstaged = try XCTUnwrap(vc.tableView(vc.tableView, viewForHeaderInSection: 1) as? GitChangesHeaderView)
        XCTAssertEqual(unstaged.titleLabel.text, "Changes")
        XCTAssertEqual(unstaged.actionButton.accessibilityIdentifier, "git.stageAll")
        XCTAssertEqual(unstaged.actionButton.accessibilityLabel, "Stage All")

        let first = vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(first.accessibilityIdentifier, "git.change.src/new file.swift")
        let second = vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 0, section: 1))
        XCTAssertEqual(second.accessibilityIdentifier, "git.change.README.md")
    }

    func testOneGroupAloneStillHasItsHeaderAndHistoryHasNone() async throws {
        let commit = GitCommit(hash: "abcdef1234567890abcdef1234567890abcdef12", author: "Tester", date: "2026-05-28",
                               subject: "Add commit detail", graph: "* ")
        let (vc, _) = await makeVC(changes: [GitFileChange(path: "README.md", index: " ", worktree: "M")], commits: [commit])
        XCTAssertEqual(vc.numberOfSections(in: vc.tableView), 1)
        let header = try XCTUnwrap(vc.tableView(vc.tableView, viewForHeaderInSection: 0) as? GitChangesHeaderView)
        XCTAssertEqual(header.titleLabel.text, "Changes")

        await vc.model.loadHistory()
        vc.view.layoutIfNeeded()
        XCTAssertEqual(vc.numberOfSections(in: vc.tableView), 1)
        XCTAssertNil(vc.tableView(vc.tableView, viewForHeaderInSection: 0))
        XCTAssertEqual(vc.tableView(vc.tableView, numberOfRowsInSection: 0), 1)
    }

    func testStageAllButtonStagesEveryUnstagedFile() async throws {
        let (vc, service) = await makeVC(changes: changes())
        let header = try XCTUnwrap(vc.tableView(vc.tableView, viewForHeaderInSection: 1) as? GitChangesHeaderView)
        XCTAssertGreaterThanOrEqual(header.actionButton.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height, 44)
        // A host test has no application to route the button's target-action, so the tap is called directly.
        header.actionButton.onTap?()
        for _ in 0..<300 where service.staged.count < 2 { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(service.staged, ["README.md", "notes.txt"])
    }

    func testSelectingARowInTheSecondSectionSelectsThatChange() async throws {
        let (vc, _) = await makeVC(changes: changes(), size: CGSize(width: 1024, height: 768))
        vc.tableView(vc.tableView, didSelectRowAt: IndexPath(row: 1, section: 1))
        for _ in 0..<300 where vc.model.selectedChange?.path != "notes.txt" { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(vc.model.selectedChange?.path, "notes.txt")
        vc.view.layoutIfNeeded()
        XCTAssertEqual(vc.tableView.indexPathForSelectedRow, IndexPath(row: 1, section: 1))
    }

    // MARK: - Detail: copy and text size

    func testDiffHunksAndFileHeadersCanBeCopied() async throws {
        let (vc, _) = await makeVC(changes: changes(), size: CGSize(width: 1024, height: 768)) { model in
            await model.selectChange(model.changes[0], presentDetail: true)
        }
        var copied: [String] = []
        vc.detailView.copyText = { copied.append($0) }
        let hunk = try XCTUnwrap(all("git.diff.hunk", in: vc.detailView).first)
        XCTAssertTrue(hunk.interactions.contains { $0 is UIContextMenuInteraction }, "long press offers Copy")
        let hunkActions = vc.detailView.copyActions(for: hunk)
        XCTAssertEqual(hunkActions.map(\.title), ["Copy Hunk"])
        XCTAssertEqual(
            hunkActions.first?.text,
            "@@ -1,3 +1,4 @@\n # Shinphony\n-old line\n+new line\n+added line\n context line")

        let header = try XCTUnwrap(all("git.detail.fileHeader", in: vc.detailView).first)
        XCTAssertTrue(header.interactions.contains { $0 is UIContextMenuInteraction })
        XCTAssertTrue(header.isUserInteractionEnabled)
        let headerActions = vc.detailView.copyActions(for: header)
        XCTAssertEqual(headerActions.map(\.title), ["Copy Path", "Copy File Diff"])
        XCTAssertEqual(headerActions.first?.text, "README.md")
        XCTAssertTrue(headerActions.last?.text.contains("+added line") ?? false)

        vc.detailView.copy(hunkActions[0])
        XCTAssertEqual(copied.count, 1)
        XCTAssertTrue(copied[0].hasPrefix("@@ -1,3 +1,4 @@"))
    }

    func testCommitMessageAndHashCanBeCopied() async throws {
        let commit = GitCommit(hash: "abcdef1234567890abcdef1234567890abcdef12", author: "Tester", date: "2026-05-28",
                               subject: "Add commit detail", graph: "* ")
        let (vc, _) = await makeVC(changes: [], commits: [commit], size: CGSize(width: 1024, height: 768)) { model in
            await model.loadHistory()
            await model.selectCommit(model.history[0], presentDetail: true)
        }
        let head = try XCTUnwrap(all("git.detail.commitHead", in: vc.detailView).first)
        XCTAssertTrue(head.interactions.contains { $0 is UIContextMenuInteraction })
        let actions = vc.detailView.copyActions(for: head)
        XCTAssertEqual(actions.map(\.title), ["Copy Message", "Copy Hash"])
        XCTAssertEqual(actions[0].text, "Add commit detail\n\nThe body explains why.")
        XCTAssertEqual(actions[1].text, "abcdef1234567890abcdef1234567890abcdef12")
    }

    func testDiffTextFollowsTheTextSize() async throws {
        let (vc, _) = await makeVC(changes: changes(), size: CGSize(width: 1024, height: 768)) { model in
            await model.selectChange(model.changes[0], presentDetail: true)
        }
        func sizes(_ category: UIContentSizeCategory) -> [CGFloat] {
            vc.detailView.render(model: vc.model, theme: .appDark, category: category)
            let ids = ["git.diff.lineContent", "git.diff.lineNumber", "git.detail.fileHeader", "git.diff.hunkHeader"]
            return ids.compactMap { id in (all(id, in: vc.detailView).first as? UILabel)?.font.pointSize }
        }
        let normal = sizes(.large)
        let large = sizes(.accessibilityExtraExtraExtraLarge)
        XCTAssertEqual(normal.count, 4)
        XCTAssertEqual(large.count, 4)
        for (a, b) in zip(normal, large) { XCTAssertGreaterThan(b, a * 1.4) }
    }

    /// F4b round 2 (review-round-01): in Light the hunk header had the page's own colour, so it looked like a
    /// gap above the card and the card lost its rounded top. The header is a tinted band of the card.
    func testHunkHeaderIsABandOfTheCardInBothThemes() async throws {
        func rgb(_ color: UIColor, dark: Bool) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
            return (r, g, b, a)
        }
        for theme in [ShinTheme.appLight, .appDark] {
            let (vc, _) = await makeVC(changes: changes(), theme: theme) { model in
                await model.selectChange(model.changes[0], presentDetail: true)
            }
            let header = try XCTUnwrap(all("git.diff.hunkHeader", in: vc.detailView).first)
            let band = try XCTUnwrap(header.superview)
            let box = try XCTUnwrap(band.superview?.superview)
            XCTAssertEqual(box.accessibilityIdentifier, "git.diff.hunk")
            XCTAssertEqual(band.convert(band.bounds, to: box).minY, 0, accuracy: 0.5, "the band is the card's top")
            XCTAssertTrue(box.clipsToBounds)
            let card = rgb(try XCTUnwrap(box.backgroundColor), dark: theme.isDark)
            let tint = rgb(try XCTUnwrap(band.backgroundColor), dark: theme.isDark)
            let shown = card.0 * (1 - tint.3) + tint.0 * tint.3
            let page = rgb(theme.groupedListBackground.uiColor, dark: theme.isDark).0
            let message = "dark=\(theme.isDark) band=\(shown) card=\(card.0) page=\(page)"
            XCTAssertGreaterThanOrEqual(abs(shown - page), 0.02, "not the page colour: " + message)
            XCTAssertGreaterThanOrEqual(abs(shown - card.0), 0.02, "set off from the lines: " + message)
        }
    }

    // MARK: - Detail bar

    func testDetailBarStageIsTheSemiboldTextAction() async throws {
        let (vc, _) = await makeVC(changes: changes()) { model in
            await model.selectChange(model.changes[0], presentDetail: true)
        }
        XCTAssertFalse(vc.detailNavBar.isHidden)
        let stage = try XCTUnwrap(vc.detailNavBar.stageButton.titleLabel?.font)
        let close = try XCTUnwrap(vc.detailNavBar.closeButton.titleLabel?.font)
        func weight(_ font: UIFont) -> CGFloat {
            let traits = font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
            return (traits?[.weight] as? CGFloat) ?? 0
        }
        XCTAssertGreaterThanOrEqual(weight(stage), UIFont.Weight.semibold.rawValue - 0.01, "DESIGN D3: the text action is 600")
        XCTAssertLessThan(weight(close), UIFont.Weight.semibold.rawValue - 0.01)
    }

    // MARK: - Renders

    func testF4bGitRenderMatrix() async throws {
        guard let directory = HostRender.outputDirectory else { throw XCTSkip("HOSTRENDER_OUT not set") }
        let devices: [(String, CGSize)] = [("iphone", CGSize(width: 393, height: 852)), ("ipad", CGSize(width: 1024, height: 768))]
        let themes: [(String, ShinTheme)] = [("light", .appLight), ("dark", .appDark)]
        let sizes: [(String, UIContentSizeCategory)] = [("default", .large), ("ax3", .accessibilityExtraExtraExtraLarge)]
        var written = 0
        for (device, size) in devices {
            for (themeName, theme) in themes {
                for (sizeName, category) in sizes {
                    let (list, _) = await makeVC(changes: changes(), theme: theme, size: size, category: category)
                    var data = try HostRender.png(of: list, size: size, theme: theme.isDark ? .dark : .light, contentSizeCategory: category)
                    try HostRender.write(data, name: "f4b-git-changes-\(device)-\(themeName)-\(sizeName)", to: directory)
                    let (detail, _) = await makeVC(changes: changes(), theme: theme, size: size, category: category) { model in
                        await model.selectChange(model.changes[0], presentDetail: true)
                    }
                    data = try HostRender.png(of: detail, size: size, theme: theme.isDark ? .dark : .light, contentSizeCategory: category)
                    try HostRender.write(data, name: "f4b-git-detail-\(device)-\(themeName)-\(sizeName)", to: directory)
                    written += 2
                }
            }
        }
        XCTAssertEqual(written, 16)
    }
}
#endif
