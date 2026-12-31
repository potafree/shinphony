import ShinDesign
import XCTest

final class AdaptivePanelLayoutTests: XCTestCase {
    private let container = CGRect(x: 0, y: 0, width: 1032, height: 1376)
    private let noInsets = ShinEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

    func testAdaptivePanelCentredWithoutAnchor() {
        let frame = ShinAdaptivePanelLayout.frame(
            container: container, safeArea: noInsets, keyboardHeight: 0,
            anchor: nil, avoid: nil)
        XCTAssertEqual(frame.width, 440, accuracy: 0.001)
        XCTAssertLessThanOrEqual(frame.height, 680)
        XCTAssertLessThanOrEqual(frame.height, 1376 * 0.85 + 0.001)
        XCTAssertEqual(frame.midX, 516, accuracy: 0.001)
        XCTAssertEqual(frame.midY, 688, accuracy: 0.001)
    }

    func testAdaptivePanelStaysAboveKeyboard() {
        let frame = ShinAdaptivePanelLayout.frame(
            container: container, safeArea: noInsets, keyboardHeight: 400,
            anchor: nil, avoid: nil)
        XCTAssertLessThanOrEqual(frame.maxY, 1376 - 400 - 16 + 0.001)
        XCTAssertGreaterThan(frame.height, 500)
    }

    func testAdaptivePanelAnchoredBelowAnchorClearOfAvoidedCard() {
        let card = CGRect(x: 296, y: 300, width: 440, height: 120)
        let anchor = CGRect(x: 692, y: 376, width: 44, height: 44)
        let frame = ShinAdaptivePanelLayout.frame(
            container: container, safeArea: noInsets, keyboardHeight: 0,
            anchor: anchor, avoid: card)
        XCTAssertGreaterThanOrEqual(frame.minY, 420)
        XCTAssertEqual(frame.width, 440, accuracy: 0.001)
        XCTAssertLessThanOrEqual(frame.maxX, 1032 - 16 + 0.001)
        XCTAssertGreaterThanOrEqual(frame.maxX, 692 + 44 - 16 - 0.001)
    }

    func testAdaptivePanelAbsurdKeyboardInsetStaysFinite() {
        let frame = ShinAdaptivePanelLayout.frame(
            container: container, safeArea: noInsets, keyboardHeight: 1e7,
            anchor: nil, avoid: nil)
        XCTAssertTrue(frame.minX.isFinite && frame.minY.isFinite)
        XCTAssertTrue(frame.width.isFinite && frame.height.isFinite)
        XCTAssertGreaterThanOrEqual(frame.height, 0)
        XCTAssertLessThanOrEqual(frame.maxY, container.height + 0.001)
    }

    func testAdaptivePanelShortWindowStaysFinite() {
        let short = CGRect(x: 0, y: 0, width: 1032, height: 60)
        let insets = ShinEdgeInsets(top: 40, left: 0, bottom: 40, right: 0)
        let frame = ShinAdaptivePanelLayout.frame(
            container: short, safeArea: insets, keyboardHeight: 0,
            anchor: CGRect(x: 900, y: 0, width: 44, height: 44), avoid: nil)
        XCTAssertTrue(frame.minX.isFinite && frame.minY.isFinite)
        XCTAssertTrue(frame.width.isFinite && frame.height.isFinite)
        XCTAssertGreaterThanOrEqual(frame.height, 0)
        XCTAssertLessThanOrEqual(frame.width, 1032)
    }

    func testAdaptivePanelGoesAboveAnchorWhenNoRoomBelow() {
        let anchor = CGRect(x: 500, y: 1300, width: 44, height: 44)
        let frame = ShinAdaptivePanelLayout.frame(
            container: container, safeArea: noInsets, keyboardHeight: 0,
            anchor: anchor, avoid: nil)
        XCTAssertLessThan(frame.maxY, anchor.minY)
    }
}
