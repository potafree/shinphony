#if canImport(UIKit)
import AppCore
import AppCoreTesting
import HostRender
import ShinDesign
import ShinModels
import TerminalUI
import UIKit
import XCTest
@testable import TerminalScreen
@testable import TerminalUI

/// TF-239 §4.4 (P3-1, Phase B): the `TerminalScreen` side of the replay drain —
/// `attach(_:)` arms the terminal's attach window, and the non-interactive
/// `"Syncing… 4.2 MB"` pill follows `onReplayDrainStatusChanged`, staying legible
/// in Dark and Light and clear of the connecting snapshot pill.
@MainActor
final class ReplaySyncPillTests: XCTestCase {
    private let megabyte = 1_048_576

    func testSyncPillHiddenBeforeIndicatorDelayAndShownWithMBAt700msAndHiddenOnRelease() throws {
        let page = try PageFixtures.page(device: .iPhone)
        PageFixtures.host(page, device: .iPhone)
        let pill = page.replaySyncPill
        let label = page.replaySyncLabel

        XCTAssertTrue(pill.isHidden, "hidden before the indicator delay")
        XCTAssertFalse(pill.isUserInteractionEnabled, "the pill must never take a touch")

        page.terminalView.onReplayDrainStatusChanged?(
            ReplayDrainStatus(bytesDrained: 64 * 1024, elapsed: 0.30, showsIndicator: false))
        XCTAssertTrue(pill.isHidden, "still hidden before 700 ms")

        // Under 0.1 MB shows the bare label.
        page.terminalView.onReplayDrainStatusChanged?(
            ReplayDrainStatus(bytesDrained: 64 * 1024, elapsed: 0.80, showsIndicator: true))
        PageFixtures.settle(page.view)
        XCTAssertFalse(pill.isHidden)
        XCTAssertEqual(label.text, "Syncing…")

        // 4.2 MB shows one decimal.
        page.terminalView.onReplayDrainStatusChanged?(
            ReplayDrainStatus(bytesDrained: Int(4.2 * Double(megabyte)), elapsed: 1.00, showsIndicator: true))
        PageFixtures.settle(page.view)
        XCTAssertFalse(pill.isHidden)
        XCTAssertEqual(label.text, "Syncing… 4.2 MB")
        XCTAssertFalse(pill.isUserInteractionEnabled, "the pill never takes a touch")

        page.terminalView.onReplayDrainStatusChanged?(nil)
        XCTAssertTrue(pill.isHidden, "hidden immediately on release")
    }

    func testAttachCallsTerminalViewNoteAttached() throws {
        let page = try PageFixtures.page(device: .iPhone)
        PageFixtures.host(page, device: .iPhone)
        page.terminalView.replayDrain.lastAttachAt = -Double.infinity

        page.attach(RecordingSessionTerminal())

        XCTAssertGreaterThan(page.terminalView.replayDrain.lastAttachAt, -Double.infinity,
                             "attach arms the terminal's replay attach window")
    }

    /// #897: slow SSH handshake can exceed the 2.0s attachWindow set during `attach(_:)`.
    /// Transitioning `.connecting` -> `.connected` must re-arm `noteAttached()` so ReplayDrain absorbs the attach dump.
    func testConnectingToConnectedRearmsNoteAttachedAfterAttachWindowExpires() throws {
        var now = 100.0
        let page = try PageFixtures.page(session: PageFixtures.session(.connecting), device: .iPhone)
        PageFixtures.host(page, device: .iPhone)
        page.terminalView.renderHoldClock = { now }
        page.terminalView.renderHoldScheduler = { _, _ in {} }

        page.attach(RecordingSessionTerminal())
        XCTAssertEqual(page.terminalView.replayDrain.lastAttachAt, 100.0, accuracy: 0.001)

        // Simulate a 5s SSH handshake (well past the 2.0s attachWindow).
        now = 105.0
        page.apply(session: PageFixtures.session(.connected))
        XCTAssertEqual(page.terminalView.replayDrain.lastAttachAt, 105.0, accuracy: 0.001,
                       "transitioning to .connected must re-arm ReplayDrain attachWindow")

        now = 105.2
        page.terminalView.feed(Data("\u{1b}[2Jreplayed history\r\n".utf8))
        XCTAssertTrue(page.terminalView.replayDrain.isDraining,
                      "hc attach clear dump must enter ReplayDrain after slow SSH connect")
    }

    /// #897: deferred `HcAttachSource` PTY open may deliver its first live bytes > 2.0s after `.connected`.
    /// The first live output chunk after connect must re-arm `noteAttached()`, while subsequent normal clears do not.
    func testDeferredPtyFirstLiveOutputRearmsNoteAttachedEvenAfterConnectedWindowExpires() throws {
        var now = 200.0
        let page = try PageFixtures.page(session: PageFixtures.session(.connecting), device: .iPhone)
        PageFixtures.host(page, device: .iPhone)
        page.terminalView.renderHoldClock = { now }
        page.terminalView.renderHoldScheduler = { _, _ in {} }

        page.attach(RecordingSessionTerminal())
        now = 201.0
        page.apply(session: PageFixtures.session(.connected))

        // Simulate deferred PTY open completing 4.0s after `.connected` (> 2.0s attachWindow).
        now = 205.0
        page.terminalView.feed(Data("\u{1b}[2Jdeferred hc attach dump\r\n".utf8))
        XCTAssertEqual(page.terminalView.replayDrain.lastAttachAt, 205.0, accuracy: 0.001,
                       "first live output after connect must re-arm attachWindow before replayDrain.noteChunk")
        XCTAssertTrue(page.terminalView.replayDrain.isDraining,
                      "deferred PTY attach dump must enter ReplayDrain")

        page.terminalView.releaseReplayDrain()
        // Later normal interactive `clear` must NOT re-arm or trigger attach-window drain.
        now = 210.0
        page.terminalView.feed(Data("\u{1b}[2Jprompt$ ".utf8))
        XCTAssertFalse(page.terminalView.replayDrain.isDraining,
                       "normal interactive clear after initial live output must not trigger attach-window drain")
    }

    /// #897: reconnect on an existing page (without a second `attach(_:)`) must re-arm `noteAttached()`,
    /// whereas steady-state `.connected` snapshot refreshes must NOT spuriously re-arm it.
    func testReconnectRearmsNoteAttachedAndSteadyConnectedUpdatesDoNot() throws {
        var now = 300.0
        let page = try PageFixtures.page(session: PageFixtures.session(.connected), device: .iPhone)
        PageFixtures.host(page, device: .iPhone)
        page.terminalView.renderHoldClock = { now }
        page.terminalView.renderHoldScheduler = { _, _ in {} }

        page.attach(RecordingSessionTerminal())
        page.terminalView.feed(Data("initial prompt$ ".utf8))
        XCTAssertEqual(page.terminalView.replayDrain.lastAttachAt, 300.0, accuracy: 0.001)

        // Steady-state snapshot update while still `.connected` must not move `lastAttachAt`.
        now = 310.0
        page.apply(session: PageFixtures.session(.connected))
        XCTAssertEqual(page.terminalView.replayDrain.lastAttachAt, 300.0, accuracy: 0.001,
                       "steady-state .connected refresh must not spuriously re-arm attachWindow")

        // Network drop -> reconnect -> live again.
        now = 315.0
        page.apply(session: PageFixtures.session(.reconnecting))
        now = 320.0
        page.apply(session: PageFixtures.session(.connected))
        XCTAssertEqual(page.terminalView.replayDrain.lastAttachAt, 320.0, accuracy: 0.001,
                       "reconnecting -> connected must re-arm attachWindow")

        // Even if the reconnected PTY's first output arrives 4.0s later, ReplayDrain still catches it.
        now = 324.0
        page.terminalView.feed(Data("\u{1b}[2Jreconnected hc attach dump\r\n".utf8))
        XCTAssertTrue(page.terminalView.replayDrain.isDraining,
                      "reconnected hc attach dump must enter ReplayDrain")
    }

    func testPillTextFormatting() {
        XCTAssertEqual(TerminalPageViewController.replaySyncPillText(bytesDrained: 0), "Syncing…")
        XCTAssertEqual(TerminalPageViewController.replaySyncPillText(bytesDrained: 99 * 1024), "Syncing…")
        XCTAssertEqual(TerminalPageViewController.replaySyncPillText(bytesDrained: 100 * 1024), "Syncing… 0.1 MB")
        XCTAssertEqual(
            TerminalPageViewController.replaySyncPillText(bytesDrained: Int(4.2 * 1_048_576)), "Syncing… 4.2 MB")
    }

    /// Two Tier A renders (Dark + Light, iPhone 393×852) with the pill visible
    /// over the terminal, non-overlapping the bars, and not truncated.
    func testSyncPillRendersOnIPhone() throws {
        var written: [String] = []
        for (themeName, theme, terminalTheme, host) in PageFixtures.themes {
            let page = PageFixtures.host(
                try PageFixtures.page(theme: theme, terminalTheme: terminalTheme, device: .iPhone),
                device: .iPhone, theme: host)
            page.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
            let overlay = try PageFixtures.overlayTerminal(page)
            defer { overlay.removeFromSuperview() }
            page.terminalView.onReplayDrainStatusChanged?(
                ReplayDrainStatus(bytesDrained: Int(4.2 * Double(megabyte)), elapsed: 1.2, showsIndicator: true))
            PageFixtures.settle(page.view)

            let pill = page.replaySyncPill
            XCTAssertFalse(pill.isHidden)
            let pillFrame = showOnTopOf(page, overlay: overlay)
            let label = page.replaySyncLabel
            let needed = label.sizeThatFits(CGSize(width: .greatestFiniteMagnitude,
                                                   height: label.bounds.height)).width
            XCTAssertLessThanOrEqual(needed, label.bounds.width + 0.5, "\(themeName): the pill text is truncated")
            XCTAssertGreaterThanOrEqual(pillFrame.minX, -0.5, "\(themeName): the pill is off the left edge")
            XCTAssertLessThanOrEqual(pillFrame.maxX, page.view.bounds.width + 0.5, "\(themeName): off the right edge")
            let bars = PageFixtures.frame(of: page.statusBar, in: page)
            XCTAssertGreaterThanOrEqual(pillFrame.minY, bars.maxY - 0.5, "\(themeName): the pill overlaps the bars")

            let frozen = PageFixtures.freeze(page)
            defer { frozen.removeFromSuperview() }
            let data = try HostRender.png(of: page, size: HostRender.Device.iPhone.size, theme: host)
            XCTAssertGreaterThan(data.count, 5000, themeName)
            if let directory = HostRender.outputDirectory {
                _ = try HostRender.write(data, name: "p3-1-sync-pill-iphone-\(themeName)", to: directory)
            }
            written.append(themeName)
        }
        XCTAssertEqual(written, ["dark", "light"])
    }

    /// Lifts the pill above the terminal overlay for the render, and returns its
    /// frame in the page's coordinates.
    private func showOnTopOf(_ page: TerminalPageViewController, overlay: UIView) -> CGRect {
        let pill = page.replaySyncPill
        let frame = PageFixtures.frame(of: pill, in: page)
        pill.removeFromSuperview()
        pill.translatesAutoresizingMaskIntoConstraints = true
        pill.frame = frame
        page.view.addSubview(pill)
        pill.setNeedsLayout()
        pill.layoutIfNeeded()
        return frame
    }
}
#endif
