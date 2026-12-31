#if canImport(UIKit)
import CoreText
import HostRender
import TerminalCore
import TerminalRenderer
import TerminalUI
import UIKit
import XCTest
@testable import TerminalScreen

/// NR-49a item 4, key bar path: the key bar's paste key goes through
/// `TerminalView`'s paste gate, like ⌘V and the edit menu.
@MainActor
final class KeyBarPasteUIKitTests: XCTestCase {
    final class Recorder {
        var asks: [String] = []
        var decide: ((Bool) -> Void)?
        var sent: [Data] = []
    }

    private let threeLines = "echo one\necho two\necho three"

    private func record(_ view: TerminalView, pasteboard: String) -> Recorder {
        let recorder = Recorder()
        var services = view.services
        services.readPasteboard = { pasteboard }
        services.pasteboardHasStrings = { true }
        services.confirmPaste = { text, _, decide in
            recorder.asks.append(text)
            recorder.decide = decide
        }
        view.services = services
        return recorder
    }

    private func terminalView() throws -> TerminalView {
        let fonts = FontSet(font: CTFontCreateWithName("Menlo" as CFString, 26, nil))
        let terminal = try Terminal(cols: 40, rows: 10, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 100)
        let view = try TerminalView(terminal: terminal, renderer: try TerminalRenderer(fonts: fonts), scale: 2)
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        view.layoutIfNeeded()
        return view
    }

    func testTheKeyBarPasteKeyAsksOnceAndSendsOnceAfterConfirm() throws {
        for confirm in [true, false] {
            let view = try terminalView()
            let recorder = record(view, pasteboard: threeLines)
            view.onSend = { recorder.sent.append($0) }
            let keys = KeyBarInput(controller: view.controller)
            keys.onPaste = { view.pasteFromPasteboard() }
            keys.press(.action(.paste))
            XCTAssertEqual(recorder.asks, [threeLines])
            XCTAssertTrue(recorder.sent.isEmpty)
            recorder.decide?(confirm)
            XCTAssertEqual(recorder.sent.count, confirm ? 1 : 0, "confirm \(confirm)")
            if confirm {
                XCTAssertEqual(String(decoding: recorder.sent[0], as: UTF8.self), "echo one\recho two\recho three")
            }
            recorder.decide?(true)
            XCTAssertEqual(recorder.sent.count, confirm ? 1 : 0, "a second decision sends nothing")
        }
    }

    func testThePageRoutesItsPasteKeyThroughTheGateAndNotWhileReadOnly() throws {
        let page = PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        let recorder = record(page.terminalView, pasteboard: threeLines)
        page.bridge.keys.press(.action(.paste))
        XCTAssertEqual(recorder.asks, [threeLines])
        recorder.decide?(false)

        page.apply(session: PageFixtures.session(.disconnected))
        page.bridge.keys.press(.action(.paste))
        XCTAssertEqual(recorder.asks.count, 1, "a read-only page does not ask")
    }
}
#endif
