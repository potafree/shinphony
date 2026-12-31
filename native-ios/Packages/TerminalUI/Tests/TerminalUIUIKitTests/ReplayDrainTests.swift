#if canImport(UIKit)
import HostRender
import Metal
import QuartzCore
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// TF-239 §4.4 (P3-1): a genuine bulk replay freezes the last drawn frame,
/// holds every intermediate chunk, and presents exactly one settled frame.
///
/// Determinism: a virtual `renderHoldClock` advances time, and a manual
/// `renderHoldScheduler` records the quiet / max-hold / indicator timers so a
/// 12 s replay costs no wall time.
@MainActor
final class ReplayDrainTests: XCTestCase {
    private let scale: CGFloat = 3

    // MARK: Harness

    final class ManualTicks: FrameTickSource {
        var onTick: ((FrameTick) -> Void)?
        var isPaused = true
        var frameRateRange: FrameRateRange?
        private var now = 0.0
        func invalidate() {}
        func tick() {
            now += 1.0 / 120
            onTick?(FrameTick(timestamp: now, targetTimestamp: now + 1.0 / 120))
        }
    }

    final class VirtualClock {
        var now = 100.0
        func advance(_ delta: Double) { now += delta }
    }

    /// Records scheduled work items so a test can fire the quiet / max-hold /
    /// indicator timer on demand.
    final class ManualScheduler {
        final class Item {
            let interval: TimeInterval
            let work: () -> Void
            var cancelled = false
            init(interval: TimeInterval, work: @escaping () -> Void) {
                self.interval = interval
                self.work = work
            }
        }
        private(set) var items: [Item] = []

        func install(on view: TerminalView) {
            view.renderHoldScheduler = { [weak self] interval, work in
                guard let self else { return {} }
                let item = Item(interval: interval, work: work)
                self.items.append(item)
                return { item.cancelled = true }
            }
        }

        var pending: [Item] { items.filter { !$0.cancelled } }

        func fire(interval: TimeInterval) {
            guard let item = pending.first(where: { abs($0.interval - interval) < 0.0005 }) else {
                XCTFail("no pending work item at \(interval): \(pending.map(\.interval))")
                return
            }
            item.cancelled = true
            item.work()
        }

        func fireShortest() {
            guard let item = pending.min(by: { $0.interval < $1.interval }) else {
                XCTFail("no pending work item")
                return
            }
            item.cancelled = true
            item.work()
        }
    }

    @MainActor
    final class Rig {
        let view: TerminalView
        let ticks: ManualTicks
        let loop: RenderLoop
        let terminal: Terminal
        let clock: VirtualClock
        let scheduler: ManualScheduler

        init(view: TerminalView, ticks: ManualTicks, loop: RenderLoop, terminal: Terminal,
             clock: VirtualClock, scheduler: ManualScheduler) {
            self.view = view
            self.ticks = ticks
            self.loop = loop
            self.terminal = terminal
            self.clock = clock
            self.scheduler = scheduler
        }

        func pump() {
            ticks.tick()
            XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        }
    }

    private func makeRig(_ size: CGSize) throws -> Rig {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 13 * scale)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 5000)
        let view = try TerminalView(terminal: terminal, renderer: renderer, scale: scale)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        let drawable = view.metalView.metalLayer.drawableSize
        let target = try OffscreenTarget(device: renderer.device, width: max(1, Int(drawable.width)),
                                         height: max(1, Int(drawable.height)))
        let ticks = ManualTicks()
        view.frameClock.replaceSource(ticks)
        let loop = RenderLoop(renderer: renderer, target: target, driver: view.frameClock.makeRenderDriver(),
                              presenter: view.makePresenter())
        view.renderLoop = loop
        let clock = VirtualClock()
        view.renderHoldClock = { clock.now }
        let scheduler = ManualScheduler()
        scheduler.install(on: view)
        view.scheduleFrame(full: true)
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        return Rig(view: view, ticks: ticks, loop: loop, terminal: terminal, clock: clock, scheduler: scheduler)
    }

    private func history(_ lines: Int) -> Data {
        Data((0 ..< lines).map { String(format: "line-%03d\r\n", $0) }.joined().utf8)
    }

    private func resizeTo(_ size: CGSize, in rig: Rig) {
        rig.view.frame = CGRect(origin: .zero, size: size)
        rig.view.layoutIfNeeded()
    }

    /// A real resize so a clear inside the 1.5 s window counts as a replay.
    /// The coalesced report runs on the main queue, so let it land before the
    /// virtual clock freezes.
    private func armReplayWindow(_ rig: Rig) {
        resizeTo(CGSize(width: 393, height: 680), in: rig)
        rig.pump()
        RunLoop.main.run(until: Date().addingTimeInterval(0.10))
        XCTAssertGreaterThan(rig.view.replayDrain.lastResizeReportAt, -Double.infinity,
                             "the resize report armed the replay window")
    }

    private static let clear = Data("\u{1B}[2J\u{1B}[3J".utf8)

    // MARK: Tests

    /// §3.1: 10 MiB clear+replay in 32 KiB chunks → 0 presents during the
    /// drain, 1 after quiet; `layOutOutput` ≤ 1, link scans 0.
    func testReplayBurstPresentsOnceAfterQuiet() throws {
        let rig = try makeRig(CGSize(width: 393, height: 340))
        rig.view.feed(history(1500))
        rig.pump()
        armReplayWindow(rig)

        let before = rig.view.captureSequence
        let beforeLayouts = rig.view.layOutOutputCount
        let beforeOverlays = rig.view.overlayUpdateCount

        rig.view.feed(Self.clear)
        rig.clock.advance(0.001)
        XCTAssertTrue(rig.view.replayDrain.isDraining, "the clear after a resize starts a drain")

        let payload = Data(repeating: 0x78, count: 10 * 1024 * 1024)
        let chunkSize = 32 * 1024
        var offset = 0
        var chunk = 0
        while offset < payload.count {
            let end = min(offset + chunkSize, payload.count)
            rig.view.feed(payload.subdata(in: offset ..< end))
            offset = end
            rig.clock.advance(0.005)
            chunk += 1
            if chunk % 32 == 0 {
                rig.pump()
                XCTAssertEqual(rig.view.captureSequence, before, "0 frames presented mid-drain (chunk \(chunk))")
                XCTAssertEqual(rig.view.layOutOutputCount, beforeLayouts, "no layout while draining")
                XCTAssertEqual(rig.view.overlayUpdateCount, beforeOverlays, "no link scan while draining")
            }
        }
        XCTAssertTrue(rig.view.replayDrain.isDraining)

        // Quiet: the last byte is Q ago; fire the re-armed quiet watchdog.
        rig.clock.advance(rig.view.replayDrain.quietThreshold + 0.01)
        rig.scheduler.fireShortest()
        rig.pump()

        XCTAssertFalse(rig.view.replayDrain.isDraining)
        XCTAssertEqual(rig.view.captureSequence, before + 1, "exactly one settled frame")
        XCTAssertEqual(rig.view.layOutOutputCount, beforeLayouts + 1, "layOutOutput ≤ 1")
        XCTAssertGreaterThan(rig.view.overlayUpdateCount, beforeOverlays, "overlays resume at release")
        XCTAssertTrue(rig.terminal.viewportAtBottom)
    }

    /// A 12 s replay keeps holding: the old 600 ms / 1.5 s limits no longer
    /// apply while bytes keep arriving.
    func testReplayLongerThanOldWindowStillHolds() throws {
        let rig = try makeRig(CGSize(width: 393, height: 340))
        rig.view.feed(history(1500))
        rig.pump()
        armReplayWindow(rig)

        let before = rig.view.captureSequence
        rig.view.feed(Self.clear)
        let payload = Data(repeating: 0x79, count: 4 * 1024)
        for step in 0 ..< 240 {
            rig.view.feed(payload)
            rig.clock.advance(0.05)
            if step % 40 == 0 { rig.pump() }
        }

        XCTAssertTrue(rig.view.replayDrain.isDraining, "12 s in, still draining")
        XCTAssertEqual(rig.view.captureSequence, before, "0 intermediate presents")

        rig.clock.advance(rig.view.replayDrain.quietThreshold + 0.01)
        rig.scheduler.fireShortest()
        rig.pump()
        XCTAssertEqual(rig.view.captureSequence, before + 1)
    }

    func testDrainReleasesOnSynchronizedOutputEnd() throws {
        let rig = try makeRig(CGSize(width: 393, height: 340))
        rig.view.feed(history(400))
        rig.pump()
        armReplayWindow(rig)

        let before = rig.view.captureSequence
        rig.view.feed(Data("\u{1B}[?2026h\u{1B}[2J\u{1B}[3Jreplay".utf8))
        XCTAssertTrue(rig.view.replayDrain.isDraining)

        rig.view.feed(Data("\u{1B}[?2026l".utf8))
        XCTAssertFalse(rig.view.replayDrain.isDraining, "the closing ?2026l releases")
        rig.pump()
        XCTAssertEqual(rig.view.captureSequence, before + 1)
    }

    func testLayoutDuringDrainDoesNotCapture() throws {
        let rig = try makeRig(CGSize(width: 393, height: 340))
        rig.view.feed(history(400))
        rig.pump()
        armReplayWindow(rig)

        let before = rig.view.captureSequence
        rig.view.feed(Self.clear)
        rig.view.feed(Data(repeating: 0x78, count: 64 * 1024))
        XCTAssertTrue(rig.view.replayDrain.isDraining)

        // A keyboard / rotation layout mid-drain must not present.
        resizeTo(CGSize(width: 393, height: 420), in: rig)
        rig.pump()

        XCTAssertTrue(rig.view.replayDrain.isDraining)
        XCTAssertEqual(rig.view.captureSequence, before, "captureSequence unchanged during the drain")
    }

    func testDrainNoProgressWatchdog() throws {
        let rig = try makeRig(CGSize(width: 393, height: 340))
        rig.view.feed(history(400))
        rig.pump()
        armReplayWindow(rig)

        let before = rig.view.captureSequence
        rig.view.feed(Self.clear)
        rig.view.feed(Data(repeating: 0x78, count: 64 * 1024))
        XCTAssertTrue(rig.view.replayDrain.isDraining)

        rig.clock.advance(rig.view.replayDrain.quietThreshold + 0.01)
        rig.scheduler.fireShortest()
        rig.pump()

        XCTAssertFalse(rig.view.replayDrain.isDraining, "no bytes for Q releases")
        XCTAssertEqual(rig.view.captureSequence, before + 1)
    }

    /// The hard cap releases a stream that never quiets. The exact 20 s value is
    /// covered purely in `ReplayDrainPolicyTests`; here the cap mechanism runs.
    func testDrainMaxHoldSafety() throws {
        let rig = try makeRig(CGSize(width: 393, height: 340))
        rig.view.feed(history(400))
        rig.pump()
        armReplayWindow(rig)
        rig.view.replayDrain.config.maxHoldInterval = 0.300

        let before = rig.view.captureSequence
        rig.view.feed(Self.clear)
        rig.view.feed(Data(repeating: 0x78, count: 64 * 1024))
        XCTAssertTrue(rig.view.replayDrain.isDraining)

        rig.clock.advance(0.01)
        // Keep bytes coming so the quiet watchdog is re-armed, then fire the cap.
        rig.scheduler.fire(interval: 0.300)
        rig.pump()

        XCTAssertFalse(rig.view.replayDrain.isDraining, "the hard cap releases")
        XCTAssertEqual(rig.view.captureSequence, before + 1)
    }

    func testUserDragEndsDrain() throws {
        let rig = try makeRig(CGSize(width: 393, height: 340))
        rig.view.feed(history(400))
        rig.pump()
        armReplayWindow(rig)

        let before = rig.view.captureSequence
        rig.view.feed(Self.clear)
        rig.view.feed(Data(repeating: 0x78, count: 64 * 1024))
        XCTAssertTrue(rig.view.replayDrain.isDraining)

        rig.view.scrollViewWillBeginDragging(rig.view.scrollView)
        rig.pump()

        XCTAssertFalse(rig.view.replayDrain.isDraining, "a drag ends the drain at once")
        XCTAssertEqual(rig.view.captureSequence, before + 1)
        // The replay keeps arriving: it must not re-freeze under the finger.
        rig.clock.advance(0.01)
        rig.view.feed(Self.clear)
        XCTAssertFalse(rig.view.replayDrain.isDraining)
    }

    func testTypingDuringDrainSendsImmediately() throws {
        let rig = try makeRig(CGSize(width: 393, height: 340))
        rig.view.feed(history(400))
        rig.pump()
        armReplayWindow(rig)

        let before = rig.view.captureSequence
        rig.view.feed(Self.clear)
        rig.view.feed(Data(repeating: 0x78, count: 64 * 1024))
        XCTAssertTrue(rig.view.replayDrain.isDraining)

        var sent = Data()
        rig.view.onSend = { sent.append($0) }
        rig.view.insertText("a")
        rig.pump()

        XCTAssertEqual(sent, Data("a".utf8), "type-ahead reaches the remote at once")
        XCTAssertTrue(rig.view.replayDrain.isDraining, "typing does not end the drain")
        XCTAssertEqual(rig.view.captureSequence, before, "typing does not present")
    }

    /// The `Syncing…` pill updates at ~10 Hz, not once per 32 KiB chunk: a
    /// 10 MiB burst must not fire 300+ label updates.
    func testDrainStatusCallbackIsThrottled() throws {
        let rig = try makeRig(CGSize(width: 393, height: 340))
        rig.view.feed(history(1500))
        rig.pump()
        armReplayWindow(rig)

        var statuses: [ReplayDrainStatus] = []
        rig.view.onReplayDrainStatusChanged = { status in if let status { statuses.append(status) } }

        rig.view.feed(Self.clear)
        let payload = Data(repeating: 0x78, count: 1024)
        for _ in 0 ..< 400 {
            rig.view.feed(payload)
            rig.clock.advance(0.010)
        }

        XCTAssertTrue(rig.view.replayDrain.isDraining)
        XCTAssertGreaterThan(statuses.count, 0, "the 700 ms indicator emits")
        XCTAssertLessThanOrEqual(statuses.count, 40,
                                 "throttled to ~1 per 100 ms, not 1 per chunk (was \(statuses.count))")
        XCTAssertLessThan(statuses.count, 400)
    }

    func testNormalStreamingNeverDrains() throws {
        let rig = try makeRig(CGSize(width: 393, height: 680))
        let before = rig.view.captureSequence
        let payload = Data(repeating: 0x7A, count: 4 * 1024)
        for step in 0 ..< 256 {
            rig.view.feed(payload)
            rig.clock.advance(0.001)
            XCTAssertFalse(rig.view.replayDrain.isDraining, "no clear, no sync block (chunk \(step))")
            if step % 16 == 0 { rig.pump() }
        }
        XCTAssertGreaterThan(rig.view.captureSequence, before, "normal streaming keeps presenting")
    }
}
#endif
