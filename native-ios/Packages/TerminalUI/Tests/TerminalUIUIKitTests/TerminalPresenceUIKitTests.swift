#if canImport(UIKit)
import HostRender
import Metal
import QuartzCore
import ShinKit
import ShinKitTesting
import ShinModels
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// #979 PW-B (P0-4, P0-3, D2, P2-3b) on a real `TerminalView`: covers are detected by events, never by a timer;
/// a frozen view does no work; a partial cover draws output at the low rate with a steady cursor; the end of a
/// cover applies exactly one unfrozen layout; the frame rate follows the setting and the power state.
@MainActor
final class TerminalPresenceUIKitTests: XCTestCase {
    private final class CoverOwner: UIViewController {
        var cover: UIViewController?
        override var presentedViewController: UIViewController? { cover }
    }

    private let scale: CGFloat = 3

    /// A manual display link that honours `isPaused`.
    final class ManualTicks: FrameTickSource {
        var onTick: ((FrameTick) -> Void)?
        var isPaused = true
        var frameRateRange: FrameRateRange?
        private(set) var fired = 0
        private var now = 0.0
        func invalidate() {}
        @discardableResult
        func tick() -> Bool {
            now += 1.0 / 120
            guard !isPaused else { return false }
            fired += 1
            onTick?(FrameTick(timestamp: now, targetTimestamp: now + 1.0 / 120))
            return true
        }
    }

    private func rowHeight(_ view: TerminalView) -> CGFloat { view.controller.cellSize.height }

    private func makeRig(rows: Int = 38) throws -> (TerminalView, ManualTicks, RenderLoop, Terminal) {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 13 * scale)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 5000)
        let view = try TerminalView(terminal: terminal, renderer: renderer, scale: scale)
        view.frame = CGRect(origin: .zero, size: CGSize(width: 393, height: CGFloat(rows) * view.controller.cellSize.height))
        view.layoutIfNeeded()
        let drawable = view.metalView.metalLayer.drawableSize
        let target = try OffscreenTarget(device: renderer.device, width: max(1, Int(drawable.width)),
                                         height: max(1, Int(drawable.height)))
        let ticks = ManualTicks()
        view.frameClock.replaceSource(ticks)
        let loop = RenderLoop(renderer: renderer, target: target, driver: view.frameClock.makeRenderDriver(),
                              presenter: view.makePresenter())
        view.renderLoop = loop
        view.onScreenOverride = true
        view.coverProvider = { .none }
        view.screenPresenceDidChange()
        view.scheduleFrame(full: true)
        pump(ticks, loop)
        // The one-shot ready marker joins the view after the first presented frame; let it land first.
        let deadline = Date().addingTimeInterval(3)
        while !view.readyShown, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        view.layoutIfNeeded()
        return (view, ticks, loop, terminal)
    }

    private func resize(_ view: TerminalView, rows: Int) {
        view.frame = CGRect(origin: .zero, size: CGSize(width: 393, height: CGFloat(rows) * rowHeight(view)))
        view.layoutIfNeeded()
    }

    private func pump(_ ticks: ManualTicks, _ loop: RenderLoop, frames: Int = 2) {
        for _ in 0 ..< frames {
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
            ticks.tick()
            _ = loop.waitUntilIdle(timeout: 5)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.002))
    }

    // MARK: Covers

    /// Full cover for 5 simulated seconds with output arriving every second: no layout, link scan, capture or
    /// Metal frame (the 4 Hz `isFrozen` re-check loop is gone).
    func testOverlayCoverCombinesWithModalCover() throws {
        let (view, _, _, _) = try makeRig()
        view.coverProvider = nil
        view.overlayCover = .partial
        XCTAssertEqual(view.currentCover(), .partial)
        let owner = CoverOwner()
        owner.view.addSubview(view)
        let modal = UIViewController()
        modal.modalPresentationStyle = .fullScreen
        owner.cover = modal
        view.reevaluatePresence()
        XCTAssertEqual(view.currentCover(), .full)
        XCTAssertFalse(view.presence.renderEnabled)
        modal.modalPresentationStyle = .pageSheet
        view.overlayCover = .full
        XCTAssertEqual(view.currentCover(), .full)
        owner.cover = nil
        view.overlayCover = .none
        XCTAssertEqual(view.currentCover(), .none)
    }

    func testFrozenFor5sRunsZeroLayoutsZeroLinkScansZeroCaptures() throws {
        let (view, ticks, loop, _) = try makeRig()
        view.coverProvider = { .full }
        view.reevaluatePresence()
        view.layoutIfNeeded()
        XCTAssertTrue(view.presence.gridFrozen)
        XCTAssertFalse(view.presence.renderEnabled)
        let layouts = view.layoutPassCount
        let scans = view.linkUnderlines.scanCount
        let captures = view.captureSequence
        let committed = loop.committedFrames

        for second in 0 ..< 5 {
            view.feed(Data("see https://example.com/\(second)\r\n".utf8))
            view.setNeedsLayout()
            view.layoutIfNeeded()
            for _ in 0 ..< 120 { ticks.tick() }
            // Long enough for a 120 ms link scan or a 250 ms re-check to fire if one were armed.
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }

        XCTAssertEqual(view.layoutPassCount - layouts, 0, "0 extra layouts under a full cover")
        XCTAssertEqual(view.linkUnderlines.scanCount - scans, 0, "0 link scans")
        XCTAssertEqual(view.captureSequence - captures, 0, "0 captures")
        XCTAssertEqual(loop.committedFrames - committed, 0, "0 committed Metal frames")
        XCTAssertTrue(ticks.isPaused, "the display link is paused")

        // The cover ends: the output that arrived is laid out and drawn once.
        view.coverProvider = { .none }
        view.reevaluatePresence()
        view.layoutIfNeeded()
        pump(ticks, loop)
        XCTAssertGreaterThan(view.captureSequence, captures)
        XCTAssertGreaterThan(loop.committedFrames, committed)
    }

    func testPartialCoverDrawsOutputAtCappedRateAndNeverBlinks() throws {
        let (view, ticks, loop, terminal) = try makeRig()
        view.feed(Data("\u{1B}[1 q$ ".utf8))
        pump(ticks, loop)
        XCTAssertTrue(view.controller.blinker.isRunning, "precondition: the uncovered cursor blinks")
        XCTAssertNotNil(view.cursorBlinkTimer)

        view.coverProvider = { .partial }
        view.reevaluatePresence()
        XCTAssertTrue(view.presence.gridFrozen)
        XCTAssertTrue(view.presence.renderEnabled)
        XCTAssertFalse(view.controller.blinker.isRunning, "steady cursor under a sheet")
        XCTAssertNil(view.cursorBlinkTimer)

        let rows = terminal.rows
        resize(view, rows: 17)
        XCTAssertEqual(terminal.rows, rows, "the grid is frozen under the sheet")

        let captures = view.captureSequence
        view.feed(Data("streaming\r\n".utf8))
        XCTAssertFalse(ticks.isPaused)
        XCTAssertLessThanOrEqual(ticks.frameRateRange?.maximum ?? 999, 30, "partial output is capped at 30 Hz")
        XCTAssertGreaterThanOrEqual(ticks.frameRateRange?.minimum ?? 0, 15)
        pump(ticks, loop)
        XCTAssertGreaterThan(view.captureSequence, captures, "output above the sheet is still drawn")
        XCTAssertFalse(view.controller.blinker.isRunning)

        let power = FakePowerStateSource()
        view.powerStateSource = power
        power.set(PowerStateSnapshot(isLowPowerMode: true))
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        let lowPowerCaptures = view.captureSequence
        view.feed(Data("more\r\n".utf8))
        XCTAssertTrue(ticks.isPaused, "0 Hz under a sheet in Low Power Mode")
        pump(ticks, loop)
        XCTAssertEqual(view.captureSequence, lowPowerCaptures)
    }

    func testCoverDismissAppliesExactlyOneUnfrozenLayout() throws {
        let (view, ticks, loop, terminal) = try makeRig()
        resize(view, rows: 21)
        view.feed(Data("\u{1B}[?1049h".utf8))
        XCTAssertEqual(terminal.rows, 21, "the alt screen fits the visible rows")
        pump(ticks, loop)

        view.coverProvider = { .partial }
        view.reevaluatePresence()
        resize(view, rows: 17)
        XCTAssertEqual(terminal.rows, 21, "frozen under the sheet")

        // The sheet goes away, but nothing has said so yet: no timer re-checks or requests a layout.
        view.coverProvider = { .none }
        let layouts = view.layoutPassCount
        let requests = view.layoutRequestCount
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(view.layoutRequestCount, requests, "no polling layout request")
        XCTAssertEqual(view.layoutPassCount, layouts, "no polling layout")
        XCTAssertTrue(view.presence.gridFrozen, "nothing re-read presence by itself")
        XCTAssertEqual(terminal.rows, 21)

        // The committed dismissal transition re-evaluates on the next run-loop turn.
        TerminalCoverTracker.coverTransitionDidEnd(cancelled: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        view.layoutIfNeeded()
        view.setNeedsLayout()
        view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(view.layoutPassCount - layouts, 1, "exactly one unfrozen layout")
        XCTAssertEqual(terminal.rows, 17, "the unfrozen grid is applied")
        XCTAssertFalse(view.presence.gridFrozen)
    }

    func testCancelledSwipeDismissKeepsGridFrozen() throws {
        let (view, ticks, loop, terminal) = try makeRig()
        resize(view, rows: 21)
        view.feed(Data("\u{1B}[?1049h".utf8))
        pump(ticks, loop)

        view.coverProvider = { .partial }
        view.reevaluatePresence()
        resize(view, rows: 17)
        let layouts = view.layoutPassCount

        // Half a swipe down, then the sheet snaps back: the transition ends cancelled and the sheet stays.
        TerminalCoverTracker.coverTransitionDidEnd(cancelled: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        view.layoutIfNeeded()
        XCTAssertTrue(view.presence.gridFrozen, "a cancelled dismissal never unfreezes")
        XCTAssertEqual(view.layoutPassCount, layouts)
        XCTAssertEqual(terminal.rows, 21)
    }

    func testWindowKeynessChangeReevaluatesPresence() throws {
        let (view, _, _, _) = try makeRig()
        // Catalyst host tests cannot create a `UIWindow`; a token stands in for the view's window.
        let window = NSObject()
        view.windowIdentityOverride = window
        view.coverProvider = { .none }
        view.reevaluatePresence()
        XCTAssertFalse(view.presence.gridFrozen)

        // An alert in another window takes key: the cover is read again at once.
        view.coverProvider = { .partial }
        NotificationCenter.default.post(name: UIWindow.didResignKeyNotification, object: window)
        XCTAssertTrue(view.presence.gridFrozen)
        XCTAssertFalse(view.presence.blinkEnabled)

        view.coverProvider = { .none }
        let other = NSObject()
        NotificationCenter.default.post(name: UIWindow.didBecomeKeyNotification, object: other)
        XCTAssertTrue(view.presence.gridFrozen, "another window's keyness is not ours")
        NotificationCenter.default.post(name: UIWindow.didBecomeKeyNotification, object: window)
        XCTAssertFalse(view.presence.gridFrozen, "our window is key again")
        XCTAssertTrue(view.presence.blinkEnabled)
    }

    /// The zero-timer backstop: input reads presence before acting on a stale grid.
    func testKeyInputReevaluatesPresenceFirst() throws {
        let (view, _, _, _) = try makeRig()
        view.coverProvider = { .partial }
        view.reevaluatePresence()
        XCTAssertTrue(view.presence.gridFrozen)
        view.coverProvider = { .none }
        view.insertText("a")
        XCTAssertFalse(view.presence.gridFrozen)
    }

    // MARK: Frame rate and power

    func testFps30SettingCapsTheViewLinkAtThirty() throws {
        let (view, ticks, _, _) = try makeRig()
        view.frameRateSetting = .fps30
        view.feed(Data("x\r\n".utf8))
        XCTAssertFalse(ticks.isPaused)
        XCTAssertEqual(ticks.frameRateRange?.maximum, 30)
        view.frameRateSetting = .auto
        view.feed(Data("y\r\n".utf8))
        XCTAssertEqual(ticks.frameRateRange, FrameRateRange(minimum: 30, maximum: 60, preferred: 60),
                       "streaming output asks for 60 Hz, not 120")
    }

    func testLowPowerModeCapsOutputAtThirtyAndSteadiesTheCursor() throws {
        let (view, ticks, loop, _) = try makeRig()
        view.feed(Data("\u{1B}[1 q$ ".utf8))
        pump(ticks, loop)
        XCTAssertTrue(view.controller.blinker.isRunning)
        let power = FakePowerStateSource()
        view.powerStateSource = power
        power.set(PowerStateSnapshot(isLowPowerMode: true))
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        XCTAssertFalse(view.controller.blinker.isRunning, "steady cursor in Low Power Mode")
        XCTAssertNil(view.cursorBlinkTimer)
        view.feed(Data("x\r\n".utf8))
        XCTAssertEqual(ticks.frameRateRange?.maximum, 30)
        power.set(.nominal)
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        XCTAssertTrue(view.controller.blinker.isRunning)
    }

    func testCursorBlinkTimerHasFiftyMillisecondTolerance() throws {
        let (view, ticks, loop, _) = try makeRig()
        view.feed(Data("\u{1B}[1 q$ ".utf8))
        pump(ticks, loop)
        let timer = try XCTUnwrap(view.cursorBlinkTimer)
        XCTAssertEqual(timer.tolerance, 0.05, accuracy: 1e-9)
    }

    // MARK: Link scans

    /// P2-3b: while output streams, the link scan waits for a 400 ms quiet edge instead of running every 120 ms.
    func testStreamingOutputDebouncesLinkScanTo400ms() throws {
        let (view, _, _, _) = try makeRig()
        var now = 10.0
        view.renderHoldClock = { now }
        var requested: [TimeInterval] = []
        var pending: (() -> Void)?
        view.linkScanScheduler = { interval, work in
            requested.append(interval)
            pending = work
            return { pending = nil }
        }
        view.cancelLinkScan()
        let scans = view.linkUnderlines.scanCount

        view.feed(Data("https://a.example\r\n".utf8))
        XCTAssertEqual(requested.last ?? -1, LinkUnderlineView.scanDelay, accuracy: 1e-9,
                       "a single chunk keeps the 120 ms scan")
        for step in 1 ... 10 {
            now += 0.05
            view.feed(Data("chunk \(step)\r\n".utf8))
        }
        XCTAssertEqual(requested.last ?? -1, LinkUnderlineView.streamingScanDelay, accuracy: 1e-9,
                       "streaming output re-arms a 400 ms trailing edge")
        XCTAssertEqual(LinkUnderlineView.streamingScanDelay, 0.4)
        XCTAssertEqual(view.linkUnderlines.scanCount, scans, "no scan while the chunks keep coming")
        pending?()
        XCTAssertEqual(view.linkUnderlines.scanCount, scans + 1, "one scan at the quiet edge")
    }
}
#endif
