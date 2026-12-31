#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinGit
import ShinL10n
import UIKit
import XCTest
@testable import GitUI

private final class L10nGitService: GitServicing, @unchecked Sendable {
    let changes: [GitFileChange]
    let commits: [GitCommit]
    init(changes: [GitFileChange], commits: [GitCommit]) {
        self.changes = changes
        self.commits = commits
    }
    func status(root: String) async throws -> [GitFileChange] { changes }
    func diff(root: String, path: String) async throws -> String { L10nGitFixtures.diff }
    func history(root: String, page: Int, pageSize: Int) async throws -> [GitCommit] { page == 0 ? commits : [] }
    func showCommit(root: String, hash: String) async throws -> String { L10nGitFixtures.diff }
    func stage(root: String, path: String) async throws {}
    func unstage(root: String, path: String) async throws {}
}

private enum L10nGitFixtures {
    static let diff = """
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

/// #906 PR 3 (criterion 3.2): the Git workspace switches live on `applyLanguage()` (Changes/History become
/// 更改/历史 and 變更/歷史) and never touches the raw `git diff` text.
@MainActor
final class GitL10nUIKitTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        ShinL10n.setLanguage(.english, notify: false)
    }

    override func tearDown() async throws {
        ShinL10n.setLanguage(.english, notify: false)
        try await super.tearDown()
    }

    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    private func allViews(_ root: UIView) -> [UIView] {
        root.isHidden ? [] : [root] + root.subviews.flatMap { allViews($0) }
    }

    /// Every user-visible string reachable from `controller`: its title, bar items, labels, buttons, text views,
    /// accessibility labels and menu entries.
    private func texts(of controller: UIViewController) -> [String] {
        var found: [String] = []
        if let title = controller.title { found.append(title) }
        if let title = controller.navigationItem.title { found.append(title) }
        for item in (controller.navigationItem.leftBarButtonItems ?? []) + (controller.navigationItem.rightBarButtonItems ?? []) {
            if let title = item.title { found.append(title) }
            if let label = item.accessibilityLabel { found.append(label) }
        }
        for view in allViews(controller.view) {
            if let label = view as? UILabel, !(label.superview is UIButton), let text = label.text { found.append(text) }
            if let field = view as? UITextField {
                if let text = field.text { found.append(text) }
                if let placeholder = field.placeholder { found.append(placeholder) }
            }
            if let text = (view as? UITextView)?.text { found.append(text) }
            if let button = view as? UIButton {
                if let title = button.configuration?.title { found.append(title) }
                if let title = button.title(for: .normal) { found.append(title) }
                for child in button.menu?.children ?? [] { found.append(child.title) }
            }
            if let label = view.accessibilityLabel { found.append(label) }
        }
        return found
    }

    private func makeWorkspace(theme: ShinTheme = .appDark) async -> GitWorkspaceViewController {
        let changes = [
            GitFileChange(path: "README.md", index: " ", worktree: "M", diff: L10nGitFixtures.diff),
            GitFileChange(path: "src/new file.swift", index: "A", worktree: " "),
        ]
        let commits = [
            GitCommit(hash: "abcdef1234567890abcdef1234567890abcdef12", author: "Tester", date: "2026-05-28",
                     subject: "Add commit detail", decorations: "HEAD -> main", graph: "* "),
        ]
        let model = GitWorkspaceModel(service: L10nGitService(changes: changes, commits: commits), root: "/repo")
        await model.loadWorkspace()
        await model.selectChange(changes[0], presentDetail: true)
        return GitWorkspaceViewController(model: model, theme: theme)
    }

    private func hosted(_ controller: UIViewController) {
        HostRender.host(controller, size: HostRender.Device.iPhone.size, theme: .dark)
    }

    func testGitWorkspaceSwitchesLiveAndPreservesTheRawDiff() async {
        let workspace = await makeWorkspace()
        hosted(workspace)
        XCTAssertEqual(workspace.modeControl.titleForSegment(at: 0), "Changes")
        XCTAssertEqual(workspace.modeControl.titleForSegment(at: 1), "History")
        XCTAssertTrue(texts(of: workspace).contains("new line"), "\(texts(of: workspace))")

        let expected: [(AppLanguage, String, String)] = [
            (.simplifiedChinese, "更改", "历史"),
            (.traditionalChinese, "變更", "歷史"),
        ]
        for (language, changes, history) in expected {
            ShinL10n.setLanguage(language, notify: false)
            workspace.applyLanguage()
            workspace.view.layoutIfNeeded()
            XCTAssertEqual(workspace.modeControl.titleForSegment(at: 0), changes, language.rawValue)
            XCTAssertEqual(workspace.modeControl.titleForSegment(at: 1), history, language.rawValue)
            let found = texts(of: workspace)
            XCTAssertTrue(["old line", "new line", "added line", "context line", "# Shinphony"].allSatisfy(found.contains),
                          "\(language.rawValue): the raw diff is untouched: \(found)")
            XCTAssertTrue(found.contains("README.md"), "paths stay raw")
            XCTAssertFalse(found.contains("Changes") || found.contains("Stage") || found.contains("Close"), "\(language.rawValue): \(found)")
        }
        ShinL10n.setLanguage(.english, notify: false)
        workspace.applyLanguage()
        XCTAssertEqual(workspace.modeControl.titleForSegment(at: 0), "Changes")
    }

    func testGitWorkspacePassesAX3AuditInZhHansAndZhHant() async {
        for language in [AppLanguage.simplifiedChinese, .traditionalChinese] {
            ShinL10n.setLanguage(language, notify: false)
            for category in [UIContentSizeCategory.large, .accessibilityExtraLarge] {
                for size in [CGSize(width: 320, height: 852), HostRender.Device.iPhone.size] {
                    let report = AccessibilityAudit.run(
                        await makeWorkspace(), screen: "git-l10n-\(language.rawValue)", size: size, theme: .dark,
                        category: category)
                    XCTAssertTrue(report.isClean, report.detail())
                }
            }
        }
    }

    /// Tier A evidence: the Git workspace in zh-Hans Dark, zh-Hant Light and zh-Hans at AX3 (`HOSTRENDER_OUT`).
    func testHostRendersGitWorkspaceInChinese() async throws {
        var written = 0
        let variants: [(String, AppLanguage, ShinTheme, HostRender.Theme, UIContentSizeCategory)] = [
            ("zh-Hans-dark", .simplifiedChinese, .appDark, .dark, .large),
            ("zh-Hant-light", .traditionalChinese, .appLight, .light, .large),
            ("zh-Hans-ax3", .simplifiedChinese, .appDark, .dark, .accessibilityExtraLarge),
        ]
        for (variant, language, theme, host, category) in variants {
            ShinL10n.setLanguage(language, notify: false)
            let data = try HostRender.png(
                of: await makeWorkspace(theme: theme), size: HostRender.Device.iPhone.size, theme: host,
                contentSizeCategory: category)
            XCTAssertGreaterThan(data.count, 5_000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "i18n-git-workspace-\(variant)", to: directory)
            }
            written += 1
        }
        XCTAssertEqual(written, 3)
    }
}
#endif
