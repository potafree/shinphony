import Foundation
import ShinTrace
import XCTest
@testable import SettingsUI

@MainActor
final class SupportDiagnosticsModelTests: XCTestCase {
    func testSummaryIsAllowlistedJsonAcrossAllCategories() throws {
        let diagnostics = SupportDiagnostics(platform: "ios", buildMode: "debug")
        diagnostics.record(.ssh, .connected)
        diagnostics.record(.http, .failed)
        let attempt = diagnostics.beginSshAttempt()
        diagnostics.recordSsh(attempt, stage: .authenticated, role: .target)
        diagnostics.recordPairing(.noSecureEnclave)
        diagnostics.recordHook(.noRegistry)
        diagnostics.recordLiveActivity(.restored)

        let text = diagnostics.summary()
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(object["format"] as? String, "shinphony-support-v1")
        XCTAssertEqual(object["platform"] as? String, "ios")
        XCTAssertEqual(object["buildMode"] as? String, "debug")
        let events = try XCTUnwrap(object["events"] as? [[String: String]])
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0]["area"], "ssh")
        XCTAssertEqual(events[0]["state"], "connected")
        let ssh = try XCTUnwrap(object["sshAttempts"] as? [[String: Any]])
        XCTAssertEqual(ssh.count, 1)
        XCTAssertEqual(ssh[0]["attempt"] as? Int, 1)
        XCTAssertEqual(ssh[0]["stage"] as? String, "authenticated")
        XCTAssertEqual(ssh[0]["role"] as? String, "target")
        XCTAssertEqual(object["pairingFailures"] as? [String], ["noSecureEnclave"])
        XCTAssertEqual(object["hookChecks"] as? [String], ["no-registry"])
        XCTAssertEqual(object["liveActivity"] as? [String], ["restored"])

        diagnostics.clear()
        let cleared = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(diagnostics.summary().utf8)) as? [String: Any])
        XCTAssertEqual((cleared["events"] as? [Any])?.count, 0)
        XCTAssertEqual((cleared["sshAttempts"] as? [Any])?.count, 0)
        XCTAssertEqual((cleared["pairingFailures"] as? [Any])?.count, 0)
        XCTAssertEqual((cleared["hookChecks"] as? [Any])?.count, 0)
        XCTAssertEqual((cleared["liveActivity"] as? [Any])?.count, 0)
    }

    func testSummaryContainsNoHostnamesUsernamesRemotePathsOrTerminalText() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let trace = TapTrace(clock: { now })
        let secrets = [
            "secret-host.local",
            "alice",
            "/Users/alice/private/notes.txt",
            "printenv SSH_AUTH_SOCK",
        ]
        trace.record(
            .tapNotification,
            event: secrets[0],
            session: secrets[2],
            data: [
                "host": .string(secrets[0]),
                "username": .string(secrets[1]),
                "path": .string(secrets[2]),
                "terminal": .string(secrets[3]),
            ])
        let diagnostics = SupportDiagnostics(platform: "ios", buildMode: "release")
        diagnostics.record(.ssh, .connected)
        diagnostics.recordSsh(1, stage: .reading, role: .jump)
        diagnostics.recordPairing(.unverifiedRelease)
        diagnostics.recordHook(.statusFailed)
        diagnostics.recordLiveActivity(.restoreStatusFailed)

        let text = diagnostics.summary(trace: trace, window: .all)
        for secret in secrets {
            XCTAssertFalse(text.contains(secret), "leaked \(secret) in \(text)")
        }
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let traceInfo = try XCTUnwrap(object["trace"] as? [String: Any])
        XCTAssertEqual(traceInfo["window"] as? String, "Everything")
        XCTAssertEqual(traceInfo["steps"] as? Int, 1)
        XCTAssertEqual(traceInfo["taps"] as? Int, 1)
        let keys = Set(object.keys)
        XCTAssertEqual(keys, [
            "format", "platform", "buildMode", "sshAttempts", "events",
            "pairingFailures", "hookChecks", "liveActivity", "trace",
        ])
    }

    func testTraceWindowCountsOnlyRecordsInsideTheWindow() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let trace = TapTrace(clock: { now })
        trace.record(.appLaunched)
        let old = now.addingTimeInterval(-3600)
        let oldTrace = TapTrace(clock: { old })
        oldTrace.record(.tapNotification, event: "event-old")
        let records = trace.records
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(TapTraceWindow.recent.records(in: trace).count, 1)
        XCTAssertEqual(TapTraceWindow.day.records(in: trace).count, 1)
        XCTAssertEqual(TapTraceWindow.all.records(in: trace).count, 1)
        XCTAssertEqual(TapTraceWindow.recent.since, 30 * 60)
        XCTAssertEqual(TapTraceWindow.day.since, 24 * 3_600)
        XCTAssertNil(TapTraceWindow.all.since)
    }
}
