import Foundation
import ShinModels
import ShinNotify
import XCTest
@testable import ShinExtensions

/// Port of flutter_test/live_activity_start_sync_test.dart (TF 152): the push-to-start token is sent on every launch
/// and resume, once per token, for every host whose "Show automatically" is on.
final class LiveActivityStartSyncTests: XCTestCase {
    var relay: FakeRelay!
    var prefs: MemoryExtensionPreferences!

    override func setUp() {
        relay = FakeRelay()
        prefs = MemoryExtensionPreferences()
    }

    func sync(_ native: FakeNative, client: TaskNotificationClient? = nil) -> LiveActivityStartSync {
        let client = client ?? makeClient(relay)
        return LiveActivityStartSync(bridge: native, relayFor: { _ in client }, preferences: prefs)
    }

    func testAChangedTokenIsSentOnceAndNotAgain() async throws {
        await prefs.seed(auto: ["host"], sentToken: .times("a", 64))
        let native = statusOnly(token: "b")
        let flow = sync(native)
        let sent = await flow.sync([LiveActivityHost(id: "host", name: "Mac mini")])
        XCTAssertTrue(sent)
        XCTAssertEqual(relay.calls.value, [Call(method: "PUT", path: "/v1/live-activity/auto", body: [
            "hostId": .string("host"), "enabled": .bool(true), "hostName": .string("Mac mini"),
            "startToken": .string(.times("b", 64)), "prefix": .string(NotificationLane.testflight.pathPrefix),
        ])])
        let recorded = try await prefs.sentStartToken()
        XCTAssertEqual(recorded, .times("b", 64))
        /// The next launch: same token, nothing to send.
        let again = await flow.sync([LiveActivityHost(id: "host", name: "Mac mini")])
        XCTAssertFalse(again)
        XCTAssertEqual(relay.calls.value.count, 1)
    }

    func testAnUnchangedTokenSendsNothingAndAsksNativeOnce() async throws {
        await prefs.seed(auto: ["host"], sentToken: .times("a", 64))
        let native = statusOnly(token: "a")
        let sent = await sync(native).sync([LiveActivityHost(id: "host", name: "M")])
        XCTAssertFalse(sent)
        XCTAssertTrue(relay.calls.value.isEmpty)
        XCTAssertEqual(native.reads, 1)
    }

    func testShowAutomaticallyOffNothingIsSentNativeIsNotAsked() async throws {
        let native = statusOnly(token: "b")
        let sent = await sync(native).sync([LiveActivityHost(id: "host", name: "Mac mini")])
        XCTAssertFalse(sent)
        XCTAssertTrue(relay.calls.value.isEmpty)
        XCTAssertEqual(native.reads, 0, "no opted-in host, no native round-trip")
    }

    func testNoStartTokenYetNothingIsSentAndNothingIsRecorded() async throws {
        await prefs.seed(auto: ["host"])
        let sent = await sync(statusOnly(token: nil)).sync([LiveActivityHost(id: "host", name: "Mac mini")])
        XCTAssertFalse(sent)
        XCTAssertTrue(relay.calls.value.isEmpty)
        let recorded = try await prefs.sentStartToken()
        XCTAssertNil(recorded)
    }

    func testEveryOptedInHostGetsTheTokenTheOthersAreLeftAlone() async throws {
        await prefs.seed(auto: ["first", "second"])
        let sent = await sync(statusOnly(token: "c")).sync([
            LiveActivityHost(id: "first", name: "Mac mini"),
            LiveActivityHost(id: "quiet", name: "Home Lab"),
            LiveActivityHost(id: "second", name: "Studio"),
        ])
        XCTAssertTrue(sent)
        XCTAssertEqual(relay.calls.value.map { $0.body["hostId"] }, [.string("first"), .string("second")])
        XCTAssertEqual(Set(relay.calls.value.compactMap { $0.body["startToken"] }.map { "\($0)" }),
                       ["\(JSONValue.string(.times("c", 64)))"])
    }

    func testAFailingHostKeepsTheTokenUnsentSoTheNextResumeRetries() async throws {
        await prefs.seed(auto: ["first", "second"])
        relay.fail.value = { $0.body?["hostId"] == .string("second") }
        let sent = await sync(statusOnly(token: "d")).sync([
            LiveActivityHost(id: "first", name: "Mac mini"),
            LiveActivityHost(id: "second", name: "Studio"),
        ])
        XCTAssertTrue(sent)
        XCTAssertEqual(relay.calls.value.count, 1)
        let recorded = try await prefs.sentStartToken()
        XCTAssertNil(recorded, "a partial pass is not recorded as done")
    }
}
