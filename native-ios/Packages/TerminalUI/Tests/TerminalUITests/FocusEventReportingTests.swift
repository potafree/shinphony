import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

/// #968: DECSET 1004 focus events. hc / tmux resize the PTY to the active
/// client; the phone reclaims it with ESC [ I and yields with ESC [ O. Nothing
/// is ever sent while the app has not enabled the mode.
final class FocusEventReportingTests: XCTestCase {
    private final class Box { var sent: [UInt8] = []; var now = 100.0 }
    private let focusIn: [UInt8] = [0x1B, 0x5B, 0x49]
    private let focusOut: [UInt8] = [0x1B, 0x5B, 0x4F]

    private func make(mode1004: Bool) throws -> (TerminalController, Box) {
        let terminal = try Terminal(cols: 20, rows: 5, cellWidth: 16, cellHeight: 34, scrollbackLines: 100)
        let c = try TerminalController(terminal: terminal, cellPixelWidth: 16, cellPixelHeight: 34, scale: 2)
        let box = Box()
        c.onSend = { box.sent.append(contentsOf: $0) }
        c.clock = { box.now }
        if mode1004 { _ = c.feed(Data("\u{1B}[?1004h".utf8)) }
        return (c, box)
    }

    func testModeOffSendsNothing() throws {
        let (c, box) = try make(mode1004: false)
        XCTAssertFalse(c.reportFocusIn())
        XCTAssertFalse(c.reportFocusIn(force: true))
        XCTAssertFalse(c.reportFocusOut())
        XCTAssertEqual(box.sent, [])
    }

    func testModeOnSendsFocusIn() throws {
        let (c, box) = try make(mode1004: true)
        XCTAssertTrue(c.reportFocusIn())
        XCTAssertEqual(box.sent, focusIn)
    }

    func testCooldownThrottlesThenResends() throws {
        let (c, box) = try make(mode1004: true)
        c.reportFocusIn()
        box.sent.removeAll()
        box.now += 0.5
        XCTAssertFalse(c.reportFocusIn())
        XCTAssertEqual(box.sent, [])
        box.now += 0.5
        XCTAssertTrue(c.reportFocusIn())
        XCTAssertEqual(box.sent, focusIn)
    }

    func testForceBypassesCooldown() throws {
        let (c, box) = try make(mode1004: true)
        c.reportFocusIn()
        box.sent.removeAll()
        XCTAssertTrue(c.reportFocusIn(force: true))
        XCTAssertEqual(box.sent, focusIn)
    }

    func testFocusOutOnceThenFocusInImmediately() throws {
        let (c, box) = try make(mode1004: true)
        c.reportFocusIn()
        box.sent.removeAll()
        XCTAssertTrue(c.reportFocusOut())
        XCTAssertEqual(box.sent, focusOut)
        box.sent.removeAll()
        XCTAssertFalse(c.reportFocusOut())
        XCTAssertEqual(box.sent, [])
        XCTAssertTrue(c.reportFocusIn(), "false->true transition ignores the cooldown")
        XCTAssertEqual(box.sent, focusIn)
    }

    func testModeResetSendsNothing() throws {
        let (c, box) = try make(mode1004: true)
        c.reportFocusIn()
        box.sent.removeAll()
        _ = c.feed(Data("\u{1B}[?1004l".utf8))
        box.now += 5
        XCTAssertFalse(c.reportFocusIn())
        XCTAssertFalse(c.reportFocusOut())
        XCTAssertEqual(box.sent, [])
    }

    func testFocusEventDoesNotScrollToBottom() throws {
        let (c, _) = try make(mode1004: true)
        _ = c.feed(Data((1 ... 30).map { "l\($0)\r\n" }.joined().utf8))
        _ = c.applyScroll(offset: 17 * 2)
        XCTAssertFalse(c.terminal.viewportAtBottom)
        c.reportFocusIn()
        XCTAssertFalse(c.terminal.viewportAtBottom, "a focus report must not yank the user's scroll position")
    }
}
