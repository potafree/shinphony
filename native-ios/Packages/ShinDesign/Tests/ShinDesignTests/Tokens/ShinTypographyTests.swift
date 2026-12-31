import XCTest
@testable import ShinDesign

final class ShinTypographyTests: XCTestCase {
    /// D1: every design role binds one iOS text style and takes that style's Large size and the D1 weight.
    func testD1RolesMatchSystemTextStyles() {
        let expected: [(ShinTextRole, ShinTextStyle, Double, Int, Bool)] = [
            (.largeTitle, .largeTitle, 34, 700, false),
            (.title1, .title1, 28, 700, false),
            (.title2, .title2, 22, 700, false),
            (.title3, .title3, 20, 600, false),
            (.headline, .headline, 17, 600, false),
            (.body, .body, 17, 400, false),
            (.callout, .callout, 16, 400, false),
            (.subheadline, .subheadline, 15, 400, false),
            (.footnote, .footnote, 13, 400, false),
            (.caption, .caption1, 12, 400, false),
            (.monoMeta, .footnote, 13, 400, true),
        ]
        XCTAssertEqual(ShinTextRole.designRoles, expected.map(\.0))
        for (role, style, size, weight, mono) in expected {
            let spec = ShinTypography.spec(role)
            XCTAssertEqual(role.textStyle, style, "\(role)")
            XCTAssertEqual(spec.baseSize, size, accuracy: 1e-9, "\(role)")
            XCTAssertEqual(style.pointSize(.large), size, accuracy: 1e-9, "\(role)")
            XCTAssertEqual(spec.weight, weight, "\(role)")
            XCTAssertEqual(spec.isMonospaced, mono, "\(role)")
            XCTAssertEqual(spec.tracking, 0, accuracy: 1e-9, "\(role)")
            for category in ShinContentSizeCategory.allCases {
                XCTAssertEqual(
                    ShinTypography.scaledSize(role, category: category), style.pointSize(category),
                    accuracy: 1e-9, "\(role) \(category)")
            }
        }
    }

    /// The iOS Dynamic Type table (HIG Typography › iOS, iPadOS Dynamic Type sizes) at Large, AX1 and AX3.
    func testSystemTextStyleTableMatchesIOS() {
        let table: [(ShinTextStyle, Double, Double, Double)] = [
            (.largeTitle, 34, 44, 52), (.title1, 28, 38, 48), (.title2, 22, 34, 44), (.title3, 20, 31, 43),
            (.headline, 17, 28, 40), (.body, 17, 28, 40), (.callout, 16, 26, 38), (.subheadline, 15, 25, 36),
            (.footnote, 13, 23, 33), (.caption1, 12, 22, 32), (.caption2, 11, 20, 29),
        ]
        XCTAssertEqual(ShinTextStyle.allCases.count, table.count)
        for (style, large, ax1, ax3) in table {
            XCTAssertEqual(style.pointSize(.large), large, "\(style)")
            XCTAssertEqual(style.pointSize(.accessibility1), ax1, "\(style)")
            XCTAssertEqual(style.pointSize(.accessibility3), ax3, "\(style)")
        }
        for role in ShinTextRole.allCases {
            let a = ShinTypography.scaledSize(role, category: .large)
            let b = ShinTypography.scaledSize(role, category: .accessibility1)
            let c = ShinTypography.scaledSize(role, category: .accessibility3)
            XCTAssertLessThan(a, b, "\(role)")
            XCTAssertLessThan(b, c, "\(role)")
        }
    }

    /// The pre-D1 roles stay as deprecated aliases (removed in R5) and already take D1 sizes.
    func testD1AliasesKeepOldNamesWithD1Sizes() {
        let aliases: [(ShinTextRole, ShinTextStyle, Double, Int)] = [
            (.pageTitle, .headline, 17, 600),
            (.title, .headline, 17, 600),
            (.secondary, .subheadline, 15, 400),
            (.sectionLabel, .footnote, 13, 600),
        ]
        XCTAssertEqual(ShinTextRole.deprecatedAliases, aliases.map(\.0))
        XCTAssertEqual(ShinTextRole.allCases.count, 15)
        XCTAssertEqual(Set(ShinTextRole.designRoles).union(ShinTextRole.deprecatedAliases), Set(ShinTextRole.allCases))
        for (role, style, size, weight) in aliases {
            let spec = ShinTypography.spec(role)
            XCTAssertEqual(role.textStyle, style, "\(role)")
            XCTAssertEqual(spec.baseSize, size, accuracy: 1e-9, "\(role)")
            XCTAssertEqual(spec.weight, weight, "\(role)")
            XCTAssertEqual(spec.tracking, 0, accuracy: 1e-9, "\(role)")
            XCTAssertFalse(spec.isMonospaced, "\(role)")
        }
    }

    func testSpacingRadiiAndHitSizeTokens() {
        XCTAssertEqual(ShinSpacing.xs, 4)
        XCTAssertEqual(ShinSpacing.sm, 8)
        XCTAssertEqual(ShinSpacing.md, 12)
        XCTAssertEqual(ShinSpacing.lg, 16)
        XCTAssertEqual(ShinSpacing.xl, 24)
        XCTAssertEqual(ShinRadius.control, 10)
        XCTAssertEqual(ShinRadius.canvas, 12)
        XCTAssertEqual(ShinRadius.card, 14)
        XCTAssertEqual(ShinRadius.sheet, 28)
        XCTAssertEqual(ShinRadius.pill, 999)
        XCTAssertEqual(ShinRadius.cardContinuous, 16)
        XCTAssertEqual(ShinRadius.controlContinuous, 12)
        XCTAssertEqual(ShinHitSize.touch, 44)
        XCTAssertEqual(ShinLayout.readableWidth, 640)
    }

    func testControlHeightGrowsWithText() {
        XCTAssertEqual(ShinLayout.controlHeight(fontSize: 17, category: .large), 44)
        XCTAssertGreaterThan(ShinLayout.controlHeight(fontSize: 17, category: .accessibility1), ShinLayout.controlHeight(fontSize: 17, category: .large))
        // Body at AX3 is 40pt: 40 * 1.4 + 16 = 72.
        XCTAssertEqual(ShinLayout.controlHeight(fontSize: 17, category: .accessibility3), 72)
    }
}
