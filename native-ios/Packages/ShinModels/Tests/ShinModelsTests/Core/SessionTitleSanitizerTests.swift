import Foundation
import ShinModels
import XCTest

final class SessionTitleSanitizerTests: XCTestCase {
    func testSanitizeStripsControlAndBidiCharsAndRejectsEmptyResults() {
        XCTAssertEqual(SessionTitleSanitizer.sanitize("  Deploy API  "), "Deploy API")
        XCTAssertEqual(SessionTitleSanitizer.sanitize("A\u{0007}\u{202E}B\nC\t"), "ABC")
        XCTAssertNil(SessionTitleSanitizer.sanitize("\u{202E}\u{2066}\u{2069}\u{0007}\u{001B}"))
        XCTAssertNil(SessionTitleSanitizer.sanitize("   \r\n\t  "))
        XCTAssertEqual(SessionTitleSanitizer.sanitize(String(repeating: "x", count: 150))?.count, 120)
    }

    func testCustomTitleLookupMatchesPartialIncarnationsAndRejectsMismatches() {
        let tmuxFull = RemoteSessionTarget(manager: .tmux, name: "work", sessionId: "$1", serverPid: 100, sessionCreated: 500)
        let tmuxDiff = RemoteSessionTarget(manager: .tmux, name: "work", sessionId: "$1", serverPid: 100, sessionCreated: 999)
        let tmuxPartialKey = RemoteSessionTarget(manager: .tmux, name: "work", sessionId: "$1", serverPid: 100).withoutNotification().identity

        XCTAssertEqual(SessionTitleSanitizer.customTitle(for: tmuxFull, in: [tmuxPartialKey: "Partial Tmux"]), "Partial Tmux")
        XCTAssertEqual(SessionTitleSanitizer.customTitle(for: tmuxFull, in: ["tmux:work": "Legacy Tmux"]), "Legacy Tmux")
        XCTAssertEqual(
            SessionTitleSanitizer.customTitle(for: tmuxFull, in: [tmuxFull.withoutNotification().identity: "Exact", "tmux:work": "Legacy"]),
            "Exact"
        )
        XCTAssertNil(SessionTitleSanitizer.customTitle(for: tmuxDiff, in: [tmuxFull.withoutNotification().identity: "Other Incarnation"]))

        let hcFull = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "core-a", hcCreatedMs: 1_000, hcSession: "default")
        let hcRecreated = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "core-a", hcCreatedMs: 2_000, hcSession: "default")
        let hcPartial = RemoteSessionTarget(manager: .hc, name: "t1", hcSession: "default").withoutNotification().identity
        XCTAssertEqual(SessionTitleSanitizer.customTitle(for: hcFull, in: [hcPartial: "Push Alias"]), "Push Alias")
        XCTAssertEqual(SessionTitleSanitizer.customTitle(for: hcFull, in: ["hc:t1": "Legacy HC"]), "Legacy HC")
        XCTAssertNil(SessionTitleSanitizer.customTitle(for: hcRecreated, in: [hcFull.withoutNotification().identity: "Old HC"]))

        let hcWithSocket = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "core-a", hcCreatedMs: 1_000, hcSocket: "/tmp/hc.sock", hcSession: "default")
        let hcNoSocket = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "core-a", hcCreatedMs: 1_000, hcSocket: nil, hcSession: "default")
        XCTAssertEqual(
            SessionTitleSanitizer.customTitle(for: hcWithSocket, in: [hcNoSocket.withoutNotification().identity: "Socketless Alias"]),
            "Socketless Alias"
        )
        XCTAssertEqual(
            SessionTitleSanitizer.customTitle(for: hcNoSocket, in: [hcWithSocket.withoutNotification().identity: "Socketed Alias"]),
            "Socketed Alias"
        )
        let hcDiffSocket = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "core-a", hcCreatedMs: 1_000, hcSocket: "/tmp/other.sock", hcSession: "default")
        XCTAssertNil(SessionTitleSanitizer.customTitle(for: hcDiffSocket, in: [hcWithSocket.withoutNotification().identity: "Wrong Socket"]))
    }
}
