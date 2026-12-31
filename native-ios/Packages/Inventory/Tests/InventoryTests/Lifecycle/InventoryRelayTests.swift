import Foundation
import XCTest
@testable import Inventory

private final class RelayCredentials: InventoryRelayCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?
    init(_ value: String?) { stored = value }
    func read() async -> String? { currentValue() }

    func currentValue() -> String? {
        lock.lock(); defer { lock.unlock() }
        return stored
    }
}

private struct RecordedCall: Equatable {
    var url: String
    var owner: String?
}

private final class FakeRelayTransport: @unchecked Sendable {
    var status: Int
    var body: String
    private let lock = NSLock()
    private var recorded: [RecordedCall] = []

    init(status: Int, body: String) {
        self.status = status
        self.body = body
    }

    var calls: [RecordedCall] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    func record(_ url: URL, _ owner: String?) -> InventoryRelayResponse {
        lock.lock()
        recorded.append(RecordedCall(url: url.absoluteString, owner: owner))
        let status = self.status
        let body = self.body
        lock.unlock()
        return InventoryRelayResponse(statusCode: status, body: body)
    }

    var transport: InventoryRelayTransport {
        { url, owner in self.record(url, owner) }
    }
}

final class InventoryRelayTests: XCTestCase {
    private let owner = String(repeating: "o", count: 43)

    private func envelopeJSON(ct: Int = 44) -> String {
        "{\"v\":1,\"epk\":\"\(String(repeating: "E", count: 43))\",\"n\":\"\(String(repeating: "N", count: 16))\",\"ct\":\"\(String(repeating: "C", count: ct))\"}"
    }

    private func entryJSON(_ hostRef: String, receivedAt: Int = 1763200000000, ct: Int = 44) -> String {
        "{\"hostRef\":\"\(hostRef)\",\"receivedAt\":\(receivedAt),\"envelope\":\(envelopeJSON(ct: ct))}"
    }

    private func client(
        lane: InventoryRelayLane = .sandbox, credential: String?, transport: @escaping InventoryRelayTransport
    ) -> InventoryRelayClient {
        InventoryRelayClient(lane: lane, store: RelayCredentials(credential), transport: transport)
    }

    func testDeviceWithNoCredentialAsksRelayForNothing() async {
        let relay = FakeRelayTransport(status: 200, body: "[]")
        do {
            _ = try await client(credential: nil, transport: relay.transport).fetch()
            XCTFail("expected not_configured")
        } catch let error as InventoryRelayError {
            XCTAssertEqual(error.code, "not_configured")
        } catch {
            XCTFail("unexpected error \(error)")
        }
        XCTAssertTrue(relay.calls.isEmpty)
    }

    func testDeviceCredentialIsBearerLaneIsPrefix() async throws {
        let cases: [(InventoryRelayLane, String)] = [
            (.sandbox, "https://notify.potafree.net/v1/inventory"),
            (.testflight, "https://notify.potafree.net/testflight/v1/inventory"),
            (.production, "https://notify.potafree.net/production/v1/inventory"),
        ]
        for (lane, path) in cases {
            let relay = FakeRelayTransport(status: 200, body: "[]")
            _ = try await client(lane: lane, credential: owner, transport: relay.transport).fetch()
            XCTAssertEqual(relay.calls.count, 1)
            XCTAssertEqual(relay.calls[0].url, path)
            XCTAssertEqual(relay.calls[0].owner, owner)
        }
    }

    func testLatestSealedBlobPerHostIsRead() async throws {
        let body = "[\(entryJSON(String(repeating: "A", count: 22), receivedAt: 1763200000123)),\(entryJSON(String(repeating: "B", count: 22)))]"
        let relay = FakeRelayTransport(status: 200, body: body)
        let entries = try await client(lane: .production, credential: owner, transport: relay.transport).fetch()
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].hostRef, String(repeating: "A", count: 22))
        XCTAssertEqual(entries[0].receivedAt, Date(timeIntervalSince1970: 1763200000.123))
        XCTAssertEqual(entries[0].envelope.v, 1)
        XCTAssertEqual(entries[0].envelope.epk, String(repeating: "E", count: 43))
        XCTAssertEqual(entries[0].envelope.ct, String(repeating: "C", count: 44))
    }

    func testMalformedEntrySkippedBrokenBodyIsError() async throws {
        let valid = entryJSON(String(repeating: "A", count: 22))
        let entriesJSON = [
            valid,
            entryJSON("short"),
            "{\"hostRef\":\"\(String(repeating: "B", count: 22))\",\"receivedAt\":\"soon\",\"envelope\":\(envelopeJSON())}",
            "{\"hostRef\":\"\(String(repeating: "C", count: 22))\",\"receivedAt\":1}",
            "{\"hostRef\":\"\(String(repeating: "D", count: 22))\",\"receivedAt\":1,\"envelope\":{\"v\":2,\"epk\":\"\(String(repeating: "E", count: 43))\",\"n\":\"\(String(repeating: "N", count: 16))\",\"ct\":\"\(String(repeating: "C", count: 44))\"}}",
            "{\"hostRef\":\"\(String(repeating: "E", count: 22))\",\"receivedAt\":1,\"envelope\":{\"v\":1,\"epk\":\"short\",\"n\":\"\(String(repeating: "N", count: 16))\",\"ct\":\"\(String(repeating: "C", count: 44))\"}}",
            entryJSON(String(repeating: "F", count: 22), receivedAt: 1, ct: 40000),
            "\"not an entry\"",
        ]
        let relay = FakeRelayTransport(status: 200, body: "[\(entriesJSON.joined(separator: ","))]")
        let entries = try await client(credential: owner, transport: relay.transport).fetch()
        XCTAssertEqual(entries.map(\.hostRef), [String(repeating: "A", count: 22)])

        for body in ["not json", "{\"a\":1}", "42", ""] {
            let broken = FakeRelayTransport(status: 200, body: body)
            do {
                _ = try await client(credential: owner, transport: broken.transport).fetch()
                XCTFail("expected invalid_response for \(body)")
            } catch let error as InventoryRelayError {
                XCTAssertEqual(error.code, "invalid_response")
            }
        }
    }

    func testRelayKeepsAtMost32HostsPerDevice() async throws {
        let entries = (0..<40).map { entryJSON(String($0).paddedTo22()) }
        let relay = FakeRelayTransport(status: 200, body: "[\(entries.joined(separator: ","))]")
        let fetched = try await client(credential: owner, transport: relay.transport).fetch()
        XCTAssertEqual(fetched.count, 32)
    }

    func testRefusedReadKeepsItsCode() async {
        for status in [401, 403, 429, 500] {
            let relay = FakeRelayTransport(status: status, body: "{\"error\":\"unauthorized\"}")
            do {
                _ = try await client(credential: owner, transport: relay.transport).fetch()
                XCTFail("expected http_\(status)")
            } catch let error as InventoryRelayError {
                XCTAssertEqual(error.code, "http_\(status)")
            } catch {
                XCTFail("unexpected \(error)")
            }
        }
    }

    func testOversizedAnswerRefusedBeforeParsed() async {
        let entries = (0..<32).map { entryJSON(String($0).paddedTo22(), receivedAt: 1, ct: 33000) }
        let relay = FakeRelayTransport(status: 200, body: "[\(entries.joined(separator: ","))]")
        do {
            _ = try await client(credential: owner, transport: relay.transport).fetch()
            XCTFail("expected oversized_response")
        } catch let error as InventoryRelayError {
            XCTAssertEqual(error.code, "oversized_response")
        } catch {
            XCTFail("unexpected \(error)")
        }
    }
}

private extension String {
    func paddedTo22() -> String {
        String(repeating: "0", count: max(0, 22 - count)) + self
    }
}
