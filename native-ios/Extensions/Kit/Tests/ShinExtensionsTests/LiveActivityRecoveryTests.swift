import Foundation
import ShinModels
import ShinNotify
import XCTest
@testable import ShinExtensions

/// Port of flutter_test/live_activity_recover_test.dart (iter-20261117-2330, TF 166): after a TestFlight update the
/// Live Activity stopped and opening the app did not bring it back. Invariants LA5-LA8 of
/// docs/design/state_invariants_20261117.md. The native relay client queues overlapping requests instead of
/// refusing them (M86), so the LA6 regression no longer reproduces: its port asserts the fixed behaviour.
final class LiveActivityRecoveryTests: XCTestCase {
    let host = LiveActivityHost(id: "host", name: "Mac mini")
    var relay: FakeRelay!
    var prefs: MemoryExtensionPreferences!
    var diagnostics: Locked<[LiveActivityDiagnostic]>!

    override func setUp() {
        relay = FakeRelay()
        prefs = MemoryExtensionPreferences()
        diagnostics = Locked([])
    }

    func preferences(followedOn: String? = nil, auto: Bool = true, sentToken: Character? = nil) async {
        await prefs.reset()
        await prefs.seed(
            auto: auto ? [host.id] : [], sentToken: sentToken.map { .times($0, 64) },
            followed: followedOn.map { "{\"hostId\":\"host\",\"appBuild\":\"\($0)\"}" }
        )
    }

    func recovery(_ native: FakeNative, client: TaskNotificationClient? = nil) -> LiveActivityRecovery {
        let log = diagnostics!
        return LiveActivityRecovery(
            bridge: native, relay: client ?? makeClient(relay), preferences: prefs,
            record: { diagnostic in log.mutate { $0.append(diagnostic) } }
        )
    }

    func testLA6SideBySideOnOneClientTheRestoreIsNoLongerRefused() async throws {
        let host = self.host
        await preferences(followedOn: "165", sentToken: "a")
        let native = FakeNative(build: "166", token: "b")
        relay.slow.value = true
        let client = makeClient(relay)
        let sync = LiveActivityStartSync(bridge: native, relayFor: { _ in client }, preferences: prefs)
        let follow = LiveActivityFollow(bridge: native, relay: client, preferences: prefs)
        async let tokenSent = sync.sync([host])
        async let restored = follow.restoreIfUpdated([host])
        let (sent, back) = await (tokenSent, restored)
        XCTAssertTrue(sent)
        XCTAssertEqual(back?.id, "host", "beginLiveActivity waits its turn instead of failing")
        XCTAssertEqual(native.starts, 1)
        XCTAssertEqual(native.stops, 0)
        XCTAssertEqual(native.phase, "ready")
        XCTAssertEqual(relay.peakInFlight, 1, "requests from one client never overlap (M86)")
    }

    func testLA6OnePassSendsTheTokenThenRestoresNothingIsRefused() async throws {
        await preferences(followedOn: "165", sentToken: "a")
        let native = FakeNative(build: "166", token: "b")
        relay.slow.value = true
        await recovery(native).run([host])
        XCTAssertEqual(native.phase, "ready")
        XCTAssertEqual(native.stops, 0)
        XCTAssertEqual(relay.lines, ["PUT /v1/live-activity/auto", "POST /v1/live-activity"])
        XCTAssertEqual(relay.calls.value.first?.body["startToken"], .string(.times("b", 64)))
        XCTAssertEqual(diagnostics.value, [.restored])
        let raw = try await prefs.followedRecord()
        let saved = try JSONSerialization.jsonObject(with: Data((raw ?? "").utf8)) as? [String: String]
        XCTAssertEqual(saved, ["hostId": "host", "appBuild": "166"])
    }

    func testLA6PassesNeverOverlapLaunchAndAnEarlyResume() async throws {
        let host = self.host
        await preferences(followedOn: "165", sentToken: "a")
        let native = FakeNative(build: "166", token: "b")
        relay.slow.value = true
        let flow = recovery(native)
        async let first: Void = flow.run([host])
        async let second: Void = flow.run([host])
        async let token: Void = flow.syncToken([host])
        _ = await (first, second, token)
        XCTAssertEqual(native.starts, 1)
        XCTAssertEqual(native.stops, 0)
        XCTAssertEqual(diagnostics.value, [.restored, .restoreShowing])
        XCTAssertEqual(relay.peakInFlight, 1)
    }

    func testLA7ALaunchInTheBackgroundCannotRestoreTheNextResumeDoes() async throws {
        await preferences(followedOn: "165", sentToken: "c")
        let native = FakeNative(build: "166")
        native.state.mutate { $0.foreground = false }
        let flow = recovery(native)
        await flow.run([host])
        XCTAssertEqual(native.phase, "off")
        XCTAssertEqual(diagnostics.value.first, .restoreFailed)
        native.state.mutate { $0.foreground = true }
        await flow.run([host])
        XCTAssertEqual(native.phase, "ready")
        XCTAssertEqual(diagnostics.value.last, .restored)
        await flow.run([host])
        XCTAssertEqual(native.starts, 1)
        XCTAssertEqual(diagnostics.value.last, .restoreShowing)
    }

    func testLA2NothingShownOnAnAutoPhoneTellsTheRelayAShownOrRestoredActivityDoesNot() async throws {
        await preferences(sentToken: "c")
        let native = FakeNative(build: "166")
        let flow = recovery(native)
        await flow.run([host])
        XCTAssertEqual(relay.calls.value, [
            Call(method: "PUT", path: "/v1/live-activity/auto", body: ["activityShown": .bool(false)]),
        ])
        XCTAssertEqual(diagnostics.value, [.restoreNoRecord, .relayCleared])
        relay.calls.value = []
        native.state.mutate { $0.phase = "ready" }
        await flow.run([host])
        XCTAssertTrue(relay.calls.value.isEmpty)
        await preferences(followedOn: "165", sentToken: "c")
        native.state.mutate { $0.phase = "off" }
        await flow.run([host])
        XCTAssertEqual(relay.lines, ["POST /v1/live-activity"])
    }

    func testLA8NoAutoHostLiveActivitiesOffOrAFailedReportNothingSentOrAQuietFailure() async throws {
        await preferences(auto: false)
        let native = FakeNative(build: "166")
        await recovery(native).run([host])
        XCTAssertTrue(relay.calls.value.isEmpty, "the relay row only matters to auto-start")
        await preferences(sentToken: "c")
        native.state.mutate { $0.enabled = false }
        await recovery(native).run([host])
        XCTAssertTrue(relay.calls.value.isEmpty)
        native.state.mutate { $0.enabled = true }
        let failing = FakeRelay()
        failing.fail.value = { _ in true }
        diagnostics.value = []
        await recovery(native, client: makeClient(failing)).run([host])
        XCTAssertEqual(diagnostics.value, [.restoreNoRecord, .relayClearFailed])
    }

    func testLA5TheSupportSummaryListsTheCodesAndNothingElse() {
        let log = LiveActivityDiagnosticLog()
        log.record(.restoreFailed)
        log.record(.relayCleared)
        XCTAssertEqual(log.codes, ["restore-failed", "relay-cleared"])
        for _ in 0..<20 { log.record(.restoreNoRecord) }
        XCTAssertEqual(log.codes.count, 12)
        XCTAssertEqual(Set(log.codes), ["restore-no-record"])
        log.clear()
        XCTAssertTrue(log.codes.isEmpty)
        XCTAssertEqual(LiveActivityDiagnostic.allCases.map(\.rawValue), [
            "restore-no-record", "restore-host-gone", "restore-status-failed", "restore-unavailable",
            "restore-showing", "restore-same-build", "restored", "restore-failed", "relay-cleared",
            "relay-clear-failed",
        ])
    }

    /// M86: the push-to-start token changes while a pass is still talking to the relay. The new token goes out in
    /// turn after the pass (never beside it), the restore is not refused, and the recorded token is the newest.
    func testM86ATokenChangeDuringAPassIsSentInTurnAndTheRestoreHolds() async throws {
        let host = self.host
        await preferences(followedOn: "165", sentToken: "a")
        let native = FakeNative(build: "166", token: "b")
        relay.slow.value = true
        let flow = recovery(native)
        let pass = Task { await flow.run([host]) }
        for _ in 0..<10_000 where relay.calls.value.isEmpty { await Task.yield() }
        XCTAssertFalse(relay.calls.value.isEmpty, "the pass reached the relay")
        native.state.mutate { $0.token = .times("e", 64) }
        await flow.syncToken([host])
        await pass.value
        XCTAssertEqual(relay.lines, [
            "PUT /v1/live-activity/auto", "POST /v1/live-activity", "PUT /v1/live-activity/auto",
        ])
        XCTAssertEqual(relay.calls.value.map { $0.body["startToken"] }, [
            .string(.times("b", 64)), nil, .string(.times("e", 64)),
        ])
        XCTAssertEqual(relay.peakInFlight, 1)
        XCTAssertEqual(native.starts, 1)
        XCTAssertEqual(native.stops, 0)
        XCTAssertEqual(diagnostics.value, [.restored])
        let recorded = try await prefs.sentStartToken()
        XCTAssertEqual(recorded, .times("e", 64))
    }
}
