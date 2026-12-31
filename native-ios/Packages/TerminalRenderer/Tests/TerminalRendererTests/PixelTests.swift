import Foundation
import TerminalCore
@testable import TerminalRenderer
import XCTest

final class PixelTests: XCTestCase {
    func testAsciiGlyphDrawsForegroundOnBackground() throws {
        let stage = try Stage(cols: 4, rows: 2)
        let image = try stage.draw("M\u{1B}[?25l")
        XCTAssertTrue(stage.contains(image, col: 0, row: 0, colour: stage.theme.foreground))
        XCTAssertTrue(stage.contains(image, col: 0, row: 0, colour: stage.theme.background))
        XCTAssertTrue(stage.isUniform(image, col: 1, row: 0, span: 3, colour: stage.theme.background))
        XCTAssertTrue(stage.isUniform(image, col: 0, row: 1, span: 4, colour: stage.theme.background))
    }

    func testWideCharacterSpansTwoCells() throws {
        let stage = try Stage(cols: 6, rows: 1)
        let image = try stage.draw("中\u{1B}[?25l")
        XCTAssertGreaterThan(stage.inkCoverage(image, col: 0, row: 0), 2000)
        XCTAssertGreaterThan(stage.inkCoverage(image, col: 1, row: 0), 2000)
        XCTAssertTrue(stage.isUniform(image, col: 2, row: 0, span: 4, colour: stage.theme.background))
    }

    func testEmojiDrawsColourPixels() throws {
        let stage = try Stage(cols: 6, rows: 1)
        let image = try stage.draw("😀\u{1B}[?25l")
        let warm = stage.pixels(image, col: 0, row: 0, span: 2).filter { Int($0.red) - Int($0.blue) > 80 }
        XCTAssertGreaterThan(warm.count, 200, "the face is yellow, not a foreground-tinted mask")
        XCTAssertTrue(stage.isUniform(image, col: 3, row: 0, span: 3, colour: stage.theme.background))
    }

    func testBoldIsHeavierThanRegular() throws {
        let stage = try Stage(cols: 4, rows: 2)
        let image = try stage.draw("M\r\n\u{1B}[1mM\u{1B}[0m\u{1B}[?25l")
        let regular = stage.inkCoverage(image, col: 0, row: 0)
        let bold = stage.inkCoverage(image, col: 0, row: 1)
        XCTAssertGreaterThan(regular, 0)
        XCTAssertGreaterThan(Double(bold), Double(regular) * 1.1)
        XCTAssertTrue(stage.contains(image, col: 0, row: 1, colour: stage.theme.foreground))
    }

    func testItalicSlantsTheGlyph() throws {
        let stage = try Stage(cols: 6, rows: 2)
        let image = try stage.draw(" |\r\n \u{1B}[3m|\u{1B}[0m\u{1B}[?25l")
        func lean(_ row: Int) throws -> Double {
            let top = try XCTUnwrap(stage.inkCentroidX(image, col: 1, row: row, band: 0.1 ... 0.4))
            let bottom = try XCTUnwrap(stage.inkCentroidX(image, col: 1, row: row, band: 0.6 ... 0.9))
            return top - bottom
        }
        XCTAssertLessThan(abs(try lean(0)), 1)
        XCTAssertGreaterThan(try lean(1), 2)
    }

    func testBoldItalicCombinesBothTraits() throws {
        let stage = try Stage(cols: 6, rows: 2)
        let image = try stage.draw(" \u{1B}[3m|\u{1B}[0m\r\n \u{1B}[1;3m|\u{1B}[0m\u{1B}[?25l")
        let italic = stage.inkCoverage(image, col: 0, row: 0, span: 3)
        let boldItalic = stage.inkCoverage(image, col: 0, row: 1, span: 3)
        XCTAssertGreaterThan(Double(boldItalic), Double(italic) * 1.1)
        let top = try XCTUnwrap(stage.inkCentroidX(image, col: 1, row: 1, band: 0.1 ... 0.4))
        let bottom = try XCTUnwrap(stage.inkCentroidX(image, col: 1, row: 1, band: 0.6 ... 0.9))
        XCTAssertGreaterThan(top - bottom, 2)
    }

    func testPalette256ForegroundAndBackground() throws {
        let stage = try Stage(cols: 6, rows: 3)
        let image = try stage.draw(
            "\u{1B}[38;5;196mM\u{1B}[0m\r\n\u{1B}[48;5;21m \u{1B}[0m\r\n\u{1B}[38;5;244mM\u{1B}[0m\u{1B}[?25l")
        XCTAssertTrue(stage.contains(image, col: 0, row: 0, colour: 0xFF0000))
        XCTAssertTrue(stage.isUniform(image, col: 0, row: 1, colour: 0x0000FF))
        XCTAssertTrue(stage.contains(image, col: 0, row: 2, colour: 0x808080))
        XCTAssertTrue(stage.isUniform(image, col: 1, row: 1, span: 5, colour: stage.theme.background))
    }

    func testPaletteAnsiColoursComeFromTheTheme() throws {
        let stage = try Stage(cols: 4, rows: 2)
        let image = try stage.draw("\u{1B}[31mM\u{1B}[0m\r\n\u{1B}[102m \u{1B}[0m\u{1B}[?25l")
        XCTAssertTrue(stage.contains(image, col: 0, row: 0, colour: stage.theme.ansi[1]))
        XCTAssertTrue(stage.isUniform(image, col: 0, row: 1, colour: stage.theme.ansi[10]))
    }

    func testTrueColourForegroundAndBackground() throws {
        let stage = try Stage(cols: 6, rows: 2)
        let image = try stage.draw(
            "\u{1B}[38;2;18;52;86mM\u{1B}[0m\r\n\u{1B}[48;2;200;100;50m \u{1B}[0m\u{1B}[?25l")
        XCTAssertTrue(stage.contains(image, col: 0, row: 0, colour: 0x123456))
        XCTAssertTrue(stage.isUniform(image, col: 0, row: 1, colour: 0xC86432, tolerance: 0))
    }

    func testUnderlineAndStrikeAreSolidRows() throws {
        let stage = try Stage(cols: 6, rows: 2)
        let image = try stage.draw("\u{1B}[4mx\u{1B}[0m\r\n\u{1B}[9m.\u{1B}[0m\u{1B}[?25l")
        let metrics = stage.metrics
        func rowIsForeground(_ y: Int) -> Bool {
            (0 ..< metrics.cellWidth).allSatisfy { Support.distance(image.pixel(x: $0, y: y), stage.theme.foreground) <= 1 }
        }
        for offset in 0 ..< metrics.underlineThickness {
            XCTAssertTrue(rowIsForeground(metrics.underlineY + offset), "underline row \(offset)")
            XCTAssertTrue(rowIsForeground(metrics.cellHeight + metrics.strikeY + offset), "strike row \(offset)")
        }
        XCTAssertEqual(Support.distance(image.pixel(x: metrics.cellWidth + 1, y: metrics.underlineY), stage.theme.background), 0)
    }

    func testReverseFaintAndInvisible() throws {
        let stage = try Stage(cols: 4, rows: 3)
        let image = try stage.draw(
            "\u{1B}[7mM\u{1B}[0m\r\n\u{1B}[2mM\u{1B}[0m\r\n\u{1B}[8mM\u{1B}[0m\u{1B}[?25l")
        XCTAssertEqual(Support.distance(image.pixel(x: 0, y: 0), stage.theme.foreground), 0)
        XCTAssertTrue(stage.contains(image, col: 0, row: 0, colour: stage.theme.background))
        let faint = Support.mix(stage.theme.foreground, stage.theme.background)
        XCTAssertTrue(stage.contains(image, col: 0, row: 1, colour: faint))
        XCTAssertFalse(stage.contains(image, col: 0, row: 1, colour: stage.theme.foreground, tolerance: 8))
        XCTAssertTrue(stage.isUniform(image, col: 0, row: 2, colour: stage.theme.background))
    }

    func testBlockCursorInvertsTheGlyphUnderIt() throws {
        let stage = try Stage(cols: 4, rows: 2)
        let image = try stage.draw("\u{1B}[2 qMM\r")
        XCTAssertEqual(Support.distance(image.pixel(x: 0, y: 0), stage.theme.cursor), 0)
        XCTAssertTrue(stage.contains(image, col: 0, row: 0, colour: stage.theme.background))
        XCTAssertFalse(stage.contains(image, col: 0, row: 0, colour: stage.theme.foreground))
        XCTAssertTrue(stage.contains(image, col: 1, row: 0, colour: stage.theme.foreground))
        XCTAssertFalse(stage.contains(image, col: 1, row: 0, colour: stage.theme.cursor, tolerance: 8))
    }

    func testBarUnderlineAndHiddenCursors() throws {
        let stage = try Stage(cols: 4, rows: 2)
        let metrics = stage.metrics
        let bar = try stage.draw("\u{1B}[6 qM\r")
        XCTAssertEqual(Support.distance(bar.pixel(x: 0, y: metrics.cellHeight / 2), stage.theme.cursor), 0)
        XCTAssertEqual(Support.distance(bar.pixel(x: metrics.cellWidth - 1, y: 0), stage.theme.background), 0)
        XCTAssertTrue(stage.contains(bar, col: 0, row: 0, colour: stage.theme.foreground))

        let underline = try stage.draw("\u{1B}[4 q")
        XCTAssertEqual(Support.distance(underline.pixel(x: metrics.cellWidth / 2, y: metrics.cellHeight - 1), stage.theme.cursor), 0)
        XCTAssertEqual(Support.distance(underline.pixel(x: 0, y: 0), stage.theme.background), 0)

        let hidden = try stage.draw("\u{1B}[?25l")
        XCTAssertFalse(stage.contains(hidden, col: 0, row: 0, span: 4, colour: stage.theme.cursor, tolerance: 8))
    }

    func testSelectionTintsUnderTheGlyphs() throws {
        let stage = try Stage(cols: 8, rows: 2)
        stage.feed("MMMMM\u{1B}[?25l")
        try stage.terminal.setSelection(SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 2, row: 0)))
        try stage.frame()
        let image = try stage.image()
        let tinted = Support.blend(stage.theme.selection, over: stage.theme.background)
        XCTAssertLessThanOrEqual(Support.distance(image.pixel(x: 0, y: 0), tinted), 1)
        XCTAssertLessThanOrEqual(
            Support.distance(image.pixel(x: stage.metrics.cellWidth * 3 - 1, y: stage.metrics.cellHeight - 1), tinted), 1)
        XCTAssertEqual(Support.distance(image.pixel(x: stage.metrics.cellWidth * 3, y: 0), stage.theme.background), 0)
        XCTAssertTrue(stage.contains(image, col: 0, row: 0, colour: stage.theme.foreground))
    }

    func testCombiningMarkStaysInItsCell() throws {
        let plain = try Stage(cols: 4, rows: 1)
        let plainImage = try plain.draw("ex\u{1B}[?25l")
        let marked = try Stage(cols: 4, rows: 1)
        let markedImage = try marked.draw("e\u{301}x\u{1B}[?25l")
        XCTAssertGreaterThan(marked.inkCoverage(markedImage, col: 0, row: 0), plain.inkCoverage(plainImage, col: 0, row: 0))
        XCTAssertTrue(marked.pixels(markedImage, col: 1, row: 0) == plain.pixels(plainImage, col: 1, row: 0))
        XCTAssertTrue(marked.isUniform(markedImage, col: 2, row: 0, span: 2, colour: marked.theme.background))
    }

    func testEveryQuadIsPixelAligned() throws {
        let stage = try Stage(cols: 20, rows: 3)
        stage.feed("aé中😀 \u{1B}[3mxy\u{1B}[0m e\u{301}\r\n\u{1B}[4;41munder\u{1B}[0m\r\n👨‍👩‍👧 مرحبا")
        try stage.frame()
        let origins = stage.renderer.instanceOrigins
        XCTAssertGreaterThan(origins.count, 15)
        for origin in origins {
            XCTAssertEqual(origin.x, origin.x.rounded(), "x \(origin.x)")
            XCTAssertEqual(origin.y, origin.y.rounded(), "y \(origin.y)")
        }
    }

    func testAsciiMatchesCoreTextReferenceExactly() throws {
        let stage = try Stage(cols: 32, rows: 4)
        stage.feed("The quick brown fox jumps over\r\n\u{1B}[1mthe lazy dog\u{1B}[0m 0123456789\r\n")
        stage.feed("\u{1B}[3m{}[]()<>!=-> |/\\\u{1B}[0m\r\n\u{1B}[1;3;4mBoldItalicUnder\u{1B}[0m\u{1B}[?25l")
        try stage.frame()
        let image = try stage.image()
        let rows = try stage.allRows()
        let reference = ReferenceRenderer(fonts: stage.fonts, theme: stage.theme).render(
            rows: rows, cursor: nil, width: stage.width, height: stage.height, defaultBackground: stage.theme.background)
        try image.writePNG(to: Support.renderDirectory.appendingPathComponent("styles.png"))
        try reference.writePNG(to: Support.renderDirectory.appendingPathComponent("styles.reference.png"))
        let difference = SceneDifference.compare(image, reference, rows: rows, metrics: stage.metrics)
        XCTAssertGreaterThan(difference.inkPixels, 5000)
        XCTAssertLessThanOrEqual(difference.ratio, 0.01, "mismatched \(difference.mismatchedPixels) of \(difference.inkPixels)")
    }
}
