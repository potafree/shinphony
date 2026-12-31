import AppCore
import AppWiring
import Foundation
import SettingsUI
import ShinKit
import ShinNotify
@preconcurrency import ShinShared
import ShinStore
import XCTest

private final class LaunchEventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []

    func append(_ entry: String) {
        lock.withLock { entries.append(entry) }
    }

    var all: [String] {
        lock.withLock { entries }
    }
}

private struct RecordingMigrationKeychain: MigrationKeychainChecking {
    let log: LaunchEventLog

    func password(serverId: String) async -> KeychainSeamHealth { .absent }
    func privateKey(keyId: String) async -> KeychainSeamHealth { .absent }
    func notificationOwner(lane: String) async -> KeychainSeamHealth { .absent }
    func phoneTagSecret() async -> KeychainSeamHealth {
        log.append("keychain-read")
        return .absent
    }
    func protectedPassword(id: String, binding: String) async -> KeychainSeamHealth { .absent }
    func notificationKey(hostId: String) async -> KeychainSeamHealth { .absent }
    func deviceKey(keyId: String) async -> KeychainSeamHealth { .absent }
}

@MainActor
final class AppLaunchMigrationTests: XCTestCase {
    private let corruptProfiles = DefaultsValue.string(
        #"[{"id":"h1","name":"Secret Studio","host":"192.0.2.10","username":"alex","password":"hunter2"}"#)

    func testMigrationReadPrecedesDestructiveRecoveryAndRecordsAllowlistedDiagnostic() async throws {
        let backend = InMemoryDefaultsBackend(values: [
            DefaultsKeys.serverProfiles.storedName: corruptProfiles,
        ])
        let diagnostics = SupportDiagnostics(platform: "ios", buildMode: "release")
        let log = LaunchEventLog()
        let keychain = RecordingMigrationKeychain(log: log)

        let audit = await AppLaunchMigration.readAndRecord(
            defaultsBackend: backend, keychain: keychain, diagnostics: diagnostics)
        log.append("read-complete")
        let ran = await AppLaunchSequence.runDestructive(
            audit: audit,
            pairedMigration: { log.append("paired-migration") },
            resumeRevocations: { log.append("resume-revocations") })

        XCTAssertTrue(ran)
        XCTAssertEqual(log.all, ["keychain-read", "read-complete", "paired-migration", "resume-revocations"])

        let summary = diagnostics.summary()
        let payload = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(summary.utf8)) as? [String: Any])
        let migration = try XCTUnwrap(payload["migrationAudit"] as? [String: Any])
        XCTAssertEqual(migration["schema"] as? String, "shinphony.migration-audit.v1")
        let entries = try XCTUnwrap(migration["entries"] as? [[String: Any]])
        XCTAssertEqual(entries.count, 17)
        for entry in entries {
            XCTAssertEqual(Set(entry.keys), ["category", "status", "count"])
        }
        let u1 = try XCTUnwrap(entries.first { $0["category"] as? String == "U1" })
        XCTAssertEqual(u1["status"] as? String, "unreadable")
        XCTAssertEqual(u1["count"] as? Int, 1)
        XCTAssertFalse(summary.contains("Secret Studio"))
        XCTAssertFalse(summary.contains("192.0.2.10"))
        XCTAssertFalse(summary.contains("alex"))
        XCTAssertFalse(summary.contains("hunter2"))
    }

    func testDestructiveRecoveryIsSkippedWhenMigrationAllowsNoDestructiveActions() async {
        let log = LaunchEventLog()
        let policy = await DefaultsStore(backend: InMemoryDefaultsBackend()).readBiometricPolicy()
        let audit = MigrationAudit(
            statuses: [:], serverProfiles: [], faceIDPolicy: policy, destructiveActionsAllowed: false)
        let ran = await AppLaunchSequence.runDestructive(
            audit: audit,
            pairedMigration: { log.append("paired") },
            resumeRevocations: { log.append("revoke") })
        XCTAssertFalse(ran)
        XCTAssertEqual(log.all, [])
    }

    func testWholeUnreadableServerProfilesRoutesToRecoveryScreen() async {
        let backend = InMemoryDefaultsBackend(values: [
            DefaultsKeys.serverProfiles.storedName: corruptProfiles,
        ])
        let diagnostics = SupportDiagnostics()
        let log = LaunchEventLog()
        let audit = await AppLaunchMigration.readAndRecord(
            defaultsBackend: backend, keychain: RecordingMigrationKeychain(log: log), diagnostics: diagnostics)
        XCTAssertTrue(audit.serverProfilesWholeUnreadable)
        XCTAssertEqual(AppLaunchMigration.route(for: audit), .migrationUnreadable)
    }

    func testReadableServerProfilesRouteToHome() async {
        let backend = InMemoryDefaultsBackend()
        let diagnostics = SupportDiagnostics()
        let audit = await AppLaunchMigration.readAndRecord(
            defaultsBackend: backend,
            keychain: RecordingMigrationKeychain(log: LaunchEventLog()), diagnostics: diagnostics)
        XCTAssertFalse(audit.serverProfilesWholeUnreadable)
        XCTAssertEqual(AppLaunchMigration.route(for: audit), .home)
    }

    func testFreeUserRegistersPushAndRotatesTokenWithoutCallingPurchaseProof() async throws {
        let transport = RecordingRelayTransport()
        let push = AppPushWiring(
            config: AppNotifyConfig(bundleIdentifier: "net.potafree.shinphony", lane: .production),
            platform: GrantingPushPlatform(), store: MemoryCredentialStore(), transport: transport,
            hasPro: { false },
            purchaseProof: {
                XCTFail("Free-tier push registration must not request purchase proof")
                throw RelayError("proof_unavailable")
            })

        await push.registration.didRegister(deviceToken: Data(repeating: 0xab, count: 32))
        try await push.enable(invite: "")

        XCTAssertEqual(transport.requests.map(\.description), ["POST /v1/register"])
        XCTAssertNil(transport.requests.first?.body?["purchaseProof"])

        let refreshed = try await push.client.refreshToken(String(repeating: "cc", count: 32))
        XCTAssertTrue(refreshed)
        XCTAssertEqual(transport.requests.map(\.description), ["POST /v1/register", "PUT /v1/device"])
        XCTAssertNil(transport.requests[1].body?["purchaseProof"])
    }
}
