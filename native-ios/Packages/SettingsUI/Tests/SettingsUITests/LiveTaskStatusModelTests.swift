import Foundation
import XCTest
@testable import SettingsUI

private struct LiveTaskTestFailure: Error {}

@MainActor
final class FakeLiveActivityBridge: LiveTaskActivityBridging {
    var value: LiveTaskActivityState
    var starts = 0
    var stops = 0
    var settings = 0
    var bindFails = false
    var stopFails = false
    var nextId = "id"

    init(_ value: LiveTaskActivityState = LiveTaskActivityState()) {
        self.value = value
    }

    func status() async throws -> LiveTaskActivityState { value }

    func start(hostId: String, hostName: String) async throws -> String {
        starts += 1
        value.activityId = nextId
        value.hostId = hostId
        value.hostName = hostName
        value.phase = "starting"
        return nextId
    }

    func bind(activityId: String, ticket: String, prefix: String) async throws {
        if bindFails { throw LiveTaskTestFailure() }
        value.activityId = activityId
        value.phase = "ready"
    }

    func stop(activityId: String) async throws {
        stops += 1
        if stopFails { throw LiveTaskTestFailure() }
        value.activityId = nil
        value.hostId = nil
        value.hostName = nil
        value.phase = "off"
    }

    func openSettings() async throws {
        settings += 1
    }
}

@MainActor
final class FakeLiveActivityRelay: LiveTaskRelaying {
    var pathPrefix = "/invite/test"
    private(set) var calls: [String] = []
    private(set) var autoRequests: [LiveActivityAutoRequest] = []
    var beginFails = false

    func beginLiveActivity(hostId: String, activityId: String) async throws -> String {
        calls.append("POST /v1/live-activity")
        if beginFails { throw LiveTaskTestFailure() }
        return "ticket"
    }

    func endLiveActivity(_ activityId: String) async throws {
        calls.append("DELETE /v1/live-activity")
    }

    func setAutoLiveActivity(_ request: LiveActivityAutoRequest) async throws {
        calls.append("PUT /v1/live-activity/auto")
        autoRequests.append(request)
    }
}

@MainActor
final class LiveTaskStatusModelTests: XCTestCase {
    private let token64 = String(repeating: "c", count: 64)
    private let token64b = String(repeating: "b", count: 64)

    private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
        for _ in 0..<1000 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        XCTFail("condition never met")
    }

    func testHiddenBelowIOS17P2ManualFollowOnly() async {
        let bridge = FakeLiveActivityBridge(
            LiveTaskActivityState(supported: true, enabled: true))
        let model = LiveTaskStatusModel(
            hostId: "host", hostName: "Home Lab", canStart: true,
            bridge: bridge, relay: FakeLiveActivityRelay(),
            store: MemoryLiveTaskStatusStore())
        await model.refresh()
        XCTAssertTrue(model.isVisible)
        XCTAssertFalse(model.showsAutoSwitch)
        XCTAssertEqual(model.toggleTitle, "Show on Lock Screen")
    }

    func testOnSendsStartTokenLaneAndCleanHostNameOffNeedsNoToken() async {
        let bridge = FakeLiveActivityBridge(
            LiveTaskActivityState(
                supported: true, enabled: true, phase: "off",
                pushToStart: true, startToken: token64))
        let relay = FakeLiveActivityRelay()
        let store = MemoryLiveTaskStatusStore()
        let model = LiveTaskStatusModel(
            hostId: "host", hostName: "Mac\nmini", canStart: true,
            bridge: bridge, relay: relay, store: store)
        await model.refresh()
        XCTAssertFalse(store.autoOn(hostId: "host"))

        await model.setAuto(true)
        let on = try? XCTUnwrap(relay.autoRequests.last)
        XCTAssertEqual(on?.hostId, "host")
        XCTAssertEqual(on?.enabled, true)
        XCTAssertEqual(on?.hostName, "Mac mini")
        XCTAssertEqual(on?.startToken, token64)
        XCTAssertEqual(on?.prefix, relay.pathPrefix)
        XCTAssertTrue(model.autoOn)
        XCTAssertTrue(store.autoOn(hostId: "host"))
        let sentToken = await store.sentStartToken()
        XCTAssertEqual(sentToken, token64)

        await model.setAuto(false)
        let off = try? XCTUnwrap(relay.autoRequests.last)
        XCTAssertEqual(off?.hostId, "host")
        XCTAssertEqual(off?.enabled, false)
        XCTAssertNil(off?.hostName)
        XCTAssertNil(off?.startToken)
        XCTAssertNil(off?.prefix)
        XCTAssertFalse(model.autoOn)
        XCTAssertFalse(store.autoOn(hostId: "host"))
    }

    func testNoStartTokenYetSaysSoStaysOffSendsNothing() async {
        let bridge = FakeLiveActivityBridge(
            LiveTaskActivityState(
                supported: true, enabled: true, phase: "off", pushToStart: true))
        let relay = FakeLiveActivityRelay()
        let store = MemoryLiveTaskStatusStore()
        let model = LiveTaskStatusModel(
            hostId: "host", hostName: "Home Lab", canStart: true,
            bridge: bridge, relay: relay, store: store)
        await model.refresh()
        await model.setAuto(true)
        XCTAssertEqual(model.error, "Not ready yet. Try again in a moment.")
        XCTAssertFalse(model.autoOn)
        XCTAssertTrue(relay.autoRequests.isEmpty)
    }

    func testRotatedStartTokenIsSentAgainOnce() async {
        let bridge = FakeLiveActivityBridge(
            LiveTaskActivityState(
                supported: true, enabled: true, phase: "off",
                pushToStart: true, startToken: token64b))
        let relay = FakeLiveActivityRelay()
        let store = MemoryLiveTaskStatusStore()
        await store.setAuto(hostId: "host", on: true)
        await store.setSentStartToken(token64)
        let model = LiveTaskStatusModel(
            hostId: "host", hostName: "Home Lab", canStart: true,
            bridge: bridge, relay: relay, store: store)
        await model.refresh()
        XCTAssertEqual(relay.autoRequests.count, 1)
        XCTAssertEqual(relay.autoRequests.first?.startToken, token64b)
        await model.refresh()
        XCTAssertEqual(relay.autoRequests.count, 1)
    }

    func testNativeChangeReachesATileRebuiltWithANewKey() async {
        let center = LiveTaskStatusCenter()
        let firstBridge = FakeLiveActivityBridge(
            LiveTaskActivityState(
                supported: true, enabled: true, activityId: "id", hostId: "host",
                hostName: "Home Lab", phase: "starting"))
        let firstRelay = FakeLiveActivityRelay()
        var first: LiveTaskStatusModel? = LiveTaskStatusModel(
            hostId: "host", hostName: "Home Lab", canStart: true,
            bridge: firstBridge, relay: firstRelay,
            store: MemoryLiveTaskStatusStore(), center: center)
        await first?.refresh()
        XCTAssertEqual(first?.status.phase, "starting")

        let secondBridge = FakeLiveActivityBridge(
            LiveTaskActivityState(
                supported: true, enabled: true, activityId: "id", hostId: "host",
                hostName: "Home Lab", phase: "starting"))
        let second = LiveTaskStatusModel(
            hostId: "host", hostName: "Home Lab", canStart: true,
            bridge: secondBridge, relay: FakeLiveActivityRelay(),
            store: MemoryLiveTaskStatusStore(), center: center)
        await second.refresh()
        first = nil

        secondBridge.value = LiveTaskActivityState(
            supported: true, enabled: true, activityId: "id", hostId: "host",
            hostName: "Home Lab", phase: "ready")
        center.changed()
        await waitUntil { second.status.phase == "ready" }
        XCTAssertEqual(second.titleText, "Following Home Lab")
    }

    func testFailedStopPreservesFollowStateAndOffersAccurateRetry() async {
        let bridge = FakeLiveActivityBridge(
            LiveTaskActivityState(
                supported: true, enabled: true, activityId: "id", hostId: "host",
                hostName: "Home Lab", phase: "ready"))
        bridge.stopFails = true
        let relay = FakeLiveActivityRelay()
        let model = LiveTaskStatusModel(
            hostId: "host", hostName: "Home Lab", canStart: true,
            bridge: bridge, relay: relay, store: MemoryLiveTaskStatusStore())
        await model.refresh()
        await model.change()
        XCTAssertEqual(bridge.stops, 1)
        XCTAssertEqual(model.error, "Could not stop. Try again.")
        XCTAssertEqual(model.toggleTitle, "Stop")
        XCTAssertEqual(model.status.activityId, "id")
        XCTAssertFalse(relay.calls.contains("DELETE /v1/live-activity"))

        bridge.stopFails = false
        await model.change()
        XCTAssertEqual(bridge.stops, 2)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.toggleTitle, "Show on Lock Screen")
    }

    func testV2TapSupportedUnknownVersionsRejectedExactRouteStillValidated() {
        let payload: [String: Any] = [
            "version": 2,
            "hostId": "host",
            "eventId": "event",
            "status": "attention",
            "source": "liveActivity",
        ]
        let v2 = LiveTaskPushTap.parse(payload)
        XCTAssertEqual(v2?.liveActivity, true)
        XCTAssertEqual(v2?.hostId, "host")
        var noSource = payload
        noSource["source"] = NSNull()
        XCTAssertEqual(LiveTaskPushTap.parse(noSource)?.liveActivity, false)
        var v3 = payload
        v3["version"] = 3
        XCTAssertNil(LiveTaskPushTap.parse(v3))
        var badHost = payload
        badHost["hostId"] = "../evil"
        XCTAssertNil(LiveTaskPushTap.parse(badHost))

        let validRoute: [String: Any] = [
            "v": 1,
            "epk": String(repeating: "a", count: 43),
            "n": String(repeating: "b", count: 16),
            "ct": String(repeating: "c", count: 40),
        ]
        var routed = payload
        routed["route"] = validRoute
        XCTAssertNotNil(LiveTaskPushTap.parse(routed)?.route)
        var badRoute = payload
        badRoute["route"] = [
            "v": 1, "epk": "short", "n": "short", "ct": "short",
        ]
        let parsedBadRoute = LiveTaskPushTap.parse(badRoute)
        XCTAssertNotNil(parsedBadRoute)
        XCTAssertNil(parsedBadRoute?.route)
    }

    func testFollowCleanupEntitlementLoss() async {
        for failure in [false, true] {
            var pro = true
            let bridge = FakeLiveActivityBridge(
                LiveTaskActivityState(supported: true, enabled: true))
            bridge.bindFails = failure
            let relay = FakeLiveActivityRelay()
            let store = MemoryLiveTaskStatusStore()
            let model = LiveTaskStatusModel(
                hostId: "host", hostName: "Home Lab", canStart: true,
                bridge: bridge, relay: relay, store: store,
                hasPro: { pro })
            await model.refresh()
            XCTAssertTrue(relay.calls.isEmpty, "no network on load")
            await model.change()
            XCTAssertEqual(bridge.starts, 1)
            if failure {
                XCTAssertEqual(bridge.stops, 1)
                XCTAssertEqual(model.error, "Could not start. Check your connection and try again.")
                XCTAssertTrue(relay.calls.contains("POST /v1/live-activity"))
                XCTAssertTrue(relay.calls.contains("DELETE /v1/live-activity"))
            } else {
                XCTAssertEqual(model.toggleTitle, "Stop")
                pro = false
                model.canStart = false
                await model.refresh()
                XCTAssertEqual(model.toggleTitle, "Stop")
                await model.change()
                XCTAssertEqual(bridge.stops, 1)
                XCTAssertFalse(model.isVisible)
                XCTAssertNil(model.toggleTitle)
            }
        }
    }

    func testAnotherHostIsNotMentionedBeforeThisPageIsSetUp() async {
        let bridge = FakeLiveActivityBridge(
            LiveTaskActivityState(
                supported: true, enabled: true, activityId: "id", hostId: "other-host",
                hostName: "Mac mini", phase: "ready"))
        let model = LiveTaskStatusModel(
            hostId: "host", hostName: "Home Lab", canStart: false,
            bridge: bridge, relay: FakeLiveActivityRelay(),
            store: MemoryLiveTaskStatusStore())
        await model.refresh()
        XCTAssertFalse(model.isVisible)
        XCTAssertFalse(model.isFollowingOther)
        XCTAssertNil(model.toggleTitle)
        XCTAssertFalse(model.showsAutoSwitch)
        for text in model.allVisibleText {
            XCTAssertFalse(text.lowercased().contains("following"), text)
            XCTAssertFalse(text.contains("Already following"), text)
        }
    }

    func testAfterSetupFollowingAnotherHostIsOneRowWithSwitch() async {
        let bridge = FakeLiveActivityBridge(
            LiveTaskActivityState(
                supported: true, enabled: true, activityId: "id", hostId: "other-host",
                hostName: "Mac mini", phase: "ready"))
        let relay = FakeLiveActivityRelay()
        let model = LiveTaskStatusModel(
            hostId: "host", hostName: "Home Lab", canStart: true,
            bridge: bridge, relay: relay, store: MemoryLiveTaskStatusStore())
        await model.refresh()
        XCTAssertTrue(model.isVisible)
        XCTAssertTrue(model.isFollowingOther)
        XCTAssertEqual(model.otherHostText, "following Mac mini")
        XCTAssertEqual(model.switchActionTitle, "Switch")
        XCTAssertFalse(model.allVisibleText.contains(where: { $0.contains("Already following") }))
        await model.change()
        XCTAssertEqual(bridge.stops, 1)
        XCTAssertEqual(bridge.starts, 1)
        XCTAssertEqual(model.titleText, "Following Home Lab")
    }

    func testStartingPhaseNeedsPollingOnceReady() async {
        let bridge = FakeLiveActivityBridge(
            LiveTaskActivityState(
                supported: true, enabled: true, activityId: "id", hostId: "host",
                hostName: "Home Lab", phase: "starting"))
        let model = LiveTaskStatusModel(
            hostId: "host", hostName: "Home Lab", canStart: true,
            bridge: bridge, relay: FakeLiveActivityRelay(),
            store: MemoryLiveTaskStatusStore())
        await model.refresh()
        XCTAssertTrue(model.needsStartingPoll)
        bridge.value.phase = "ready"
        await model.refresh()
        XCTAssertFalse(model.needsStartingPoll)
        XCTAssertEqual(model.titleText, "Following Home Lab")
    }
}
