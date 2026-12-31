import TerminalCore
import XCTest
@testable import TerminalUI

final class ScrollRouterTests: XCTestCase {
    private func route(_ screen: ScreenBuffer, _ tracking: MouseTracking, alternateScroll: Bool = true,
                       _ source: ScrollSource = .plain) -> ScrollRoute {
        ScrollRouter.route(screen: screen, mouseMode: MouseMode(tracking: tracking, alternateScroll: alternateScroll),
                           source: source)
    }

    func testPrimaryWithoutMouseTrackingScrollsScrollback() {
        XCTAssertEqual(route(.primary, .none), .scrollback)
    }

    func testPrimaryWithWheelReportingSendsWheelReports() {
        XCTAssertEqual(route(.primary, .normal), .wheelReports)
        XCTAssertEqual(route(.primary, .button), .wheelReports)
        XCTAssertEqual(route(.primary, .any), .wheelReports)
    }

    func testPrimaryWithX10TrackingScrollsScrollback() {
        XCTAssertEqual(route(.primary, .x10), .scrollback)
    }

    func testHcOnPrimaryScrollsScrollbackEvenWhenTheProgramReportsTheWheel() {
        XCTAssertEqual(route(.primary, .none, .hc), .scrollback)
        XCTAssertEqual(route(.primary, .button, .hc), .scrollback)
        XCTAssertEqual(route(.primary, .any, .hc), .scrollback)
    }

    func testAlternateWithWheelReportingSendsWheelReports() {
        XCTAssertEqual(route(.alternate, .button), .wheelReports)
        XCTAssertEqual(route(.alternate, .any, alternateScroll: false), .wheelReports)
    }

    func testHcOnAlternateSendsWheelReports() {
        XCTAssertEqual(route(.alternate, .normal, .hc), .wheelReports)
    }

    func testAlternateWithoutReportingSendsArrowsWhenAlternateScrollIsOn() {
        XCTAssertEqual(route(.alternate, .none), .arrows)
        XCTAssertEqual(route(.alternate, .x10), .arrows)
        XCTAssertEqual(route(.alternate, .none, .hc), .arrows)
    }

    func testAlternateWithoutReportingAndAlternateScrollOffScrollsScrollback() {
        XCTAssertEqual(route(.alternate, .none, alternateScroll: false), .scrollback)
    }

    func testPrimaryIgnoresAlternateScrollMode() {
        XCTAssertEqual(route(.primary, .none, alternateScroll: true), .scrollback)
        XCTAssertEqual(route(.primary, .none, alternateScroll: false), .scrollback)
    }

    func testControllerRouteFollowsTheTerminalModes() throws {
        let terminal = try Terminal(cols: 20, rows: 5, cellWidth: 16, cellHeight: 34, scrollbackLines: 100)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: 16, cellPixelHeight: 34, scale: 2)
        XCTAssertEqual(controller.scrollRoute, .scrollback)
        controller.feed(Data("\u{1B}[?1049h".utf8))
        XCTAssertEqual(controller.scrollRoute, .arrows)
        controller.feed(Data("\u{1B}[?1002h\u{1B}[?1006h".utf8))
        XCTAssertEqual(controller.scrollRoute, .wheelReports)
        controller.feed(Data("\u{1B}[?1049l".utf8))
        XCTAssertEqual(controller.scrollRoute, .wheelReports)
        controller.scrollSource = .hc
        XCTAssertEqual(controller.scrollRoute, .scrollback)
    }
}
