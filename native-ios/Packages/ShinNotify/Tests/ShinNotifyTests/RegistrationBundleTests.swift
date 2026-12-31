import Foundation
import ShinModels
import XCTest
@testable import ShinNotify

/// NR-95: the relay picks the APNs topic from the bundle a device registered with, so registration names the
/// running app's bundle identifier. New behaviour (no Dart case).
final class RegistrationBundleTests: XCTestCase {
    private func client(bundleIdentifier: String??, store: MemoryNotificationStore = MemoryNotificationStore(),
                        bodies: Locked<[String: [String: JSONValue]]>) -> TaskNotificationClient {
        let transport = ClosureTransport { request in
            bodies.mutate { $0["\(request.method) \(request.path)"] = request.body ?? [:] }
            return ["ownerToken": request.body?["ownerToken"] ?? .string(.times("o", 43)), "environment": "production"]
        }
        if let bundleIdentifier {
            return TaskNotificationClient(lane: .production, freeTier: true, hasPro: { false },
                                          purchaseProof: { "" }, store: store, transport: transport,
                                          bundleIdentifier: bundleIdentifier)
        }
        return TaskNotificationClient(lane: .production, freeTier: true, hasPro: { false },
                                      purchaseProof: { "" }, store: store, transport: transport)
    }

    func testRegistrationSendsTheInjectedBundle() async throws {
        let bodies = Locked<[String: [String: JSONValue]]>([:])
        try await client(bundleIdentifier: "net.potafree.shinphony.spike", bodies: bodies)
            .enable(deviceToken: .times("a", 64))
        XCTAssertEqual(bodies.value["POST /v1/register"]?["bundle"], "net.potafree.shinphony.spike")
    }

    func testWithoutABundleIdentifierTheFieldIsOmitted() async throws {
        let bodies = Locked<[String: [String: JSONValue]]>([:])
        try await client(bundleIdentifier: .some(nil), bodies: bodies).enable(deviceToken: .times("a", 64))
        XCTAssertNotNil(bodies.value["POST /v1/register"])
        XCTAssertNil(bodies.value["POST /v1/register"]?["bundle"])
    }

    func testTheDefaultIsTheMainBundle() async throws {
        let bodies = Locked<[String: [String: JSONValue]]>([:])
        try await client(bundleIdentifier: nil, bodies: bodies).enable(deviceToken: .times("a", 64))
        XCTAssertEqual(bodies.value["POST /v1/register"]?["bundle"], Bundle.main.bundleIdentifier.map(JSONValue.string))
    }

    /// A token refresh keeps the bundle stored at the relay: the body stays as before.
    func testATokenRefreshDoesNotResendTheBundle() async throws {
        let bodies = Locked<[String: [String: JSONValue]]>([:])
        let store = MemoryNotificationStore()
        let client = client(bundleIdentifier: "net.potafree.shinphony.spike", store: store, bodies: bodies)
        try await client.enable(deviceToken: .times("a", 64))
        let refreshed = try await client.refreshToken(.times("b", 64))
        XCTAssertTrue(refreshed)
        XCTAssertEqual(bodies.value["PUT /v1/device"], ["deviceToken": .string(.times("b", 64))])
    }
}
