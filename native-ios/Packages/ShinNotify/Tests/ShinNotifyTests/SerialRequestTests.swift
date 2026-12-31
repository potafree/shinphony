import Foundation
import ShinModels
import XCTest
@testable import ShinNotify

/// M86: two requests on one client overlap; the second waits for the first instead of failing with `busy`.
final class SerialRequestTests: XCTestCase {
    func testOverlappingRequestsAreQueuedAndBothSucceedInOrder() async throws {
        let store = MemoryNotificationStore()
        store.value = String.times("a", 43)
        let events = Locked<[String]>([])
        let releaseFirst = AsyncStream<Void>.makeStream()
        let transport = ClosureTransport { request in
            let id = request.body?["hostId"]
            events.mutate { $0.append("start \(request.path) \(id.map { "\($0)" } ?? "")") }
            if request.path == "/v1/pair" {
                for await _ in releaseFirst.stream { break }
            }
            events.mutate { $0.append("end \(request.path)") }
            return ["pairingCode": .string(.times("c", 43)), "registrationToken": .string(.times("d", 43))]
        }
        let client = TaskNotificationClient(
            lane: .sandbox, freeTier: true, hasPro: { false }, purchaseProof: { "" }, store: store, transport: transport
        )
        let first = Task { try await client.pair("host") }
        let started = await waitUntil { events.value.contains { $0.hasPrefix("start /v1/pair") } }
        XCTAssertTrue(started, "the first request never reached the transport")
        guard started else { first.cancel(); return }
        let second = Task { try await client.beginLiveActivity(hostId: "host", activityId: "activity") }
        for _ in 0..<50 { await Task.yield() }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(events.value.filter { $0.hasPrefix("start") }.count, 1, "the second request must wait")
        releaseFirst.continuation.yield()
        let code = try await first.value
        let ticket = try await second.value
        XCTAssertEqual(code, .times("c", 43))
        XCTAssertEqual(ticket, .times("d", 43))
        XCTAssertEqual(events.value.map { $0.split(separator: " ").prefix(2).joined(separator: " ") },
                       ["start /v1/pair", "end /v1/pair", "start /v1/live-activity", "end /v1/live-activity"])
    }
}

/// Polls `condition` for up to `seconds`.
func waitUntil(_ seconds: Double = 2, _ condition: @Sendable () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return condition()
}
