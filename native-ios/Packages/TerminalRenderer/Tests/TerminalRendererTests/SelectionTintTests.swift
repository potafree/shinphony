import ShinDesign
import ShinModels
import TerminalCore
@testable import TerminalRenderer
import XCTest

final class SelectionTintTests: XCTestCase {
    private func colour(_ argb: UInt32) -> ShinColor {
        ShinColor(
            red: Double((argb >> 16) & 0xFF), green: Double((argb >> 8) & 0xFF), blue: Double(argb & 0xFF),
            alpha: Double(argb >> 24) / 255)
    }

    func testSelectionTintStaysVisibleAndKeepsTextReadableOnEveryTheme() {
        for id in ShinThemeID.allCases {
            let theme = TerminalTheme.builtIn(id)
            let alpha = Double(theme.selection >> 24) / 255
            XCTAssertLessThanOrEqual(alpha, 0.28 + 0.5 / 255, "\(id) alpha")
            XCTAssertGreaterThanOrEqual(alpha, 0.1 - 0.5 / 255, "\(id) alpha")
            let background = colour(theme.background)
            let foreground = colour(theme.foreground)
            let tinted = colour(theme.selection).composited(over: background)
            XCTAssertGreaterThanOrEqual(tinted.contrast(with: background), 1.25, "\(id): tint is invisible")
            XCTAssertGreaterThanOrEqual(tinted.contrast(with: foreground), 4.5, "\(id): selected text loses its contrast")
            XCTAssertNotEqual(Support.blend(theme.selection, over: theme.background), theme.foreground, "\(id)")
        }
    }

    func testAppearancePresetsTakeTheirSelectionFromTheSameTintRule() {
        for preset in TerminalColorTheme.allCases {
            for dark in [false, true] {
                let theme = TerminalTheme.preset(preset, dark: dark)
                let name = "\(preset) dark=\(dark)"
                let foreground = colour(theme.foreground)
                let background = colour(theme.background)
                let rule = ShinSelectionTint.terminal(accent: colour(theme.cursor), foreground: foreground, background: background)
                XCTAssertEqual(theme.selection, TerminalTheme.argb(rule, opaque: false), name)
                let tinted = colour(theme.selection).composited(over: background)
                XCTAssertGreaterThanOrEqual(tinted.contrast(with: background), 1.25, "\(name): tint invisible")
                let floor = foreground.contrast(with: background) >= 5.6 ? 4.5 : 3.5
                XCTAssertGreaterThanOrEqual(tinted.contrast(with: foreground), floor, "\(name): selected text unreadable")
            }
        }
        XCTAssertEqual(TerminalTheme.preset(.system, dark: true), TerminalTheme.preset(.dark, dark: false))
        XCTAssertEqual(TerminalTheme.preset(.system, dark: false), TerminalTheme.preset(.light, dark: true))
    }

    func testSelectedGlyphKeepsItsForegroundColour() throws {
        let theme = TerminalTheme.builtIn(.shinphonyDark)
        let stage = try Stage(cols: 80, rows: 24, theme: theme)
        stage.feed("MMMMM\r\n\u{1B}[?25l")
        try stage.frame()
        let unselected = try stage.image()
        try stage.terminal.setSelection(SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 2, row: 0)))
        try stage.frame()
        let selected = try stage.image()
        let tinted = Support.blend(theme.selection, over: theme.background)
        var glyphPixels = 0
        var tintedPixels = 0
        for y in 0 ..< stage.metrics.cellHeight {
            for x in 0 ..< stage.metrics.cellWidth * 2 {
                let after = selected.pixel(x: x, y: y)
                let before = unselected.pixel(x: x, y: y)
                if Support.distance(after, theme.foreground) == 0, Support.distance(before, theme.foreground) == 0 {
                    glyphPixels += 1
                }
                if Support.distance(after, tinted) <= 1, Support.distance(before, tinted) > 1 { tintedPixels += 1 }
            }
        }
        XCTAssertGreaterThan(glyphPixels, 4, "the selection must not paint over the glyph pixels")
        XCTAssertGreaterThan(tintedPixels, 4, "the selected cells must show the tint")
        XCTAssertGreaterThan(Support.distance(selected.pixel(x: 1, y: 1), theme.foreground), 0, "no opaque block")
    }
}
