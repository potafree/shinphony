#if canImport(UIKit)
import NotifyUI
import ShinDesign
import UIKit
import XCTest

/// MO-1: the question panel answers through a `SheetHandle`, which keeps the sheet weakly; a closure that captured the
/// sheet itself would keep the panel and its answer text alive after dismissal.
@MainActor
final class SheetHandleLifetimeTests: XCTestCase {
    func testQuestionPanelIsReleasedAfterAnAnswer() {
        weak var weakPanel: QuestionPanelViewController?
        weak var weakSheet: UIViewController?
        autoreleasepool {
            let handle = SheetHandle()
            let panel = QuestionPanelViewController(
                theme: .shinphonyDark,
                question: TaskQuestion(text: "Continue?", options: ["Yes", "No"]),
                target: "api", eventId: "event",
                availability: { .answerable },
                onSend: { _, _ in handle.dismiss() },
                onCancel: { handle.dismiss() })
            weakPanel = panel
            let sheet = UINavigationController(rootViewController: panel)
            sheet.modalPresentationStyle = .formSheet
            weakSheet = sheet
            handle.attach(sheet)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNil(weakPanel, "the question panel outlived its sheet")
        XCTAssertNil(weakSheet, "the sheet outlived its panel")
    }
}
#endif
