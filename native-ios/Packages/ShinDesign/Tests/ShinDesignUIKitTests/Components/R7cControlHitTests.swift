#if canImport(UIKit)
import ShinDesign
import UIKit
import XCTest

/// R7c (iPad run 3, M5): tapping "Files" in the terminal's tool segment did nothing on the simulator. The item is a
/// UIControl whose pill is a plain UIView with user interaction on, so a real finger hit the pill, not the control,
/// and touchUpInside never fired (`tapForTesting` sends the action directly and hid it). A control's own decoration
/// must let the touch through to the control.
@MainActor
final class R7cControlHitTests: XCTestCase {
    private let theme = ShinTheme.shinphonyDark

    private func assertHitsItself(_ control: UIControl, size: CGSize, file: StaticString = #filePath, line: UInt = #line) {
        let host = UIView(frame: CGRect(origin: .zero, size: CGSize(width: size.width + 40, height: size.height + 40)))
        host.addSubview(control)
        control.translatesAutoresizingMaskIntoConstraints = true
        control.frame = CGRect(origin: CGPoint(x: 20, y: 20), size: size)
        control.setNeedsLayout()
        control.layoutIfNeeded()
        for point in [CGPoint(x: size.width / 2, y: size.height / 2), CGPoint(x: 14, y: size.height / 2),
                      CGPoint(x: size.width - 14, y: size.height / 2)] {
            let inHost = control.convert(point, to: host)
            let hit = host.hitTest(inHost, with: nil)
            XCTAssertTrue(hit === control, "\(type(of: control)) at \(point): touch lands on \(hit.map { "\(type(of: $0))" } ?? "nil")",
                          file: file, line: line)
        }
    }

    func testToolSegmentItemReceivesTheTouchAnywhereOnIt() {
        for showLabels in [true, false] {
            let item = ShinToolSegmentItem(theme: theme, segment: ShinToolSegment(systemImage: "folder", label: "Files"),
                                           showLabels: showLabels)
            assertHitsItself(item, size: CGSize(width: showLabels ? 90 : 48, height: 44))
        }
    }

    func testSegmentedItemsReceiveTheTouch() {
        let segmented = ShinToolSegmented(theme: theme, segments: [
            ShinToolSegment(systemImage: "terminal", label: "Terminal"),
            ShinToolSegment(systemImage: "folder", label: "Files"),
        ], selectedIndex: 0)
        segmented.frame = CGRect(x: 0, y: 0, width: 220, height: 44)
        segmented.translatesAutoresizingMaskIntoConstraints = true
        segmented.layoutIfNeeded()
        for item in segmented.segmentControls {
            let center = CGPoint(x: item.bounds.midX, y: item.bounds.midY)
            let hit = segmented.hitTest(item.convert(center, to: segmented), with: nil)
            XCTAssertTrue(hit === item, "segment \(item.accessibilityLabel ?? ""): \(hit.map { "\(type(of: $0))" } ?? "nil")")
        }
    }

    func testPillSegmentReceivesTheTouch() {
        for selected in [true, false] {
            assertHitsItself(ShinPillSegment(theme: theme, label: "Running", isSelected: selected), size: CGSize(width: 110, height: 44))
        }
    }
}
#endif
