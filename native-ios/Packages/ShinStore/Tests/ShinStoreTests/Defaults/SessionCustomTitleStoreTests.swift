import Foundation
import ShinModels
import ShinStore
import XCTest

final class SessionCustomTitleStoreTests: XCTestCase {
    func testSanitizeTrimsStripsControlCharsAndBoundsTo120Chars() {
        XCTAssertEqual(SessionCustomTitleStore.sanitize("  Deploy API  "), "Deploy API")
        XCTAssertEqual(SessionCustomTitleStore.sanitize("Alpha\nBeta\r\t\u{0007}\u{202E}"), "AlphaBeta")
        XCTAssertNil(SessionCustomTitleStore.sanitize(nil))
        XCTAssertNil(SessionCustomTitleStore.sanitize(""))
        XCTAssertNil(SessionCustomTitleStore.sanitize("   \n\t  "))
        XCTAssertNil(SessionCustomTitleStore.sanitize("\u{0007}\u{001B}"))
        let long = String(repeating: "x", count: 150)
        XCTAssertEqual(SessionCustomTitleStore.sanitize(long)?.count, 120)
        let trailingSpaceCut = String(repeating: "a", count: 119) + "   "
        XCTAssertEqual(SessionCustomTitleStore.sanitize(trailingSpaceCut), String(repeating: "a", count: 119))
    }

    func testTargetKeyNormalizesNotificationFieldsAndDistinguishesIncarnations() {
        let live = RemoteSessionTarget(
            manager: .hc, name: "t1", hcCoreId: "core-a", hcCreatedMs: 1_000, hcSession: "default")
        let push = RemoteSessionTarget(
            manager: .hc, name: "t1",
            notificationEvent: "evt-1",
            notificationBinary: String(repeating: "a", count: 64),
            hcCoreId: "core-a", hcCreatedMs: 1_000, hcSession: "default")
        let recreated = RemoteSessionTarget(
            manager: .hc, name: "t1", hcCoreId: "core-a", hcCreatedMs: 2_000, hcSession: "default")
        XCTAssertEqual(SessionCustomTitleStore.targetKey(for: live), SessionCustomTitleStore.targetKey(for: push))
        XCTAssertNotEqual(SessionCustomTitleStore.targetKey(for: live), SessionCustomTitleStore.targetKey(for: recreated))

        let tmuxFull = RemoteSessionTarget(manager: .tmux, name: "work", sessionId: "$1", serverPid: 42, sessionCreated: 99)
        let tmuxPartial = RemoteSessionTarget(manager: .tmux, name: "work", sessionId: "$1", serverPid: 42)
        XCTAssertNotEqual(SessionCustomTitleStore.targetKey(for: tmuxFull), SessionCustomTitleStore.targetKey(for: tmuxPartial))
        XCTAssertEqual(SessionCustomTitleStore.targetKey(for: tmuxFull), tmuxFull.withoutNotification().identity)
    }

    func testSetReadAllSkipsRedundantWritesAndCatalogsKey() async {
        let backend = InMemoryDefaultsBackend()
        let defaults = DefaultsStore(backend: backend)
        let receipt = await defaults.migrationRead().receipt
        XCTAssertNotNil(DefaultsCatalog.entry(forStoredName: "flutter.shinphony.sessionCustomTitles.v1"))

        await SessionCustomTitleStore.set(
            title: "  Build Worker \n", serverID: "s1", targetKey: "hc:1", defaults: defaults, receipt: receipt)
        await SessionCustomTitleStore.set(
            title: "Build Worker", serverID: "s1", targetKey: "hc:1", defaults: defaults, receipt: receipt)
        let writes = await backend.mutationCount
        let keys = await backend.storedKeys()
        let all = await SessionCustomTitleStore.readAll(defaults: defaults)
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(keys, ["flutter.shinphony.sessionCustomTitles.v1"])
        XCTAssertEqual(all, ["s1": ["hc:1": "Build Worker"]])

        await SessionCustomTitleStore.set(
            title: "   ", serverID: "s1", targetKey: "hc:1", defaults: defaults, receipt: receipt)
        let afterBlank = await SessionCustomTitleStore.readAll(defaults: defaults)
        let writesAfterBlank = await backend.mutationCount
        XCTAssertEqual(afterBlank, ["s1": ["hc:1": "Build Worker"]])
        XCTAssertEqual(writesAfterBlank, 1)
    }

    func testRemoveAndKeepOnlyPruneTargetsAndDeletedServers() async {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        async let w1: Void = SessionCustomTitleStore.set(title: "Alpha", serverID: "s1", targetKey: "k1", defaults: defaults, receipt: receipt)
        async let w2: Void = SessionCustomTitleStore.set(title: "Beta", serverID: "s1", targetKey: "k2", defaults: defaults, receipt: receipt)
        async let w3: Void = SessionCustomTitleStore.set(title: "Gamma", serverID: "s2", targetKey: "k1", defaults: defaults, receipt: receipt)
        _ = await (w1, w2, w3)

        await SessionCustomTitleStore.remove(serverID: "s1", targetKey: "k1", defaults: defaults, receipt: receipt)
        let afterRemove = await SessionCustomTitleStore.readAll(defaults: defaults)
        XCTAssertEqual(afterRemove, ["s1": ["k2": "Beta"], "s2": ["k1": "Gamma"]])

        await SessionCustomTitleStore.keep(only: ["s1"], defaults: defaults, receipt: receipt)
        let afterKeep = await SessionCustomTitleStore.readAll(defaults: defaults)
        XCTAssertEqual(afterKeep, ["s1": ["k2": "Beta"]])

        await SessionCustomTitleStore.remove(serverID: "s1", targetKey: "k2", defaults: defaults, receipt: receipt)
        let afterEmpty = await SessionCustomTitleStore.readAll(defaults: defaults)
        XCTAssertEqual(afterEmpty, [:])
    }

    func testReadAllHandlesMissingAndCorruptValuesGracefully() async {
        let empty = DefaultsStore(backend: InMemoryDefaultsBackend())
        let missing = await SessionCustomTitleStore.readAll(defaults: empty)
        XCTAssertEqual(missing, [:])

        let broken = DefaultsStore(backend: InMemoryDefaultsBackend(values: [
            "flutter.shinphony.sessionCustomTitles.v1": .string("[]")
        ]))
        let corrupt = await SessionCustomTitleStore.readAll(defaults: broken)
        XCTAssertEqual(corrupt, [:])
    }

    func testSetWithTargetReplacesStalePartialKeysAndPreservesOtherIncarnations() async {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        let partial = RemoteSessionTarget(manager: .tmux, name: "work", sessionId: "$1", serverPid: 100)
        let full = RemoteSessionTarget(manager: .tmux, name: "work", sessionId: "$1", serverPid: 100, sessionCreated: 500)
        let other = RemoteSessionTarget(manager: .tmux, name: "work", sessionId: "$1", serverPid: 100, sessionCreated: 999)

        await SessionCustomTitleStore.set(title: "Old Legacy", serverID: "s1", targetKey: "tmux:work", defaults: defaults, receipt: receipt)
        await SessionCustomTitleStore.set(title: "Old Partial", serverID: "s1", targetKey: SessionCustomTitleStore.targetKey(for: partial), defaults: defaults, receipt: receipt)
        await SessionCustomTitleStore.set(title: "Other Incarnation", serverID: "s1", targetKey: SessionCustomTitleStore.targetKey(for: other), defaults: defaults, receipt: receipt)

        await SessionCustomTitleStore.set(title: "Canonical", serverID: "s1", target: full, defaults: defaults, receipt: receipt)
        let all = await SessionCustomTitleStore.readAll(defaults: defaults)
        XCTAssertEqual(all["s1"], [
            SessionCustomTitleStore.targetKey(for: full): "Canonical",
            SessionCustomTitleStore.targetKey(for: other): "Other Incarnation",
        ])
    }

    func testInvalidateEditedServersClearsOnHostPortOrUsernameChangeOnly() async {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        let s1 = ServerProfile(id: "s1", name: "Mini", host: "a.local", port: 22, username: "alice")
        let s2 = ServerProfile(id: "s2", name: "Box", host: "b.local", port: 22, username: "bob")
        let s3 = ServerProfile(id: "s3", name: "Lab", host: "c.local", port: 22, username: "carol")
        let s4 = ServerProfile(id: "s4", name: "Keep", host: "d.local", port: 22, username: "dave")

        for id in ["s1", "s2", "s3", "s4"] {
            await SessionCustomTitleStore.set(title: "Title-\(id)", serverID: id, targetKey: "hc:1", defaults: defaults, receipt: receipt)
        }

        let updated = [
            ServerProfile(id: "s1", name: "Mini", host: "a2.local", port: 22, username: "alice"),
            ServerProfile(id: "s2", name: "Box", host: "b.local", port: 2222, username: "bob"),
            ServerProfile(id: "s3", name: "Lab", host: "c.local", port: 22, username: "root"),
            ServerProfile(id: "s4", name: "Renamed Display Name", host: "d.local", port: 22, username: "dave"),
        ]
        let invalidated = await SessionCustomTitleStore.invalidateEditedServers(
            previous: [s1, s2, s3, s4], current: updated, defaults: defaults, receipt: receipt)
        XCTAssertEqual(invalidated, ["s1", "s2", "s3"])
        let remaining = await SessionCustomTitleStore.readAll(defaults: defaults)
        XCTAssertEqual(remaining, ["s4": ["hc:1": "Title-s4"]])
    }
}
