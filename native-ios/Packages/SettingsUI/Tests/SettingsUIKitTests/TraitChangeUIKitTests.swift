import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinTrace
import UIKit
import XCTest
@testable import SettingsUI

/// R6 (#699, M125): a registerForTraitChanges handler receives the PREVIOUS traits. After one Large → AX3 change the
/// Support page must already be drawn at AX3, not one change behind.
@MainActor
final class SettingsTraitChangeUIKitTests: XCTestCase {
    private func find(_ id: String, in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == id { return view }
        for sub in view.subviews { if let hit = find(id, in: sub) { return hit } }
        return nil
    }

    func testSupportDiagnosticsReportsAX3AfterOneTraitChange() {
        let vc = SupportDiagnosticsViewController(
            theme: .appDark, diagnostics: SupportDiagnostics(), trace: TapTrace(),
            now: { Date(timeIntervalSince1970: 1_763_250_000) }, copyText: { _ in })
        HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark, contentSizeCategory: .large)
        // F2 (#752): the pills became a segmented control; the page's own text is what must follow the change.
        func summaryPointSize() -> CGFloat {
            (find("support.summary", in: vc.view) as? UITextView)?.font?.pointSize ?? 0
        }
        func rowHeight() -> CGFloat {
            vc.view.layoutIfNeeded()
            return find("support.copySummary", in: vc.view)?.bounds.height ?? 0
        }
        let largeFont = summaryPointSize(), largeRow = rowHeight()
        XCTAssertGreaterThan(largeFont, 0)
        vc.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        vc.updateTraitsIfNeeded()
        vc.view.layoutIfNeeded()
        XCTAssertGreaterThan(summaryPointSize(), largeFont + 4, "AX3 after the first change: the summary text grew")
        XCTAssertGreaterThan(rowHeight(), largeRow + 8, "AX3 after the first change: the rows grew")
    }
}
#endif
