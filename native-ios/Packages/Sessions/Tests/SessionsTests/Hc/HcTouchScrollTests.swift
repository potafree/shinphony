import Foundation
import XCTest
@testable import Sessions

final class HcTouchScrollTests: XCTestCase {
    func testHcFullscreenTouchEmitsSGRWheelBothWaysWithoutSideband() {
        XCTAssertEqual(
            HcTouchScroll.action(alternate: true, reportsWheel: true, hasHistory: false, longPress: false),
            .wheelReports)
        XCTAssertEqual(
            String(decoding: HcTouchScroll.sgrWheel(down: false, x: 10, y: 5), as: UTF8.self),
            "\u{1b}[<64;10;5M")
        XCTAssertEqual(
            String(decoding: HcTouchScroll.sgrWheel(down: true, x: 10, y: 5), as: UTF8.self),
            "\u{1b}[<65;10;5M")
    }

    func testHcOrdinaryShellScrollsHistoryWithoutRemoteKeysOrSideband() {
        XCTAssertEqual(
            HcTouchScroll.action(alternate: false, reportsWheel: false, hasHistory: true, longPress: false),
            .scrollback)
        XCTAssertEqual(
            HcTouchScroll.action(alternate: false, reportsWheel: true, hasHistory: true, longPress: false),
            .scrollback)
    }

    func testHcShellWithNoHistorySendsNoFabricatedKeys() {
        XCTAssertEqual(
            HcTouchScroll.action(alternate: false, reportsWheel: false, hasHistory: false, longPress: false),
            .none)
        XCTAssertEqual(
            HcTouchScroll.action(alternate: true, reportsWheel: false, hasHistory: false, longPress: false),
            .none)
    }

    func testHcMouseAwareLongPressSelectsLinkWithoutWheelOrSideband() {
        XCTAssertEqual(
            HcTouchScroll.action(alternate: true, reportsWheel: true, hasHistory: false, longPress: true),
            .selectLink)
        XCTAssertEqual(
            HcTouchScroll.action(alternate: false, reportsWheel: false, hasHistory: true, longPress: true),
            .scrollback)
    }
}
