import Foundation
import ShinModels
import XCTest
@testable import Sessions

/// NR-99c: the hc notification startup (Dart `RemoteShellStartupCommand.build` → `attachCommand`,
/// lib/src/mosh_bootstrap.dart:177-179 and 214-236) and the detach tracker (lib/src/hc_notification.dart:80-92).
final class HcNotificationStartupTests: XCTestCase {
    private static func hint(_ event: String, windows: Bool = false) -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: .hc, name: "hc task", notificationEvent: event,
            notificationBinary: String(repeating: "a", count: 64), hcWindows: windows, displayName: "Project")
    }

    // Dart: 'hc notification startup uses only immutable Hook route' (flutter_test/hc_mobile_notification_test.dart:176)
    func testHcNotificationStartupUsesOnlyImmutableHookRoute() {
        let command = RemoteShellStartupCommand.build(
            remoteTarget: Self.hint("event"), configureTmux: true, workspacePath: "/wrong", hcDetachMarker: "marker")
        XCTAssertTrue(command.contains("attach-event"), command)
        XCTAssertFalse(command.contains("tmux"))
        XCTAssertFalse(command.contains("/wrong"))
        XCTAssertTrue(command.contains("printf %s"))
        XCTAssertFalse(command.contains("hc run"))
        XCTAssertNotEqual(command, "false", "a hint target must not start a shell that exits at once")
    }

    /// The marker follows the hook's attach, and the SSH shell stays (mosh_bootstrap.dart:231-236).
    func testHcHintStartupKeepsTheShellAndPrintsTheMarkerAfterTheAttach() throws {
        let command = RemoteShellStartupCommand.build(remoteTarget: Self.hint("ev-1"), hcDetachMarker: "m'k")
        let attach = try XCTUnwrap(command.range(of: "attach-event 'ev-1'"))
        let marker = try XCTUnwrap(command.range(of: "printf %s 'm'\\''k'"))
        XCTAssertLessThan(attach.lowerBound, marker.lowerBound)
        XCTAssertTrue(command.contains("$HOME/.shinphony-agent/shinphony-hook-\(String(repeating: "a", count: 64))"))
        XCTAssertTrue(command.hasSuffix("exec \"${SHELL:-/bin/sh}\" -l; }"))
    }

    /// Windows hosts: the same route through PowerShell (mosh_bootstrap.dart:214-221).
    func testHcHintStartupOnWindowsUsesPowerShell() {
        let command = RemoteShellStartupCommand.build(remoteTarget: Self.hint("ev-1", windows: true), hcDetachMarker: "m")
        XCTAssertTrue(command.hasPrefix("powershell"), command)
        XCTAssertNotEqual(command, "false")
    }

    /// A hint with a bad hook identity is refused (NotificationHook.command throws on a non-hash binary).
    func testHcHintWithABadBinaryIsRefused() {
        var target = Self.hint("ev-1")
        target.notificationBinary = "nothex"
        XCTAssertEqual(RemoteShellStartupCommand.build(remoteTarget: target, hcDetachMarker: "m"), "false")
    }

    // Dart: 'detach tracker handles fragmented markers without screen inference' (hc_mobile_notification_test.dart:189)
    func testDetachTrackerHandlesFragmentedMarkersWithoutScreenInference() {
        let tracker = HcAttachmentTracker(marker: "\u{1b}]9;nonce\u{07}")
        tracker.observe("[hc detached or unavailable]")
        XCTAssertTrue(tracker.active)
        tracker.observe("\u{1b}]9;no")
        tracker.observe("nce\u{07}")
        XCTAssertFalse(tracker.active)
    }
}
