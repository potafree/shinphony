#if canImport(UIKit)
import CoreText
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// #958 PR C (F6): only `.high` file links open on a single tap; `.low` ones fall through to the touch policy and
/// open from the long-press menu. File links reach the app through `onStructuredLinkAction` (path, line range,
/// directory hint, confidence); without it, absolute paths keep the legacy `onLinkAction` and relative paths are
/// not routed (the app cannot resolve them yet). The underline refresh runs the URL-only scan.
@MainActor
final class TerminalLinkTapGateUIKitTests: XCTestCase {
    private var opened: [URL] = []
    private var legacy: [TerminalLinkActionResult] = []
    private var structured: [TerminalFileLinkRequest] = []

    private func makeView(cols: Int = 60, rows: Int = 8, structuredHandler: Bool = true) throws -> TerminalView {
        let fonts = FontSet(font: CTFontCreateWithName("Menlo" as CFString, 26, nil))
        let terminal = try Terminal(cols: cols, rows: rows, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 100)
        let view = try TerminalView(terminal: terminal, renderer: try TerminalRenderer(fonts: fonts), scale: 2)
        view.frame = CGRect(origin: .zero, size: CGSize(
            width: 16 + CGFloat(cols) * view.controller.cellSize.width,
            height: CGFloat(rows) * view.controller.cellSize.height))
        view.layoutIfNeeded()
        var services = TerminalViewServices.system
        services.openURL = { [weak self] in self?.opened.append($0) }
        services.writePasteboard = { _ in }
        services.present = { _, _ in }
        view.services = services
        view.onSend = { _ in }
        view.onLinkAction = { [weak self] in self?.legacy.append($0) }
        if structuredHandler {
            view.onStructuredLinkAction = { [weak self] in self?.structured.append($0) }
        }
        return view
    }

    private func point(_ view: TerminalView, col: Int, row: Int) -> CGPoint {
        let cell = view.controller.cellSize
        let rect = view.viewRect(CGRect(x: CGFloat(col) * cell.width, y: CGFloat(row) * cell.height,
                                        width: cell.width, height: cell.height))
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    func testHighRelativeTapSendsAStructuredOpenWithTheLineRange() throws {
        let view = try makeView()
        view.feed(Data("open docs/foo.md:12 now".utf8))
        view.handleSingleTap(at: point(view, col: 8, row: 0))
        XCTAssertEqual(structured, [.open(TerminalFileLinkTarget(
            path: "docs/foo.md", lineRange: TerminalLineRange(start: 12, end: nil, column: nil),
            isDirectoryHint: false, confidence: .high))])
        XCTAssertEqual(legacy, [], "a structured handler takes file links instead of onLinkAction")
    }

    func testLowConfidenceSingleTapFallsThroughToTheTouchPolicy() throws {
        let view = try makeView()
        view.feed(Data("cd native-ios/Packages/TerminalUI".utf8))
        view.handleSingleTap(at: point(view, col: 10, row: 0))
        XCTAssertEqual(structured, [])
        XCTAssertEqual(legacy, [])
        XCTAssertFalse(view.controller.hasSelection)
    }

    func testLongPressOnALowLinkOpensItFromTheMenu() throws {
        let view = try makeView()
        view.feed(Data("ls docs/iterations/ now".utf8))
        view.handleLongPress(at: point(view, col: 6, row: 0))
        XCTAssertEqual(try view.terminal.selectedText(), "docs/iterations/")
        view.performLinkAction(.open)
        let target = TerminalFileLinkTarget(path: "docs/iterations", lineRange: nil, isDirectoryHint: true,
                                            confidence: .low)
        XCTAssertEqual(structured, [.open(target)])
        view.handleLongPress(at: point(view, col: 6, row: 0))
        view.performLinkAction(.showInFiles)
        XCTAssertEqual(structured, [.open(target), .showInFiles(target)])
        XCTAssertEqual(legacy, [])
    }

    func testWithoutAStructuredHandlerOnlyAbsolutePathsReachTheLegacyCallback() throws {
        let view = try makeView(structuredHandler: false)
        view.feed(Data("open docs/foo.md now\r\nopen /srv/app/a.log now".utf8))
        view.handleSingleTap(at: point(view, col: 8, row: 0))
        XCTAssertEqual(legacy, [], "a relative path is not handed to an app that cannot resolve it")
        view.handleSingleTap(at: point(view, col: 8, row: 1))
        XCTAssertEqual(legacy, [.showInFiles("/srv/app/a.log")])
        XCTAssertEqual(opened, [])
    }

    func testURLTapsStillOpenExternallyAndUnderlinesUseTheURLOnlyScan() throws {
        let view = try makeView()
        view.feed(Data("see https://example.com/a and docs/foo.md and /srv/app/a.log".utf8))
        TerminalLinkDetector.resetFileGrammarScans()
        view.refreshLinkUnderlines()
        XCTAssertEqual(TerminalLinkDetector.fileGrammarScans, 0)
        XCTAssertEqual(view.linkUnderlines.underlineRects.count, 1)
        view.handleSingleTap(at: point(view, col: 8, row: 0))
        XCTAssertEqual(opened, [URL(string: "https://example.com/a")!])
        XCTAssertEqual(structured, [])
    }
}
#endif
