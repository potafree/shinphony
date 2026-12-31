import Foundation
import ShinModels
import TerminalCore
@testable import TerminalRenderer
import XCTest

enum ZshPrompt {
    static let banner = "Connecting to host...\r\nConnected\r\n[SSH connected]\r\n"

    static func returnKey(cols: Int) -> String {
        "\u{1B}[?2004l\r\r\n\u{1B}[1m\u{1B}[7m%\u{1B}[27m\u{1B}[1m\u{1B}[0m"
            + String(repeating: " ", count: cols - 1)
            + "\r \r\r\u{1B}[0m\u{1B}[27m\u{1B}[24m\u{1B}[J% \u{1B}[K\u{1B}[?2004h"
    }
}

enum GhosttyText {
    static func trimmed(_ terminal: Terminal, _ row: Int) throws -> String {
        var text = try terminal.rowText(row)
        while text.last == " " { text.removeLast() }
        return text
    }

    static func promptRows(_ terminal: Terminal) throws -> Int {
        try (0 ..< terminal.totalRows).filter { try trimmed(terminal, $0) == "%" }.count
    }
}

final class PromptHarness {
    let terminal: Terminal
    let renderer: TerminalRenderer
    let fonts: FontSet
    let theme = TerminalTheme.shinphonyDark

    init(height: Int) throws {
        fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 13)
        terminal = try Terminal(cols: (420 - 12) / fonts.metrics.cellWidth,
                                rows: (height - 10) / fonts.metrics.cellHeight, scrollbackLines: 5000)
        try theme.apply(to: terminal)
        renderer = try TerminalRenderer(fonts: fonts, theme: theme)
        frame()
    }

    func write(_ text: String) {
        terminal.writeString(text)
        frame()
    }

    func resize(height: Int) throws {
        try terminal.resize(cols: terminal.cols, rows: (height - 10) / fonts.metrics.cellHeight)
        frame()
    }

    func frame() {
        renderer.apply(try! FrameSnapshot.capture(terminal))
    }

    func painted() throws -> (cursorRow: Int, textRowsBelow: [Int]) {
        let metrics = fonts.metrics
        let image = try renderer.renderOffscreen(width: terminal.cols * metrics.cellWidth,
                                                 height: terminal.rows * metrics.cellHeight)
        let cursorRight = terminal.cursorX * metrics.cellWidth
        var cursorRow = -1
        var below: [Int] = []
        for row in 0 ..< terminal.rows {
            var ink = 0
            for y in row * metrics.cellHeight ..< (row + 1) * metrics.cellHeight {
                for x in 0 ..< cursorRight where Support.distance(image.pixel(x: x, y: y), theme.background) > 24 {
                    ink += 1
                }
            }
            guard ink > 10 else { continue }
            if row == terminal.cursorY { cursorRow = row }
            if row > terminal.cursorY { below.append(row) }
        }
        return (cursorRow, below)
    }

    func assertCursorOnPrompt(_ label: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let painted = try painted()
        XCTAssertEqual(painted.cursorRow, terminal.cursorY, "\(label): the cursor row is the row with the prompt on it",
                       file: file, line: line)
        XCTAssertEqual(painted.textRowsBelow, [], "\(label): no prompt may be painted below the cursor row",
                       file: file, line: line)
        XCTAssertEqual(try GhosttyText.trimmed(terminal, terminal.cursorScreenRow), "%", "\(label)", file: file, line: line)
    }
}

final class GhosttyCursorResizeTests: XCTestCase {
    func testShrinkKeepsCursorOnLastPromptRow() throws {
        let harness = try PromptHarness(height: 500)
        harness.write(ZshPrompt.banner)
        for _ in 0 ..< 12 { harness.write(ZshPrompt.returnKey(cols: harness.terminal.cols)) }
        for height in [470, 430, 380, 330, 300] { try harness.resize(height: height) }
        try harness.assertCursorOnPrompt("shrink")
    }

    func testKeyboardUpThenReturnKeepsCursorOnPrompt() throws {
        let harness = try PromptHarness(height: 600)
        harness.write(ZshPrompt.banner)
        harness.write(ZshPrompt.returnKey(cols: harness.terminal.cols))
        for height in [540, 460, 380, 320] { try harness.resize(height: height) }
        for _ in 0 ..< 20 { harness.write(ZshPrompt.returnKey(cols: harness.terminal.cols)) }
        try harness.assertCursorOnPrompt("then-return")
    }

    func testGrowKeepsCursorOnLastPromptRow() throws {
        let harness = try PromptHarness(height: 300)
        harness.write(ZshPrompt.banner)
        for _ in 0 ..< 12 { harness.write(ZshPrompt.returnKey(cols: harness.terminal.cols)) }
        for height in [350, 420, 500, 600, 700] { try harness.resize(height: height) }
        try harness.assertCursorOnPrompt("grow")
    }

    func testResizeInTheMiddleOfThePromptSPFill() throws {
        let harness = try PromptHarness(height: 500)
        harness.write(ZshPrompt.banner)
        for _ in 0 ..< 5 { harness.write(ZshPrompt.returnKey(cols: harness.terminal.cols)) }
        let next = ZshPrompt.returnKey(cols: harness.terminal.cols)
        let fill = String(repeating: " ", count: harness.terminal.cols - 1)
        let split = next.range(of: fill)!.upperBound
        harness.write(String(next[..<split]))
        XCTAssertTrue(harness.terminal.cursorPendingWrap, "the fill leaves a deferred wrap at the margin")
        let promptsBefore = try GhosttyText.promptRows(harness.terminal)
        for height in [440, 360, 300] { try harness.resize(height: height) }
        harness.write(String(next[split...]))
        XCTAssertEqual(promptsBefore, 6, "five Returns and the one whose fill is pending")
        XCTAssertEqual(try GhosttyText.promptRows(harness.terminal), promptsBefore,
                       "a resize with a deferred wrap pending must not lose a line")
        try harness.assertCursorOnPrompt("mid-fill")
    }

    func testKeyboardUpAndDownThreeTimesKeepsTheCursorLine() throws {
        let scenarios: [(String, String)] = [
            ("prompt mid-screen after clear", "\u{1B}[H\u{1B}[2J% ls\r\nfile\r\n% "),
            ("text below the cursor", "\u{1B}[22;1H> input\r\n----\r\nstatus a\r\nstatus b\u{1B}[22;8H"),
            ("saved cursor below the cursor", "\u{1B}[H\u{1B}[2J% vi\r\n\u{1B}[26;1H\u{1B}7\u{1B}[3;1H% "),
            ("cursor on the bottom row", "\u{1B}[30;1H% "),
            ("alternate screen", "\u{1B}[?1049h\u{1B}[H\u{1B}[2Jtop\u{1B}[10;1Hmiddle\u{1B}[5;1H"),
        ]
        for (name, bytes) in scenarios {
            let terminal = try Terminal(cols: 40, rows: 30, scrollbackLines: 5000)
            defer { terminal.close() }
            for index in 0 ..< 60 { terminal.writeString("history line \(index)\r\n") }
            terminal.writeString(bytes)
            let cursorText = try terminal.rowText(terminal.cursorScreenRow)
            let cursorX = terminal.cursorX
            let savedBelow = name.hasPrefix("saved cursor")
            func check(_ step: String) throws {
                guard !savedBelow else { return }
                XCTAssertEqual(try terminal.rowText(terminal.cursorScreenRow), cursorText, "\(name) \(step): cursor line text")
                XCTAssertEqual(terminal.cursorX, cursorX, "\(name) \(step): cursor column")
            }
            try check("start")
            for cycle in 0 ..< 3 {
                try terminal.resize(cols: 40, rows: 18)
                try check("keyboard up \(cycle)")
                try terminal.resize(cols: 40, rows: 30)
                try check("keyboard down \(cycle)")
            }
            if savedBelow {
                terminal.writeString("\u{1B}8Y")
                XCTAssertTrue(try terminal.rowText(terminal.cursorScreenRow).hasPrefix("Y"), "\(name): restored to column 0")
                continue
            }
            terminal.writeString("X")
            XCTAssertEqual(terminal.cellAt(col: cursorX, row: terminal.cursorScreenRow)?.text, "X", "\(name): after typing")
        }
    }

    func testRotationWithPromptMidScreenKeepsPromptOnCursorLine() throws {
        let terminal = try Terminal(cols: 40, rows: 30, scrollbackLines: 5000)
        defer { terminal.close() }
        for index in 0 ..< 60 { terminal.writeString("history line \(index)\r\n") }
        terminal.writeString("\u{1B}[H\u{1B}[2J% ls\r\nfile\r\n% ")
        for (cols, rows) in [(60, 30), (40, 30), (60, 18), (40, 30)] {
            try terminal.resize(cols: cols, rows: rows)
            XCTAssertEqual(terminal.cursorScreenRow, terminal.totalRows - terminal.rows + terminal.cursorY, "\(cols)x\(rows)")
            XCTAssertEqual(try GhosttyText.trimmed(terminal, terminal.cursorScreenRow), "%", "\(cols)x\(rows)")
            XCTAssertEqual(try GhosttyText.trimmed(terminal, terminal.cursorScreenRow - 1), "file", "\(cols)x\(rows)")
        }
    }

    func testModelLinesAreGhosttyRowsAfterAWidthChange() throws {
        let terminal = try Terminal(cols: 40, rows: 30, scrollbackLines: 6000)
        defer { terminal.close() }
        for index in 0 ..< 60 { terminal.writeString("history line \(index)\r\n") }
        terminal.writeString("\u{1B}[H\u{1B}[2J% ls\r\nfile\r\n% ")
        try terminal.resize(cols: 60, rows: 30)
        XCTAssertEqual(terminal.cursorScreenRow, terminal.scrollbackRows + terminal.cursorY)
        XCTAssertEqual(try GhosttyText.trimmed(terminal, terminal.cursorScreenRow), "%")
    }
}

final class GhosttyPartialResizeTests: XCTestCase {
    func testWidthOnlyResizeKeepsRowsMarksAndKittyWhetherTheCursorMovedOrNot() throws {
        installPngDecoder()
        for moved in [false, true] {
            let terminal = try Terminal(cols: 80, rows: 40, kittyImageStorageBytes: 8 << 20, scrollbackLines: 1000)
            defer { terminal.close() }
            try terminal.setCellSize(width: 8, height: 16)
            terminal.writeString(String(repeating: "x", count: 60) + "\r\nrepeat\r\nrepeat\r\nhttps://status.example.com\r\n中文测试 text\r\n")
            let start = try terminal.track(col: 0, row: 2)
            defer { start.close() }
            terminal.writeString(kittyPngApc(Png.quadrant(), imageId: 19, columns: 2, rows: 2))
            if moved { terminal.writeString("\u{1B}[1;1H") }
            for width in [80, 44, 80] {
                try terminal.resize(cols: width, rows: 40)
                _ = try terminal.renderState.update(terminal)
                let images = terminal.renderState.readImages()
                XCTAssertEqual(images.count, 1, "moved=\(moved) \(width)")
                XCTAssertEqual(images.first?.col, 0, "moved=\(moved) \(width)")
                XCTAssertEqual(images.first?.row, width == 44 ? 6 : 5, "moved=\(moved) \(width): Kitty follows reflow content, not moved cursor")
                let at = try XCTUnwrap(start.position, "moved=\(moved) \(width)")
                XCTAssertEqual(at.row, width == 44 ? 3 : 2, "moved=\(moved) \(width)")
                XCTAssertEqual(try terminal.rowText(at.row), "repeat", "moved=\(moved) \(width)")
            }
        }
    }

    func testPendingWrapCursorSurvivesWidthBoundaryAndCJKReflow() throws {
        for content in [String(repeating: "x", count: 80), String(repeating: "中", count: 20) + " suffix"] {
            let terminal = try Terminal(cols: 80, rows: 40, scrollbackLines: 1000)
            defer { terminal.close() }
            terminal.writeString(content)
            for width in [44, 80, 44, 80] { try terminal.resize(cols: width, rows: 40) }
            terminal.writeString("Z")
            let text = try terminal.text().replacingOccurrences(of: "\n", with: "")
            XCTAssertTrue(text.contains(String(content.suffix(6)) + "Z"), text)
        }
    }

    func testSavedTailRowSurvivesAWidthRoundTrip() throws {
        let terminal = try Terminal(cols: 80, rows: 40, scrollbackLines: 1000)
        defer { terminal.close() }
        terminal.writeString(String(repeating: "x", count: 60) + "\r\nrepeat\r\nrepeat\r\n\u{1B}[40;1H\u{1B}7\u{1B}[2;1H")
        for width in [44, 80] { try terminal.resize(cols: width, rows: 40) }
        terminal.writeString("\u{1B}8")
        XCTAssertEqual(terminal.cursorY, 39)
    }
}

final class GhosttySessionTests: XCTestCase {
    func testASessionClearReachesTheEngine() throws {
        let terminal = try Terminal(cols: 40, rows: 12, scrollbackLines: 1000)
        defer { terminal.close() }
        terminal.writeString("Connecting to host...\r\nConnected\r\n")
        terminal.writeString("\u{1B}[0m\u{1B}[3J\u{1B}[H\u{1B}[2J")
        terminal.writeString("[SSH connected]\r\n% ")
        for _ in 0 ..< 3 { terminal.writeString("\r\n% ") }
        terminal.writeString("df -h")
        XCTAssertEqual(terminal.cursorY, 4)
        XCTAssertEqual(terminal.cursorScreenRow - terminal.scrollbackRows, 4)
        XCTAssertEqual(try terminal.rowText(terminal.scrollbackRows), "[SSH connected]")
    }

    func testEveryOSCReachesTheAppOnce() throws {
        let terminal = try Terminal(cols: 20, rows: 4, scrollbackLines: 6000)
        defer { terminal.close() }
        var effects: [TerminalEffect] = []
        terminal.onEffect = { effects.append($0) }
        terminal.writeString("\u{1B}]7;file:///a\u{7}\u{1B}]133;A\u{7}\u{1B}]133;C\u{7}")
        terminal.writeString("\u{1B}]11;?\u{7}\u{1B}]1337;Custom=1\u{7}")
        XCTAssertEqual(effects, [
            .cwd("file:///a"),
            .prompt(SemanticPromptEvent(.promptStart)),
            .prompt(SemanticPromptEvent(.outputStart)),
        ])
    }

    func testALongPressSelectsTheWordWithTheShellTable() throws {
        let terminal = try Terminal(cols: 10, rows: 4, scrollbackLines: 6000)
        defer { terminal.close() }
        terminal.wordBoundaries = [0x20]
        terminal.writeString("see /srv/a/b.png ok")
        let word = try XCTUnwrap(terminal.wordAt(col: 6, row: 0))
        XCTAssertEqual(try terminal.text(word), "/srv/a/b.png")
        XCTAssertNil(terminal.wordAt(col: 0, row: 3))
    }
}

final class GhosttyRendererModelTests: XCTestCase {
    private func assertMatchesFullRebuild(_ stage: Stage, _ label: String, file: StaticString = #filePath, line: UInt = #line) throws {
        try stage.frame()
        let metrics = stage.metrics
        let width = stage.terminal.cols * metrics.cellWidth
        let height = stage.terminal.rows * metrics.cellHeight
        let fresh = try TerminalRenderer(fonts: stage.fonts, theme: stage.theme)
        fresh.apply(try stage.fullSnapshot())
        XCTAssertTrue(try stage.renderer.renderOffscreen(width: width, height: height)
            == (try fresh.renderOffscreen(width: width, height: height)), label, file: file, line: line)
    }

    func testAWriteAResizeAndAScreenSwitchEachRedrawTheRows() throws {
        let stage = try Stage(cols: 20, rows: 4, fonts: Support.fonts(pixelSize: 18))
        stage.feed("abc\u{1B}[?25l")
        try assertMatchesFullRebuild(stage, "abc")
        stage.feed("d")
        try assertMatchesFullRebuild(stage, "abcd")
        XCTAssertEqual(try stage.terminal.rowText(0), "abcd")
        try stage.terminal.resize(cols: 30, rows: 4)
        try assertMatchesFullRebuild(stage, "resize")
        XCTAssertEqual(stage.renderer.cols, 30)
        stage.feed("\u{1B}[?1049h")
        try assertMatchesFullRebuild(stage, "alternate screen")
        XCTAssertTrue(stage.isUniform(try stage.renderer.renderOffscreen(width: 30 * stage.metrics.cellWidth,
                                                                         height: 4 * stage.metrics.cellHeight),
                                      col: 0, row: 0, span: 20, colour: stage.theme.background))
    }

    func testAViewportScrollRedrawsTheScrolledRows() throws {
        let stage = try Stage(cols: 30, rows: 10, fonts: Support.fonts(pixelSize: 18))
        stage.feed("\u{1B}[?25l")
        for index in 0 ..< 80 { stage.feed("line \(index)\r\n") }
        try assertMatchesFullRebuild(stage, "bottom")
        stage.terminal.scrollToTop()
        try assertMatchesFullRebuild(stage, "top")
        XCTAssertEqual(try stage.terminal.visibleRowText(0), "line 0")
    }

    func testTheCursorIsPaintedAndHiddenWhenTheAppSaysSo() throws {
        let stage = try Stage(cols: 6, rows: 2, fonts: Support.fonts(pixelSize: 18))
        stage.feed("ab")
        var snapshot = try FrameSnapshot.capture(stage.terminal)
        stage.renderer.apply(snapshot)
        XCTAssertTrue(stage.contains(try stage.image(), col: 2, row: 0, colour: stage.theme.cursor))
        snapshot = try FrameSnapshot.capture(stage.terminal)
        snapshot.cursor?.visible = false
        stage.renderer.apply(snapshot)
        XCTAssertFalse(stage.contains(try stage.image(), col: 0, row: 0, span: 6, colour: stage.theme.cursor, tolerance: 8))
    }

    func testTheCursorFollowsTheProgramDECTCEM() throws {
        let stage = try Stage(cols: 6, rows: 2, fonts: Support.fonts(pixelSize: 18))
        XCTAssertTrue(stage.contains(try stage.draw(""), col: 0, row: 0, colour: stage.theme.cursor))
        XCTAssertFalse(stage.contains(try stage.draw("\u{1B}[?25l"), col: 0, row: 0, colour: stage.theme.cursor, tolerance: 8))
        XCTAssertTrue(stage.contains(try stage.draw("\u{1B}[?25h"), col: 0, row: 0, colour: stage.theme.cursor))
    }
}

enum Png {
    static func build(width: Int, height: Int, inflated: [UInt8], ihdrLength: Int = 13) -> [UInt8] {
        func be32(_ value: Int) -> [UInt8] {
            [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
        }
        var out: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
        func chunk(_ type: String, _ data: [UInt8]) {
            out += be32(data.count) + Array(type.utf8) + data + [0, 0, 0, 0]
        }
        let ihdr = be32(width) + be32(height) + [8, 6, 0, 0, 0]
        chunk("IHDR", Array(ihdr.prefix(ihdrLength)))
        chunk("IDAT", zlibStored(inflated))
        chunk("IEND", [])
        return out
    }

    static func zlibStored(_ data: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x78, 0x01]
        var offset = 0
        repeat {
            let length = min(65535, data.count - offset)
            let final: UInt8 = offset + length >= data.count ? 1 : 0
            out += [final, UInt8(length & 0xFF), UInt8(length >> 8), UInt8(~length & 0xFF), UInt8((~length >> 8) & 0xFF)]
            out += data[offset ..< offset + length]
            offset += length
        } while offset < data.count
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in data {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        let adler = (b << 16) | a
        return out + [UInt8(adler >> 24), UInt8((adler >> 16) & 0xFF), UInt8((adler >> 8) & 0xFF), UInt8(adler & 0xFF)]
    }

    static func quadrant() -> [UInt8] {
        let rows: [[UInt8]] = [
            [0, 255, 0, 0, 255, 0, 255, 0, 255],
            [0, 0, 0, 255, 255, 255, 255, 255, 255],
        ]
        return build(width: 2, height: 2, inflated: rows.flatMap { $0 })
    }
}

final class GhosttySafetyTests: XCTestCase {
    func testPngValidatesIHDRAndDimensionsBeforeInflateOrAllocation() {
        XCTAssertNotNil(PngDecoder.decode(Png.build(width: 1, height: 1, inflated: [0, 255, 0, 0, 255])))
        for length in [0, 1, 8, 12] {
            XCTAssertNil(PngDecoder.decode(Png.build(width: 1, height: 1, inflated: [], ihdrLength: length)), "IHDR \(length)")
        }
        XCTAssertNil(PngDecoder.decode(Png.build(width: 100_000, height: 100_000, inflated: [])))
        XCTAssertNil(PngDecoder.decode(Png.build(width: 4096, height: 4096, inflated: [])))
        XCTAssertNil(PngDecoder.decode(Png.build(width: 1, height: 1, inflated: [UInt8](repeating: 0, count: 32768))),
                     "output beyond the claimed scanline")
        XCTAssertNil(PngDecoder.decode(Png.build(width: 1, height: 1, inflated: [0, 1])))
    }
}

final class GhosttyTraceBudgetTests: XCTestCase {
    #if DEBUG
    private static let budgetScale = 10.0
    #else
    private static let budgetScale = 1.0
    #endif

    func testCellReadAndBuildCostAt100x40() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHINPHONY_PERF_BUDGET"] == "1"
                && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil,
            "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d (M114)")
        let stage = try Stage(cols: 100, rows: 40)
        stage.feed(Support.onlcr(try Support.fixture("agent_stream.bin")))
        var reads: [Double] = []
        var builds: [Double] = []
        for _ in 0 ..< 200 {
            var start = DispatchTime.now().uptimeNanoseconds
            _ = try stage.terminal.renderState.update(stage.terminal)
            let rows = stage.terminal.renderState.readRowsBulk()
            reads.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1000)
            XCTAssertEqual(rows.count, 40)
            let snapshot = try stage.fullSnapshot()
            start = DispatchTime.now().uptimeNanoseconds
            stage.renderer.apply(snapshot)
            builds.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1000)
        }
        reads.sort()
        builds.sort()
        let p50 = Support.percentile(reads, 0.5)
        print(String(format: "PERF_BUDGET name=terminalrenderer-cell-read-100x40 cells_read_p50_us=%.0f cells_read_p90_us=%.0f build_p50_us=%.0f budget_us=%.0f",
                     p50, Support.percentile(reads, 0.9), Support.percentile(builds, 0.5),
                     500 * GhosttyTraceBudgetTests.budgetScale))
        XCTAssertLessThan(p50, 500 * GhosttyTraceBudgetTests.budgetScale, "cell read p50 at 100x40")
    }
}
