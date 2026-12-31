import Foundation
import XCTest
@testable import TerminalCore

final class EffectsTests: XCTestCase {
    func testEffectStreamCarriesTitleCwdBellPromptAndSyncOutput() throws {
        let terminal = try Terminal(cols: 40, rows: 10)
        defer { terminal.close() }
        var effects: [TerminalEffect] = []
        terminal.onEffect = { effects.append($0) }
        terminal.writeString("\u{1B}]0;My Title\u{7}")
        terminal.writeString("\u{1B}]7;file://host/Users/me\u{7}")
        terminal.writeString("ding\u{7}")
        terminal.writeString("\u{1B}]133;A\u{7}$ \u{1B}]133;B\u{7}ls\r\n")
        terminal.writeString("\u{1B}[?2026h")
        XCTAssertTrue(terminal.synchronizedOutput)
        terminal.writeString("\u{1B}[?2026l")
        XCTAssertFalse(terminal.synchronizedOutput)
        XCTAssertEqual(effects, [
            .title("My Title"),
            .cwd("file://host/Users/me"),
            .bell,
            .prompt(SemanticPromptEvent(.promptStart)),
            .prompt(SemanticPromptEvent(.inputStart)),
            .synchronizedOutput(true),
            .synchronizedOutput(false),
        ])
    }

    func testOSC52WriteDeliversDecodedBytesOnce() throws {
        let terminal = try Terminal(cols: 40, rows: 10)
        defer { terminal.close() }
        var received: [([UInt8], String)] = []
        terminal.onClipboardWriteBytes = { bytes, mime in
            received.append((bytes, mime))
            return true
        }
        var effects: [TerminalEffect] = []
        terminal.onEffect = { effects.append($0) }
        let payload: [UInt8] = [0x00, 0x01] + Array("héllo 中".utf8)
        terminal.writeString("\u{1B}]52;c;\(Data(payload).base64EncodedString())\u{7}")
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?.0, payload)
        XCTAssertEqual(received.first?.1, "text/plain")
        XCTAssertEqual(effects, [.clipboardWrite(bytes: payload, mime: "text/plain")])
    }

    func testOSC52ReadRequestIsRefused() throws {
        let terminal = try Terminal(cols: 40, rows: 10)
        defer { terminal.close() }
        var writes = 0
        terminal.onClipboardWriteBytes = { _, _ in
            writes += 1
            return true
        }
        var replies: [String] = []
        terminal.setWritePty { replies.append(String(decoding: $0, as: UTF8.self)) }
        var effects: [TerminalEffect] = []
        terminal.onEffect = { effects.append($0) }
        terminal.writeString("\u{1B}]52;c;?\u{7}")
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(effects, [.clipboardReadRefused(mimes: ["text/plain"])])
        XCTAssertEqual(replies, ["\u{1B}]52;c;\u{7}"])
    }

    func testHyperlinkSpanAtCell() throws {
        let terminal = try Terminal(cols: 40, rows: 10)
        defer { terminal.close() }
        terminal.writeString("\u{1B}]8;id=link1;https://x.test/doc\u{7}LINK\u{1B}]8;;\u{7}plain")
        XCTAssertEqual(terminal.hyperlinkAt(col: 0, row: 0), CellHyperlink(uri: "https://x.test/doc"))
        XCTAssertEqual(terminal.hyperlinkAt(col: 3, row: 0), CellHyperlink(uri: "https://x.test/doc"))
        XCTAssertNil(terminal.hyperlinkAt(col: 4, row: 0))
    }

    func testHyperlinkSpanAcrossSoftWrap() throws {
        let terminal = try Terminal(cols: 5, rows: 10)
        defer { terminal.close() }
        terminal.writeString("\u{1B}]8;;https://x.test/wrap\u{7}abcdefghij\u{1B}]8;;\u{7}")
        XCTAssertEqual(terminal.hyperlinkAt(col: 4, row: 0), CellHyperlink(uri: "https://x.test/wrap"))
        XCTAssertEqual(terminal.hyperlinkAt(col: 0, row: 1), CellHyperlink(uri: "https://x.test/wrap"))
        XCTAssertNil(terminal.hyperlinkAt(col: 0, row: 2))
    }

    func testHyperlinkNoneAtPlainCell() throws {
        let terminal = try Terminal(cols: 40, rows: 10)
        defer { terminal.close() }
        terminal.writeString("plain text")
        XCTAssertNil(terminal.hyperlinkAt(col: 0, row: 0))
        XCTAssertNil(terminal.hyperlinkAt(col: 5, row: 0))
        XCTAssertNil(terminal.hyperlinkAt(col: 0, row: 9))
    }

    func testKittyIcatPlacementsVisibleInViewport() throws {
        installPngDecoder()
        let terminal = try Terminal(cols: 100, rows: 40, kittyImageStorageBytes: 8 << 20, scrollbackLines: 1000)
        defer { terminal.close() }
        terminal.write([UInt8](try Fixtures.data("kitty_icat.bin")))
        let placements = try terminal.visibleKittyPlacements()
        XCTAssertEqual(placements.count, 1)
        XCTAssertEqual(placements.first?.imageId, 31)
        XCTAssertEqual(placements.first?.pixelWidth, 320)
        XCTAssertEqual(placements.first?.pixelHeight, 200)
        XCTAssertGreaterThan(placements.first?.columns ?? 0, 0)
        XCTAssertGreaterThan(placements.first?.rows ?? 0, 0)
    }

    func testKittyPlacementLeavesViewportWhenScrolledPast() throws {
        installPngDecoder()
        let terminal = try Terminal(cols: 40, rows: 10, cellWidth: 10, cellHeight: 20,
                                     kittyImageStorageBytes: 8 << 20)
        defer { terminal.close() }
        let png = makePng(width: 40, height: 20) { x, y in 0xFF00_0000 | UInt32(x * 6 << 8) | UInt32(y * 12) }
        terminal.writeString("\u{1B}[H")
        terminal.writeString(kittyPngApc(png, imageId: 9))
        XCTAssertEqual(try terminal.visibleKittyPlacements().map(\.imageId), [9])
        for i in 0 ..< 20 {
            terminal.writeString("\r\nline \(i)")
        }
        XCTAssertTrue(try terminal.visibleKittyPlacements().isEmpty)
    }

    func testRowTextWideCharacters() throws {
        let terminal = try Terminal(cols: 40, rows: 10)
        defer { terminal.close() }
        terminal.writeString("中a文b")
        XCTAssertEqual(try terminal.rowText(0), "中a文b")
    }

    func testRowTextTrailingBlanksTrimmed() throws {
        let terminal = try Terminal(cols: 40, rows: 10)
        defer { terminal.close() }
        terminal.writeString("ab   \r\nx")
        XCTAssertEqual(try terminal.visibleRowText(0), "ab")
        XCTAssertEqual(try terminal.rowText(1), "x")
    }

    func testRowTextWrappedLineJoined() throws {
        let terminal = try Terminal(cols: 5, rows: 10)
        defer { terminal.close() }
        terminal.writeString("abcdefghij")
        XCTAssertEqual(try terminal.rowText(0), "abcde")
        XCTAssertEqual(try terminal.logicalLineText(row: 0), "abcdefghij")
    }

    func testVisibleRowTextFollowsViewport() throws {
        let terminal = try Terminal(cols: 40, rows: 3)
        defer { terminal.close() }
        terminal.writeString("one\r\ntwo\r\nthree\r\nfour\r\nfive")
        XCTAssertEqual(try terminal.visibleRowText(2), "five")
        terminal.scrollToTop()
        XCTAssertEqual(try terminal.visibleRowText(0), "one")
        XCTAssertEqual(try terminal.visibleRowText(2), "three")
        terminal.scrollToBottom()
        XCTAssertEqual(try terminal.visibleRowText(0), "three")
        XCTAssertEqual(try terminal.visibleRowText(2), "five")
    }

    func writeTwoCommands(_ terminal: Terminal) {
        terminal.writeString("\u{1B}]133;A\u{7}$ ls\r\n\u{1B}]133;B\u{7}\u{1B}]133;C\u{7}out1\r\n\u{1B}]133;D;0\u{7}")
        terminal.writeString("\u{1B}]133;A\u{7}$ pwd\r\n\u{1B}]133;B\u{7}\u{1B}]133;C\u{7}out2\r\n\u{1B}]133;D;0\u{7}")
        terminal.writeString("\u{1B}]133;A\u{7}$ ")
    }

    func testPromptToPromptRangeText() throws {
        let terminal = try Terminal(cols: 40, rows: 20)
        defer { terminal.close() }
        writeTwoCommands(terminal)
        XCTAssertEqual(try terminal.promptToPromptText(fromPrompt: 0), "$ ls\nout1")
        XCTAssertEqual(try terminal.promptToPromptText(fromPrompt: 1), "$ pwd\nout2")
        XCTAssertEqual(try terminal.promptToPromptText(fromPrompt: 2), "$")
        XCTAssertNil(try terminal.promptToPromptText(fromPrompt: 3))
    }

    func testLastCommandOutputText() throws {
        let terminal = try Terminal(cols: 40, rows: 20)
        defer { terminal.close() }
        writeTwoCommands(terminal)
        XCTAssertEqual(try terminal.lastCommandOutputText(), "out2")
    }

    func testTerminalCreationFailureThrowsTypedError() throws {
        XCTAssertThrowsError(try Terminal(cols: 0, rows: 24)) { error in
            guard case TerminalCoreError.ghostty(let operation, _) = error else {
                return XCTFail("expected TerminalCoreError.ghostty, got \(error)")
            }
            XCTAssertEqual(operation, "ghostty_terminal_new")
        }
        let before = Terminal.liveInstanceCount
        XCTAssertThrowsError(try Terminal(afterAllocation: { stage in
            if stage == "render.state" { throw TerminalCoreError.injected(stage: stage) }
        })) { error in
            XCTAssertEqual(error as? TerminalCoreError, .injected(stage: "render.state"))
        }
        XCTAssertEqual(Terminal.liveInstanceCount, before)
    }

    func screenText(_ terminal: Terminal, rows: Int) throws -> String {
        var lines: [String] = []
        for row in 0 ..< rows {
            var line = try terminal.rowText(row)
            while line.last == " " { line.removeLast() }
            lines.append(line)
        }
        while lines.last == "" { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    func testSyncOutputMode2026DoesNotHoldGridThePainterReads() throws {
        let terminal = try Terminal(cols: 80, rows: 24)
        defer { terminal.close() }
        let parts: [(String, String)] = [
            ("\u{1B}[?2026h\u{1B}[2J\u{1B}[H", ""),
            ("drawing the frame ", "drawing the frame"),
            ("one half at a time", "drawing the frame one half at a time"),
            ("\u{1B}[?2026l", "drawing the frame one half at a time"),
            ("\r\n\u{1B}[1mnext frame\u{1B}[0m", "drawing the frame one half at a time\nnext frame"),
        ]
        for (input, expected) in parts {
            terminal.writeString(input)
            XCTAssertEqual(try screenText(terminal, rows: 24), expected)
        }
    }

    func testSyncOutputResizeInsideHoldShowsNewSizeAtOnce() throws {
        let terminal = try Terminal(cols: 80, rows: 24)
        defer { terminal.close() }
        var effects: [TerminalEffect] = []
        terminal.onEffect = { effects.append($0) }
        terminal.writeString("\u{1B}[?2026hframe before the resize")
        XCTAssertTrue(terminal.synchronizedOutput)
        try terminal.resize(cols: 40, rows: 12)
        XCTAssertFalse(terminal.synchronizedOutput)
        XCTAssertTrue(effects.contains(.synchronizedOutput(false)))
        XCTAssertEqual(try terminal.rowText(0), "frame before the resize")
        XCTAssertEqual(try terminal.rowText(11), "")
        let wide = try Terminal(cols: 40, rows: 12)
        defer { wide.close() }
        XCTAssertEqual(try screenText(wide, rows: 12), "")
    }

    func osc133Steps(_ shell: String) -> (prompt: String, start: String, typed: String, step: String) {
        switch shell {
        case "zsh":
            return ("% ls -l",
                    "\u{0D}\u{1B}[0m\u{1B}[27m\u{1B}[24m\u{1B}[J\u{1B}]133;A\u{7}% \u{1B}]133;B\u{7}\u{1B}[K\u{1B}[?2004h",
                    "l\u{08}ls -l",
                    "\u{0D}\u{0D}\u{1B}[0m\u{1B}[27m\u{1B}[24m\u{1B}[J\u{1B}]133;A\u{7}% \u{1B}]133;B\u{7}ls -l")
        case "bash":
            return ("$ ls -l",
                    "\u{1B}]133;A\u{7}$ \u{1B}]133;B\u{7}",
                    "ls -l",
                    "\u{0D}\u{1B}[K\u{1B}]133;A\u{7}$ \u{1B}]133;B\u{7}ls -l")
        default:
            return ("alex@host ~> ls -l",
                    "\u{1B}]133;A;click_events=1\u{7}alex@host ~> \u{1B}]133;B\u{7}",
                    "ls -l",
                    "\u{0D}\u{1B}[K\u{1B}]133;A;click_events=1\u{7}alex@host ~> \u{1B}]133;B\u{7}ls -l")
        }
    }

    func testOSC133PromptSurvivesResizesWhenShellRedrawsOrNot() throws {
        let sizes = [(40, 18), (40, 30), (40, 18), (40, 30), (60, 30), (40, 30)]
        for shell in ["zsh", "bash", "fish"] {
            let fixture = osc133Steps(shell)
            for redraws in [true, false] {
                let terminal = try Terminal(cols: 40, rows: 30)
                defer { terminal.close() }
                for i in 0 ..< 40 {
                    terminal.writeString("history line \(i)\r\n")
                }
                terminal.writeString(fixture.start)
                terminal.writeString(fixture.typed)
                func expectPrompt(_ label: String) throws {
                    let cursorRow = terminal.cursorScreenRow
                    XCTAssertEqual(try terminal.rowText(cursorRow), fixture.prompt, "\(shell) \(label): cursor row")
                    var matches: [Int] = []
                    for row in terminal.scrollbackRows ..< terminal.totalRows {
                        if (try? terminal.rowText(row)) == fixture.prompt { matches.append(row) }
                    }
                    XCTAssertEqual(matches, [cursorRow], "\(shell) \(label): one prompt")
                    XCTAssertEqual(try terminal.rowText(cursorRow - 1), "history line 39", "\(shell) \(label): above")
                }
                try expectPrompt("start redraws=\(redraws)")
                for (cols, rows) in sizes {
                    try terminal.resize(cols: cols, rows: rows)
                    if redraws { terminal.writeString(fixture.step) }
                    try expectPrompt("resize \(cols)x\(rows) redraws=\(redraws)")
                }
            }
        }
    }

    func testOSC133Redraw1PromptClearedUntilShellRepaints() throws {
        let terminal = try Terminal(cols: 40, rows: 30)
        defer { terminal.close() }
        terminal.writeString("\u{0D}\u{1B}[0m\u{1B}[27m\u{1B}[24m\u{1B}[J\u{1B}]133;A;redraw=1\u{7}% \u{1B}]133;B\u{7}\u{1B}[K\u{1B}[?2004h")
        terminal.writeString("l\u{08}ls -l")
        try terminal.resize(cols: 40, rows: 18)
        XCTAssertEqual(try terminal.rowText(terminal.cursorScreenRow), "")
        terminal.writeString("\u{0D}\u{0D}\u{1B}[0m\u{1B}[27m\u{1B}[24m\u{1B}[J\u{1B}]133;A;redraw=1\u{7}% \u{1B}]133;B\u{7}ls -l")
        XCTAssertEqual(try terminal.rowText(terminal.cursorScreenRow), "% ls -l")
    }
}
