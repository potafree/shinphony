#if canImport(UIKit)
import AppCore
import Foundation
import HostRender
import MigrationUI
import ShinDesign
import ShinL10n
import UIKit
import XCTest

/// #906 PR 3 (criterion 3.3): the "Could not read saved computers" recovery page renders localized prompts and
/// actions in zh-Hans and zh-Hant and passes the audit at Large and 320 pt AX3.
@MainActor
final class MigrationL10nUIKitTests: XCTestCase {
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
        [root] + root.subviews.flatMap { allViews($0) }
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
            if let label = view as? UILabel, let text = label.text { found.append(text) }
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

    private func diagnostic() -> MigrationDiagnosticRecord {
        MigrationDiagnosticRecord(statuses: [
            .serverProfiles: .unreadable(reason: "malformed"),
            .knownHosts: .unreadable(reason: "malformed"),
            .faceIDPolicy: .ok(count: 6),
        ])
    }

    private func unreadable() -> MigrationUnreadableViewController {
        MigrationUnreadableViewController(theme: .shinphonyDark, diagnostic: diagnostic())
    }

    private func list() -> MigrationRecoveryListViewController {
        MigrationRecoveryListViewController(
            theme: .shinphonyDark, items: MigrationRecoveryItem.Kind.allCases.map { MigrationRecoveryItem(kind: $0) },
            onSelect: { _ in })
    }

    private func hosted(_ controller: UIViewController) {
        HostRender.host(UINavigationController(rootViewController: controller), size: HostRender.Device.iPhone.size,
                        theme: .dark)
    }

    func testUnreadablePageAndRecoveryListRenderInZhHansAndZhHantAndPassAX3Audit() {
        let english = unreadable()
        hosted(english)
        XCTAssertTrue(texts(of: english).contains("Could not read saved computers"), "\(texts(of: english))")

        let expected: [(AppLanguage, String, String, String, String)] = [
            (.simplifiedChinese, "无法读取已保存的电脑", "发送诊断信息", "添加一台电脑", "已保存的数据需要处理"),
            (.traditionalChinese, "無法讀取已儲存的電腦", "傳送診斷資訊", "新增一台電腦", "已儲存的資料需要處理"),
        ]
        for (language, title, send, add, listTitle) in expected {
            ShinL10n.setLanguage(language, notify: false)
            let name = language.rawValue
            let page = unreadable()
            hosted(page)
            let found = texts(of: page)
            XCTAssertTrue(found.contains(title), "\(name): \(found)")
            XCTAssertTrue(found.contains(send), "\(name): \(found)")
            XCTAssertTrue(found.contains(add), "\(name): \(found)")
            XCTAssertFalse(found.contains("Send diagnostics") || found.contains("Add a computer"), name)
            XCTAssertEqual(MigrationRecoveryScreen.recoveryListTitle, listTitle, name)

            let sizes = [CGSize(width: 320, height: 852), HostRender.Device.iPhone.size]
            let categories: [UIContentSizeCategory] = [.large, .accessibilityExtraLarge]
            assertClean(AccessibilityAudit.matrix("migration-l10n-unreadable-\(name)", sizes: sizes, categories: categories) {
                self.unreadable()
            })
            assertClean(AccessibilityAudit.matrix("migration-l10n-list-\(name)", sizes: sizes, categories: categories) {
                self.list()
            })
        }
    }
}
#endif
