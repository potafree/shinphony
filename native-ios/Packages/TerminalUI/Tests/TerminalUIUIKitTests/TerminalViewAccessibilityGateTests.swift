#if canImport(UIKit)
import CoreText
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// NR-20 round 2 (P2-1): with VoiceOver off, a captured frame does no
/// row work and no selectedText walk on the main thread; with VoiceOver
/// on, the selection value is recomputed only when the selection changes.
@MainActor
final class TerminalViewAccessibilityGateTests: XCTestCase {
    private func makeView() throws -> (TerminalView, Terminal) {
        let fonts = FontSet(font: CTFontCreateWithName("Menlo" as CFString, 26, nil))
        let terminal = try Terminal(cols: 20, rows: 5, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 1000)
        let view = try TerminalView(terminal: terminal, renderer: try TerminalRenderer(fonts: fonts))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        view.layoutIfNeeded()
        return (view, terminal)
    }

    func testNoRowOrSelectionWorkWhileVoiceOverIsOff() throws {
        let (view, terminal) = try makeView()
        view.feed(Data("alpha\r\nbeta\r\ngamma\r\n".utf8))
        let top = terminal.scrollbar().offset
        let selection = SelectionRange(start: CellPos(col: 0, row: top), end: CellPos(col: 4, row: top + 1))
        view.controller.selection.range = selection
        try terminal.setSelection(selection)
        var selectedTextCalls = 0
        view.selectedTextProvider = { selectedTextCalls += 1; return "alpha beta" }
        view.outputAnnouncer.isVoiceOverRunning = { false }

        for _ in 0 ..< 100 {
            view.refreshRowAccessibility(dirtyBufferRows: [top])
        }
        XCTAssertEqual(selectedTextCalls, 0, "no selectedText walk while VoiceOver is off")
        XCTAssertEqual(view.rowAccessibilityCache.rowTextCallCount, 0, "no row fetches while VoiceOver is off")
        XCTAssertTrue(view.rowAccessibilityElements.isEmpty)

        view.outputAnnouncer.isVoiceOverRunning = { true }
        for _ in 0 ..< 100 {
            view.refreshRowAccessibility(dirtyBufferRows: [])
        }
        XCTAssertEqual(selectedTextCalls, 1, "selection value computed once, then cached")
        XCTAssertEqual(view.accessibilityValue, "10 characters selected")
        XCTAssertFalse(view.rowAccessibilityElements.isEmpty)
    }
}
#endif
