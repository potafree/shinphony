#if canImport(UIKit)
import CoreText
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// #968: scroll / tap / foreground / presence reclaim multi-client focus via
/// ESC [ I, background / off-screen yields with ESC [ O. Silent without 1004.
@MainActor
final class FocusEventUIKitTests: XCTestCase {
    private final class Sink { var bytes: [UInt8] = [] }
    private let focusIn: [UInt8] = [0x1B, 0x5B, 0x49]
    private let focusOut: [UInt8] = [0x1B, 0x5B, 0x4F]

    private func make(mode1004: Bool) throws -> (TerminalView, Sink, Clock) {
        let fonts = FontSet(font: CTFontCreateWithName("Menlo" as CFString, 26, nil))
        let terminal = try Terminal(cols: 40, rows: 10, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 100)
        let view = try TerminalView(terminal: terminal, renderer: try TerminalRenderer(fonts: fonts), scale: 2)
        view.frame = CGRect(x: 0, y: 0, width: 16 + 40 * view.controller.cellSize.width,
                            height: 10 * view.controller.cellSize.height)
        view.layoutIfNeeded()
        let clock = Clock()
        view.controller.clock = { clock.now }
        let sink = Sink()
        view.onSend = { sink.bytes.append(contentsOf: $0) }
        if mode1004 { view.feed(Data("\u{1B}[?1004h".utf8)) }
        view.onScreenOverride = true
        return (view, sink, clock)
    }
    private final class Clock { var now = 100.0 }

    func testEventsWithModeOn() throws {
        let (view, sink, clock) = try make(mode1004: true)
        view.scrollViewWillBeginDragging(UIScrollView())
        XCTAssertEqual(sink.bytes, focusIn)

        sink.bytes.removeAll(); clock.now += 2
        view.handleSingleTap(at: CGPoint(x: 20, y: 20))
        XCTAssertTrue(sink.bytes.starts(with: focusIn))

        sink.bytes.removeAll()
        view.appDidEnterBackground()
        XCTAssertEqual(sink.bytes, focusOut)

        sink.bytes.removeAll()
        view.appWillEnterForeground()
        XCTAssertEqual(sink.bytes, focusIn)

        sink.bytes.removeAll()
        view.onScreenOverride = false
        view.screenPresenceDidChange()
        XCTAssertEqual(sink.bytes, focusOut)

        sink.bytes.removeAll()
        view.onScreenOverride = true
        view.screenPresenceDidChange()
        XCTAssertEqual(sink.bytes, focusIn)
    }

    func testNoBytesWithModeOff() throws {
        let (view, sink, clock) = try make(mode1004: false)
        view.scrollViewWillBeginDragging(UIScrollView())
        clock.now += 2
        view.handleSingleTap(at: CGPoint(x: 20, y: 20))
        view.appDidEnterBackground()
        view.appWillEnterForeground()
        view.onScreenOverride = false
        view.screenPresenceDidChange()
        view.onScreenOverride = true
        view.screenPresenceDidChange()
        XCTAssertEqual(sink.bytes, [])
    }
}
#endif
