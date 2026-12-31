import Foundation
import XCTest
@testable import ShinStore

final class KeychainFixtureTests: XCTestCase {
    static func keychainRows() throws -> [(row: FixtureRow, service: String, account: String)] {
        let data = try Data(contentsOf: Fixtures.root.appendingPathComponent("manifest.json"))
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let fixtures = try XCTUnwrap(manifest["fixtures"] as? [[String: Any]])
        let rows = try Fixtures.rows()
        return try zip(rows, fixtures).compactMap { row, raw in
            guard row.kind.hasPrefix("keychain."), row.status == "valid" else { return nil }
            return (row, try XCTUnwrap(raw["service"] as? String), try XCTUnwrap(raw["account"] as? String))
        }
    }

    static func decodeAndReencode(service: String, account: String, data: Data) async throws -> Data? {
        let memory = InMemoryKeychainBackend()
        let store = KeychainStore(backend: memory)
        func roundTrip<Value>(_ key: KeychainKey<Value>) async throws -> Data? {
            guard key.id.service == service, key.id.account == account else { return nil }
            let seeded = InMemoryKeychainBackend(items: [key.id: .init(data: data, accessibility: key.accessibility)])
            guard let value = try await KeychainStore(backend: seeded).read(key).value else { return nil }
            try await store.write(value, to: key)
            return await memory.item(key.id)?.data
        }
        let hostRef = account.hasPrefix("hostref.") ? String(account.dropFirst("hostref.".count)) : ""
        if let result = try await roundTrip(KeychainKeys.pairingPending) { return result }
        if let result = try await roundTrip(KeychainKeys.notifyPreview) { return result }
        if let result = try await roundTrip(KeychainKeys.notifyHostRef(hostRef)) { return result }
        return try await roundTrip(KeychainKeys.activity(account))
    }

    func testEveryKeychainPayloadSampleDecodesAndRoundTrips() async throws {
        let rows = try Self.keychainRows()
        XCTAssertEqual(rows.count, 4)
        var decoded = 0
        for (row, service, account) in rows {
            let text = try Fixtures.text(row)
            guard let written = try await Self.decodeAndReencode(service: service, account: account, data: Data(text.utf8)) else {
                XCTFail("\(row.group) \(account) did not decode")
                continue
            }
            decoded += 1
            XCTAssertTrue(
                Fixtures.semanticallyEqual(.string(text), .string(String(decoding: written, as: UTF8.self))),
                "\(row.group) \(account)"
            )
        }
        XCTAssertEqual(decoded, rows.count)
    }
}
