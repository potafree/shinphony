import XCTest
@testable import ShinDesign

final class ShinContrastTests: XCTestCase {
    private var assertions = 0

    private func assertContrast(_ fg: ShinColor, on bg: ShinColor, atLeast threshold: Double, _ label: String) {
        assertions += 1
        let effective = fg.alpha < 1 ? fg.composited(over: bg) : fg
        XCTAssertGreaterThanOrEqual(effective.contrast(with: bg), threshold, label)
    }

    func testDesignContrastPillSegmentLabels() throws {
        for id in ShinThemeID.builtIns {
            let theme = id.theme
            assertContrast(theme.textSecondary, on: theme.canvas, atLeast: 4.5, "\(id.rawValue) pill unselected")
            assertContrast(theme.text, on: theme.selectedSurface, atLeast: 4.5, "\(id.rawValue) pill selected")
            assertions += 2
            XCTAssertGreaterThanOrEqual(ShinHitSize.touch, 44, id.rawValue)
        }
        XCTAssertEqual(assertions, 12)
    }

    func testDesignContrastChipLabels() {
        for id in ShinThemeID.builtIns {
            let theme = id.theme
            assertContrast(theme.text, on: theme.canvas, atLeast: 4.5, "\(id.rawValue) chip unselected bg")
            assertContrast(theme.textSecondary, on: theme.canvas, atLeast: 4.5, "\(id.rawValue) chip unselected")
            assertContrast(theme.text, on: theme.selectedSurface, atLeast: 4.5, "\(id.rawValue) chip selected")
        }
        XCTAssertEqual(assertions, 9)
    }

    func testEveryTextRoleOnEveryBackgroundRole() {
        var pairs = 0
        for id in ShinThemeID.builtIns {
            let theme = id.theme
            let backgrounds: [(String, ShinColor)] = [("canvas", theme.canvas), ("frame", theme.frame), ("raised", theme.raised)]
            for (name, bg) in backgrounds {
                assertContrast(theme.text, on: bg, atLeast: 4.5, "\(id.rawValue) text on \(name)")
                assertContrast(theme.textSecondary, on: bg, atLeast: 4.5, "\(id.rawValue) secondary on \(name)")
                assertContrast(theme.error, on: bg, atLeast: 4.5, "\(id.rawValue) error on \(name)")
                assertContrast(theme.textTertiary, on: bg, atLeast: 3.0, "\(id.rawValue) tertiary on \(name)")
                assertContrast(theme.accent, on: bg, atLeast: 3.0, "\(id.rawValue) accent on \(name)")
                for (sname, sc) in [("success", theme.success), ("warning", theme.warning), ("danger", theme.danger), ("conflict", theme.conflict), ("info", theme.info)] {
                    assertContrast(sc, on: bg, atLeast: 3.0, "\(id.rawValue) \(sname) on \(name)")
                }
                pairs += 10
            }
            assertContrast(theme.text, on: theme.selectedSurface, atLeast: 4.5, "\(id.rawValue) text on selectedSurface")
            assertContrast(theme.text, on: theme.accentSubtle, atLeast: 4.5, "\(id.rawValue) text on accentSubtle")
            pairs += 2
        }
        XCTAssertEqual(pairs, 96)
        XCTAssertEqual(assertions, 96)
    }

    /// #776 P2: a disabled primary button's label reaches 3:1 on its neutral disabled surface in both App
    /// appearances (D3 tertiary on surface-raised is 4.6/4.5:1).
    func testDisabledPrimaryButtonContrast() {
        for theme in [ShinTheme.appLight, ShinTheme.appDark] {
            assertContrast(theme.disabledLabel, on: theme.disabledSurface, atLeast: 3.0,
                           theme.isDark ? "appDark disabled label" : "appLight disabled label")
        }
    }

    /// D3 contrast (monochrome): every text role and status colour reaches 4.5:1 on the page background, the
    /// sidebar, the card surface and surface-raised (controls, inputs, selection); the inverse button too.
    func testAppAppearanceContrast() {
        for theme in [ShinTheme.appLight, ShinTheme.appDark] {
            let name = theme.isDark ? "appDark" : "appLight"
            let surfaces: [(String, ShinColor)] = [
                ("background", theme.canvas), ("sidebar", theme.sidebar), ("surface", theme.raised),
                ("surfaceRaised", theme.surfaceRaised),
            ]
            let roles: [(String, ShinColor)] = [
                ("text", theme.text), ("secondary", theme.textSecondary), ("tertiary", theme.textTertiary),
                ("error", theme.error), ("success", theme.success), ("warning", theme.warning),
                ("danger", theme.danger),
            ]
            for (surface, bg) in surfaces {
                for (role, fg) in roles {
                    assertContrast(fg, on: bg, atLeast: 4.5, "\(name) \(role) on \(surface)")
                }
            }
            assertContrast(theme.onAccent, on: theme.accent, atLeast: 4.5, "\(name) onAccent on accent")
            assertContrast(theme.text, on: theme.selectedSurface, atLeast: 4.5, "\(name) text on selection")
            assertContrast(theme.accent, on: theme.canvas, atLeast: 4.5, "\(name) accent on background")
            assertContrast(theme.accent, on: theme.raised, atLeast: 4.5, "\(name) accent on surface")
            assertContrast(theme.text, on: theme.accentSubtle, atLeast: 4.5, "\(name) text on accentSubtle")
        }
        XCTAssertEqual(assertions, 2 * (4 * 7 + 5))
    }
}
