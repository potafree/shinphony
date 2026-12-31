#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest

/// #876 round 2: a hidden title label in a plain subview still reports its intrinsic width, so an icon-only item
/// used to reserve the width of "Terminal" to the right of the icon (the Duo `[>_      ]` pill).
@MainActor
final class ToolSegmentItemLayoutTests: XCTestCase {
    private func laidOut(showLabels: Bool, showIcons: Bool) -> ShinToolSegmentItem {
        let item = ShinToolSegmentItem(
            theme: .appDark, segment: ShinToolSegment(systemImage: "terminal", label: "Terminal"),
            showLabels: showLabels, showIcons: showIcons)
        let size = item.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
        item.translatesAutoresizingMaskIntoConstraints = true
        item.frame = CGRect(origin: CGPoint(x: 10, y: 10), size: size)
        host.addSubview(item)
        item.setItemSelected(true)
        host.layoutIfNeeded()
        item.layoutIfNeeded()
        retained.append(host)
        return item
    }

    private var retained: [UIView] = []

    func testIconOnlyToolSegmentCentersIconWithoutHiddenLabelWidth() {
        let item = laidOut(showLabels: false, showIcons: true)
        XCTAssertLessThanOrEqual(item.pillView.bounds.width, 46, "icon + 9pt each side, not + the hidden \"Terminal\"")
        XCTAssertGreaterThan(item.pillView.bounds.width, 0)
        XCTAssertLessThanOrEqual(abs(item.imageView.frame.midX - item.pillView.bounds.midX), 1.0, "icon is centred in its pill")
        XCTAssertEqual(item.accessibilityLabel, "Terminal", "VoiceOver still reads the tool name")
        XCTAssertTrue(item.titleLabel.isHidden)
    }

    func testLabelOnlyToolSegmentHasNoHiddenIconWidth() {
        let item = laidOut(showLabels: true, showIcons: false)
        let text = item.titleLabel.intrinsicContentSize.width
        XCTAssertLessThanOrEqual(item.pillView.bounds.width, text + 24 + 1, "12pt each side of the text only")
        XCTAssertEqual(item.titleLabel.frame.minX, 12, accuracy: 1.0)
        XCTAssertEqual(item.accessibilityLabel, "Terminal")
    }

    func testIconAndLabelToolSegmentKeepsBothWithSixPointGap() {
        let item = laidOut(showLabels: true, showIcons: true)
        XCTAssertEqual(item.imageView.frame.minX, 12, accuracy: 1.0)
        XCTAssertEqual(item.titleLabel.frame.minX - item.imageView.frame.maxX, 6, accuracy: 1.0)
        XCTAssertEqual(item.pillView.bounds.maxX - item.titleLabel.frame.maxX, 12, accuracy: 1.0)
    }
}
#endif
