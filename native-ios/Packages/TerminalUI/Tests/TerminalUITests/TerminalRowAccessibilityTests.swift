import CoreGraphics
import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

/// NR-20: one accessibility element per visible terminal row, throttled
/// new-output announcements, selection state, link actions and spoken
/// key labels. The model is platform-neutral, so these run on the Mac.
final class TerminalRowAccessibilityTests: XCTestCase {
    // 16 x 34 px cells at 2x = 8 x 17 pt, like TerminalControllerTests.
    private func makeTerminal(cols: Int, rows: Int, lines: [String]) throws -> Terminal {
        let terminal = try Terminal(cols: cols, rows: rows, cellWidth: 16, cellHeight: 34,
                                      scrollbackLines: 1000)
        if !lines.isEmpty {
            terminal.write(Array(Data(lines.joined(separator: "\r\n").utf8)))
        }
        return terminal
    }

    private func input(for terminal: Terminal, dirty: Set<Int>,
                       selection: SelectionRange? = nil) -> TerminalRowAccessibilityInput {
        TerminalRowAccessibilityInput(
            viewportTopRow: terminal.scrollbar().offset,
            visibleRows: terminal.rows,
            cols: terminal.cols,
            cellWidth: 8, cellHeight: 17,
            originX: 8, originY: 8,
            inRowOffset: 0,
            selection: selection,
            dirtyBufferRows: dirty,
            bufferRowCount: terminal.scrollbackRows + terminal.rows)
    }

    private func allRows(_ terminal: Terminal) -> Set<Int> {
        Set(0 ..< (terminal.scrollbackRows + terminal.rows))
    }

    func testElementCountEqualsVisibleRowsAtThreeSizes() throws {
        for (cols, rows) in [(20, 5), (80, 24), (120, 40)] {
            let terminal = try makeTerminal(cols: cols, rows: rows,
                                            lines: (1 ... rows).map { "line \($0)" })
            let cache = TerminalRowAccessibilityCache(terminal: terminal)
            let specs = cache.refresh(input(for: terminal, dirty: allRows(terminal)))
            XCTAssertEqual(specs.count, rows, "\(cols)x\(rows)")
            XCTAssertEqual(Set(specs.map(\.viewRow)), Set(0 ..< rows))
            XCTAssertEqual(cache.rebuildCount, 1)
        }
    }

    func testElementCountStaysCorrectAfterScrollAndResize() throws {
        let terminal = try makeTerminal(cols: 20, rows: 5, lines: (1 ... 30).map { "line \($0)" })
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: 16,
                                                cellPixelHeight: 34, scale: 2)
        _ = controller.layout(viewSize: CGSize(width: 160, height: 85))
        let cache = TerminalRowAccessibilityCache(terminal: terminal)
        _ = cache.refresh(input(for: terminal, dirty: allRows(terminal)))
        XCTAssertEqual(cache.specs.count, 5)
        _ = controller.applyScroll(offset: 17 * 3)
        let afterScroll = cache.refresh(input(for: terminal, dirty: []))
        XCTAssertEqual(afterScroll.count, 5)
        XCTAssertEqual(afterScroll.first?.bufferRow, terminal.scrollbar().offset)
        XCTAssertTrue(cache.rebuildCount >= 2, "viewport change rebuilds")
        // Resize: fewer rows in view, element count follows.
        _ = controller.layout(viewSize: CGSize(width: 160, height: 51))
        let afterResize = cache.refresh(input(for: terminal, dirty: allRows(terminal)))
        XCTAssertEqual(afterResize.count, terminal.rows)
        XCTAssertEqual(afterResize.count, 3)
    }

    func testLabelsMatchRowTextWithTrailingSpacesTrimmed() throws {
        let terminal = try makeTerminal(cols: 20, rows: 3, lines: ["hello world", "  indented  "])
        let cache = TerminalRowAccessibilityCache(terminal: terminal)
        let specs = cache.refresh(input(for: terminal, dirty: allRows(terminal)))
        let top = terminal.scrollbar().offset
        XCTAssertEqual(specs[0].label, try terminal.rowText(top).trimmingTrailingSpaces)
        XCTAssertEqual(specs[0].label, "hello world")
        XCTAssertEqual(specs[1].label, "  indented")
    }

    func testBlankRowsAreLabelledBlank() throws {
        let terminal = try makeTerminal(cols: 20, rows: 4, lines: ["only line"])
        let cache = TerminalRowAccessibilityCache(terminal: terminal)
        let specs = cache.refresh(input(for: terminal, dirty: allRows(terminal)))
        XCTAssertEqual(specs[0].label, "only line")
        XCTAssertEqual(specs[1].label, "blank")
        XCTAssertEqual(specs[3].label, "blank")
    }

    func testRowFramesCoverTheGridRow() throws {
        let terminal = try makeTerminal(cols: 20, rows: 2, lines: ["a", "b"])
        let cache = TerminalRowAccessibilityCache(terminal: terminal)
        let specs = cache.refresh(input(for: terminal, dirty: allRows(terminal)))
        XCTAssertEqual(specs[0].frame, CGRect(x: 8, y: 8, width: 160, height: 17))
        XCTAssertEqual(specs[1].frame.origin.y, 25)
    }

    func testNoRebuildWhenNothingChanged() throws {
        let terminal = try makeTerminal(cols: 20, rows: 3, lines: ["a", "b", "c"])
        let cache = TerminalRowAccessibilityCache(terminal: terminal)
        _ = cache.refresh(input(for: terminal, dirty: allRows(terminal)))
        XCTAssertEqual(cache.rebuildCount, 1)
        _ = cache.refresh(input(for: terminal, dirty: []))
        XCTAssertEqual(cache.rebuildCount, 1, "clean frame must not rebuild row elements")
        // A dirty row inside the viewport rebuilds exactly once.
        let top = terminal.scrollbar().offset
        _ = cache.refresh(input(for: terminal, dirty: [top]))
        XCTAssertEqual(cache.rebuildCount, 2)
    }

    // MARK: Announcements

    func testTenBurstsInOneSecondProduceOneCoalescedAnnouncement() {
        let announcer = TerminalOutputAnnouncer(isVoiceOverRunning: { true })
        let t0 = Date(timeIntervalSince1970: 1000)
        var posted: [String] = []
        for burst in 0 ..< 10 {
            if let text = announcer.noteOutput("burst \(burst)",
                                                at: t0.addingTimeInterval(Double(burst) / 10)) {
                posted.append(text)
            }
        }
        XCTAssertEqual(posted.count, 1, "at most one announcement per second")
        XCTAssertEqual(announcer.announcementCount, 1)
        // The buffered remainder flushes once the second has passed, coalesced.
        let flushed = announcer.flush(at: t0.addingTimeInterval(1.1))
        XCTAssertEqual(flushed?.contains("burst 9"), true)
        XCTAssertEqual(announcer.announcementCount, 2)
        XCTAssertNil(announcer.flush(at: t0.addingTimeInterval(3)))
    }

    func testAnnouncementIsCappedAt200Characters() {
        let announcer = TerminalOutputAnnouncer(isVoiceOverRunning: { true })
        let t0 = Date(timeIntervalSince1970: 2000)
        let big = String(repeating: "x", count: 500)
        let posted = announcer.noteOutput(big, at: t0)
        XCTAssertEqual(posted?.count, 200)
        // Coalesced bursts cap too, keeping the newest text.
        _ = announcer.noteOutput(String(repeating: "y", count: 150), at: t0.addingTimeInterval(0.1))
        _ = announcer.noteOutput(String(repeating: "z", count: 150), at: t0.addingTimeInterval(0.2))
        let flushed = announcer.flush(at: t0.addingTimeInterval(1.1))
        XCTAssertEqual(flushed?.count, 200)
        XCTAssertEqual(flushed?.last, "z")
    }

    func testNoAnnouncementWhenVoiceOverIsOff() {
        var voiceOver = false
        let announcer = TerminalOutputAnnouncer(isVoiceOverRunning: { voiceOver })
        let t0 = Date(timeIntervalSince1970: 3000)
        XCTAssertNil(announcer.noteOutput("hello", at: t0))
        XCTAssertNil(announcer.flush(at: t0.addingTimeInterval(2)))
        XCTAssertEqual(announcer.announcementCount, 0)
        voiceOver = true
        XCTAssertEqual(announcer.noteOutput("hello", at: t0.addingTimeInterval(3)), "hello")
    }

    func testNoAnnouncementForEchoWithin300MillisecondsOfKeystroke() {
        let announcer = TerminalOutputAnnouncer(isVoiceOverRunning: { true })
        let t0 = Date(timeIntervalSince1970: 4000)
        announcer.noteKeystroke(at: t0)
        XCTAssertNil(announcer.noteOutput("my echoed typing", at: t0.addingTimeInterval(0.1)))
        XCTAssertNil(announcer.flush(at: t0.addingTimeInterval(0.29)))
        // Real output after the window announces normally.
        XCTAssertEqual(announcer.noteOutput("real output", at: t0.addingTimeInterval(0.5)), "real output")
        XCTAssertEqual(announcer.announcementCount, 1)
    }

    // MARK: Selection and links

    func testSelectionTraitAndValue() throws {
        let terminal = try makeTerminal(cols: 20, rows: 4, lines: ["alpha", "beta", "gamma"])
        let top = terminal.scrollbar().offset
        let selection = SelectionRange(start: CellPos(col: 0, row: top + 1),
                                       end: CellPos(col: 4, row: top + 2))
        try terminal.setSelection(selection)
        let cache = TerminalRowAccessibilityCache(terminal: terminal)
        let specs = cache.refresh(input(for: terminal, dirty: allRows(terminal), selection: selection))
        XCTAssertEqual(specs.map(\.isSelected), [false, true, true, false])
        let selectedCount = try terminal.selectedText().count
        XCTAssertGreaterThan(selectedCount, 0)
        XCTAssertEqual(TerminalRowAccessibilityCache.accessibilityValue(selectedCharacterCount: selectedCount),
                       "\(selectedCount) characters selected")
        XCTAssertNil(TerminalRowAccessibilityCache.accessibilityValue(selectedCharacterCount: 0))
    }

    func testLinkCustomActionsCappedAtThreeWithHostTitles() throws {
        let line = "see https://example.com/a and https://swift.org/docs and http://docs.example.net/x plus https://extra.example.org/y"
        let terminal = try makeTerminal(cols: 140, rows: 2, lines: [line])
        let cache = TerminalRowAccessibilityCache(terminal: terminal)
        let specs = cache.refresh(input(for: terminal, dirty: allRows(terminal)))
        let actions = specs[0].linkActions
        XCTAssertEqual(actions.count, 3, "max 3 link actions per row")
        XCTAssertEqual(actions.map(\.title),
                       ["Open link: example.com", "Open link: swift.org", "Open link: docs.example.net"])
        XCTAssertEqual(actions.first?.url?.absoluteString, "https://example.com/a")
        XCTAssertTrue(specs[1].linkActions.isEmpty)
    }

    // MARK: Spoken key labels

    func testSpokenKeyLabelsAreWordsNotAbbreviations() {
        let expected: [KeyBarKey: String] = [
            .escape: "Escape", .tab: "Tab", .ctrl: "Control", .alt: "Option",
            .left: "Left arrow", .down: "Down arrow", .up: "Up arrow", .right: "Right arrow",
            .enter: "Return",
        ]
        for key in KeyBarKey.standard {
            let label = key.accessibilityLabel
            XCTAssertFalse(label.contains("+"), "\(key) label must be spoken, not a chord: \(label)")
            XCTAssertFalse(label.contains("Ctrl"), "\(key) label must be spoken: \(label)")
            if let spoken = expected[key] {
                XCTAssertEqual(label, spoken)
            }
        }
        XCTAssertEqual(KeyBarKey.text("~").accessibilityLabel, "~")
    }

    // MARK: Round 2 (P2-1 VoiceOver gate, P2-2 scrolled output, P2-3 bounded cache, P3 file title)

    func testNoRowTextFetchesWhileVoiceOverIsOff() throws {
        let terminal = try makeTerminal(cols: 20, rows: 5, lines: ["a", "b", "c"])
        var fetches = 0
        var voiceOver = false
        let cache = TerminalRowAccessibilityCache(
            rowText: { row in fetches += 1; return (try? terminal.rowText(row)) ?? "" },
            links: { _, _ in [] })
        cache.isVoiceOverRunning = { voiceOver }
        let input = input(for: terminal, dirty: allRows(terminal))
        for _ in 0 ..< 100 { _ = cache.refresh(input) }
        XCTAssertEqual(fetches, 0, "no row work at all while VoiceOver is off")
        XCTAssertEqual(cache.rowTextCallCount, 0)
        XCTAssertTrue(cache.specs.isEmpty)
        voiceOver = true
        _ = cache.refresh(input)
        XCTAssertEqual(fetches, 5)
        XCTAssertEqual(cache.specs.count, 5, "builds lazily when VoiceOver turns on")
    }

    func testScrolledNewOutputIsAnnounced() throws {
        let terminal = try makeTerminal(cols: 120, rows: 5, lines: (1 ... 5).map { "line \($0)" })
        let cache = TerminalRowAccessibilityCache(terminal: terminal)
        _ = cache.refresh(input(for: terminal, dirty: allRows(terminal)))
        XCTAssertNil(cache.lastNewOutputText, "initial fill is not new output")
        let padding = String(repeating: "x", count: 60)
        terminal.write(Array(Data((6 ... 50).map { "\(padding) line \($0)\r\n" }.joined().utf8)))
        let specs = cache.refresh(input(for: terminal, dirty: allRows(terminal)))
        XCTAssertEqual(specs.count, 5)
        let announced = try XCTUnwrap(cache.lastNewOutputText)
        XCTAssertTrue(announced.hasSuffix("line 50"), "scrolled-to output ends with the last line")
        XCTAssertGreaterThan(announced.count, 200, "enough new text to hit the cap")
        let announcer = TerminalOutputAnnouncer(isVoiceOverRunning: { true })
        let posted = announcer.noteOutput(announced, at: Date(timeIntervalSince1970: 9000))
        XCTAssertEqual(posted?.count, 200)
        XCTAssertTrue(posted?.hasSuffix("line 50") == true)
    }

    func testCacheStaysBoundedAfterTenThousandLines() throws {
        let terminal = try Terminal(cols: 20, rows: 10, cellWidth: 16, cellHeight: 34,
                                     scrollbackLines: 200)
        let cache = TerminalRowAccessibilityCache(terminal: terminal)
        for chunk in 0 ..< 10 {
            let lines = ((chunk * 1000 + 1) ... (chunk * 1000 + 1000)).map { "line \($0)\r\n" }.joined()
            terminal.write(Array(Data(lines.utf8)))
            _ = cache.refresh(input(for: terminal, dirty: allRows(terminal)))
            XCTAssertLessThanOrEqual(cache.cachedRowCount, 2 * terminal.rows,
                                     "cache bounded after \((chunk + 1) * 1000) lines")
        }
        XCTAssertTrue(cache.specs.contains { $0.label == "line 10000" })
    }

    func testFilePathActionTitleSaysOpenFile() throws {
        let terminal = try makeTerminal(cols: 40, rows: 2, lines: ["see /tmp/reports/report.txt for details"])
        let cache = TerminalRowAccessibilityCache(terminal: terminal)
        let specs = cache.refresh(input(for: terminal, dirty: allRows(terminal)))
        XCTAssertEqual(specs[0].linkActions.map(\.title), ["Open file: report.txt"])
        XCTAssertEqual(specs[0].linkActions.first?.filePath, "/tmp/reports/report.txt")
    }
}

private extension String {
    var trimmingTrailingSpaces: String {
        var result = self
        while result.last == " " { result.removeLast() }
        return result
    }
}
