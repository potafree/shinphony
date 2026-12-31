import Foundation
import ShinModels
import XCTest
@testable import ShinRouting

/// Port of flutter_test/notification_session_fallback_test.dart: the decision a host's list makes for a tap that
/// named a project but no pane. The list widget (NR-67) renders the pick; this decides it.
final class SessionFallbackTests: XCTestCase {
    static let hc3 = RemoteSessionTarget(manager: .hc, name: "t3", directory: "/Volumes/work/repos/Shinphony")
    static let flare = RemoteSessionTarget(manager: .tmux, name: "flare", directory: "/Volumes/work/repos/spendflare")
    static let term = RemoteSessionTarget(manager: .tmux, name: "term", directory: "/Volumes/work/repos/Shinphony/")

    func testProjectComesWithTheTapUnsafeValuesAreDropped() {
        func parse(_ project: Any) -> String? {
            PushTap.parse(["version": 1, "hostId": "h", "eventId": "e", "status": "attention",
                           "details": ["project": project]])?.project
        }
        XCTAssertEqual(parse("Shinphony"), "Shinphony")
        XCTAssertNil(parse("a/b"))
        XCTAssertNil(parse("x\ny"))
        XCTAssertNil(parse(""))
        XCTAssertNil(parse(String(repeating: "p", count: 65)))
    }

    func testSessionsInAProjectMatchTheLastDirectoryComponentOnly() {
        XCTAssertEqual(ProjectFallback.inProject([Self.hc3, Self.flare, Self.term], "Shinphony").map(\.name), ["t3", "term"])
        XCTAssertEqual(ProjectFallback.inProject([Self.hc3, Self.flare], "spendflare").map(\.name), ["flare"])
        XCTAssertTrue(ProjectFallback.inProject([Self.hc3], "Shin").isEmpty)
    }

    func testOneSessionInTheProjectOpensByItself() {
        var fallback = ProjectFallback(project: "Shinphony")
        let pick = fallback.loaded([Self.hc3, Self.flare])
        XCTAssertEqual(pick, .open(Self.hc3, newWorkspace: true))
    }

    func testSeveralSessionsThePickerStaysSearchedByTheProject() {
        var fallback = ProjectFallback(project: "Shinphony")
        let pick = fallback.loaded([Self.hc3, Self.flare, Self.term])
        XCTAssertEqual(pick, .filter(query: "Shinphony", matches: [Self.hc3, Self.term]))
        XCTAssertFalse(pick.shown.contains { $0.name == "flare" }, "other projects filtered out")
    }

    func testNoMatchForTheTapProjectCallsTheTapCallbackOnce() {
        var fallback = ProjectFallback(project: "Nothing")
        XCTAssertEqual(fallback.loaded([Self.hc3, Self.flare]), .noMatch(all: [Self.hc3, Self.flare]))
        XCTAssertTrue(fallback.takeNoMatchReport())
        _ = fallback.loaded([Self.hc3, Self.flare])
        XCTAssertFalse(fallback.takeNoMatchReport(), "a refresh never reports the same tap twice")
    }

    func testMatchesOfferedAndTheUserLeavesTheRowStays() {
        var fallback = ProjectFallback(project: "Shinphony")
        _ = fallback.loaded([Self.hc3, Self.flare, Self.term])
        XCTAssertFalse(fallback.takeNoMatchReport(), "N \u{00A7}1a: offered matches leave the row alone")
    }

    func testPickerOpenedByHandNeverMarksAnEarlierTapRowGone() {
        var fallback = ProjectFallback(project: nil)
        XCTAssertEqual(fallback.loaded([]), .plain(all: []))
        XCTAssertFalse(fallback.takeNoMatchReport())
    }
}
