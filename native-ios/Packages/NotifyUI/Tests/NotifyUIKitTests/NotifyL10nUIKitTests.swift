#if canImport(UIKit)
import Foundation
import HostRender
import NotifyUI
import ShinDesign
import ShinL10n
import UIKit
import XCTest

/// #906 PR 3 (criterion 3.3): the agent question panel and the notification permission prompt render localized
/// prompts and actions in zh-Hans and zh-Hant, keep the agent's own question text raw and pass the audit.
@MainActor
final class NotifyL10nUIKitTests: XCTestCase {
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

    private func panel(question: TaskQuestion? = nil) -> QuestionPanelViewController {
        QuestionPanelViewController(
            theme: .shinphonyDark,
            question: question ?? TaskQuestion(
                text: "Which mailbox should the agent use for the report?",
                options: ["Use the work mailbox", "Use the personal mailbox"]),
            contextText: "Codex · term", target: "tmux: work", eventId: "event-42",
            availability: { .answerable }, onSend: { _, _ in })
    }

    private func prompt() -> NotificationPermissionPromptViewController {
        NotificationPermissionPromptViewController(theme: .shinphonyDark)
    }

    private func hosted(_ controller: UIViewController) {
        HostRender.host(UINavigationController(rootViewController: controller), size: HostRender.Device.iPhone.size,
                        theme: .dark)
    }

    func testQuestionPanelAndPermissionPromptRenderInZhHansAndZhHant() {
        let english = panel()
        hosted(english)
        XCTAssertTrue(texts(of: english).contains("Question"), "\(texts(of: english))")
        XCTAssertTrue(texts(of: english).contains("Send"))

        let expected: [(AppLanguage, String, String, String, String)] = [
            (.simplifiedChinese, "问题", "发送", "取消", "允许通知"),
            (.traditionalChinese, "問題", "傳送", "取消", "允許通知"),
        ]
        for (language, title, send, cancel, allow) in expected {
            ShinL10n.setLanguage(language, notify: false)
            let name = language.rawValue
            let question = panel()
            hosted(question)
            let found = texts(of: question)
            XCTAssertTrue(found.contains(title), "\(name): \(found)")
            XCTAssertTrue(found.contains(send), "\(name): \(found)")
            XCTAssertTrue(found.contains(cancel), "\(name): \(found)")
            XCTAssertTrue(found.contains { $0.contains("Use the work mailbox") }, "\(name): the agent's options stay raw: \(found)")
            XCTAssertFalse(found.contains("Send") || found.contains("Question"), "\(name): \(found)")
            XCTAssertNotNil(question.navigationItem.rightBarButtonItem, "\(name): Send stays in the bar (M126)")

            let permission = prompt()
            hosted(permission)
            XCTAssertTrue(texts(of: permission).contains(allow), "\(name): \(texts(of: permission))")
            XCTAssertFalse(texts(of: permission).contains("Allow Notifications"), name)

            let sizes = [CGSize(width: 320, height: 852), HostRender.Device.iPhone.size]
            let categories: [UIContentSizeCategory] = [.large, .accessibilityExtraLarge]
            assertClean(AccessibilityAudit.matrix("notify-l10n-question-\(name)", sizes: sizes, categories: categories) {
                self.panel()
            })
            assertClean(AccessibilityAudit.matrix("notify-l10n-free-text-\(name)", sizes: sizes, categories: categories) {
                self.panel(question: TaskQuestion(text: "When should I deploy?", options: []))
            })
            assertClean(AccessibilityAudit.matrix("notify-l10n-prompt-\(name)", sizes: sizes, categories: categories) {
                self.prompt()
            })
        }
    }

    /// Tier A evidence: the question panel in zh-Hans Dark, zh-Hant Light and zh-Hans at AX3 (`HOSTRENDER_OUT`).
    func testHostRendersQuestionPanelInChinese() throws {
        var written = 0
        let variants: [(String, AppLanguage, ShinTheme, HostRender.Theme, UIContentSizeCategory)] = [
            ("zh-Hans-dark", .simplifiedChinese, .appDark, .dark, .large),
            ("zh-Hant-light", .traditionalChinese, .appLight, .light, .large),
            ("zh-Hans-ax3", .simplifiedChinese, .appDark, .dark, .accessibilityExtraLarge),
        ]
        for (variant, language, theme, host, category) in variants {
            ShinL10n.setLanguage(language, notify: false)
            let controller = QuestionPanelViewController(
                theme: theme,
                question: TaskQuestion(text: "Which mailbox should the agent use for the report?",
                                       options: ["Use the work mailbox", "Use the personal mailbox"]),
                contextText: "Codex · term", target: "tmux: work", eventId: "event-42",
                availability: { .answerable }, onSend: { _, _ in })
            let data = try HostRender.png(
                of: UINavigationController(rootViewController: controller), size: HostRender.Device.iPhone.size,
                theme: host, contentSizeCategory: category)
            XCTAssertGreaterThan(data.count, 5_000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "i18n-question-panel-\(variant)", to: directory)
            }
            written += 1
        }
        XCTAssertEqual(written, 3)
    }

    /// #906 PR 3: a free-text answer goes to an agent, so it keeps the prompt bucket (never ASCII-only).
    func testFreeTextAnswerKeepsThePromptKeyboardBucket() {
        let controller = panel(question: TaskQuestion(text: "When should I deploy?", options: []))
        hosted(controller)
        let inputs = allViews(controller.view).compactMap { $0 as? UITextView }
        XCTAssertFalse(inputs.isEmpty)
        for input in inputs {
            XCTAssertEqual(input.textInputContextIdentifier, "net.potafree.shinphony.input.prompt")
            XCTAssertEqual(input.smartQuotesType, .no)
        }
    }
}
#endif
