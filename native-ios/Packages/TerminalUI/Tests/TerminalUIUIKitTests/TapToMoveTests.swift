#if canImport(UIKit)
import CoreText
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// TF-239 §2.3 / §3.1 P2-2: a tap on the active prompt moves the terminal
/// cursor with horizontal arrow steps when the keyboard is already up, and
/// changes nothing anywhere else (a tap with the keyboard down still only
/// raises it, an alt screen or a mouse-reporting app keeps today's routing,
/// and a link outside the input still opens).
@MainActor
final class TapToMoveTests: XCTestCase {
    final class Sink {
        var writes: [Data] = []
        var text: String { String(decoding: writes.reduce(Data(), +), as: UTF8.self) }
        var isEmpty: Bool { writes.isEmpty }
    }

    private func makeView(cols: Int = 40, rows: Int = 10) throws -> TerminalView {
        let fonts = FontSet(font: CTFontCreateWithName("Menlo" as CFString, 26, nil))
        let terminal = try Terminal(cols: cols, rows: rows, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 100)
        let view = try TerminalView(terminal: terminal, renderer: try TerminalRenderer(fonts: fonts), scale: 2)
        let size = CGSize(width: 16 + CGFloat(cols) * view.controller.cellSize.width,
                          height: CGFloat(rows) * view.controller.cellSize.height)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        return view
    }

    private func point(_ view: TerminalView, col: Int, row: Int) -> CGPoint {
        let cell = view.controller.cellSize
        let rect = view.viewRect(CGRect(x: CGFloat(col) * cell.width, y: CGFloat(row) * cell.height,
                                        width: cell.width, height: cell.height))
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    func testTapOnPromptSendsArrowsWhenFocused() throws {
        let view = try makeView()
        view.feed(Data("$ abc".utf8))
        view.isKeyboardFocusedForTesting = true
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        // Cursor at the end (idx 5); tapping '$' (idx 0) sends five ←.
        view.handleSingleTap(at: point(view, col: 0, row: 0))
        XCTAssertEqual(sink.text, String(repeating: "\u{1B}[D", count: 5))
    }

    func testTapWhenUnfocusedOnlyRaisesKeyboard() throws {
        let view = try makeView()
        view.feed(Data("$ abc".utf8))
        view.isKeyboardFocusedForTesting = false
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        let target = point(view, col: 0, row: 0)
        XCTAssertNil(view.plannedCursorDeltaForTap(at: target))
        view.handleSingleTap(at: target)
        XCTAssertTrue(sink.isEmpty, "an unfocused tap raises the keyboard, it never moves the cursor")
        XCTAssertFalse(view.controller.hasSelection)
    }

    func testTapWithSelectionOnlyClears() throws {
        let view = try makeView()
        view.feed(Data("$ abc".utf8))
        view.isKeyboardFocusedForTesting = true
        let range = SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 2, row: 0))
        view.controller.selection.range = range
        try view.terminal.setSelection(range)
        XCTAssertTrue(view.controller.hasSelection)
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        view.handleSingleTap(at: point(view, col: 0, row: 0))
        XCTAssertTrue(sink.isEmpty, "a tap with a selection clears it, it never moves the cursor")
        XCTAssertFalse(view.controller.hasSelection)
    }

    func testTapInAltScreenOrMouseModeUnchanged() throws {
        let view = try makeView()
        view.feed(Data("$ abc".utf8))
        view.isKeyboardFocusedForTesting = true
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        // Positive control: the primary screen moves.
        view.handleSingleTap(at: point(view, col: 0, row: 0))
        XCTAssertEqual(sink.text, String(repeating: "\u{1B}[D", count: 5))

        // The alt screen keeps today's routing: no cursor arrows.
        sink.writes.removeAll()
        view.feed(Data("\u{1B}[?1049h".utf8))
        XCTAssertTrue(view.terminal.isAltScreen)
        view.handleSingleTap(at: point(view, col: 1, row: 0))
        XCTAssertFalse(sink.text.contains("\u{1B}[D"))
        XCTAssertFalse(sink.text.contains("\u{1B}[C"))

        // Mouse reporting owns the click.
        view.feed(Data("\u{1B}[?1049l".utf8))
        view.feed(Data("\u{1B}[?1000h".utf8))
        XCTAssertTrue(view.controller.reportsMouseClicks)
        sink.writes.removeAll()
        view.handleSingleTap(at: point(view, col: 1, row: 0))
        XCTAssertFalse(sink.text.contains("\u{1B}[D"), "mouse reporting wins over tap-to-move")
        XCTAssertFalse(sink.text.contains("\u{1B}[C"))
    }

    func testTapWhileComposingSendsNothing() throws {
        let view = try makeView()
        view.feed(Data("$ abc".utf8))
        view.isKeyboardFocusedForTesting = true
        view.setMarkedText("ni hao", selectedRange: NSRange(location: 6, length: 0))
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        view.handleSingleTap(at: point(view, col: 0, row: 0))
        XCTAssertTrue(sink.isEmpty, "taps do nothing while an IME composition is open")
        XCTAssertEqual(view.controller.composer.markedText, "ni hao")
    }

    func testLinkOutsideInputStillOpens() throws {
        let view = try makeView()
        view.feed(Data("https://example.com/docs\r\n$ abc".utf8))
        view.isKeyboardFocusedForTesting = true
        var opened: [URL] = []
        var services = TerminalViewServices.system
        services.openURL = { opened.append($0) }
        view.services = services
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        // The link is on row 0, outside the cursor's input on row 1.
        view.handleSingleTap(at: point(view, col: 10, row: 0))
        XCTAssertEqual(opened, [URL(string: "https://example.com/docs")!])
        XCTAssertTrue(sink.isEmpty, "opening a link is not a cursor move")
    }
}
#endif
