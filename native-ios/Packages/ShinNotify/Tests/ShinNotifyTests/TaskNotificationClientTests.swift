import Foundation
import ShinModels
import XCTest
@testable import ShinNotify

/// Port of flutter_test/task_notification_client_test.dart (17 cases).
final class TaskNotificationClientTests: XCTestCase {
    let secret = String.times("a", 43)
    var store: MemoryNotificationStore!
    var pro: Locked<Bool>!
    var calls: Locked<[String]>!
    var client: TaskNotificationClient!

    override func setUp() {
        store = MemoryNotificationStore()
        pro = Locked(true)
        calls = Locked([])
        let calls = calls!, pro = pro!, secret = secret
        client = TaskNotificationClient(
            lane: .sandbox,
            freeTier: false,
            hasPro: { pro.value },
            purchaseProof: { "verified.test.proof" },
            store: store,
            transport: ClosureTransport { request in
                calls.mutate { $0.append("\(request.method) \(request.path)") }
                return [
                    "ownerToken": request.body?["ownerToken"] ?? .string(secret),
                    "environment": "sandbox",
                    "pairingCode": .string(.times("b", 43)),
                ]
            }
        )
    }

    func testFreeTierRegistersAndPairsWithoutAPurchaseProof() async throws {
        let calls = Locked<[String]>([])
        let registerBody = Locked<[String: JSONValue]?>(nil)
        let client = TaskNotificationClient(
            lane: .production, freeTier: true, hasPro: { false },
            purchaseProof: { XCTFail("free devices never ask for a proof"); return "" },
            store: MemoryNotificationStore(),
            transport: ClosureTransport { request in
                calls.mutate { $0.append("\(request.method) \(request.path)") }
                if request.path == "/v1/register" {
                    registerBody.value = request.body
                    return ["ownerToken": request.body!["ownerToken"]!, "environment": "production"]
                }
                if request.path == "/v1/pair" { return ["pairingCode": .string(.times("p", 43))] }
                return [:]
            }
        )
        try await client.enable(deviceToken: .times("a", 64))
        XCTAssertNotNil(registerBody.value)
        XCTAssertNil(registerBody.value?["purchaseProof"])
        let code = try await client.pair("host")
        XCTAssertEqual(code, .times("p", 43))
        XCTAssertEqual(calls.value, ["POST /v1/register", "POST /v1/pair"])
    }

    func testWithoutTheFreeTierAFreeDeviceStillNeedsPro() async {
        let client = TaskNotificationClient(
            lane: .production, freeTier: false, hasPro: { false }, purchaseProof: { "x" },
            store: MemoryNotificationStore(),
            transport: ClosureTransport { _ in XCTFail("no network without Pro"); return [:] }
        )
        await assertThrows({ try await client.enable(deviceToken: .times("a", 64)) }, where: isProRequired)
    }

    func testPublicProductionRegistrationOmitsInvitationsButKeepsProofAndOwnership() async throws {
        let memory = MemoryNotificationStore()
        let client = TaskNotificationClient(
            lane: .production, freeTier: false, hasPro: { true }, purchaseProof: { "verified.test.proof" },
            store: memory,
            transport: ClosureTransport { request in
                XCTAssertEqual(request.method, "POST")
                XCTAssertEqual(request.path, "/v1/register")
                XCTAssertNil(request.body?["invite"])
                XCTAssertEqual(request.body?["purchaseProof"], "verified.test.proof")
                guard case let .string(owner)? = request.body?["ownerToken"] else { throw RelayError("test") }
                XCTAssertEqual(memory.value, "pending:\(owner)")
                return ["ownerToken": .string(owner), "environment": "production"]
            }
        )
        XCTAssertFalse(client.requiresInvitation)
        try await client.enable(deviceToken: .times("a", 64))
        let configured = try await client.configured
        XCTAssertTrue(configured)
    }

    func testUnknownBuildLaneFailsClosed() {
        XCTAssertEqual(try NotificationLane(buildValue: "testflight"), .testflight)
        XCTAssertThrowsError(try NotificationLane(buildValue: "other")) {
            XCTAssertEqual($0 as? NotificationLaneError, .unknown)
        }
    }

    func testNotificationLanesIsolateCredentialsAndKeepTransportFixed() {
        XCTAssertEqual(Set(NotificationLane.allCases.map(\.credentialKey)).count, 3)
        XCTAssertEqual(NotificationLane.sandbox.credentialKey, "shinphony.taskNotifications.sandbox.owner.v1")
        XCTAssertEqual(NotificationLane.testflight.apnsEnvironment, "production")
        XCTAssertEqual(NotificationLane.production.pathPrefix, "/production")
        XCTAssertEqual(NotificationLane.testflight.pathPrefix, "/testflight")
        XCTAssertEqual(NotificationLane.sandbox.pathPrefix, "")
        XCTAssertEqual(NotificationLane.sandbox.apnsEnvironment, "sandbox")
    }

    func testTestFlightRegistrationAcceptsOnlyProductionAPNsResponse() async throws {
        for environment in ["production", "sandbox"] {
            let memory = MemoryNotificationStore()
            let client = TaskNotificationClient(
                lane: .testflight, freeTier: false, hasPro: { true }, purchaseProof: { "verified.test.proof" },
                store: memory,
                transport: ClosureTransport { request in
                    ["ownerToken": request.body?["ownerToken"] ?? .null, "environment": .string(environment)]
                }
            )
            if environment == "production" {
                try await client.enable(deviceToken: .times("a", 64), invite: .times("b", 43))
                let configured = try await client.configured
                XCTAssertTrue(configured)
            } else {
                await assertThrows({ try await client.enable(deviceToken: .times("a", 64), invite: .times("b", 43)) },
                                   where: isRelay())
                XCTAssertNil(memory.value)
            }
        }
    }

    func testFreeUsersCannotRegisterOrPairAndCauseZeroNetworkRequests() async {
        pro.value = false
        await assertThrows({ try await self.client.enable(deviceToken: .times("a", 64), invite: self.secret) },
                           where: isProRequired)
        await assertThrows({ _ = try await self.client.pair("host") }, where: isProRequired)
        XCTAssertEqual(calls.value, [])
        XCTAssertNil(store.value)
    }

    func testRegisterSavesOwnerSecurelySubsequentEnableRefreshesTokenWithoutNewInvite() async throws {
        try await client.enable(deviceToken: .times("a", 64), invite: secret)
        XCTAssertNotNil(store.value?.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression))
        let code = try await client.pair("host")
        XCTAssertEqual(code, .times("b", 43))
        try await client.enable(deviceToken: .times("b", 64), invite: "")
        XCTAssertEqual(calls.value, ["POST /v1/register", "POST /v1/pair", "PUT /v1/device"])
    }

    func testRevocationAndDisableRemainUsableAfterProLoss() async throws {
        store.value = secret
        pro.value = false
        try await client.revoke("host")
        try await client.disable()
        XCTAssertNil(store.value)
        XCTAssertEqual(calls.value, ["POST /v1/hosts/revoke", "DELETE /v1/device"])
    }

    func testNetworkFailureWhileDisablingKeepsCleanupCredentials() async {
        store.value = secret
        let offline = TaskNotificationClient(
            lane: .sandbox, freeTier: false, hasPro: { false },
            purchaseProof: { XCTFail("Cleanup must not request purchase proof"); return "" },
            store: store,
            transport: ClosureTransport { _ in throw RelayError("offline") }
        )
        await assertThrows({ try await offline.disable() }, where: isRelay())
        XCTAssertEqual(store.value, secret)
    }

    func testLostDeleteResponseCanBeRecoveredViaUnauthorizedResponse() async throws {
        store.value = secret
        let deleted = TaskNotificationClient(
            lane: .sandbox, freeTier: false, hasPro: { false },
            purchaseProof: { XCTFail("Cleanup must not request purchase proof"); return "" },
            store: store,
            transport: ClosureTransport { _ in throw RelayError("http_401") }
        )
        try await deleted.disable()
        XCTAssertNil(store.value)
    }

    func testKeychainFailurePreventsRegistrationBeforeAnyNetworkRequest() async {
        store.failWrite = true
        await assertThrows({ try await self.client.enable(deviceToken: .times("a", 64), invite: self.secret) }) {
            $0 is MemoryNotificationStore.KeychainLocked
        }
        XCTAssertEqual(calls.value, [])
        XCTAssertNil(store.value)
    }

    func testLostRegistrationResponseRecoversWithPersistedOwnerAndNoInvitation() async throws {
        let serverOwner = Locked<String?>(nil)
        let calls = calls!, store = store!, pro = pro!
        let recovering = TaskNotificationClient(
            lane: .sandbox, freeTier: false, hasPro: { pro.value }, purchaseProof: { "verified.test.proof" },
            store: store,
            transport: ClosureTransport { request in
                calls.mutate { $0.append("\(request.method) \(request.path)") }
                if request.path == "/v1/register" {
                    guard case let .string(owner)? = request.body?["ownerToken"] else { throw RelayError("test") }
                    serverOwner.value = owner
                    XCTAssertEqual(store.value, "pending:\(owner)")
                    throw RelayError("offline")
                }
                XCTAssertEqual(request.owner, serverOwner.value)
                return ["ok": true]
            }
        )
        await assertThrows({ try await recovering.enable(deviceToken: .times("a", 64), invite: self.secret) },
                           where: isRelay())
        var configured = try await recovering.configured
        XCTAssertFalse(configured)
        let credentials = try await recovering.hasCredentials
        XCTAssertTrue(credentials)
        try await recovering.enable(deviceToken: .times("b", 64), invite: "")
        configured = try await recovering.configured
        XCTAssertTrue(configured)
        XCTAssertEqual(store.value, serverOwner.value)
        XCTAssertEqual(calls.value, ["POST /v1/register", "PUT /v1/device"])
    }

    func testUncommittedRegistrationRetriesSameOwnerOnlyAfterExplicit401() async throws {
        store.value = "pending:\(secret)"
        let calls = calls!, pro = pro!, secret = secret
        let recovering = TaskNotificationClient(
            lane: .sandbox, freeTier: false, hasPro: { pro.value }, purchaseProof: { "verified.test.proof" },
            store: store,
            transport: ClosureTransport { request in
                calls.mutate { $0.append("\(request.method) \(request.path)") }
                if request.method == "PUT" { throw RelayError("http_401") }
                XCTAssertEqual(request.body?["ownerToken"], .string(secret))
                return ["ownerToken": .string(secret), "environment": "sandbox"]
            }
        )
        try await recovering.enable(deviceToken: .times("a", 64), invite: .times("b", 43))
        XCTAssertEqual(store.value, secret)
        XCTAssertEqual(calls.value, ["PUT /v1/device", "POST /v1/register"])
    }

    func testPendingRegistrationRemainsRemovableAfterProLoss() async throws {
        store.value = "pending:\(secret)"
        pro.value = false
        try await client.disable()
        XCTAssertNil(store.value)
        XCTAssertEqual(calls.value, ["DELETE /v1/device"])
    }

    func testPendingRegistrationNeverConsumesAnotherInviteOnServerOutage() async {
        store.value = "pending:\(secret)"
        let calls = calls!, pro = pro!
        let offline = TaskNotificationClient(
            lane: .sandbox, freeTier: false, hasPro: { pro.value }, purchaseProof: { "verified.test.proof" },
            store: store,
            transport: ClosureTransport { request in
                calls.mutate { $0.append("\(request.method) \(request.path)") }
                throw RelayError("http_503")
            }
        )
        await assertThrows({ try await offline.enable(deviceToken: .times("a", 64), invite: self.secret) },
                           where: isRelay())
        XCTAssertEqual(calls.value, ["PUT /v1/device"])
        XCTAssertEqual(store.value, "pending:\(secret)")
    }

    func testProLostDuringPairingRevokesTheNewCodeInsteadOfReturningIt() async {
        store.value = secret
        let calls = calls!, pro = pro!
        let changed = TaskNotificationClient(
            lane: .sandbox, freeTier: false, hasPro: { pro.value }, purchaseProof: { "verified.test.proof" },
            store: store,
            transport: ClosureTransport { request in
                calls.mutate { $0.append(request.path) }
                pro.value = false
                return ["pairingCode": .string(.times("b", 43))]
            }
        )
        await assertThrows({ _ = try await changed.pair("host") }, where: isProRequired)
        XCTAssertEqual(calls.value, ["/v1/pair", "/v1/hosts/revoke"])
    }
}
