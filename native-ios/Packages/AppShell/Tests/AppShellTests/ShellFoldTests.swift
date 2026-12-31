import AppShell
import XCTest

final class ShellFoldTests: XCTestCase {
    func testBookPostureSidebarEndsAtFoldAndKeepsFoldEmpty() {
        let vertical = [ShellRect(x: 455.5, y: 0, width: 40, height: 669)]
        XCTAssertEqual(ShellFold.bookSidebar(folds: vertical, left: 0, width: 951), ShellSidebarSplit(sidebar: 455.5, gap: 40))
        let horizontal = [ShellRect(x: 0, y: 455, width: 951, height: 40)]
        XCTAssertNil(ShellFold.bookSidebar(folds: horizontal, left: 0, width: 951))
        XCTAssertNil(ShellFold.bookSidebar(folds: [], left: 0, width: 951))
    }

    func testVerticalFoldNeverCarriesHeaderControls() {
        let fold = ShellRect(x: 455.5, y: 0, width: 40, height: 669)
        let slots = ShellFold.headerSlots(width: 951, top: 0, height: 48, folds: [fold])
        XCTAssertEqual(slots, [
            ShellRect(x: 0, y: 0, width: 455.5, height: 48),
            ShellRect(x: 495.5, y: 0, width: 455.5, height: 48),
        ])
        for slot in slots {
            XCTAssertFalse(slot.intersects(fold))
        }
    }

    func testNoFoldKeepsOneFullWidthHeaderSlot() {
        XCTAssertEqual(ShellFold.headerSlots(width: 393, top: 59, height: 44, folds: []),
                       [ShellRect(x: 0, y: 59, width: 393, height: 44)])
        let below = ShellRect(x: 0, y: 400, width: 393, height: 20)
        XCTAssertEqual(ShellFold.headerSlots(width: 393, top: 59, height: 44, folds: [below]),
                       [ShellRect(x: 0, y: 59, width: 393, height: 44)])
    }

    func testHorizontalFoldEndsTheTopRegion() {
        let fold = ShellRect(x: 0, y: 455, width: 669, height: 40)
        XCTAssertEqual(ShellFold.topRegionHeight(height: 951, folds: [fold]), 455)
        XCTAssertNil(ShellFold.topRegionHeight(height: 951, folds: [ShellRect(x: 300, y: 0, width: 40, height: 951)]))
        XCTAssertNil(ShellFold.topRegionHeight(height: 951, folds: []))
    }

    func testFoldsAreReportedInWindowCoordinates() {
        let window = ShellRect(x: 480, y: 0, width: 471, height: 669)
        let screenFolds = [ShellRect(x: 455.5, y: 0, width: 40, height: 669)]
        XCTAssertEqual(ShellFold.local(screenFolds, windowFrame: window), [ShellRect(x: 0, y: 0, width: 15.5, height: 669)])
        let outside = [ShellRect(x: 100, y: 0, width: 40, height: 669)]
        XCTAssertEqual(ShellFold.local(outside, windowFrame: window), [])
    }

    func testHeaderSlotsAvoidFoldInWindowCoordinates() {
        let window = ShellRect(x: 200, y: 0, width: 751, height: 669)
        let local = ShellFold.local([ShellRect(x: 455.5, y: 0, width: 40, height: 669)], windowFrame: window)
        let slots = ShellFold.headerSlots(width: 751, top: 0, height: 48, folds: local)
        XCTAssertEqual(slots.map(\.x), [0, 295.5])
        XCTAssertEqual(ShellFold.widestSlot(slots), ShellRect(x: 295.5, y: 0, width: 455.5, height: 48))
    }
}
