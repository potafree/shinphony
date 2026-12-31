#if canImport(UIKit)
import HostRender
import NotifyUI
import ShinDesign
import UIKit
import XCTest

@MainActor
final class AccessibilityAuditTests: XCTestCase {
    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    private func screen(
        question: TaskQuestion = TaskQuestion(
            text: "A very long question that keeps going and going about which mailbox the agent should use for the report",
            options: ["Use the work mailbox", "Use the personal mailbox"]),
        availability: @escaping () -> QuestionAvailability = { .answerable }
    ) -> UIViewController {
        QuestionPanelViewController(
            theme: .shinphonyDark,
            question: question,
            contextText: "Codex · term",
            target: "tmux: work",
            eventId: "event-42",
            availability: availability,
            onSend: { _, _ in })
    }

    func testQuestionPanelsHaveNoAX3OrAX5Violations() {
        assertClean(AccessibilityAudit.matrix("notify-question") {
            self.screen()
        })
        assertClean(AccessibilityAudit.matrix("notify-question-free-text") {
            self.screen(question: TaskQuestion(text: "When should I deploy the release?", options: []))
        })
        assertClean(AccessibilityAudit.matrix("notify-question-connecting") {
            self.screen(availability: { .connecting })
        })
    }
}
#endif
