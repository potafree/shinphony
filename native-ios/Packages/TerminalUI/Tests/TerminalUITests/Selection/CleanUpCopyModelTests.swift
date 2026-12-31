import XCTest
@testable import TerminalUI

final class CleanUpCopyModelTests: XCTestCase {
    func testOfflineCleanupEditableReversibleCopiesOnlyOnExplicitAction() throws {
        let model = CleanUpCopyModel(source: "> hello\n> world\n>\n> https://example.com/ii-infr\nas-mono/pull/444")
        var clipboard: String?
        XCTAssertNil(clipboard)
        model.removeQuotePrefix = true
        model.repairLinks = true
        model.applyCleanup()
        XCTAssertEqual(model.draft, "hello world\n\nhttps://example.com/ii-infras-mono/pull/444")
        model.draft = "my own edit"
        XCTAssertTrue(model.copyDraft { clipboard = $0; return true })
        XCTAssertEqual(clipboard, "my own edit")
    }

    func testRestoreAndUndoPreserveExactOriginalWhitespace() {
        let source = "hello   \nworld\n"
        let model = CleanUpCopyModel(source: source)
        XCTAssertEqual(model.draft, "hello world\n")
        model.restoreOriginal()
        XCTAssertEqual(model.draft, source)
        model.undoChange()
        XCTAssertEqual(model.draft, "hello world\n")
        XCTAssertNil(model.undoText)
    }

    func testCancelDoesNotTouchClipboard() {
        let model = CleanUpCopyModel(source: "Hello\nworld")
        var written: String?
        XCTAssertNil(written)
        model.cancel()
        XCTAssertNil(written)
        XCTAssertEqual(model.draft, "Hello world")
    }

    func testClipboardErrorsRetainDraftAndAllowRetry() {
        var failing = true
        var clipboard: String?
        let model = CleanUpCopyModel(source: "Hello\nworld")
        XCTAssertFalse(model.copyDraft { text in clipboard = text; return !failing })
        XCTAssertEqual(model.draft, "Hello world")
        XCTAssertNotNil(model.errorMessage)
        failing = false
        XCTAssertTrue(model.copyDraft { text in clipboard = text; return true })
        XCTAssertEqual(clipboard, "Hello world")
        XCTAssertNil(model.errorMessage)
    }

    func testPreviewHasNoAIEntryOrAPIKeyField() {
        let model = CleanUpCopyModel(source: "Hello\nworld")
        XCTAssertFalse(model.offersAIAction)
        model.draft = ""
        XCTAssertFalse(model.canCopy)
        XCTAssertFalse(model.copyDraft { _ in true })
        model.draft = "Restored"
        var clipboard: String?
        XCTAssertTrue(model.copyDraft { clipboard = $0; return true })
        XCTAssertEqual(clipboard, "Restored")
    }

    func testLocalCleanupFitsSmallPhoneWithKeyboard() {
        let model = CleanUpCopyModel(source: "Hello\nworld")
        model.removeQuotePrefix = true
        model.applyCleanup()
        var clipboard: String?
        XCTAssertTrue(model.copyDraft { clipboard = $0; return true })
        XCTAssertEqual(clipboard, "Hello world")
        XCTAssertEqual(CleanUpCopyPanelLayout.smallPhonePreviewHeight(containerHeight: 568, keyboardHeight: 260), 308, accuracy: 0.001)
    }

    func testCopyPreviewPanelScenarioKeepsDetachedDraftSnapshot() throws {
        let original = "> First paragraph\n> continued.\n>\n> Link: https://example.com/ii-infr\nas-mono/pull/444"
        let model = CleanUpCopyModel(source: original)
        XCTAssertEqual(model.draft, original)
        model.removeQuotePrefix = true
        model.repairLinks = true
        model.applyCleanup()
        let cleaned = "First paragraph continued.\n\nLink: https://example.com/ii-infras-mono/pull/444"
        XCTAssertEqual(model.draft, cleaned)
        model.draft = cleaned + "\nReviewed."
        var clipboard: String?
        XCTAssertTrue(model.copyDraft { clipboard = $0; return true })
        XCTAssertEqual(clipboard, cleaned + "\nReviewed.")
    }

    func testCleanupTooLargeSetsErrorAndRetainsDraft() {
        let model = CleanUpCopyModel(source: "ok")
        model.draft = String(repeating: "x", count: CanvasCopy.previewLimit + 1)
        model.applyCleanup()
        XCTAssertEqual(model.errorMessage, "Select less text to apply cleanup (up to 64K characters).")
        XCTAssertEqual(model.draft.count, CanvasCopy.previewLimit + 1)
    }
}
