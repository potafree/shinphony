#if canImport(UIKit)
import CoreText
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// P2-1: `TerminalView`'s `UITextInput` floating-cursor callbacks turn a
/// spacebar-trackpad drag into DECCKM-correct arrow bytes without touching
/// the input document or the IME.
@MainActor
final class FloatingCursorInputTests: XCTestCase {
    final class Sink {
        var writes: [Data] = []
        var text: String { String(decoding: writes.reduce(Data(), +), as: UTF8.self) }
    }

    final class DelegateRecorder: NSObject, UITextInputDelegate {
        var calls = 0
        func selectionWillChange(_ textInput: UITextInput?) { calls += 1 }
        func selectionDidChange(_ textInput: UITextInput?) { calls += 1 }
        func textWillChange(_ textInput: UITextInput?) { calls += 1 }
        func textDidChange(_ textInput: UITextInput?) { calls += 1 }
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

    /// One cell/row of travel in points, clamped exactly as the view does.
    private func steps(_ view: TerminalView) -> (h: CGFloat, v: CGFloat) {
        let cell = view.controller.cellSize
        return (CGFloat(min(max(Double(cell.width), 6), 14)),
                CGFloat(min(max(Double(cell.height), 14), 24)))
    }

    private func dragRight(_ view: TerminalView, cells: Int) {
        let step = steps(view).h
        view.beginFloatingCursor(at: CGPoint(x: 10, y: 20))
        view.updateFloatingCursor(at: CGPoint(x: 10 + CGFloat(cells) * step, y: 20))
        view.endFloatingCursor()
    }

    func testFloatingCursorSendsCsiArrows() throws {
        let view = try makeView()
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        dragRight(view, cells: 3)
        XCTAssertEqual(sink.text, "\u{1B}[C\u{1B}[C\u{1B}[C")
    }

    func testFloatingCursorRespectsDeccKm() throws {
        let view = try makeView()
        view.feed(Data("\u{1B}[?1h".utf8))
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        dragRight(view, cells: 3)
        XCTAssertEqual(sink.text, "\u{1B}OC\u{1B}OC\u{1B}OC")
    }

    func testFloatingCursorIgnoredWhileMarkedText() throws {
        let view = try makeView()
        view.setMarkedText("ni hao", selectedRange: NSRange(location: 6, length: 0))
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        dragRight(view, cells: 3)
        XCTAssertTrue(sink.writes.isEmpty)
        XCTAssertEqual(view.controller.composer.markedText, "ni hao")
    }

    /// The remote echo of our own arrows must not move the caret UIKit uses
    /// for the next update until the gesture ends.
    func testCaretRectFrozenDuringGestureDespiteEcho() throws {
        let view = try makeView()
        view.feed(Data("$ ".utf8))
        let before = view.caretRect(for: view.endOfDocument)
        view.beginFloatingCursor(at: CGPoint(x: 10, y: 20))
        view.feed(Data("abc".utf8)) // the cursor moves three columns
        XCTAssertEqual(view.caretRect(for: view.endOfDocument), before)
        view.endFloatingCursor()
        XCTAssertGreaterThan(view.caretRect(for: view.endOfDocument).minX, before.minX)
    }

    func testFloatingCursorDoesNotConsumeLatchedModifiers() throws {
        let view = try makeView()
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        view.controller.pressKeyBar(.ctrl)
        XCTAssertEqual(view.controller.latchedModifiers, .control)
        dragRight(view, cells: 3)
        XCTAssertEqual(sink.text, "\u{1B}[C\u{1B}[C\u{1B}[C")
        XCTAssertEqual(view.controller.latchedModifiers, .control)
    }

    func testEndFloatingCursorLeavesDocumentUntouched() throws {
        let view = try makeView()
        let recorder = DelegateRecorder()
        view.textInputDelegate = recorder
        let document = view.controller.composer.document
        dragRight(view, cells: 3)
        XCTAssertEqual(recorder.calls, 0)
        XCTAssertEqual(view.controller.composer.document, document)
    }
    // MARK: #941 PR B: third-party keyboard cursor drag (adjustTextPosition)

    /// What UIKit does for a keyboard extension's `adjustTextPosition(byCharacterOffset:)`:
    /// `position(from: selectedTextRange.start, offset:)` then `selectedTextRange = textRange(from:to:)`.
    @discardableResult
    private func adjust(_ view: TerminalView, by delta: Int) -> Bool {
        guard let start = view.selectedTextRange?.start,
              let target = view.position(from: start, offset: delta) else { return false }
        view.selectedTextRange = view.textRange(from: target, to: target)
        return true
    }

    func testThirdPartyLeftDragSendsLeftArrowsTwentyTimes() throws {
        let view = try makeView()
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        for _ in 0 ..< 20 { XCTAssertTrue(adjust(view, by: -1)) }
        XCTAssertEqual(sink.text, String(repeating: "\u{1B}[D", count: 20))
        XCTAssertEqual(view.controller.composer.selectedRange, NSRange(location: InputComposer.anchorOffset, length: 0))
        view.feed(Data("\u{1B}[?1h".utf8))
        sink.writes = []
        adjust(view, by: -1)
        XCTAssertEqual(sink.text, "\u{1B}OD")
    }

    func testThirdPartyRightDragSendsRightArrowsTwentyTimes() throws {
        let view = try makeView()
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        for _ in 0 ..< 20 { XCTAssertTrue(adjust(view, by: 1)) }
        XCTAssertEqual(sink.text, String(repeating: "\u{1B}[C", count: 20))
        XCTAssertEqual(view.controller.composer.selectedRange, NSRange(location: InputComposer.anchorOffset, length: 0))
        view.feed(Data("\u{1B}[?1h".utf8))
        sink.writes = []
        adjust(view, by: 1)
        XCTAssertEqual(sink.text, "\u{1B}OC")
    }

    func testMultiStepDeltaSendsThatManyArrowsAndExtremesClampToEight() throws {
        let view = try makeView()
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        adjust(view, by: -3)
        XCTAssertEqual(sink.text, String(repeating: "\u{1B}[D", count: 3))
        sink.writes = []
        adjust(view, by: 3)
        XCTAssertEqual(sink.text, String(repeating: "\u{1B}[C", count: 3))
        sink.writes = []
        let far = ComposerRange(from: 0, to: 0)
        view.selectedTextRange = far
        XCTAssertEqual(sink.text, String(repeating: "\u{1B}[D", count: 8))
        sink.writes = []
        let end = ComposerRange(from: 16, to: 16)
        view.selectedTextRange = end
        XCTAssertEqual(sink.text, String(repeating: "\u{1B}[C", count: 8))
    }

    func testSelectionMoveWhileComposingMovesMarkedSelectionAndSendsNothing() throws {
        let view = try makeView()
        view.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0))
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        view.selectedTextRange = ComposerRange(from: InputComposer.anchorOffset + 2, to: InputComposer.anchorOffset + 2)
        XCTAssertTrue(sink.writes.isEmpty)
        XCTAssertEqual(view.controller.composer.selectedRange, NSRange(location: InputComposer.anchorOffset + 2, length: 0))
        XCTAssertEqual(view.controller.composer.markedText, "nihao")
    }

    func testSelectionMoveDuringAppleFloatingCursorSendsNoExtraBytes() throws {
        let view = try makeView()
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        view.beginFloatingCursor(at: CGPoint(x: 10, y: 20))
        adjust(view, by: 1)
        adjust(view, by: -1)
        XCTAssertTrue(sink.writes.isEmpty)
        view.endFloatingCursor()
        adjust(view, by: 1)
        XCTAssertEqual(sink.text, "\u{1B}[C")
    }

    func testNonCollapsedSelectionSendsNothing() throws {
        let view = try makeView()
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        view.selectedTextRange = ComposerRange(from: 2, to: 12)
        XCTAssertTrue(sink.writes.isEmpty)
    }

    private final class ForeignRange: UITextRange {
        override var start: UITextPosition { ComposerPosition(16) }
        override var end: UITextPosition { ComposerPosition(16) }
        override var isEmpty: Bool { true }
    }

    func testForeignTextRangeAndNilSendNothing() throws {
        let view = try makeView()
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        view.selectedTextRange = ForeignRange()
        view.selectedTextRange = nil
        XCTAssertTrue(sink.writes.isEmpty)
    }

    func testClosestPositionReturnsTheAnchorSoSettingItSendsNothing() throws {
        let view = try makeView()
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        let p = try XCTUnwrap(view.closestPosition(to: CGPoint(x: 300, y: 5)) as? ComposerPosition)
        XCTAssertEqual(p.offset, InputComposer.anchorOffset)
        view.selectedTextRange = view.textRange(from: p, to: p)
        let within = try XCTUnwrap(view.closestPosition(to: .zero, within: ComposerRange(from: 2, to: 5)) as? ComposerPosition)
        XCTAssertEqual(within.offset, 5, "anchor 8 clamped into 2...5")
        XCTAssertTrue(sink.writes.isEmpty)
    }

    func testSelectionStepIsTracedWithoutPII() throws {
        let view = try makeView()
        view.onSend = { _ in }
        view.insertText("hunter2")
        adjust(view, by: -2)
        let line = try XCTUnwrap(view.recentInputTraceLines.first { $0.hasPrefix("selstep ") },
                                 "\(view.recentInputTraceLines)")
        XCTAssertTrue(line.contains("delta=-2"), line)
        XCTAssertTrue(line.contains("steps=-2"), line)
        XCTAssertTrue(line.contains("sent=1"), line)
        XCTAssertFalse(line.contains("hunter2"))
    }

    // MARK: #941 PR A: zero-PII FloatingCursorTrace

    /// The trace records the caret UIKit was given before the gesture, the
    /// raw begin/update/end points with bounds and steps, and the arrow bytes
    /// the trackpad sent, as hex.
    func testTraceRecordsCaretQueriesGestureGeometryAndTrackpadArrows() throws {
        let view = try makeView()
        view.feed(Data("$ ".utf8))
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        _ = view.caretRect(for: view.endOfDocument)
        let step = steps(view).h
        view.beginFloatingCursor(at: CGPoint(x: 10, y: 20))
        _ = view.caretRect(for: view.endOfDocument)
        view.updateFloatingCursor(at: CGPoint(x: 10 + 3 * step, y: 20))
        view.endFloatingCursor()
        XCTAssertEqual(sink.text, "\u{1B}[C\u{1B}[C\u{1B}[C")

        let lines = view.recentInputTraceLines
        XCTAssertLessThanOrEqual(lines.count, FloatingCursorTrace.capacity)
        let pre = try XCTUnwrap(lines.first { $0.hasPrefix("caret phase=pre ") }, "\(lines)")
        XCTAssertTrue(pre.contains("empty=0"), pre)
        XCTAssertTrue(pre.contains("alt=0"), pre)
        XCTAssertTrue(pre.contains("curVis=1"), pre)
        XCTAssertTrue(pre.contains("follow=1"), pre)
        XCTAssertTrue(pre.contains("shift=0"), pre)
        let begin = try XCTUnwrap(lines.first { $0.hasPrefix("begin ") }, "\(lines)")
        XCTAssertTrue(begin.contains("pt=(10.0,20.0)"), begin)
        XCTAssertTrue(begin.contains("bounds=(\(Int(view.bounds.width))x\(Int(view.bounds.height)))"), begin)
        XCTAssertTrue(begin.contains("suppressed=0"), begin)
        XCTAssertTrue(begin.contains("preQueries=1"), begin)
        XCTAssertNotNil(lines.first { $0.hasPrefix("caret phase=gesture ") }, "\(lines)")
        let update = try XCTUnwrap(lines.first { $0.hasPrefix("update ") }, "\(lines)")
        XCTAssertTrue(update.contains("steps=(3,0)"), update)
        XCTAssertTrue(update.contains("clamped=0"), update)
        XCTAssertTrue(update.contains("sent=1"), update)
        let arrow = try XCTUnwrap(lines.first { $0.hasPrefix("arrow src=trackpad ") }, "\(lines)")
        XCTAssertTrue(arrow.contains("decckm=0"), arrow)
        XCTAssertTrue(arrow.contains("hex=1b5b431b5b431b5b43"), arrow)
        let end = try XCTUnwrap(lines.last { $0.hasPrefix("end ") }, "\(lines)")
        XCTAssertTrue(end.contains("updates=1"), end)
        XCTAssertTrue(end.contains("steps=(3,0)"), end)
        XCTAssertTrue(end.contains("min=(10.0,20.0)"), end)
        XCTAssertTrue(end.contains("gestureQueries=1"), end)
        XCTAssertTrue(end.contains("suppressedUpdates=0"), end)
    }

    /// Key-bar and hardware arrows are traced as hex with the DECCKM mode;
    /// typed (printable) text, marked text and pastes never reach the trace.
    func testTraceTagsKeybarAndHardwareArrowsButNeverPrintableText() throws {
        let view = try makeView()
        let sink = Sink()
        view.onSend = { sink.writes.append($0) }
        view.insertText("hunter2-secret")
        view.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0))
        view.unmarkText()
        view.controller.paste("pasted-secret")
        view.controller.pressKeyBar(.left)
        _ = view.hardwareKeyDown(HardwareKey(hidUsage: 0x52, modifierFlags: 0, characters: ""), at: 0)
        view.hardwareKeyUp(HardwareKey(hidUsage: 0x52, modifierFlags: 0, characters: ""))
        view.feed(Data("\u{1B}[?1h".utf8))
        view.controller.pressKeyBar(.up)
        XCTAssertTrue(sink.text.contains("hunter2-secret"), "the text itself still goes to the remote")

        let lines = view.recentInputTraceLines
        let arrows = lines.filter { $0.hasPrefix("arrow ") }
        XCTAssertEqual(arrows.count, 3, "\(lines)")
        XCTAssertTrue(arrows[0].hasPrefix("arrow src=keybar "), arrows[0])
        XCTAssertTrue(arrows[0].contains("decckm=0"), arrows[0])
        XCTAssertTrue(arrows[0].contains("hex=1b5b44"), arrows[0])
        XCTAssertTrue(arrows[1].hasPrefix("arrow src=hwkey "), arrows[1])
        XCTAssertTrue(arrows[1].contains("hex=1b5b41"), arrows[1])
        XCTAssertTrue(arrows[2].hasPrefix("arrow src=keybar "), arrows[2])
        XCTAssertTrue(arrows[2].contains("decckm=1"), arrows[2])
        XCTAssertTrue(arrows[2].contains("hex=1b4f41"), arrows[2])

        let secrets = ["hunter2", "secret", "nihao", "pasted"]
        let secretHex = secrets.map { Data($0.utf8).map { String(format: "%02x", $0) }.joined() }
        for line in lines {
            for needle in secrets + secretHex {
                XCTAssertFalse(line.contains(needle), "PII leaked into trace: \(line)")
            }
        }

        // The whitelist: only whole arrow/navigation sequences produce hex.
        XCTAssertEqual(FloatingCursorTrace.navigationHex(Array("\u{1B}[1;5D\u{1B}OH\u{1B}[5~".utf8)),
                       "1b5b313b35441b4f481b5b357e")
        XCTAssertNil(FloatingCursorTrace.navigationHex(Array("abc".utf8)))
        XCTAssertNil(FloatingCursorTrace.navigationHex(Array("\u{1B}[Cx".utf8)))
        XCTAssertNil(FloatingCursorTrace.navigationHex(Array("\u{1B}[200~pw\u{1B}[201~".utf8)))
        XCTAssertNil(FloatingCursorTrace.navigationHex(Array("\u{1B}[97u".utf8)), "kitty CSI-u text key")
        XCTAssertNil(FloatingCursorTrace.navigationHex(Array("\u{1B}[12;40R".utf8)), "CPR reply")
        XCTAssertNil(FloatingCursorTrace.navigationHex([]))
    }
}
#endif
