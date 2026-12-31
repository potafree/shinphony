import Foundation
import ShinModels
import XCTest
@testable import ShinNotify

/// The owner credential (K4) goes to the relay as `Authorization` only: never in a log line, an error or a
/// printed request.
final class OwnerSecrecyTests: XCTestCase {
    func testOwnerCredentialIsNeverLoggedAndNeverInErrors() async throws {
        let store = MemoryNotificationStore()
        let lines = Locked<[String]>([])
        let requests = Locked<[RelayRequest]>([])
        let failures = ["http_401", "http_503", "invalid_response"]
        let step = Locked(0)
        let client = TaskNotificationClient(
            lane: .sandbox, freeTier: true, hasPro: { false }, purchaseProof: { "" }, store: store,
            transport: ClosureTransport { request in
                requests.mutate { $0.append(request) }
                let index = step.mutate { value -> Int in value += 1; return value }
                if index == 1 {
                    return ["ownerToken": request.body?["ownerToken"] ?? .null, "environment": "sandbox"]
                }
                throw RelayError(failures[(index - 2) % failures.count])
            },
            log: { line in lines.mutate { $0.append(line) } }
        )
        try await client.enable(deviceToken: .times("a", 64), invite: .times("i", 43))
        let owner = try XCTUnwrap(store.value)
        XCTAssertEqual(owner.count, 43)

        var errors: [Error] = []
        for action in [
            { _ = try await client.pair("host") },
            { try await client.revoke("host") },
            { _ = try await client.beginLiveActivity(hostId: "host", activityId: "a") },
            { try await client.endLiveActivity("a") },
            { try await client.enable(deviceToken: .times("b", 64)) },
            { try await client.disable() },
        ] as [() async throws -> Void] {
            do { try await action() } catch { errors.append(error) }
        }
        XCTAssertGreaterThanOrEqual(errors.count, 5)
        XCTAssertFalse(lines.value.isEmpty, "the client logs its calls")
        var printed = lines.value
        printed += errors.flatMap { error in
            [String(describing: error), String(reflecting: error), error.localizedDescription, "\(error)"]
        }
        for request in requests.value {
            var dumped = ""
            dump(request, to: &dumped)
            printed += [String(describing: request), String(reflecting: request), dumped, "\(request)"]
            if request.owner != nil { XCTAssertEqual(request.owner, owner) }
        }
        for text in printed {
            XCTAssertFalse(text.contains(owner), "owner leaked into: \(text)")
        }
        XCTAssertTrue(requests.value.dropFirst().allSatisfy { $0.owner == owner })
    }
}
