import Foundation
import XCTest
@testable import Sessions

final class TmuxAttachTests: XCTestCase {
    func testClassifyAttachAttachedOnExitZero() {
        XCTAssertEqual(
            TmuxAttachOutcome.classify(exitCode: 0, stderr: ""), .attached)
    }

    func testClassifyAttachNoServer() {
        XCTAssertEqual(
            TmuxAttachOutcome.classify(
                exitCode: 1, stderr: "no server running on /tmp/tmux-501/default\n"),
            .noServer)
    }

    func testClassifyAttachSessionMissing() {
        XCTAssertEqual(
            TmuxAttachOutcome.classify(
                exitCode: 1, stderr: "can't find session: nope\n"),
            .sessionMissing)
    }

    func testClassifyAttachRefusedNotInstalled() {
        XCTAssertEqual(
            TmuxAttachOutcome.classify(
                exitCode: 127, stderr: "/bin/sh: tmux: command not found\n"),
            .refused(.notInstalled))
    }

    func testClassifyAttachRefusedNested() {
        XCTAssertEqual(
            TmuxAttachOutcome.classify(
                exitCode: 1,
                stderr: "tmux: sessions should be nested with care, unset $TMUX to force\n"),
            .refused(.nested))
    }

    func testClassifyAttachRefusedPermission() {
        XCTAssertEqual(
            TmuxAttachOutcome.classify(
                exitCode: 1, stderr: "open terminal failed: Permission denied\n"),
            .refused(.permissionDenied))
    }

    func testClassifyAttachRefusedOtherKeepsBoundedMessage() {
        let stderr = "weird failure " + String(repeating: "x", count: 300) + "\nsecond line"
        let outcome = TmuxAttachOutcome.classify(exitCode: 2, stderr: stderr)
        guard case .refused(.other(let message)) = outcome else {
            return XCTFail("expected refused.other, got \(outcome)")
        }
        XCTAssertLessThanOrEqual(message.count, 160)
        XCTAssertFalse(message.contains("\n"))
        XCTAssertTrue(message.hasPrefix("weird failure"))
    }

    func testAttachCommandForTargetWithSessionIdUsesId() throws {
        let listed = TmuxProvider.parseSessions(
            "work\(TmuxProvider.fieldMarker)0\(TmuxProvider.fieldMarker)1"
                + "\(TmuxProvider.fieldMarker)$7\(TmuxProvider.fieldMarker)9"
                + "\(TmuxProvider.fieldMarker)5\(TmuxProvider.fieldMarker)/tmp")
        let target = try XCTUnwrap(listed.first)
        var withEvent = target
        withEvent.notificationEvent = "evt_1"
        withEvent.notificationBinary = String(repeating: "a", count: 64)
        let command = try TmuxProvider.attachCommand(for: withEvent)
        XCTAssertTrue(command.contains("attach-session -t '$7'"), command)
        XCTAssertTrue(command.contains("exec tmux"))
    }

    func testAttachObserverTargetOutputMeansAttachedMarkersAreNotOutput() {
        let observer = TmuxAttachOutcomeObserver()
        observer.observe("\u{1b}]9;tty=/dev/ttys001\u{7}")
        XCTAssertFalse(observer.settled)
        observer.observe("\u{1b}]9;shinphony-attach-refused=agent_exited\u{7}")
        XCTAssertFalse(observer.settled)
        observer.observe("\u{1b}[?1049h")
        XCTAssertTrue(observer.settled)
        XCTAssertFalse(observer.gone)
        XCTAssertEqual(observer.refusal, "agent_exited")
        XCTAssertEqual(observer.result, .attached)
    }

    func testAttachObserverMarkerSplitAcrossChunks() {
        let observer = TmuxAttachOutcomeObserver()
        observer.observe("\u{1b}]9;shinphony-at")
        XCTAssertFalse(observer.settled)
        observer.observe("tach-gone\u{7}")
        XCTAssertTrue(observer.settled)
        XCTAssertTrue(observer.gone)
        XCTAssertEqual(observer.result, .sessionMissing)
    }

    func testAttachObserverHookReasonWinsJunkDropped() {
        let observer = TmuxAttachOutcomeObserver()
        observer.observe("\u{1b}]9;shinphony-attach-refused=pane_gone\u{7}")
        observer.observe("\u{1b}]9;shinphony-attach-refused=exit_3\u{7}")
        XCTAssertEqual(observer.refusal, "pane_gone")
        let junk = TmuxAttachOutcomeObserver()
        junk.observe("\u{1b}]9;shinphony-attach-refused=/home/me secret\u{7}")
        XCTAssertNil(junk.refusal)
    }

    func testAttachTraceRecordRefusalRetry() {
        let observer = TmuxAttachOutcomeObserver()
        observer.observe("\u{1b}]9;shinphony-attach-refused=agent_exited\u{7}\u{1b}[H")
        let record = TmuxProvider.attachTraceRecord(observer)
        XCTAssertEqual(record?.step, "connect")
        XCTAssertEqual(record?.reason, "connect.attach_refused")
        XCTAssertEqual(record?.outcome, "retry")
        XCTAssertEqual(record?.mux, "tmux")
        XCTAssertEqual(record?.refusal, "agent_exited")
        XCTAssertEqual(record?.gone, false)
    }

    func testAttachTraceRecordGoneFailPlainAttachNothing() {
        let gone = TmuxAttachOutcomeObserver()
        gone.observe("\u{1b}]9;shinphony-attach-refused=pane_gone\u{7}")
        gone.observe(TmuxProvider.attachGoneMarker)
        XCTAssertEqual(TmuxProvider.attachTraceRecord(gone)?.outcome, "fail")
        let plain = TmuxAttachOutcomeObserver()
        plain.observe("\u{1b}[?1049h")
        XCTAssertNil(TmuxProvider.attachTraceRecord(plain))
    }
}
