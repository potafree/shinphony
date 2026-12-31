import CoreGraphics
import TerminalCore
import XCTest
@testable import TerminalUI

final class TouchPolicyTests: XCTestCase {
    /// M65: a touch-down changes nothing that could move the layout (no
    /// keyboard, no selection change); only a confirmed tap raises the
    /// keyboard. A mouse or trackpad may focus on press.
    func testTouchDownNeverChangesLayoutOnlyAConfirmedTapRaisesTheKeyboard() {
        for hasSelection in [false, true] {
            XCTAssertEqual(TouchPolicy.onTouchDown(.touch, hasSelection: hasSelection), [])
        }
        XCTAssertEqual(TouchPolicy.onLongPressBegan(.touch), [.selectWord])
        XCTAssertEqual(TouchPolicy.onTap(.touch, hasSelection: false), [.requestKeyboard])
        XCTAssertEqual(TouchPolicy.onTap(.touch, hasSelection: true), [.clearSelection])
        XCTAssertEqual(TouchPolicy.onTap(.pointer, hasSelection: true), [.clearSelection])
        XCTAssertEqual(TouchPolicy.onTouchDown(.pointer, hasSelection: false), [.requestKeyboard])
    }
}

final class GridSizerTests: XCTestCase {
    func testGridFitsWholeCellsInDevicePixels() {
        // 390 x 600 pt at 3x with 24 x 51 px cells.
        let g = GridSizer.grid(for: CGSize(width: 390, height: 600), scale: 3, cellWidth: 24, cellHeight: 51)
        XCTAssertEqual(g.cols, 48)
        XCTAssertEqual(g.rows, 35)
    }

    func testTinyAndEmptySizesStillGiveOneCell() {
        XCTAssertEqual(GridSizer.grid(for: .zero, scale: 3, cellWidth: 24, cellHeight: 51).cols, 1)
        XCTAssertEqual(GridSizer.grid(for: CGSize(width: 5, height: 5), scale: 2, cellWidth: 24, cellHeight: 51).rows, 1)
        XCTAssertEqual(GridSizer.grid(for: CGSize(width: 100, height: 100), scale: 0, cellWidth: 0, cellHeight: 0).rows, 1)
    }

    func testCellSizeInPointsDividesByScale() {
        let s = GridSizer.cellSizeInPoints(cellWidth: 24, cellHeight: 51, scale: 3)
        XCTAssertEqual(s.width, 8)
        XCTAssertEqual(s.height, 17)
    }

    /// Item 4 (SP-16): the grid must not touch the screen edges. The
    /// horizontal inset follows the safe area and never drops below a
    /// minimum so text and selection handles clear the edge in
    /// portrait (safe area 0) as well as in landscape (notch inset).
    func testInsetsFollowTheSafeAreaWithAMinimum() {
        let portrait = TerminalContentInsets.followingSafeArea(safeLeft: 0, safeRight: 0)
        XCTAssertEqual(portrait.left, TerminalContentInsets.minimumHorizontal)
        XCTAssertEqual(portrait.right, TerminalContentInsets.minimumHorizontal)
        let landscape = TerminalContentInsets.followingSafeArea(safeLeft: 47, safeRight: 0)
        XCTAssertEqual(landscape.left, 47)
        XCTAssertEqual(landscape.right, TerminalContentInsets.minimumHorizontal)
        XCTAssertEqual(TerminalContentInsets.zero.horizontalTotal, 0)
    }

    func testGridSubtractsHorizontalInsets() {
        let insets = TerminalContentInsets.followingSafeArea(safeLeft: 0, safeRight: 0)
        // 390 pt wide, 8 pt cells: without insets 48 cols; with 8+8 the
        // grid gives up exactly those 16 pt (2 cells).
        let g = GridSizer.grid(for: CGSize(width: 390, height: 600), scale: 3, cellWidth: 24, cellHeight: 51, insets: insets)
        XCTAssertEqual(g.cols, 46)
        XCTAssertEqual(g.rows, 35)
    }
}

final class KeyBarLayoutTests: XCTestCase {
    /// Item 3 (SP-16): every key keeps a >=44 pt target; the bar content
    /// is wider than a 390 pt portrait screen (so it must scroll, with
    /// the last key reachable) and fits an 844 pt landscape screen.
    func testStandardBarTargetsAndContentWidthAtPhoneWidths() {
        for key in KeyBarKey.standard {
            XCTAssertGreaterThanOrEqual(KeyBarLayout.buttonWidth(for: key), 44, "\(key.title)")
        }
        let content = KeyBarLayout.contentWidth(for: KeyBarKey.standard)
        XCTAssertGreaterThan(content, 390, "portrait must scroll instead of truncating a key")
        XCTAssertLessThanOrEqual(content, 844, "landscape shows the whole bar")
        XCTAssertTrue(KeyBarLayout.needsHorizontalScroll(for: KeyBarKey.standard, availableWidth: 390))
        XCTAssertFalse(KeyBarLayout.needsHorizontalScroll(for: KeyBarKey.standard, availableWidth: 844))
    }
}

final class KeyInputTests: XCTestCase {
    private func makeInput(_ setup: String = "") throws -> (KeyInput, Terminal) {
        let terminal = try Terminal(cols: 80, rows: 24)
        terminal.writeString(setup)
        let input = try KeyInput()
        try input.sync(from: terminal)
        return (input, terminal)
    }

    private func bytes(_ s: String) -> [UInt8] { Array(s.utf8) }

    func testTextEnterAndBackspace() throws {
        let (input, _) = try makeInput()
        XCTAssertEqual(try input.bytes(for: .text("ls")), bytes("ls"))
        XCTAssertEqual(try input.bytes(for: .enter), [0x0D])
        XCTAssertEqual(try input.bytes(for: .backspace), [0x7F])
        XCTAssertEqual(try input.bytes(for: .text("你好")), bytes("你好"))
    }

    func testKeyBarArrowsFollowCursorKeyMode() throws {
        let (normal, _) = try makeInput()
        XCTAssertEqual(try normal.bytes(forKeyBar: .up), bytes("\u{1B}[A"))
        let (app, _) = try makeInput("\u{1B}[?1h")
        XCTAssertEqual(try app.bytes(forKeyBar: .up), bytes("\u{1B}OA"))
        XCTAssertEqual(try app.bytes(forKeyBar: .left), bytes("\u{1B}OD"))
    }

    func testKeyBarEscTabEnterAndSymbols() throws {
        let (input, _) = try makeInput()
        XCTAssertEqual(try input.bytes(forKeyBar: .escape), [0x1B])
        XCTAssertEqual(try input.bytes(forKeyBar: .tab), [0x09])
        XCTAssertEqual(try input.bytes(forKeyBar: .enter), [0x0D])
        XCTAssertEqual(try input.bytes(forKeyBar: .text("|")), bytes("|"))
        XCTAssertEqual(try input.bytes(forKeyBar: .text("~")), bytes("~"))
    }

    func testStickyCtrlAppliesToTheNextTypedLetterOnce() throws {
        let (input, _) = try makeInput()
        XCTAssertEqual(try input.bytes(forKeyBar: .ctrl), [])
        XCTAssertEqual(input.latched, .control)
        XCTAssertEqual(try input.bytes(for: .text("c")), [0x03])
        XCTAssertEqual(input.latched, [])
        XCTAssertEqual(try input.bytes(for: .text("c")), bytes("c"))
        // Tapping ctrl twice releases the latch.
        _ = try input.bytes(forKeyBar: .ctrl)
        _ = try input.bytes(forKeyBar: .ctrl)
        XCTAssertEqual(input.latched, [])
    }

    func testStickyAltPrefixesEscape() throws {
        let (input, _) = try makeInput()
        _ = try input.bytes(forKeyBar: .alt)
        XCTAssertEqual(try input.bytes(for: .text("b")), bytes("\u{1B}b"))
    }

    func testStickyCtrlAppliesToKeyBarArrows() throws {
        let (input, _) = try makeInput()
        _ = try input.bytes(forKeyBar: .ctrl)
        XCTAssertEqual(try input.bytes(forKeyBar: .right), bytes("\u{1B}[1;5C"))
        XCTAssertEqual(input.latched, [])
    }

    func testHardwareKeysRouteSpecialKeysToTheEncoderAndLettersToTextInput() throws {
        let (input, _) = try makeInput()
        // HID usages: 0x29 escape, 0x52 up, 0x06 'c', 0x3A F1.
        XCTAssertEqual(try input.bytes(forHardwareKey: HardwareKey(hidUsage: 0x29, modifierFlags: 0, characters: "\u{1B}")),
                       [0x1B])
        XCTAssertEqual(try input.bytes(forHardwareKey: HardwareKey(hidUsage: 0x52, modifierFlags: 0, characters: "")),
                       bytes("\u{1B}[A"))
        XCTAssertEqual(try input.bytes(forHardwareKey: HardwareKey(hidUsage: 0x3A, modifierFlags: 0, characters: "")),
                       bytes("\u{1B}OP"))
        // Plain letters go through insertText so IMEs keep working.
        XCTAssertNil(try input.bytes(forHardwareKey: HardwareKey(hidUsage: 0x06, modifierFlags: 0, characters: "c")))
        // Control-C is encoded here.
        XCTAssertEqual(try input.bytes(forHardwareKey: HardwareKey(
            hidUsage: 0x06, modifierFlags: HardwareKey.controlFlag, characters: "c")), [0x03])
        // Command shortcuts belong to the system.
        XCTAssertNil(try input.bytes(forHardwareKey: HardwareKey(
            hidUsage: 0x19, modifierFlags: HardwareKey.commandFlag, characters: "v")))
    }

    func testHardwareReturnStillSendsCR() throws {
        let (input, _) = try makeInput()
        XCTAssertEqual(try input.bytes(forHardwareKey: HardwareKey(hidUsage: 0x28, modifierFlags: 0, characters: "\r")),
                       [0x0D])
    }

    func testHidUsageTableCoversLettersDigitsAndNavigation() {
        XCTAssertEqual(HardwareKey.keyCode(hidUsage: 0x04), .a)
        XCTAssertEqual(HardwareKey.keyCode(hidUsage: 0x1D), .z)
        XCTAssertEqual(HardwareKey.keyCode(hidUsage: 0x1E), .digit1)
        XCTAssertEqual(HardwareKey.keyCode(hidUsage: 0x27), .digit0)
        XCTAssertEqual(HardwareKey.keyCode(hidUsage: 0x28), .enter)
        XCTAssertEqual(HardwareKey.keyCode(hidUsage: 0x2A), .backspace)
        XCTAssertEqual(HardwareKey.keyCode(hidUsage: 0x4C), .delete)
        XCTAssertEqual(HardwareKey.keyCode(hidUsage: 0x4F), .arrowRight)
        XCTAssertEqual(HardwareKey.keyCode(hidUsage: 0x45), .f12)
        XCTAssertNil(HardwareKey.keyCode(hidUsage: 0xFFFF))
    }

    func testPasteIsBracketedWhenTheAppAsksForIt() throws {
        let (plain, t1) = try makeInput()
        XCTAssertEqual(try plain.pasteBytes("a\nb", terminal: t1), bytes("a\rb"))
        let (bracketed, t2) = try makeInput("\u{1B}[?2004h")
        XCTAssertEqual(try bracketed.pasteBytes("x", terminal: t2), bytes("\u{1B}[200~x\u{1B}[201~"))
    }
}
