import ShinDesign
import XCTest

final class MiddleEllipsisTests: XCTestCase {
    private func cut(_ s: String, _ max: Int) -> String {
        ShinMiddleEllipsis.shown(s, fits: { $0.count <= max })
    }

    func testMiddleEllipsisShortTextUnchanged() {
        XCTAssertEqual(cut("/srv/app", 20), "/srv/app")
    }

    func testMiddleEllipsisKeepsStartAndWholeLastComponent() {
        let path = "/private/var/folders/xy/T/shinphony-fixture-1234/workspace-lab"
        let shown = cut(path, 30)
        XCTAssertLessThanOrEqual(shown.count, 30)
        XCTAssertTrue(shown.hasPrefix("/private"), shown)
        XCTAssertTrue(shown.hasSuffix("/workspace-lab"), shown)
        XCTAssertTrue(shown.contains("…"), shown)
    }

    func testMiddleEllipsisFallsBackToShorterTail() {
        let shown = cut("/a/" + String(repeating: "x", count: 40), 12)
        XCTAssertLessThanOrEqual(shown.count, 12)
        XCTAssertTrue(shown.contains("…"), shown)
    }

    func testMiddleEllipsisNoSlashKeepsThirdTail() {
        let shown = cut("abcdefghijklmnopqrstuvwxyz", 10)
        XCTAssertLessThanOrEqual(shown.count, 10)
        XCTAssertTrue(shown.hasSuffix("yz"), shown)
    }

    func testMiddleEllipsisTinyWidthFallsBackToEllipsisOnly() {
        XCTAssertEqual(cut("/very/long/path/component", 1), "…")
    }
}
