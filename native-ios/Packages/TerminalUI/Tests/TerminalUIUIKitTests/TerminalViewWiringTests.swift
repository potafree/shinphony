#if canImport(UIKit)
import CoreText
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// NR-49a: the NR-17 / NR-18 pieces wired into the real `TerminalView`.
/// Every system boundary (pasteboard, URL opener, presentation, paste
/// confirmation, marked-text drawing) goes through `TerminalViewServices`,
/// so the tests record instead of touching the host.
@MainActor
final class TerminalViewWiringTests: XCTestCase {
    final class Recorder {
        var pasteboard: String?
        var written: [String] = []
        var opened: [URL] = []
        var presented: [UIViewController] = []
        var confirmations: [String] = []
        var pendingDecision: ((Bool) -> Void)?
        var sent: [Data] = []
        var marked: [(text: String?, col: Int, row: Int)] = []
        var sentText: String { sent.map { String(decoding: $0, as: UTF8.self) }.joined() }
    }

    private var recorder = Recorder()

    private func makeView(cols: Int = 40, rows: Int = 10) throws -> TerminalView {
        let fonts = FontSet(font: CTFontCreateWithName("Menlo" as CFString, 26, nil))
        let terminal = try Terminal(cols: cols, rows: rows, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 100)
        let view = try TerminalView(terminal: terminal, renderer: try TerminalRenderer(fonts: fonts), scale: 2)
        let size = CGSize(width: 16 + CGFloat(cols) * view.controller.cellSize.width,
                          height: CGFloat(rows) * view.controller.cellSize.height)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        let recorder = recorder
        var services = TerminalViewServices.system
        services.readPasteboard = { recorder.pasteboard }
        services.pasteboardHasStrings = { recorder.pasteboard != nil }
        services.writePasteboard = { recorder.written.append($0) }
        services.openURL = { recorder.opened.append($0) }
        services.present = { controller, _ in recorder.presented.append(controller) }
        services.confirmPaste = { text, _, decide in
            recorder.confirmations.append(text)
            recorder.pendingDecision = decide
        }
        services.drawMarkedText = { text, col, row in recorder.marked.append((text, col, row)) }
        view.services = services
        view.onSend = { recorder.sent.append($0) }
        return view
    }

    /// The centre of a cell of the visible grid, in the view's coordinates.
    private func point(_ view: TerminalView, col: Int, row: Int) -> CGPoint {
        let cell = view.controller.cellSize
        let rect = view.viewRect(CGRect(x: CGFloat(col) * cell.width, y: CGFloat(row) * cell.height,
                                        width: cell.width, height: cell.height))
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    private func select(_ view: TerminalView, _ range: SelectionRange) throws {
        view.controller.selection.range = range
        try view.terminal.setSelection(range)
    }

    private func menuTitles(_ menu: UIMenu?) -> [String] {
        (menu?.children ?? []).flatMap { element -> [String] in
            if let sub = element as? UIMenu { return sub.options.contains(.displayInline) ? menuTitles(sub) : [sub.title] }
            return [element.title]
        }
    }

    private func editMenu(_ view: TerminalView) -> UIMenu? {
        guard let interaction = view.editMenu else { return nil }
        return view.editMenuInteraction(interaction, menuFor: UIEditMenuConfiguration(identifier: nil, sourcePoint: .zero),
                                        suggestedActions: [])
    }

    // MARK: 1. Edit menu on a selection

    func testHoldDragReleaseHasOneMenuAndNoWheel() throws {
        let view = try makeView()
        view.feed(Data("\u{1b}[?1000halpha beta".utf8))
        view.selectionPressChanged(.began, at: point(view, col: 1, row: 0))
        XCTAssertNil(view.lastEditMenuSourcePoint)
        view.selectionPressChanged(.changed, at: point(view, col: 9, row: 0))
        XCTAssertEqual(view.controller.copySelection(), "alpha beta")
        XCTAssertNil(view.lastEditMenuSourcePoint)
        view.selectionPressChanged(.ended, at: point(view, col: 9, row: 0))
        XCTAssertNotNil(view.lastEditMenuSourcePoint)
        let menuPoint = view.lastEditMenuSourcePoint
        view.selectionPressChanged(.ended, at: .zero)
        XCTAssertEqual(view.lastEditMenuSourcePoint, menuPoint)
        XCTAssertTrue(recorder.sent.isEmpty)
    }

    func testCancelledHandleStopsLoupeAndClock() throws {
        let view = try makeView()
        view.feed(Data(("alpha beta\r\n" + String(repeating: "history\r\n", count: 30)).utf8))
        view.handleLongPress(at: point(view, col: 1, row: 1))
        let original = view.controller.selection.range
        view.handleSelectionDragChanged(.began, handle: .start, at: point(view, col: 1, row: 1))
        view.handleSelectionDragChanged(.changed, handle: .start, at: CGPoint(x: 30, y: 1))
        XCTAssertTrue(view.frameClock.isScrolling)
        let stepScroll = try XCTUnwrap(view.frameClock.stepScroll)
        var scrollTicks = 0
        view.frameClock.stepScroll = { tick in
            scrollTicks += 1
            return stepScroll(tick)
        }
        view.frameClock.tick(FrameTick(timestamp: 1, targetTimestamp: 1.01))
        XCTAssertEqual(scrollTicks, 1)
        view.handleSelectionDragChanged(.cancelled, handle: .start, at: CGPoint(x: 30, y: 1))
        XCTAssertEqual(view.controller.selection.range, original)
        XCTAssertFalse(view.frameClock.isScrolling)
        let cancelledOffset = view.scrollView.contentOffset
        for i in 2 ... 11 {
            view.frameClock.tick(FrameTick(timestamp: Double(i), targetTimestamp: Double(i) + 0.01))
        }
        XCTAssertEqual(scrollTicks, 1, "zero selection-scroll ticks after cancellation")
        XCTAssertEqual(view.scrollView.contentOffset, cancelledOffset)
        XCTAssertNil(view.loupeSession)
        XCTAssertNil(view.lastEditMenuSourcePoint)
    }

    func testFloatingCursorMutuallyCancelsSelectionLoupe() throws {
        let view = try makeView()
        view.feed(Data("alpha beta".utf8))
        view.selectionPressChanged(.began, at: point(view, col: 1, row: 0))
        view.beginFloatingCursor(at: .zero)
        XCTAssertNil(view.loupeSession)
        view.selectionPressChanged(.ended, at: point(view, col: 1, row: 0))
        XCTAssertNil(view.lastEditMenuSourcePoint)
    }

    func testWordAndLineMappingUsesCellsAndSoftWrap() throws {
        let view = try makeView(cols: 8, rows: 5)
        view.feed(Data("界 alphaXYZ".utf8))
        view.handleDoubleTap(at: point(view, col: 1, row: 0))
        XCTAssertEqual(view.controller.copySelection(), "界")
        view.handleDoubleTap(at: point(view, col: 5, row: 0))
        XCTAssertEqual(view.controller.copySelection(), "alphaXYZ")
    }

    func testEditMenuListsTheSelectionItems() throws {
        let view = try makeView()
        view.feed(Data("alpha beta\r\ngamma delta\r\n".utf8))
        try select(view, SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 4, row: 1)))
        recorder.pasteboard = "clip"
        XCTAssertEqual(menuTitles(editMenu(view)),
                       ["Copy", "Copy as One Line", "Select All", "Paste", "Clean Up & Copy"])
        try select(view, SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 4, row: 0)))
        recorder.pasteboard = nil
        XCTAssertEqual(menuTitles(editMenu(view)), ["Copy", "Select All", "Clean Up & Copy"])
    }

    // MARK: F1 (#751): paste without a selection, and the production send path

    func testALongPressOnBlankSpaceOpensPasteAndSelectAllAtTheFinger() throws {
        let view = try makeView()
        view.feed(Data("alpha beta\r\n".utf8))
        recorder.pasteboard = "clip"
        let blank = point(view, col: 20, row: 6)
        view.handleLongPress(at: blank)
        XCTAssertFalse(view.controller.hasSelection, "blank space selects nothing")
        XCTAssertEqual(view.lastEditMenuSourcePoint, blank, "the menu opens where the finger is")
        XCTAssertEqual(menuTitles(editMenu(view)), ["Paste", "Select All"])
        recorder.pasteboard = nil
        XCTAssertEqual(menuTitles(editMenu(view)), ["Select All"])

        // A word still selects and gets the selection menu.
        recorder.pasteboard = "clip"
        view.handleLongPress(at: point(view, col: 1, row: 0))
        XCTAssertTrue(view.controller.hasSelection)
        XCTAssertEqual(menuTitles(editMenu(view)), ["Copy", "Select All", "Paste", "Clean Up & Copy"])
    }

    func testAReadOnlyViewNeitherOffersNorAsksForPaste() throws {
        let view = try makeView()
        recorder.pasteboard = threeLines
        view.hardwareKeyboard.isReadOnly = true
        XCTAssertEqual(menuTitles(editMenu(view)), ["Select All"])
        XCTAssertFalse(view.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil))
        view.paste(nil)
        view.performSelectionMenuItem(.paste)
        XCTAssertEqual(recorder.confirmations, [])
        XCTAssertEqual(recorder.sent, [])
    }

    /// The app never sets `TerminalView.onSend`: the session bridge takes the controller's bytes. Paste must leave
    /// through the controller like typing does.
    func testPasteLeavesThroughTheControllerWhenTheViewHasNoSendHandler() throws {
        let fonts = FontSet(font: CTFontCreateWithName("Menlo" as CFString, 26, nil))
        let terminal = try Terminal(cols: 40, rows: 10, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 100)
        let view = try TerminalView(terminal: terminal, renderer: try TerminalRenderer(fonts: fonts), scale: 2)
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        view.layoutIfNeeded()
        var services = TerminalViewServices.system
        services.readPasteboard = { "ls -la" }
        services.pasteboardHasStrings = { true }
        view.services = services
        var sent: [Data] = []
        view.controller.onSend = { sent.append($0) }
        XCTAssertNil(view.onSend)
        view.performSelectionMenuItem(.paste)
        view.paste(nil)
        view.requestPaste("pwd")
        XCTAssertEqual(sent.map { String(decoding: $0, as: UTF8.self) }, ["ls -la", "ls -la", "pwd"])
    }

    // MARK: 2. Copy as one line

    func testCopyAsOneLineJoinsTheSelectedRows() throws {
        let view = try makeView()
        view.feed(Data("  git commit -m\r\n  \"wired up\"   \r\n".utf8))
        try select(view, SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 39, row: 1)))
        view.performSelectionMenuItem(.copyAsOneLine)
        XCTAssertEqual(recorder.written, ["git commit -m \"wired up\""])
        XCTAssertFalse(view.controller.hasSelection)
    }

    // #757: an agent answer hard-wrapped at phone width copies as paragraphs.
    private let agentRows = "⏺ Summary:\r\n\r\n  ▎ Everything is merged except the\r\n  ▎ cloud bench, all in #1235.\r\n"
        + "  - Rerun the native host tests on the\r\n    PR head.\r\n"

    func testCopyWritesReflowedTextToPasteboard() throws {
        let view = try makeView()
        view.feed(Data(agentRows.utf8))
        try select(view, SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 39, row: 5)))
        view.copy(nil)
        XCTAssertEqual(recorder.written, ["Summary:\n\nEverything is merged except the cloud bench, all in #1235.\n"
                                          + "- Rerun the native host tests on the PR head."])
        XCTAssertFalse(view.controller.hasSelection)
    }

    func testCopyAsOneLineUsesReflow() throws {
        let view = try makeView()
        view.feed(Data(agentRows.utf8))
        try select(view, SelectionRange(start: CellPos(col: 0, row: 2), end: CellPos(col: 39, row: 3)))
        view.performSelectionMenuItem(.copyAsOneLine)
        XCTAssertEqual(recorder.written, ["Everything is merged except the cloud bench, all in #1235."])
    }

    /// Astra B on #772: Select All + Copy after `cat` of a 45-column agent
    /// capture at 43 columns wrote nothing to the pasteboard.
    func testSelectAllThenCopyWritesNonEmptyText() throws {
        let view = try makeView(cols: 43, rows: 12)
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("TerminalUITests/Fixtures/AgentCopy/claude-45.ans")
        let capture = try String(contentsOf: url, encoding: .utf8)
        view.feed(Data(("bench$ cat claude-45.ans\r\n" + capture + "bench$ ").utf8))
        view.selectAll(nil)
        XCTAssertTrue(view.controller.hasSelection)
        // The grid changes size under the selection (keyboard, edit menu,
        // rotation): the controller's range goes stale, libghostty's does not.
        let cols = view.terminal.cols
        view.frame.size.width += 20 * view.controller.cellSize.width
        view.layoutIfNeeded()
        XCTAssertGreaterThan(view.terminal.cols, cols)
        view.copy(nil)
        XCTAssertEqual(recorder.written.count, 1)
        XCTAssertTrue(recorder.written.first?.contains("中文段落") == true, recorder.written.first ?? "nil")
        view.selectAll(nil)
        view.performSelectionMenuItem(.copyAsOneLine)
        XCTAssertEqual(recorder.written.count, 2)
        XCTAssertFalse(recorder.written.last?.isEmpty ?? true)
    }

    func testCopyOfShellOutputIsUnchanged() throws {
        let view = try makeView()
        view.feed(Data(".\r\n├── native-ios\r\n│   └── project.yml\r\n".utf8))
        try select(view, SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 39, row: 2)))
        let plain = try view.terminal.selectedText()
        view.copy(nil)
        XCTAssertEqual(recorder.written, [plain])
    }

    // MARK: 3. Clean Up panel

    func testCleanUpPanelTogglesChangeTheCopiedTextAndUndoRestoresIt() throws {
        let view = try makeView()
        view.feed(Data("> quoted line\r\n".utf8))
        try select(view, SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 12, row: 0)))
        view.performSelectionMenuItem(.cleanUpAndCopy)
        let panel = try XCTUnwrap(recorder.presented.compactMap { $0 as? CleanUpCopyPanelViewController }.first
            ?? (recorder.presented.first as? UINavigationController)?.viewControllers.first as? CleanUpCopyPanelViewController)
        panel.loadViewIfNeeded()
        panel.setQuotePrefixRemoved(true)
        panel.applyCleanup()
        panel.copyPreview()
        XCTAssertEqual(recorder.written.last, "quoted line")
        panel.undoChange()
        panel.copyPreview()
        XCTAssertEqual(recorder.written.last, "> quoted line")
        XCTAssertEqual(recorder.written.count, 2)
    }

    /// #776 P2 (F1): Clean Up & Copy drafts from the agent-output reflow introduced in #772, so a hard-wrapped
    /// answer arrives without the quote gutter; the raw rows stay for Restore original.
    func testCleanUpPanelDraftsFromReflowedAgentOutput() throws {
        let view = try makeView()
        view.feed(Data(agentRows.utf8))
        try select(view, SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 39, row: 5)))
        let raw = try XCTUnwrap(view.controller.copySelection())
        view.performSelectionMenuItem(.cleanUpAndCopy)
        let panel = try XCTUnwrap(recorder.presented.compactMap { $0 as? CleanUpCopyPanelViewController }.first
            ?? (recorder.presented.first as? UINavigationController)?.viewControllers.first as? CleanUpCopyPanelViewController)
        XCTAssertTrue(raw.contains("▎"), "the raw rows carry the gutter")
        XCTAssertEqual(panel.model.source, raw, "Restore original still gets the exact rows")
        XCTAssertFalse(panel.model.draft.contains("▎"), "the draft is reflowed")
        XCTAssertTrue(panel.model.draft.contains("Everything is merged except the cloud bench"), panel.model.draft)
        XCTAssertTrue(panel.model.draft.contains("Rerun the native host tests"), panel.model.draft)
    }

    static func find(_ identifier: String, in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == identifier { return view }
        for sub in view.subviews { if let hit = find(identifier, in: sub) { return hit } }
        return nil
    }

    // MARK: 4. Paste safety on the edit menu and ⌘V paths

    private let threeLines = "echo one\necho two\necho three"

    private func pasteViaEditMenu(_ view: TerminalView) { view.performSelectionMenuItem(.paste) }

    private func pasteViaCommandV(_ view: TerminalView) throws {
        let command = try XCTUnwrap(view.keyCommands?.first { $0.input == "v" && $0.modifierFlags == .command })
        let action = try XCTUnwrap(command.action)
        XCTAssertTrue(view.canPerformAction(action, withSender: command))
        view.perform(action, with: command)
    }

    func testMultiLinePasteAsksOnceAndSendsOnceAfterConfirm() throws {
        for path in ["edit menu", "cmd-v"] {
            recorder = Recorder()
            let view = try makeView()
            recorder.pasteboard = threeLines
            if path == "edit menu" { pasteViaEditMenu(view) } else { try pasteViaCommandV(view) }
            XCTAssertEqual(recorder.confirmations, [threeLines], path)
            XCTAssertTrue(recorder.sent.isEmpty, path)
            recorder.pendingDecision?(true)
            XCTAssertEqual(recorder.sent.count, 1, path)
            XCTAssertEqual(recorder.sentText, "echo one\recho two\recho three", path)
            recorder.pendingDecision?(true)
            XCTAssertEqual(recorder.sent.count, 1, "a second decision sends nothing: \(path)")
        }
    }

    func testMultiLinePasteSendsNothingAfterCancel() throws {
        for path in ["edit menu", "cmd-v"] {
            recorder = Recorder()
            let view = try makeView()
            recorder.pasteboard = threeLines
            if path == "edit menu" { pasteViaEditMenu(view) } else { try pasteViaCommandV(view) }
            XCTAssertEqual(recorder.confirmations.count, 1, path)
            recorder.pendingDecision?(false)
            XCTAssertTrue(recorder.sent.isEmpty, path)
        }
    }

    func testSingleLineAndBracketedPastesGoStraightThrough() throws {
        let view = try makeView()
        view.requestPaste("ls -la")
        view.feed(Data("\u{1b}[?2004h".utf8))
        view.requestPaste(threeLines)
        XCTAssertTrue(recorder.confirmations.isEmpty)
        XCTAssertEqual(recorder.sentText, "ls -la\u{1b}[200~echo one\necho two\necho three\u{1b}[201~")
    }

    func testCRLFPastesFollowXtermRulesAfterConfirm() throws {
        let view = try makeView()
        view.requestPaste("one\r\ntwo")
        XCTAssertEqual(recorder.confirmations, ["one\r\ntwo"])
        recorder.pendingDecision?(true)
        XCTAssertEqual(recorder.sentText, "one\rtwo")
    }

    func testTheSystemConfirmationIsAnAlertWithCancel() {
        var decisions: [Bool] = []
        let alert = TerminalViewServices.pasteConfirmationAlert(text: threeLines) { decisions.append($0) }
        XCTAssertEqual(alert.preferredStyle, .alert)
        XCTAssertEqual(alert.title, PasteSafety.confirmationTitle)
        XCTAssertEqual(alert.actions.map(\.title), ["Cancel", PasteSafety.confirmationAction])
        XCTAssertEqual(alert.actions.map(\.style), [.cancel, .default])
        XCTAssertEqual(alert.message, "3 lines will be sent to the terminal.")
    }

    // MARK: 5. Link menu on a selected link

    func testASelectedLinkShowsTheLinkMenu() throws {
        let view = try makeView()
        view.feed(Data("see http://example.com/a here\r\n".utf8))
        view.handleLongPress(at: point(view, col: 8, row: 0))
        XCTAssertEqual(try view.terminal.selectedText(), "http://example.com/a")
        let titles = menuTitles(editMenu(view))
        XCTAssertEqual(titles, ["Copy", "Preview via SSH", "Open in Browser", "Copy link", "Select All", "Clean Up & Copy"])
        view.performLinkAction(.openInBrowser)
        XCTAssertEqual(recorder.opened, [URL(string: "http://example.com/a")!])
        XCTAssertFalse(view.controller.hasSelection, "a link action ends the selection")
        view.handleLongPress(at: point(view, col: 8, row: 0))
        view.performLinkAction(.copy)
        XCTAssertEqual(recorder.written, ["http://example.com/a"])
    }

    func testPreviewGoesToTheApp() throws {
        let view = try makeView()
        var results: [TerminalLinkActionResult] = []
        view.linkSourceID = "host-1"
        view.onLinkAction = { results.append($0) }
        view.feed(Data("see http://example.com/a here\r\n".utf8))
        view.handleLongPress(at: point(view, col: 8, row: 0))
        view.performLinkAction(.previewViaSSH)
        XCTAssertEqual(results, [.preview(sourceID: "host-1", url: URL(string: "http://example.com/a")!)])
    }

    // MARK: 6. Link tap and underlines

    func testTappingAnUnderlinedLinkOpensItOnce() throws {
        let view = try makeView()
        view.feed(Data("open https://example.com/docs now\r\nplain text\r\n".utf8))
        view.refreshLinkUnderlines()
        let cell = view.controller.cellSize
        XCTAssertEqual(view.linkUnderlines.underlineRects.count, 1)
        let underline = try XCTUnwrap(view.linkUnderlines.underlineRects.first)
        XCTAssertEqual(underline.minX, view.viewRect(CGRect(x: 5 * cell.width, y: 0, width: 1, height: 1)).minX, accuracy: 0.5)
        XCTAssertEqual(underline.width, 24 * cell.width, accuracy: 0.5)
        view.handleSingleTap(at: point(view, col: 10, row: 0))
        XCTAssertEqual(recorder.opened, [URL(string: "https://example.com/docs")!])
        view.handleSingleTap(at: point(view, col: 2, row: 1))
        XCTAssertEqual(recorder.opened.count, 1, "a tap off the link does not open")
    }

    func testOnlyURLsAreUnderlinedButFilePathsStaySelectableLinks() throws {
        let view = try makeView()
        view.feed(Data("user@host:~/code/app$ \r\n  http://localhost:5173/login\r\n".utf8))
        view.refreshLinkUnderlines()
        let cell = view.controller.cellSize
        let rows = view.linkUnderlines.underlineRects.map { Int((view.gridPoint(CGPoint(x: $0.midX, y: $0.midY)).y / cell.height).rounded(.down)) }
        XCTAssertEqual(rows.filter { $0 == 0 }.count, 0, "the prompt row has no underlined cells")
        XCTAssertEqual(rows, [1])
        let underline = try XCTUnwrap(view.linkUnderlines.underlineRects.first)
        XCTAssertEqual(underline.width, CGFloat("http://localhost:5173/login".count) * cell.width, accuracy: 0.5)
        view.handleLongPress(at: point(view, col: 13, row: 0))
        let fileLink = try XCTUnwrap(TerminalBufferLinks.link(at: CellPos(col: 13, row: 0), in: view.terminal))
        XCTAssertTrue(fileLink.isFileLink)
        XCTAssertEqual(try view.terminal.selectedText(), fileLink.text, "the selection is exactly the link")
        XCTAssertTrue(menuTitles(editMenu(view)).contains(TerminalLinkAction.showInFiles.title),
                      "a file path is still a link in the menu")
    }

    // MARK: 7. Double and triple tap

    func testDoubleTapSelectsAWordAndTripleTapALine() throws {
        let view = try makeView(cols: 10)
        view.feed(Data("alpha betakappa".utf8))
        view.handleDoubleTap(at: point(view, col: 7, row: 0))
        XCTAssertEqual(try view.terminal.selectedText(), "betakappa")
        view.handleTripleTap(at: point(view, col: 2, row: 1))
        XCTAssertEqual(try view.terminal.selectedText(), "alpha betakappa")
        XCTAssertEqual(view.controller.selection.range,
                       SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 4, row: 1)))
    }

    func testTheTapRecognizersWaitForEachOther() throws {
        let view = try makeView()
        let taps = view.scrollView.gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer } ?? []
        XCTAssertEqual(Set(taps.map(\.numberOfTapsRequired)), [1, 2, 3])
    }

    // MARK: 8. Marked text

    func testMarkedTextGoesToTheRendererAndNoLabelRemains() throws {
        let view = try makeView()
        view.feed(Data("$ ".utf8))
        view.setMarkedText("ni hao", selectedRange: NSRange(location: 6, length: 0))
        XCTAssertEqual(recorder.marked.last?.text, "ni hao")
        XCTAssertEqual(recorder.marked.last?.col, 2)
        XCTAssertEqual(recorder.marked.last?.row, 0)
        view.setMarkedText("你好", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertEqual(recorder.marked.last?.text, "你好")
        view.unmarkText()
        XCTAssertNil(recorder.marked.last?.text)
        XCTAssertFalse(Self.containsLabel(view), "no UILabel overlay")
    }

    func testWithoutAnOverrideTheViewsRendererDrawsTheMarkedText() throws {
        let view = try makeView()
        view.services.drawMarkedText = nil
        view.feed(Data("$ ".utf8))
        view.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertTrue(try drain(view))
        let metrics = view.renderer.fonts.metrics
        XCTAssertEqual(view.renderer.markedTextFrame,
                       CGRect(x: 2 * metrics.cellWidth, y: 0, width: 2 * metrics.cellWidth, height: metrics.cellHeight))
        view.unmarkText()
        XCTAssertTrue(try drain(view))
        XCTAssertNil(view.renderer.markedTextFrame)
    }

    /// Runs the main run loop (the display link ticks there) until the
    /// render loop has applied everything handed to it.
    private func drain(_ view: TerminalView, timeout: TimeInterval = 5) throws -> Bool {
        let loop = try XCTUnwrap(view.renderLoop)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if loop.waitUntilIdle(timeout: 0.001) { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return false
    }

    /// Main-thread cost of one composition update (setMarkedText through the
    /// renderer hop); the main thread never waits for the render loop.
    func testACompositionUpdateCostsTheMainThreadUnderOneMillisecond() throws {
        let view = try makeView()
        view.services.drawMarkedText = nil
        view.feed(Data("$ ".utf8))
        let pinyin = Array("nihaoshijie")
        var samples: [Double] = []
        for round in 0 ..< 20 {
            for length in 1 ... pinyin.count {
                let text = String(pinyin.prefix(length))
                let start = DispatchTime.now().uptimeNanoseconds
                view.setMarkedText(text, selectedRange: NSRange(location: length, length: 0))
                samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            }
            view.unmarkText()
            _ = round
        }
        samples.sort()
        let median = samples[samples.count / 2], p95 = samples[samples.count * 95 / 100], worst = samples.last ?? 0
        print("NR49A_MARKED_MAIN_MS median=\(String(format: "%.3f", median)) p95=\(String(format: "%.3f", p95)) max=\(String(format: "%.3f", worst)) n=\(samples.count)")
        XCTAssertLessThan(p95, 1.0)
        XCTAssertTrue(try drain(view))
        XCTAssertNil(view.renderer.markedTextFrame)
    }

    static func containsLabel(_ view: UIView) -> Bool {
        view.subviews.contains { $0 is UILabel || containsLabel($0) }
    }
}
#endif
