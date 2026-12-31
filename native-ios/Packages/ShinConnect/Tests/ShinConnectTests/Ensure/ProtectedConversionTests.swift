import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import ShinModels
import XCTest

enum ReadPolicy: String, CaseIterable, Sendable {
    case allow
    case cancel
    case deny
}

actor ProtectedPasswords {
    var policy = ReadPolicy.allow
    private(set) var reads = 0
    private(set) var silentAsks = 0

    func set(_ next: ReadPolicy) {
        policy = next
    }

    func lookup(_ hop: Hop, intent: ConnectIntent) -> SecretLookup {
        switch hop.credential {
        case .password(credentialID: "plain-owner"):
            return .ready(.password("fixture-password"))
        case .password(credentialID: "protected-slot"):
            guard intent == .interactive else {
                silentAsks += 1
                return .needsUser
            }
            reads += 1
            switch policy {
            case .allow: return .ready(.password("fixture-password"))
            case .cancel: return .cancelled
            case .deny: return .failed(.passwordUnavailable)
            }
        default:
            return .failed(.passwordUnavailable)
        }
    }
}

struct IntentPasswords: HopSecrets {
    let store: ProtectedPasswords
    let intent: ConnectIntent

    func secret(for hop: Hop) async -> SecretLookup {
        await store.lookup(hop, intent: intent)
    }
}

final class ProtectedConversionTests: XCTestCase {
    private static func plan(_ owner: String) -> ConnectionPlan {
        ConnectionPlan(jumps: [], target: Hop(scope: .target, host: "target.example", port: 22, username: "example",
                                              credential: .password(credentialID: owner)), route: .directTCPIP)
    }

    func testProductionOldTabProtectedConversionVsNewTab() async throws {
        for policy in ReadPolicy.allCases {
            try await play(policy)
        }
    }

    private func play(_ policy: ReadPolicy) async throws {
        let passwords = ProtectedPasswords()
        let world = EnsureWorld(gate: CountingCredentialGate(needsUser: .yes, outcome: .unlocked),
                                secrets: { IntentPasswords(store: passwords, intent: $0) })
        let attach = RemoteSessionTarget(manager: .tmux, name: "work")
        let ordinary = EnsureTarget(id: "old", plan: Self.plan("plain-owner"), attach: attach)
        let first = await world.drive(world.ensure(ordinary, .interactive, .restore))
        XCTAssertEqual(first.connected?.attach, attach, "\(policy)")

        let converted = Self.plan("protected-slot")
        let old = EnsureTarget(id: "old", plan: converted, attach: attach)
        await world.pool.disconnect("old")
        await passwords.set(policy)
        let reconnect = await world.drive(world.ensure(old, .interactive, .retry))
        let readsAfterReconnect = await passwords.reads
        XCTAssertEqual(readsAfterReconnect, 1, "\(policy): one read for the explicit reconnect")
        switch policy {
        case .allow:
            XCTAssertEqual(reconnect.connected?.attach, attach)
        case .cancel:
            XCTAssertEqual(reconnect.label, "cancelled", "a cancelled read is not a failure")
        case .deny:
            let failure = try await XCTUnwrapAsync(reconnect.failure)
            XCTAssertEqual(failure.cause, .connect(ConnectFailure(hop: .target, stage: .session,
                                                                  cause: .passwordUnavailable)))
            XCTAssertEqual(failure.attach, attach, "the target is kept")
            XCTAssertEqual(failure.rounds, 1, "a local read failure is not retried")
        }
        let signedIn = await world.connector.connections.count
        XCTAssertEqual(signedIn, policy == .allow ? 2 : 1, "\(policy): no password is sent after a failed read")

        if policy != .allow {
            let passive = await world.drive(world.ensure(old, .silent, .foreground))
            XCTAssertEqual(passive.label, "needsUser", "\(policy): a cancelled intent is not reused")
            let reads = await passwords.reads
            XCTAssertEqual(reads, 1, "\(policy): the silent call reads nothing")
            let unlocks = await world.gate.unlockRequests
            XCTAssertEqual(unlocks.count, 0)
        }

        await passwords.set(.allow)
        let fresh = EnsureTarget(id: "new", plan: converted, attach: attach)
        let newTab = await world.drive(world.ensure(fresh, .interactive, .restore))
        XCTAssertEqual(newTab.connected?.attach, attach, "\(policy): the new tab connects")
        await world.pool.disconnect("old")
        let retried = await world.drive(world.ensure(old, .interactive, .retry))
        XCTAssertEqual(retried.connected?.attach, attach, "\(policy): the old tab's explicit retry connects")
        XCTAssertFalse(retried.connected?.reused ?? true)
        let plans = await world.connector.connections.map(\.plan)
        XCTAssertEqual(plans.last?.target.credential, .password(credentialID: "protected-slot"))
        XCTAssertEqual(plans.first?.target.credential, .password(credentialID: "plain-owner"))
        let reads = await passwords.reads
        XCTAssertEqual(reads, 3, "\(policy): one read per explicit connect")
    }
}
