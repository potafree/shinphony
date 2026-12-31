#if canImport(UIKit)
import HostRender
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// #906 §2.2: the terminal keeps its own keyboard language (`.terminalShell`) and never restricts the keyboard to
/// ASCII, so CJK input still reaches remote TUIs.
@MainActor
final class TerminalTextInputContextUIKitTests: XCTestCase {
    func testRespondersExposeDistinctPublicTextInputContextIdentifiersAndSafeTraits() throws {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 13 * 2)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 100)
        let view = try TerminalView(terminal: terminal, renderer: renderer, scale: 2)
        XCTAssertEqual(view.textInputContextIdentifier, "net.potafree.shinphony.input.terminal")
        XCTAssertEqual(view.keyboardType, .default)
        XCTAssertNotEqual(view.keyboardType, .asciiCapable)
        view.keyboardType = .asciiCapable
        XCTAssertEqual(view.keyboardType, .default)
        XCTAssertEqual(view.autocorrectionType, .no)
        XCTAssertEqual(view.smartQuotesType, .no)
        XCTAssertEqual(view.smartDashesType, .no)
    }

    /// #906 PR 3: the Clean Up Copy preview shows copied text, so it uses the code bucket.
    func testCleanUpCopyPreviewKeepsTheCodeBucket() {
        let panel = CleanUpCopyPanelViewController(source: "echo hello")
        panel.loadViewIfNeeded()
        XCTAssertEqual(panel.previewTextView.textInputContextIdentifier, "net.potafree.shinphony.input.code")
        XCTAssertEqual(panel.previewTextView.smartQuotesType, .no)
    }
}
#endif
