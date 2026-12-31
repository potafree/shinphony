import Foundation
import XCTest
@testable import ShinNotify

/// Port of flutter_test/notification_presence_test.dart + rex_presence_test.dart,
/// plus the NR-64-moved hc presence case.
final class NotificationPresenceTests: XCTestCase {
    static let binaryA = String(repeating: "a", count: 64)
    static let binaryB = String(repeating: "b", count: 64)

    static let rexInstance = "c3eb79e4-a357-407e-8d31-522a272eb27e"
    static let rexSession = "session:01a21754-37a7-754f-8ab2-7e336da4a309"
    static let rexBlock = "block:01a21754-37a9-79c4-b09f-30768f8bed90"

    final class MemoryDaemonStore: NotificationDaemonStoring, @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: String] = [:]
        func string(forKey key: String) -> String? { lock.withLock { values[key] } }
        func setString(_ value: String?, forKey key: String) {
            lock.withLock {
                if let value { values[key] = value } else { values.removeValue(forKey: key) }
            }
        }
        func allKeys() -> [String] { lock.withLock { Array(values.keys) } }
    }

    final class FakeSideband: PresenceCommandRunning, @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [String] = []
        var handler: @Sendable (String) async throws -> String = { _ in "{}" }
        var commands: [String] { lock.withLock { recorded } }
        var supportsSideband: Bool { true }
        func runSideband(_ command: String) async throws -> String {
            lock.withLock { recorded.append(command) }
            return try await handler(command)
        }
        func payloads() -> [[String: Any]] {
            commands.compactMap { command in
                guard let match = command.range(of: "printf %s '", options: .backwards) else { return nil }
                let rest = command[match.upperBound...]
                guard let end = rest.firstIndex(of: "'") else { return nil }
                let data = Data(base64Encoded: String(rest[..<end])) ?? Data()
                return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            }
        }
    }

    func makePresence(store: MemoryDaemonStore = MemoryDaemonStore()) -> (NotificationPresence, NotificationDaemonRegistry) {
        let registry = NotificationDaemonRegistry(store: store)
        return (NotificationPresence(registry: registry), registry)
    }

    func rexTarget(socket: String? = "/tmp/example/rex.sock") -> RexPresenceTarget {
        RexPresenceTarget(instance: Self.rexInstance, session: Self.rexSession, block: Self.rexBlock, socket: socket)
    }

    func hcTarget() -> HcPresenceTarget {
        HcPresenceTarget(coreId: "core-a", address: "t1", createdMs: 100, pid: 42, session: "default", socket: nil)
    }

    func testRevocationSurvivesBinaryRefreshUntilNewPairing() async throws {
        let (_, registry) = makePresence()
        await registry.save(host: "revoked-host", binary: Self.binaryA, profile: "phone")
        await registry.markRevoked(host: "revoked-host")
        await registry.refreshBinary(host: "revoked-host") { _ in
            "{\"executable\": \"/home/user/.shinphony-agent/agent-\(Self.binaryB)\"}"
        }
        let revokedAfterRefresh = await registry.read(host: "revoked-host")
        XCTAssertEqual(revokedAfterRefresh?.revoked, true)
        await registry.save(host: "revoked-host", binary: Self.binaryB, profile: "phone")
        let afterPairing = await registry.read(host: "revoked-host")
        XCTAssertNil(afterPairing?.revoked)
    }

    func testRecentRestoreValidatesHostMetadataAndShellFallback() async {
        let (_, registry) = makePresence()
        let unknown = await registry.resumeCommand(host: "unknown-recent")
        XCTAssertNil(unknown)
        await registry.save(host: "recent-valid", binary: Self.binaryA, profile: "phone_1")
        var command = await registry.resumeCommand(host: "recent-valid")
        XCTAssertTrue(command?.contains("attach-recent phone_1") == true)
        XCTAssertTrue(command?.contains("exec ${SHELL:-/bin/sh} -l") == true)
        await registry.refreshBinary(host: "recent-valid") { _ in
            "{\"executable\": \"/home/user/.shinphony-agent/agent-\(Self.binaryB)\"}"
        }
        command = await registry.resumeCommand(host: "recent-valid")
        XCTAssertTrue(command?.contains("agent-\(Self.binaryB)") == true)
        await registry.save(host: "recent-unsafe", binary: Self.binaryA, profile: "x; touch /tmp/no")
        let unsafe = await registry.resumeCommand(host: "recent-unsafe")
        XCTAssertNil(unsafe)
    }

    func testPresenceCoalescesOutputDrivenUpdatesAndClearsOnBackground() async {
        let (presence, registry) = makePresence()
        await registry.save(host: "host-presence", binary: Self.binaryA, profile: "phone")
        let sideband = FakeSideband()
        sideband.handler = { command in
            _ = command.hasSuffix(" start-update") ? 1 : 0
            return "{}"
        }
        for _ in 0..<20 {
            await presence.update(host: "host-presence", runner: sideband, tty: "/dev/ttys001", active: true)
        }
        let payloads = sideband.payloads()
        XCTAssertEqual(payloads.count, 1)
        XCTAssertEqual(sideband.commands.filter { $0.hasSuffix(" start-update") }.count, 1)
        XCTAssertEqual(payloads.first?["active"] as? Bool, true)
        await presence.clear()
        XCTAssertEqual(sideband.payloads().last?["active"] as? Bool, false)
    }

    func testClearDuringInFlightRenewalIsNotLost() async {
        let (presence, registry) = makePresence()
        await registry.save(host: "host-race", binary: Self.binaryB, profile: "phone")
        let gate = Locked<CheckedContinuation<String, Never>?>(nil)
        let sideband = FakeSideband()
        sideband.handler = { command in
            if command.hasSuffix(" start-update") { return "{}" }
            return await withCheckedContinuation { continuation in
                if gate.value == nil {
                    gate.value = continuation
                } else {
                    continuation.resume(returning: "{}")
                }
            }
        }
        let renewal = Task {
            await presence.update(host: "host-race", runner: sideband, tty: "/dev/ttys002", active: true)
        }
        for _ in 0..<200 where gate.value == nil {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertNotNil(gate.value)
        await presence.clear()
        gate.value?.resume(returning: "{}")
        _ = await renewal.value
        XCTAssertEqual(sideband.commands.filter { !$0.hasSuffix(" start-update") }.count, 2)
        XCTAssertEqual(sideband.payloads().last?["active"] as? Bool, false)
    }

    func testBackgroundClearsPresence() async {
        let (presence, registry) = makePresence()
        await registry.save(host: "host-bg", binary: Self.binaryA, profile: "phone")
        let sideband = FakeSideband()
        await presence.update(host: "host-bg", runner: sideband, tty: "/dev/ttys003", active: true)
        XCTAssertEqual(sideband.payloads().last?["active"] as? Bool, true)
        await presence.handleBackground()
        XCTAssertEqual(sideband.payloads().last?["active"] as? Bool, false)
    }

    func testViewedRexTabLeasesRexPresenceThenClears() async {
        let (presence, registry) = makePresence()
        let sideband = FakeSideband()
        sideband.handler = { _ in "{\"ok\":true,\"expiresIn\":20}" }
        await registry.save(host: "presence-rex-example", binary: Self.binaryA, profile: "phone")
        await presence.update(host: "presence-rex-example", runner: sideband, tty: nil, active: true, rexTarget: rexTarget())
        XCTAssertEqual(sideband.commands.count, 1)
        XCTAssertTrue(sideband.commands[0].contains("rex-presence"))
        let payload = sideband.payloads()[0]
        XCTAssertEqual(payload["profile"] as? String, "phone")
        XCTAssertEqual(payload["active"] as? Bool, true)
        let target = payload["target"] as? [String: Any]
        XCTAssertEqual(target?["instance"] as? String, Self.rexInstance)
        XCTAssertEqual(target?["session"] as? String, Self.rexSession)
        XCTAssertEqual(target?["block"] as? String, Self.rexBlock)
        await presence.clear()
        XCTAssertEqual(sideband.commands.count, 2)
        XCTAssertTrue(sideband.commands.last?.contains("rex-presence") == true)
        XCTAssertEqual(sideband.payloads().last?["active"] as? Bool, false)
        XCTAssertFalse(sideband.commands.contains { $0.contains("start-update") })
    }

    func testRexRouteNeverResolvedLeasesNothing() async {
        let (presence, registry) = makePresence()
        await registry.save(host: "presence-rex-route", binary: Self.binaryA, profile: "phone")
        let sideband = FakeSideband()
        let unresolved = RexPresenceTarget(instance: "", session: "", block: Self.rexBlock, socket: nil)
        await presence.update(host: "presence-rex-route", runner: sideband, tty: nil, active: true, rexTarget: unresolved)
        XCTAssertTrue(sideband.commands.isEmpty)
    }

    func testOnlyConnectedRexTabIsViewedRexPane() {
        let target = rexTarget()
        XCTAssertNil(target.foregroundTarget(connected: false))
        XCTAssertEqual(target.foregroundTarget(connected: true)?.block, Self.rexBlock)
        XCTAssertNil(hcTarget().foregroundTarget(attachmentActive: false))
        XCTAssertEqual(hcTarget().foregroundTarget(attachmentActive: true)?.address, "t1")
    }

    func testForegroundHcPresenceWorksBeforeTapAndClearsOnBackground() async {
        let (presence, registry) = makePresence()
        await registry.save(host: "presence-hc-identity", binary: Self.binaryA, profile: "phone")
        let sideband = FakeSideband()
        await presence.update(host: "presence-hc-identity", runner: sideband, tty: nil, active: true, hcTarget: hcTarget())
        XCTAssertEqual(sideband.commands.count, 1)
        XCTAssertTrue(sideband.commands[0].contains("hc-presence"))
        let payload = sideband.payloads()[0]
        let target = payload["target"] as? [String: Any]
        XCTAssertEqual(target?["coreId"] as? String, "core-a")
        XCTAssertEqual(payload["active"] as? Bool, true)
        await presence.clear()
        XCTAssertEqual(sideband.commands.count, 2)
        XCTAssertFalse(sideband.commands.contains { $0.contains("start-update") })
    }
}
