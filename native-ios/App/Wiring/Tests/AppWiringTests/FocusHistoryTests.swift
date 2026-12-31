import AppWiring
import XCTest

final class FocusHistoryTests: XCTestCase {
    func testCommandBracketGoesBackToThePreviousSession() {
        var history = FocusHistory()
        history.focused("a")
        history.focused("b")
        history.focused("c")
        XCTAssertEqual(history.previous(open: ["a", "b", "c"]), "b")
        history.focused("b")
        XCTAssertEqual(history.previous(open: ["a", "b", "c"]), "c")
    }

    func testClosedSessionsAreSkipped() {
        var history = FocusHistory()
        history.focused("a")
        history.focused("b")
        history.focused("c")
        XCTAssertEqual(history.previous(open: ["a", "c"]), "a")
        XCTAssertNil(history.previous(open: ["c"]))
    }

    func testRefocusingMovesASessionToTheFront() {
        var history = FocusHistory()
        history.focused("a")
        history.focused("b")
        history.focused("a")
        XCTAssertEqual(history.previous(open: ["a", "b"]), "b")
        XCTAssertEqual(history.current, "a")
    }
}
