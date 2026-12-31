#if canImport(UIKit)
import HostRender
import UIKit
import XCTest

@MainActor
final class DynamicTypeTests: XCTestCase {
    private func hostedLabel(_ category: UIContentSizeCategory, style: UIFont.TextStyle = .body) -> UILabel {
        let controller = UIViewController()
        let label = UILabel()
        label.text = "Shinphony"
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        controller.view.addSubview(label)
        HostRender.host(controller, size: HostRender.Device.iPhone.size, contentSizeCategory: category)
        return label
    }

    func testBodyFollowsIOSSizesForLargeAXMediumAXXXXL() {
        let expected: [(UIContentSizeCategory, CGFloat)] = [
            (.large, 17), (.accessibilityMedium, 28), (.accessibilityExtraExtraExtraLarge, 53),
        ]
        for (category, size) in expected {
            XCTAssertEqual(hostedLabel(category).font.pointSize, size, "label \(category.rawValue)")
            let traits = UITraitCollection(preferredContentSizeCategory: category)
            XCTAssertEqual(UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).pointSize, size, "font \(category.rawValue)")
        }
    }

    func testOtherStylesAtAXXXXL() {
        let expected: [(UIFont.TextStyle, CGFloat)] = [(.largeTitle, 60), (.caption2, 40), (.footnote, 44)]
        for (style, size) in expected {
            XCTAssertEqual(hostedLabel(.accessibilityExtraExtraExtraLarge, style: style).font.pointSize, size, style.rawValue)
        }
    }

    func testFontMetricsScalesCustomFont() {
        let traits = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        let scaled = UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 17, weight: .regular), compatibleWith: traits)
        XCTAssertEqual(scaled.pointSize, 53, accuracy: 0.5)
        XCTAssertEqual(UIFontMetrics(forTextStyle: .body).scaledValue(for: 44, compatibleWith: traits), 44 * 53 / 17, accuracy: 0.5)
    }
}
#endif
