#if canImport(UIKit)
@testable import TerminalUI
import UIKit
import XCTest

/// NR-20: at the largest Dynamic Type size (.accessibilityExtraExtraExtraLarge)
/// every key-bar key label is fully shown (M58): measured title width fits
/// inside its fixed key width, and every key carries its spoken label.
/// The live page key bar is TerminalScreen's (NR-50); this proves the
/// TerminalUI `KeyBarView` pattern it must match.
@MainActor
final class KeyBarAccessibilityTests: XCTestCase {
    private func buttons(in view: UIView) -> [UIButton] {
        var found: [UIButton] = []
        for subview in view.subviews {
            if let button = subview as? UIButton { found.append(button) }
            found.append(contentsOf: buttons(in: subview))
        }
        return found
    }

    func testKeyLabelsFullyVisibleAtAccessibilityExtraExtraExtraLarge() {
        let bar = KeyBarView(keys: KeyBarKey.standard) { _ in }
        bar.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        bar.updateTraitsIfNeeded()
        bar.frame = CGRect(x: 0, y: 0, width: 390, height: KeyBarView.height)
        bar.layoutIfNeeded()

        let keys = buttons(in: bar)
        XCTAssertEqual(keys.count, KeyBarKey.standard.count)
        XCTAssertEqual(bar.traitCollection.preferredContentSizeCategory,
                       .accessibilityExtraExtraExtraLarge)
        for (key, button) in zip(KeyBarKey.standard, keys) {
            XCTAssertEqual(button.accessibilityLabel, key.accessibilityLabel,
                           "spoken label for \(key.title)")
            XCTAssertGreaterThanOrEqual(button.bounds.width, 44, "44 pt target for \(key.title)")
            let title = try? XCTUnwrap(button.titleLabel?.text ?? button.currentTitle)
            let font = try? XCTUnwrap(button.titleLabel?.font)
            guard let title, let font else { return XCTFail("button without title/font") }
            let insets = button.configuration?.contentInsets ?? .zero
            let horizontalInsets = CGFloat(insets.leading) + CGFloat(insets.trailing)
            let measured = (title as NSString).size(withAttributes: [.font: font]).width
            XCTAssertLessThanOrEqual(measured, button.bounds.width - horizontalInsets + 0.5,
                                     "'\(title)' fits its key at AX3")
        }
    }
}
#endif
