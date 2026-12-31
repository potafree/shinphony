import Foundation
import ShinModels
import ShinNotify
import XCTest
@testable import ShinExtensions

/// Port of flutter_test/live_activity_follow_test.dart (round-01 review P1-1, TF 152). iOS ends an app's Live
/// Activities when the app updates; the phone restores the one the user had chosen, once, when the build it runs
/// is not the build that followed it.
final class LiveActivityFollowTests: XCTestCase {
    var relay: FakeRelay!
    var prefs: MemoryExtensionPreferences!

    override func setUp() {
        relay = FakeRelay()
        prefs = MemoryExtensionPreferences()
    }

    func follow(_ native: FakeNative) -> LiveActivityFollow {
        LiveActivityFollow(bridge: native, relay: makeClient(relay), preferences: prefs)
    }

    func record() async throws -> [String: String]? {
        guard let raw = try await prefs.followedRecord() else { return nil }
        return try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: String]
    }

    func storeRecord(_ hostId: String, _ build: String) async throws {
        try await prefs.setFollowedRecord("{\"hostId\":\"\(hostId)\",\"appBuild\":\"\(build)\"}")
    }

    let host = LiveActivityHost(id: "host", name: "Mac mini")

    func testFollowingRecordsTheHostAndTheBuildItWasFollowedOn() async throws {
        let native = FakeNative(build: "152")
        _ = try await follow(native).follow(host, build: "152")
        XCTAssertEqual(native.starts, 1)
        XCTAssertEqual(native.binds, 1)
        let saved = try await record()
        XCTAssertEqual(saved, ["hostId": "host", "appBuild": "152"])
        XCTAssertEqual(relay.calls.value.map(\.path), ["/v1/live-activity"], "one ticket request, nothing else")
    }

    func testAnAppUpdateRestoresTheFollowedActivityOnce() async throws {
        try await storeRecord("host", "151")
        let native = FakeNative(build: "152")
        let flow = follow(native)
        let restored = await flow.restoreIfUpdated([host])
        XCTAssertEqual(restored?.id, "host")
        XCTAssertEqual(native.starts, 1, "the activity comes back by itself")
        XCTAssertEqual(native.binds, 1)
        let saved = try await record()
        XCTAssertEqual(saved, ["hostId": "host", "appBuild": "152"])
        /// The next launch runs the same build: nothing to restore.
        let again = await flow.restoreIfUpdated([host])
        XCTAssertNil(again)
        XCTAssertEqual(native.starts, 1)
    }

    func testTheSameBuildIsLeftAloneTheUserMayHaveEndedIt() async throws {
        try await storeRecord("host", "152")
        let native = FakeNative(build: "152")
        let restored = await follow(native).restoreIfUpdated([host])
        XCTAssertNil(restored)
        XCTAssertEqual(native.starts, 0)
    }

    func testNothingFollowedNothingHappens() async throws {
        let native = FakeNative(build: "152")
        let restored = await follow(native).restoreIfUpdated([host])
        XCTAssertNil(restored)
        XCTAssertEqual(native.starts, 0)
    }

    func testAnActivityThatIsAlreadyRunningIsNotReplaced() async throws {
        try await storeRecord("host", "151")
        let native = FakeNative(build: "152", phase: "ready", hostId: "other", activityId: "running")
        let restored = await follow(native).restoreIfUpdated([host, LiveActivityHost(id: "other", name: "Studio")])
        XCTAssertNil(restored)
        XCTAssertEqual(native.starts, 0)
        let saved = try await record()
        XCTAssertEqual(saved, ["hostId": "host", "appBuild": "151"])
    }

    func testAnExplicitStopForgetsTheRecord() async throws {
        let native = FakeNative(build: "152")
        let flow = follow(native)
        _ = try await flow.follow(host, build: "152")
        try await flow.stop("activity-1")
        XCTAssertEqual(native.stops, 1)
        let saved = try await record()
        XCTAssertNil(saved)
        XCTAssertEqual(relay.lines, ["POST /v1/live-activity", "DELETE /v1/live-activity"])
    }

    func testAHostThatNoLongerExistsForgetsTheRecord() async throws {
        try await storeRecord("gone", "151")
        let native = FakeNative(build: "152")
        let restored = await follow(native).restoreIfUpdated([host])
        XCTAssertNil(restored)
        XCTAssertEqual(native.starts, 0)
        let saved = try await record()
        XCTAssertNil(saved)
    }

    func testAFailedRestoreLeavesTheRecordForTheNextLaunch() async throws {
        try await storeRecord("host", "151")
        let native = FakeNative(build: "152")
        native.state.mutate { $0.failStart = true }
        let restored = await follow(native).restoreIfUpdated([host])
        XCTAssertNil(restored)
        let saved = try await record()
        XCTAssertEqual(saved, ["hostId": "host", "appBuild": "151"])
    }

    func testTheTileAndTheRestoreUseTheSameFlowOneTicketNoExtraCall() async throws {
        try await storeRecord("host", "151")
        let native = FakeNative(build: "152")
        let flow = follow(native)
        _ = await flow.restoreIfUpdated([host])
        XCTAssertEqual(relay.lines, ["POST /v1/live-activity"], "start, one ticket request, bind - nothing else")
        XCTAssertTrue(relay.calls.value.filter { $0.path == "/v1/live-activity/auto" }.isEmpty)
        relay.calls.value = []
        _ = try await flow.follow(LiveActivityHost(id: "other", name: "Studio"), build: "152")
        XCTAssertEqual(relay.lines, ["POST /v1/live-activity"])
    }

    /// Beyond the Dart file: the ticket is bound with the client's own lane prefix, and a failed bind ends the
    /// activity locally and at the relay and records nothing.
    func testAFailedFollowEndsWhatItCreatedAndRecordsNothing() async throws {
        let native = FakeNative(build: "152")
        relay.fail.value = { $0.method == "POST" }
        let flow = follow(native)
        do {
            _ = try await flow.follow(host, build: "152")
            XCTFail("expected the ticket request to fail")
        } catch {}
        XCTAssertEqual(native.starts, 1)
        XCTAssertEqual(native.stops, 1)
        XCTAssertEqual(relay.lines, ["DELETE /v1/live-activity"])
        let saved = try await record()
        XCTAssertNil(saved)
    }
}
