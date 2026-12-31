#if os(iOS)
@testable import TerminalUI
import UIKit
import XCTest

@MainActor
final class TerminalSelectionArbitrationTests: XCTestCase {
    func testVerticalPanWinsBeforeDwell() {
        let recognizer = TerminalSelectionPressRecognizer(target: nil, action: nil)
        XCTAssertEqual(recognizer.allowedTouchTypes, [NSNumber(value: UITouch.TouchType.direct.rawValue)])
        XCTAssertEqual(recognizer.minimumPressDuration, 0.28)
        XCTAssertEqual(recognizer.allowableMovement, 14)
        XCTAssertTrue(TerminalSelectionPressRecognizer.verticalIntent(dx: 2, dy: 11, velocityY: 0))
        XCTAssertTrue(TerminalSelectionPressRecognizer.verticalIntent(dx: 1, dy: 2, velocityY: 71))
        XCTAssertFalse(TerminalSelectionPressRecognizer.verticalIntent(dx: 11, dy: 10, velocityY: 20))
    }
}
#endif
