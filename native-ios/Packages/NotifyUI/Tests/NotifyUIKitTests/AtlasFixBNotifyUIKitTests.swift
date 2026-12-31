#if canImport(UIKit)
import ShinDesign
import UIKit
import XCTest
@testable import NotifyUI

@MainActor
final class AtlasFixBNotifyUIKitTests: XCTestCase {
    func testP1_1_SendHasExplicitDisabledTitleAttributes() throws {
        let theme = ShinTheme.appDark
        let vc = QuestionPanelViewController(
            theme: theme, question: TaskQuestion(text: "Continue?", options: []),
            contextText: "Codex · term", target: "tmux: work", eventId: "event-42",
            availability: { .answerable }, onSend: { _, _ in })
        let send = try XCTUnwrap(vc.navigationItem.rightBarButtonItem)
        let attrs = try XCTUnwrap(send.titleTextAttributes(for: .disabled))
        XCTAssertEqual(attrs[.foregroundColor] as? UIColor, theme.text.withAlpha(0.42).uiColor)
    }
}
#endif
