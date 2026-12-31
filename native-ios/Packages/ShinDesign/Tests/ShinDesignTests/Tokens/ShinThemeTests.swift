import Foundation
import XCTest
@testable import ShinDesign

final class ShinThemeTests: XCTestCase {
    func testPalettesSynchronizeRolesAndANSI() {
        for id in ShinThemeID.allCases {
            let theme = id.theme
            XCTAssertEqual(theme.terminal.ansi.count, 16, id.rawValue)
            XCTAssertEqual(theme.terminal.background, theme.canvas, id.rawValue)
            XCTAssertEqual(theme.terminal.foreground, theme.text, id.rawValue)
            XCTAssertEqual(theme.isDark, id.isDark, id.rawValue)
            XCTAssertGreaterThan(theme.text.contrast(with: theme.canvas), 4.5, id.rawValue)
            XCTAssertEqual(theme.canvas, theme.terminal.background, id.rawValue)
        }
        XCTAssertEqual(ShinTheme.shinphonyDark.canvas, ShinColor(css: "#101211")!)
        XCTAssertEqual(ShinTheme.nord.accent, ShinColor(css: "#88c0d0")!)
        XCTAssertEqual(ShinTheme.solarizedLight.canvas, ShinColor(css: "#fdf6e3")!)
        XCTAssertEqual(ShinTheme.solarizedLight.error, ShinColor(css: "#c12b29")!)
        XCTAssertEqual(ShinTheme.nord.error, ShinColor(css: "#e9a4ac")!)
        XCTAssertEqual(ShinTheme.shinphonyDark.terminal.ansi[1], ShinTheme.shinphonyDark.danger)
        XCTAssertNotEqual(ShinTheme.nord.terminal.ansi[1], ShinTheme.nord.error)
        XCTAssertNotEqual(ShinTheme.solarizedLight.terminal.ansi[1], ShinTheme.solarizedLight.error)
    }

    func testResolveSystemThemeFollowsBrightness() {
        var selection = ShinThemeSelection()
        XCTAssertEqual(selection.resolve(dark: false), ShinTheme.shinphonyDark)
        XCTAssertEqual(selection.resolve(dark: true), ShinTheme.shinphonyDark)
        selection.system = ShinSystemThemes(enabled: true, light: .solarizedLight, dark: .nord)
        XCTAssertEqual(selection.resolve(dark: true), ShinTheme.nord)
        XCTAssertEqual(selection.resolve(dark: false), ShinTheme.solarizedLight)
        selection.setManual(.nord)
        XCTAssertFalse(selection.system.enabled)
        XCTAssertEqual(selection.resolve(dark: false), ShinTheme.nord)
        XCTAssertEqual(selection.resolve(dark: true), ShinTheme.nord)
    }

    func testAccentIsOnlineAndSelectionFillDirection() {
        for id in ShinThemeID.allCases {
            let theme = id.theme
            XCTAssertEqual(theme.accent, theme.terminal.cursor, id.rawValue)
            XCTAssertNotEqual(theme.selectedSurface, theme.raised, id.rawValue)
            XCTAssertNotEqual(theme.selectedSurface, theme.frame, id.rawValue)
            func distance(_ c: ShinColor) -> Double { abs(c.luminance - theme.text.luminance) }
            XCTAssertLessThan(distance(theme.selectedSurface), distance(theme.frame), id.rawValue)
            XCTAssertLessThan(distance(theme.selectedSurface), distance(theme.raised), id.rawValue)
        }
    }

    func testThemeByNamePreservesLegacyValues() {
        XCTAssertEqual(ShinThemeID.byName("nord"), .nord)
        XCTAssertEqual(ShinThemeID.byName("lightModern"), .lightModern)
        XCTAssertNil(ShinThemeID.byName("future-theme"))
        XCTAssertNil(ShinThemeID.byName(nil))
        XCTAssertTrue(ShinTheme.shinphonyDark.isBuiltIn)
        XCTAssertFalse(ShinTheme.lightModern.isBuiltIn)
    }

    func testDefaultThemeChoiceIsShinphonyDark() {
        let selection = ShinThemeSelection()
        XCTAssertEqual(selection.manual, .shinphonyDark)
        XCTAssertFalse(selection.system.enabled)
        XCTAssertEqual(selection.resolve(dark: true), ShinTheme.shinphonyDark)
        XCTAssertEqual(selection.resolve(dark: false), ShinTheme.shinphonyDark)
    }

    func testSystemThemesNormalizeSlots() {
        let wrong = ShinSystemThemes(enabled: true, light: .nord, dark: .solarizedLight)
        XCTAssertEqual(wrong.normalized().light, .solarizedLight)
        XCTAssertEqual(wrong.normalized().dark, .shinphonyDark)
        let right = ShinSystemThemes(enabled: true, light: .solarizedLight, dark: .nord)
        XCTAssertEqual(right.normalized().light, .solarizedLight)
        XCTAssertEqual(right.normalized().dark, .nord)
    }

    func testDisabledAndHoverDerivations() {
        let theme = ShinTheme.nord
        XCTAssertEqual(theme.disabledText.alpha, 0.38, accuracy: 1e-9)
        XCTAssertEqual(theme.disabledText.rgb, theme.text.rgb)
        XCTAssertEqual(theme.hoverFill, theme.text.withAlpha(0.04).composited(over: theme.raised))
        XCTAssertNotEqual(theme.hoverFill, theme.raised)
    }

    func testSelectionFillChoosesCloserSurface() {
        let dark = ShinTheme.shinphonyDark
        XCTAssertEqual(dark.selectedSurface, dark.text.withAlpha(0.08).composited(over: dark.raised))
        let light = ShinTheme.solarizedLight
        XCTAssertEqual(light.selectedSurface, light.text.withAlpha(0.08).composited(over: light.frame))
        let custom = ShinColor.selectionFill(text: dark.text, frame: dark.frame, raised: dark.raised)
        XCTAssertEqual(custom, dark.selectedSurface)
    }

    func testIdentityAutomaticColourIsDeterministic() {
        let palette = ShinTheme.automaticIdentityColors
        XCTAssertEqual(palette.count, 5)
        for color in palette {
            XCTAssertNotEqual(color, ShinTheme.nord.success)
            XCTAssertNotEqual(color, ShinTheme.nord.warning)
            XCTAssertNotEqual(color, ShinTheme.nord.danger)
        }
        let a = ShinTheme.automaticIdentityColor(seed: "server-1|example.invalid|22")
        let b = ShinTheme.automaticIdentityColor(seed: "server-1|example.invalid|22")
        XCTAssertEqual(a, b)
        XCTAssertTrue(palette.contains(a))
        XCTAssertEqual(palette[0], ShinColor(css: "#8caaee")!)
        XCTAssertEqual(palette[4], ShinColor(css: "#a5adce")!)
    }

    func testTerminalPaletteCubeAndGreys() {
        let palette = ShinTheme.shinphonyDark.terminal.palette256()
        XCTAssertEqual(palette.count, 256)
        let t = ShinTheme.shinphonyDark.terminal
        XCTAssertEqual(Array(palette[0..<8]), [t.ansi[0], t.ansi[1], t.ansi[2], t.ansi[3], t.ansi[4], t.ansi[5], t.ansi[6], t.ansi[7]])
        XCTAssertEqual(palette[15], t.ansi[7])
        XCTAssertEqual(palette[16], ShinColor(red: 0, green: 0, blue: 0))
        XCTAssertEqual(palette[21], ShinColor(red: 0, green: 0, blue: 255))
        XCTAssertEqual(palette[46], ShinColor(red: 0, green: 255, blue: 0))
        XCTAssertEqual(palette[196], ShinColor(red: 255, green: 0, blue: 0))
        XCTAssertEqual(palette[231], ShinColor(red: 255, green: 255, blue: 255))
        XCTAssertEqual(palette[232], ShinColor(css: "#080808")!)
        XCTAssertEqual(palette[255], ShinColor(css: "#eeeeee")!)
    }

    func testSelectionTintKeepsForegroundReadable() {
        for id in ShinThemeID.allCases {
            let theme = id.theme
            let tinted = theme.selectionTint.composited(over: theme.canvas)
            XCTAssertGreaterThanOrEqual(theme.text.contrast(with: tinted), 4.5, id.rawValue)
            XCTAssertGreaterThanOrEqual(tinted.contrast(with: theme.canvas), 1.25, id.rawValue)
        }
    }

    /// D3 (revised 2026-12-15, monochrome): the two App appearances carry exactly the DESIGN.md token table.
    /// Mapping: canvas = frame = app-background, sidebar = app-sidebar, raised = app-surface (cards, rows),
    /// cardBorder = the light card outline, surfaceRaised = app-surface-raised (controls, inputs, selection).
    func testAppAppearanceTokensMatchDesignD3Monochrome() {
        func c(_ css: String) -> ShinColor { ShinColor(css: css)! }
        let light = ShinTheme.appLight
        XCTAssertFalse(light.isDark)
        XCTAssertTrue(light.isBuiltIn)
        XCTAssertTrue(light.isAppAppearance)
        XCTAssertEqual(light.canvas, c("#FFFFFF"))
        XCTAssertEqual(light.frame, c("#FFFFFF"))
        XCTAssertEqual(light.sidebar, c("#F9F9F9"))
        XCTAssertEqual(light.raised, c("#FFFFFF"))
        XCTAssertEqual(light.cardBorder, c("#E5E5E5"))
        XCTAssertEqual(light.surfaceRaised, c("#F4F4F4"))
        XCTAssertEqual(light.hairline, c("#E5E5E5"))
        XCTAssertEqual(light.text, c("#0D0D0D"))
        XCTAssertEqual(light.textSecondary, c("#5D5D5D"))
        XCTAssertEqual(light.textTertiary, c("#6E6E6E"))
        XCTAssertEqual(light.accent, c("#0D0D0D"))
        XCTAssertEqual(light.onAccent, c("#FFFFFF"))
        XCTAssertEqual(light.success, c("#1F7A35"))
        XCTAssertEqual(light.warning, c("#A35600"))  // Astra 2026-12-15: 4.91 on #F4F4F4
        XCTAssertEqual(light.danger, c("#C62828"))
        XCTAssertEqual(light.error, light.danger)
        XCTAssertEqual(light.info, light.accent)
        XCTAssertEqual(light.selectedSurface, light.surfaceRaised)
        XCTAssertEqual(light.switchOnTint, light.text)

        let dark = ShinTheme.appDark
        XCTAssertTrue(dark.isDark)
        XCTAssertTrue(dark.isBuiltIn)
        XCTAssertTrue(dark.isAppAppearance)
        XCTAssertEqual(dark.canvas, c("#212121"))
        XCTAssertEqual(dark.frame, c("#212121"))
        XCTAssertEqual(dark.sidebar, c("#171717"))
        XCTAssertEqual(dark.raised, c("#2F2F2F"))
        XCTAssertEqual(dark.cardBorder, .transparent)
        XCTAssertEqual(dark.surfaceRaised, c("#3A3A3A"))
        XCTAssertEqual(dark.hairline, ShinColor.white.withAlpha(0.10))
        XCTAssertEqual(dark.text, c("#ECECEC"))
        XCTAssertEqual(dark.textSecondary, c("#B4B4B4"))
        XCTAssertEqual(dark.textTertiary, c("#A3A3A3"))  // Astra 2026-12-15: 4.51 on #3A3A3A
        XCTAssertEqual(dark.accent, c("#FFFFFF"))
        XCTAssertEqual(dark.onAccent, c("#0D0D0D"))
        XCTAssertEqual(dark.success, c("#30D158"))
        XCTAssertEqual(dark.warning, c("#F0B455"))
        XCTAssertEqual(dark.danger, c("#FF8A80"))
        XCTAssertEqual(dark.error, dark.danger)
        XCTAssertEqual(dark.info, dark.accent)
        XCTAssertEqual(dark.selectedSurface, dark.surfaceRaised)
        XCTAssertEqual(dark.switchOnTint, dark.text)

        // No brand hue anywhere in the App appearance UI colours: neutrals have r == g == b.
        for theme in [light, dark] {
            for neutral in [theme.canvas, theme.sidebar, theme.raised, theme.surfaceRaised, theme.text,
                            theme.textSecondary, theme.textTertiary, theme.accent, theme.onAccent] {
                XCTAssertEqual(neutral.red, neutral.green, accuracy: 1e-9)
                XCTAssertEqual(neutral.green, neutral.blue, accuracy: 1e-9)
            }
        }

        XCTAssertEqual(ShinAppAppearance.light.theme(), light)
        XCTAssertEqual(ShinAppAppearance.dark.theme(), dark)
        XCTAssertEqual(ShinAppAppearance(dark: true), .dark)
        XCTAssertEqual(ShinAppAppearance(dark: false), .light)
    }

    /// D3: the App appearance never changes the terminal; the terminal field carries the chosen terminal palette.
    func testAppAppearanceKeepsTerminalPalette() {
        XCTAssertEqual(ShinTheme.appDark.terminal, ShinTheme.shinphonyDark.terminal)
        XCTAssertEqual(ShinTheme.appLight.terminal, ShinTheme.lightModern.terminal)
        XCTAssertEqual(ShinAppAppearance.dark.defaultTerminal, ShinTheme.shinphonyDark.terminal)
        XCTAssertEqual(ShinAppAppearance.light.defaultTerminal, ShinTheme.lightModern.terminal)
        let nordInLight = ShinAppAppearance.light.theme(terminal: ShinTheme.nord.terminal)
        XCTAssertEqual(nordInLight.terminal, ShinTheme.nord.terminal)
        XCTAssertEqual(nordInLight.canvas, ShinTheme.appLight.canvas)
        XCTAssertEqual(nordInLight.accent, ShinTheme.appLight.accent)
        XCTAssertFalse(nordInLight.isDark)
        XCTAssertEqual(ShinTheme.appDark.withTerminal(ShinTheme.solarizedLight.terminal).terminal, ShinTheme.solarizedLight.terminal)
    }

    /// Terminal themes are unchanged: their new fields fall back to the surfaces and colours they already used.
    func testTerminalThemesKeepTheirSurfaces() {
        for id in ShinThemeID.allCases {
            let theme = id.theme
            XCTAssertEqual(theme.surfaceRaised, theme.raised, id.rawValue)
            XCTAssertEqual(theme.onAccent, theme.canvas, id.rawValue)
            XCTAssertEqual(theme.sidebar, theme.frame, id.rawValue)
            XCTAssertEqual(theme.cardBorder, theme.hairline, id.rawValue)
            XCTAssertEqual(theme.switchOnTint, theme.accent, id.rawValue)
            XCTAssertFalse(theme.isAppAppearance, id.rawValue)
        }
        XCTAssertEqual(ShinThemeID.allCases.count, 4)
        XCTAssertEqual(ShinThemeID.builtIns, [.shinphonyDark, .nord, .solarizedLight])
    }
}
