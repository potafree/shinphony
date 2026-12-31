#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import NotifyUI

@MainActor
final class AtlasP0P1NotifyUIKitTests: XCTestCase {
    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    /// P1-2: QuestionPanelViewController toggles Send bar button style to .plain while disabled
    /// and restores .done when enabled, avoiding ~1.15:1 grey-on-grey contrast in iOS 27 Dark Mode.
    func testP1_2_QuestionPanelDisabledSendButtonUsesPlainStyleAndDoneWhenEnabled() throws {
        var avail: QuestionAvailability = .answerable
        let vc = QuestionPanelViewController(
            theme: .appDark,
            question: TaskQuestion(text: "Keep aliases?", options: ["Yes", "No"]),
            target: "prod/shell",
            eventId: "ev-1",
            availability: { avail },
            onSend: { _, _ in })
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)

        let send = try XCTUnwrap(vc.navigationItem.rightBarButtonItem)
        XCTAssertFalse(send.isEnabled)
        XCTAssertEqual(send.style, .plain, "Disabled Send button must use .plain style")

        let input = try XCTUnwrap(descendants(of: vc.view).compactMap { $0 as? UITextView }.first)
        input.text = "Keep them"
        vc.textViewDidChange(input)
        XCTAssertTrue(send.isEnabled)
        XCTAssertEqual(send.style, .done, "Enabled Send button must use .done style")

        avail = .reconnect
        vc.refreshAvailability()
        XCTAssertFalse(send.isEnabled)
        XCTAssertEqual(send.style, .plain, "Unavailable Send button returns to .plain style")
    }

    /// P1-4: NotifyStyle pins insetGrouped UITableView to view.leadingAnchor/trailingAnchor (not safeAreaLayoutGuide)
    /// so UITableView applies Duo's safeAreaInsets internally and preserves 16pt continuous card corners.
    func testP1_4_QuestionPanelPinsGroupedTableToViewHorizontalEdgesNotSafeArea() {
        let vc = QuestionPanelViewController(
            theme: .appDark,
            question: TaskQuestion(text: "Keep aliases?", options: ["Yes"]),
            target: "prod/shell",
            eventId: "ev-2",
            availability: { .answerable },
            onSend: { _, _ in })
        _ = HostRender.host(vc, size: CGSize(width: 466, height: 678), theme: .dark)
        vc.view.layoutIfNeeded()

        let safeGuide = vc.view.safeAreaLayoutGuide
        let horizontal = vc.view.constraints.filter { c in
            let involvesTable = (c.firstItem as AnyObject? === vc.tableView || c.secondItem as AnyObject? === vc.tableView)
            let isHorizontal = [.leading, .trailing, .left, .right, .centerX].contains(c.firstAttribute)
            return involvesTable && isHorizontal
        }
        let pinsToRawView = horizontal.filter {
            ($0.firstItem as AnyObject? === vc.view) || ($0.secondItem as AnyObject? === vc.view)
        }
        let pinsToSafeArea = horizontal.filter {
            ($0.firstItem as AnyObject? === safeGuide) || ($0.secondItem as AnyObject? === safeGuide)
        }
        XCTAssertGreaterThanOrEqual(
            pinsToRawView.count, 2,
            "insetGrouped tableView must pin horizontal edges to view (not safeAreaLayoutGuide) so Duo keeps 16pt corners")
        XCTAssertTrue(
            pinsToSafeArea.isEmpty,
            "insetGrouped tableView must not pin horizontal edges to safeAreaLayoutGuide (found \(pinsToSafeArea))")
    }
}
#endif
