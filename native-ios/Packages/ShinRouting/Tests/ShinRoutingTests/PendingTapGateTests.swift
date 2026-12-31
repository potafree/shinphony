import Foundation
import XCTest
@testable import ShinRouting

/// The reducer for a tap that arrives while the phone is locked or the app is still connecting: kept, applied once
/// when the app is ready, never twice. Ports the decision half of flutter_test/task_tap_cold_start_test.dart.
final class PendingTapGateTests: XCTestCase {
    static var waiting: PushTap { PushTap.parse(TapFixtures.localWaiting)! }
    static var autoStarted: PushTap { PushTap.parse(TapFixtures.autoStarted)! }

    /// Cold start: the tap arrives before the workspace exists (phase connecting), and the list it decides is shown
    /// once the shell is ready.
    func testColdStartTapShowsTheSessionListOnceTheShellIsReady() {
        for (label, tap) in [("waiting", Self.waiting), ("push-to-start", Self.autoStarted)] {
            var gate = PendingTapGate()
            XCTAssertNil(gate.receive(token: "launch", tap: tap, phase: .connecting), "\(label): kept, not applied")
            XCTAssertEqual(gate.pending?.tap, tap, label)
            let applied = gate.phaseChanged(.ready)
            XCTAssertEqual(applied?.tap, tap, label)
            XCTAssertEqual(decideTap(applied!.tap, plan: nil).kind, .serverList, "\(label): the session list")
            XCTAssertNil(gate.phaseChanged(.ready), "\(label): never twice")
        }
    }

    /// Warm start: the app is ready, the tap applies at once and decides the same list as a cold one (D5).
    func testWarmStartTapShowsTheSessionListAtOnce() {
        for (label, tap) in [("waiting", Self.waiting), ("push-to-start", Self.autoStarted)] {
            var gate = PendingTapGate()
            let applied = gate.receive(token: "warm", tap: tap, phase: .ready)
            XCTAssertEqual(applied?.tap, tap, label)
            XCTAssertNil(gate.pending)
            XCTAssertEqual(decideTap(applied!.tap, plan: nil), decideTap(tap, plan: nil), label)
        }
    }

    /// A pending list survives while the workspace is not built (locked, then connecting), and is applied once.
    func testPendingListSurvivesWhileTheWorkspaceIsNotBuilt() {
        var gate = PendingTapGate()
        XCTAssertNil(gate.receive(token: "t1", tap: Self.waiting, phase: .locked))
        XCTAssertNil(gate.phaseChanged(.connecting), "unlocked but not connected: still kept")
        XCTAssertNotNil(gate.pending)
        XCTAssertNil(gate.phaseChanged(.locked))
        XCTAssertEqual(gate.phaseChanged(.ready)?.token, "t1")
        XCTAssertNil(gate.pending)
    }

    func testTheSameDeliveryIsNeverAppliedTwice() {
        var gate = PendingTapGate()
        XCTAssertNotNil(gate.receive(token: "d1", tap: Self.waiting, phase: .ready))
        XCTAssertNil(gate.receive(token: "d1", tap: Self.waiting, phase: .ready), "launch options + didReceive")
        XCTAssertNil(gate.receive(token: "d2", tap: Self.waiting, phase: .locked))
        XCTAssertNil(gate.receive(token: "d2", tap: Self.waiting, phase: .locked), "a repeated delivery is not queued")
        XCTAssertEqual(gate.phaseChanged(.ready)?.token, "d2")
        XCTAssertNil(gate.receive(token: "d2", tap: Self.waiting, phase: .ready))
    }

    func testALaterTapWhileLockedReplacesTheEarlierOne() {
        var gate = PendingTapGate()
        XCTAssertNil(gate.receive(token: "old", tap: Self.waiting, phase: .locked))
        XCTAssertNil(gate.receive(token: "new", tap: Self.autoStarted, phase: .locked))
        XCTAssertEqual(gate.superseded, ["old"], "the user's last tap is the intent; the earlier one is dropped")
        XCTAssertEqual(gate.phaseChanged(.ready)?.token, "new")
        XCTAssertNil(gate.receive(token: "old", tap: Self.waiting, phase: .ready), "a dropped tap never comes back")
    }
}
