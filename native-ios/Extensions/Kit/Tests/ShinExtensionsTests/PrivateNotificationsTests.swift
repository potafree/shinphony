import Foundation
import ShinModels
import XCTest
@testable import ShinExtensions

/// The Dart test's mock method channel: records every call and answers what the plugin answered.
final class FakePrivacyPlatform: PrivateNotificationPlatform, @unchecked Sendable {
    struct Call: Equatable {
        var method: String
        var arguments: [String: JSONValue]
    }

    let calls = Locked<[Call]>([])

    private func note(_ method: String, _ arguments: [String: JSONValue] = [:]) {
        calls.mutate { $0.append(Call(method: method, arguments: arguments)) }
    }

    func ensureKey(hostId: String) async throws -> String? {
        note("ensureKey", ["hostId": .string(hostId)])
        return .times("A", 43)
    }

    func deleteKey(hostId: String) async throws -> Bool {
        note("deleteKey", ["hostId": .string(hostId)])
        return true
    }

    func preview() async throws -> String? {
        note("preview")
        return "title"
    }

    func setPreview(_ value: String) async throws -> Bool {
        note("setPreview", ["value": .string(value)])
        return true
    }

    func setHost(hostRef: String, hostId: String, name: String) async throws -> Bool {
        note("setHost", ["hostRef": .string(hostRef), "hostId": .string(hostId), "name": .string(name)])
        return true
    }

    func hostRefs() async throws -> [String: JSONValue]? {
        note("hostRefs")
        return [
            .times("A", 22): .object(["hostId": .string("host-one"), "name": .string("Mac mini")]),
            .times("B", 22): .object(["hostId": .string("host-two"), "name": .string("")]),
            "short": .object(["hostId": .string("host-three"), "name": .string("x")]),
            .times("C", 22): .object(["hostId": .string("not an id!"), "name": .string("x")]),
            .times("D", 22): .string("not a map"),
        ]
    }

    func openSealed(hostRef: String, envelope: [String: JSONValue]) async throws -> [String: JSONValue]? {
        note("openSealed", ["hostRef": .string(hostRef), "envelope": .object(envelope)])
        return ["schema": .int(1), "generatedAt": .int(1_763_200_000)]
    }

    func openRoute(hostId: String, route: [String: JSONValue], hostRef: String?) async throws -> [String: JSONValue]? {
        note("openRoute", ["hostId": .string(hostId), "route": .object(route)])
        return nil
    }
}

/// Port of flutter_test/private_notifications_test.dart (moved here from NR-64): the phone-side facade over the
/// shared-Keychain plugin the Notification Service Extension and the widget read.
final class PrivateNotificationsTests: XCTestCase {
    var platform: FakePrivacyPlatform!
    var prefs: MemoryExtensionPreferences!
    var privacy: PrivateNotifications!

    override func setUp() {
        platform = FakePrivacyPlatform()
        prefs = MemoryExtensionPreferences()
        privacy = PrivateNotifications(platform: platform, preferences: prefs)
    }

    func testHostRefMatchesTheGoSideOfTheSpec() {
        XCTAssertEqual(PrivateNotifications.hostRef("d0123456789abcdef0123456789abcdef01234567"), "A5MFjVveSmFFyXjgEwCOLa")
    }

    func testTheKeyRequestReturnsOnlyThePublicKey() async {
        let key = await privacy.ensureKey("host-one")
        XCTAssertEqual(key, .times("A", 43))
        XCTAssertEqual(platform.calls.value, [.init(method: "ensureKey", arguments: ["hostId": .string("host-one")])])
    }

    func testDeletingAHostRemovesItsKeyByHostId() async {
        let removed = await privacy.deleteHost("host-one")
        XCTAssertTrue(removed)
        XCTAssertEqual(platform.calls.value, [.init(method: "deleteKey", arguments: ["hostId": .string("host-one")])])
    }

    func testThePreviewLevelDefaultsToFullAndRoundTrips() async throws {
        let level = await privacy.preview()
        XCTAssertEqual(level, .titleOnly)
        try await privacy.setPreview(.none)
        XCTAssertEqual(platform.calls.value.last, .init(method: "setPreview", arguments: ["value": .string("none")]))
    }

    func testTerminalLinesInTheLiveActivityDefaultToOff() async throws {
        let initial = await privacy.liveActivityLines()
        XCTAssertFalse(initial)
        try await privacy.setLiveActivityLines(true)
        let on = await privacy.liveActivityLines()
        XCTAssertTrue(on)
        let pending = await privacy.liveActivityLinesPending("host-one")
        XCTAssertTrue(pending)
        await privacy.markLiveActivityLinesApplied("host-one", true)
        let after = await privacy.liveActivityLinesPending("host-one")
        XCTAssertFalse(after)
    }

    func testTheHostRefMapIsReadMalformedEntriesDropped() async throws {
        let read = await privacy.hostRefs()
        let hosts = try XCTUnwrap(read)
        XCTAssertEqual(hosts.count, 2)
        XCTAssertEqual(hosts[.times("A", 22)], PrivateNotificationHost(hostId: "host-one", name: "Mac mini"))
        XCTAssertEqual(hosts[.times("B", 22)]?.name, "")
        XCTAssertEqual(platform.calls.value.last?.method, "hostRefs")
    }

    func testASealedInventoryIsOpenedByThePlatformNeverInTheApp() async {
        let envelope: [String: JSONValue] = [
            "v": .int(1), "epk": .string(.times("E", 43)), "n": .string(.times("N", 16)), "ct": .string(.times("C", 44)),
        ]
        let opened = await privacy.openSealed(.times("A", 22), envelope: envelope)
        XCTAssertEqual(opened?["schema"], .int(1))
        XCTAssertEqual(platform.calls.value.last, .init(method: "openSealed", arguments: [
            "hostRef": .string(.times("A", 22)), "envelope": .object(envelope),
        ]))
    }

    func testAMissingPlatformPluginKeepsSetupOnThePlainPath() async {
        let plain = PrivateNotifications(platform: nil, preferences: prefs)
        let key = await plain.ensureKey("host-one")
        XCTAssertNil(key)
        let removed = await plain.deleteHost("host-one")
        XCTAssertFalse(removed)
        let level = await plain.preview()
        XCTAssertEqual(level, .full)
        let hosts = await plain.hostRefs()
        XCTAssertNil(hosts, "no private notifications on this platform, not \"nothing paired\"")
        let opened = await plain.openSealed(.times("A", 22), envelope: [:])
        XCTAssertNil(opened)
    }
}
