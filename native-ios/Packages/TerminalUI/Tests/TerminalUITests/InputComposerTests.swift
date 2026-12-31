import Foundation
import XCTest
@testable import TerminalUI

/// The text-input document behind `UITextInput`: a placeholder the keyboard
/// can delete into, plus the IME's marked text. Committed text and
/// deletions become terminal events; composition sends nothing (M66).
final class InputComposerTests: XCTestCase {
    private var placeholder: String { InputComposer.placeholder }
    /// The caret anchor: the length of the leading placeholder.
    private var placeholderLength: Int { InputComposer.anchorOffset }

    func testTypingEnglishSendsEachCommit() {
        let c = InputComposer()
        XCTAssertEqual(c.insertText("a"), [.text("a")])
        XCTAssertEqual(c.insertText("bc"), [.text("bc")])
        XCTAssertEqual(c.document, placeholder)
    }

    /// #740: the soft keyboard's Return is a line break (LF), as in the Dart app; only a bare CR is Enter.
    func testSoftReturnIsNewlineNotEnter() {
        let c = InputComposer()
        XCTAssertEqual(c.insertText("\n"), [.newline])
        XCTAssertEqual(c.insertText("ls\nexit\n"), [.text("ls"), .newline, .text("exit"), .newline])
        XCTAssertEqual(c.insertText("\r\n"), [.newline])
        XCTAssertEqual(c.insertText("\r"), [.enter])
    }

    func testPinyinCompositionSendsNothingUntilCommit() {
        let c = InputComposer()
        XCTAssertEqual(c.setMarkedText("n", selectedRange: NSRange(location: 1, length: 0)), [])
        XCTAssertEqual(c.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0)), [])
        XCTAssertEqual(c.setMarkedText("ni h", selectedRange: NSRange(location: 4, length: 0)), [])
        XCTAssertEqual(c.markedText, "ni h")
        XCTAssertEqual(c.markedRange, NSRange(location: placeholderLength, length: 4))
        XCTAssertEqual(c.document, InputComposer.leadingPlaceholder + "ni h" + InputComposer.trailingPlaceholder)
        XCTAssertEqual(c.insertText("你好"), [.text("你好")])
        XCTAssertNil(c.markedRange)
        XCTAssertEqual(c.document, placeholder)
    }

    func testUnmarkCommitsTheMarkedText() {
        let c = InputComposer()
        _ = c.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0))
        XCTAssertEqual(c.unmarkText(), [.text("にほん")])
        XCTAssertNil(c.markedRange)
        XCTAssertEqual(c.unmarkText(), [])
    }

    func testEmptyMarkedTextCancelsTheCompositionSilently() {
        let c = InputComposer()
        _ = c.setMarkedText("zh", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertEqual(c.setMarkedText("", selectedRange: NSRange(location: 0, length: 0)), [])
        XCTAssertNil(c.markedRange)
        XCTAssertEqual(c.document, placeholder)
    }

    func testBackspaceInsideACompositionEditsItWithoutSendingBackspace() {
        let c = InputComposer()
        _ = c.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertEqual(c.deleteBackward(), [])
        XCTAssertEqual(c.markedText, "n")
        XCTAssertEqual(c.deleteBackward(), [])
        XCTAssertNil(c.markedRange)
        XCTAssertEqual(c.deleteBackward(), [.backspace])
    }

    func testFiveBackspacesOnAnEmptyLineSendFiveDeletes() {
        // M66, via deleteBackward (English / pinyin keyboards).
        let c = InputComposer()
        for _ in 0 ..< 5 {
            XCTAssertEqual(c.deleteBackward(), [.backspace])
            XCTAssertEqual(c.document, placeholder)
            XCTAssertTrue(c.hasText)
        }
    }

    func testFiveDirectEditDeletionsOnAnEmptyLineSendFiveDeletes() {
        // M66: the nine-key keyboard deletes by editing the document
        // directly. Each pure deletion of one character is one backspace,
        // nothing is inserted, and the placeholder comes back every time.
        let c = InputComposer()
        for _ in 0 ..< 5 {
            let last = NSRange(location: placeholderLength - 1, length: 1)
            XCTAssertEqual(c.replace(last, with: ""), [.backspace])
            XCTAssertEqual(c.document, placeholder)
            XCTAssertEqual(c.selectedRange, NSRange(location: placeholderLength, length: 0))
        }
    }

    func testDeletingTwoCharactersAtOnceSendsTwoBackspaces() {
        let c = InputComposer()
        XCTAssertEqual(c.replace(NSRange(location: placeholderLength - 2, length: 2), with: ""),
                       [.backspace, .backspace])
        XCTAssertEqual(c.document, placeholder)
    }

    func testReplacingTheTailSendsDeletesThenTheNewText() {
        // e.g. an autocorrect-style replacement of the last character.
        let c = InputComposer()
        XCTAssertEqual(c.replace(NSRange(location: placeholderLength - 1, length: 1), with: "xy"),
                       [.backspace, .text("xy")])
        XCTAssertEqual(c.document, placeholder)
    }

    func testInsertingAtTheEndThroughReplaceIsPlainText() {
        let c = InputComposer()
        XCTAssertEqual(c.replace(NSRange(location: placeholderLength, length: 0), with: "q"), [.text("q")])
    }

    func testReplaceInsideTheMarkedRangeEditsTheComposition() {
        let c = InputComposer()
        _ = c.setMarkedText("abc", selectedRange: NSRange(location: 3, length: 0))
        XCTAssertEqual(c.replace(NSRange(location: placeholderLength + 1, length: 1), with: "X"), [])
        XCTAssertEqual(c.markedText, "aXc")
    }

    func testDictationResultIsOneCommit() {
        let c = InputComposer()
        XCTAssertEqual(c.insertText("git status please"), [.text("git status please")])
    }

    func testMarkedRangeCountsUTF16ForEmoji() {
        let c = InputComposer()
        _ = c.setMarkedText("👍a", selectedRange: NSRange(location: 3, length: 0))
        XCTAssertEqual(c.markedRange, NSRange(location: placeholderLength, length: 3))
        XCTAssertEqual(c.selectedRange, NSRange(location: placeholderLength + 3, length: 0))
        XCTAssertEqual(c.text(in: NSRange(location: placeholderLength, length: 2)), "👍")
    }

    func testOutOfRangeRequestsAreClampedNotTrapped() {
        let c = InputComposer()
        XCTAssertEqual(c.text(in: NSRange(location: 50, length: 10)), "")
        XCTAssertEqual(c.replace(NSRange(location: 50, length: 3), with: "z"), [.text("z")])
    }

    func testPlaceholderIsInvisibleAndNotASpace() {
        // A space before the caret would arm the "double space -> period"
        // shortcut on the very first space typed.
        XCTAssertFalse(InputComposer.placeholder.contains(" "))
        XCTAssertGreaterThanOrEqual(placeholderLength, 2)
    }

    // MARK: #941 PR B: symmetric placeholder

    func testSymmetricDocumentHasEightZwspsEachSideOfTheAnchor() {
        let c = InputComposer()
        let zwsp = "\u{200B}"
        XCTAssertEqual(InputComposer.anchorOffset, 8)
        XCTAssertEqual(c.document, String(repeating: zwsp, count: 16))
        XCTAssertFalse(c.document.contains(" "))
        XCTAssertEqual(c.text(in: NSRange(location: 0, length: 8)), String(repeating: zwsp, count: 8))
        XCTAssertEqual(c.text(in: NSRange(location: 8, length: 8)), String(repeating: zwsp, count: 8))
        XCTAssertEqual(c.selectedRange, NSRange(location: 8, length: 0))
        XCTAssertTrue(c.hasText)
    }

    func testSymmetricDocumentWithMarkedText() {
        let c = InputComposer()
        _ = c.setMarkedText("ni", selectedRange: NSRange(location: 1, length: 0))
        XCTAssertEqual(c.document, InputComposer.leadingPlaceholder + "ni" + InputComposer.trailingPlaceholder)
        XCTAssertEqual(c.markedRange, NSRange(location: 8, length: 2))
        XCTAssertEqual(c.selectedRange, NSRange(location: 9, length: 0))
    }

    func testFiveDeleteBackwardAndFiveDirectEditsEachSendOneBackspace() {
        let c = InputComposer()
        for _ in 0 ..< 5 {
            XCTAssertEqual(c.deleteBackward(), [.backspace])
            XCTAssertEqual(c.document, placeholder)
        }
        for _ in 0 ..< 5 {
            XCTAssertEqual(c.replace(NSRange(location: 7, length: 1), with: ""), [.backspace])
            XCTAssertEqual(c.document, placeholder)
            XCTAssertEqual(c.selectedRange, NSRange(location: 8, length: 0))
        }
    }

    func testReplaceInsideTrailingPlaceholderSendsNoBackspace() {
        let c = InputComposer()
        XCTAssertEqual(c.replace(NSRange(location: 8, length: 1), with: ""), [])
        XCTAssertEqual(c.replace(NSRange(location: 12, length: 4), with: ""), [])
        XCTAssertEqual(c.document, placeholder)
        XCTAssertEqual(c.selectedRange, NSRange(location: 8, length: 0))
    }

    func testReplaceInsideMarkedTextEditsOnlyTheComposition() {
        let c = InputComposer()
        _ = c.setMarkedText("abc", selectedRange: NSRange(location: 3, length: 0))
        XCTAssertEqual(c.replace(NSRange(location: 9, length: 1), with: "X"), [])
        XCTAssertEqual(c.markedText, "aXc")
        XCTAssertEqual(c.document, InputComposer.leadingPlaceholder + "aXc" + InputComposer.trailingPlaceholder)
    }

    func testSetMarkedSelectionClampsInsideMarkedRangeAndSendsNothing() {
        let c = InputComposer()
        _ = c.setMarkedText("abc", selectedRange: NSRange(location: 3, length: 0))
        c.setMarkedSelection(NSRange(location: 1, length: 0))
        XCTAssertEqual(c.selectedRange, NSRange(location: 9, length: 0))
        c.setMarkedSelection(NSRange(location: 99, length: 5))
        XCTAssertEqual(c.selectedRange, NSRange(location: 11, length: 0))
        c.setMarkedSelection(NSRange(location: -4, length: 99))
        XCTAssertEqual(c.selectedRange, NSRange(location: 8, length: 3))
        XCTAssertEqual(c.markedText, "abc")
    }

    func testSetMarkedSelectionWithoutCompositionIsIgnored() {
        let c = InputComposer()
        c.setMarkedSelection(NSRange(location: 3, length: 0))
        XCTAssertEqual(c.selectedRange, NSRange(location: 8, length: 0))
    }
}
