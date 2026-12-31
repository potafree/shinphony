import Foundation
import Security
import XCTest
@testable import ShinSharedShared

final class WidgetPulseSnapshotTests: XCTestCase {
    private var records: [String: Data] = [:]
    private var refuseReads = false
    private var refuseWrites = false

    override func setUp() {
        super.setUp()
        records = [:]
        refuseReads = false
        refuseWrites = false
        PrivateNotificationShared.keychain = .init(
            read: { [unowned self] query in
                if refuseReads { return .failed(errSecInteractionNotAllowed) }
                return records[query[kSecAttrAccount as String] as! String].map { .data($0) } ?? .absent
            },
            add: { [unowned self] query in
                XCTAssertEqual(query[kSecAttrService as String] as? String, PrivateNotificationShared.metaService)
                XCTAssertEqual(query[kSecAttrAccessGroup as String] as? String, PrivateNotificationShared.keychainAccessGroup)
                XCTAssertEqual(query[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
                records[query[kSecAttrAccount as String] as! String] = query[kSecValueData as String] as? Data
                return errSecSuccess
            },
            update: { [unowned self] query, attributes in
                if refuseWrites { return errSecInteractionNotAllowed }
                let account = query[kSecAttrAccount as String] as! String
                guard records[account] != nil else { return errSecItemNotFound }
                records[account] = attributes[kSecValueData as String] as? Data
                return errSecSuccess
            },
            delete: { [unowned self] query in
                records.removeValue(forKey: query[kSecAttrAccount as String] as! String)
                return errSecSuccess
            })
    }

    override func tearDown() {
        PrivateNotificationShared.keychain = .system
        super.tearDown()
    }

    private func sample() -> WidgetPulseSnapshot {
        .init(updatedAt: 100, privateMode: false, totalWorking: 1, totalNeedsYou: 0,
              totalFailed: 0, totalCompleted: 0,
              hosts: [.init(hostId: "host-a", name: "Studio", working: 1, needsYou: 0, failed: 0)],
              items: [.init(id: "item-a", hostId: "host-a", status: "working", agent: "codex",
                            title: "Rewrite", project: "Sample", updatedAt: 99)])
    }

    func testRoundTripSaveAndLoadViaSharedKeychain() throws {
        let snapshot = sample()
        XCTAssertTrue(WidgetPulseStore.save(snapshot))
        XCTAssertEqual(WidgetPulseStore.load(), snapshot)
        XCTAssertTrue(WidgetPulseStore.clear())
        XCTAssertNil(WidgetPulseStore.load())
    }

    func testPrivateModeForcesItemsEmptyOnSaveAndLoad() throws {
        var snapshot = sample()
        snapshot.privateMode = true
        XCTAssertTrue(WidgetPulseStore.save(snapshot))
        let stored = try JSONDecoder().decode(WidgetPulseSnapshot.self, from: XCTUnwrap(records[WidgetPulseConstants.keychainAccount]))
        XCTAssertTrue(stored.items.isEmpty)
        XCTAssertTrue(try XCTUnwrap(WidgetPulseStore.load()).items.isEmpty)
        XCTAssertTrue(WidgetPulseStore.save(sample()))
        XCTAssertTrue(PrivateNotificationShared.setPreview("none"))
        let loaded = try XCTUnwrap(WidgetPulseStore.load())
        XCTAssertTrue(loaded.privateMode)
        XCTAssertTrue(loaded.items.isEmpty)
        XCTAssertEqual(loaded.hosts, snapshot.hosts)
        records[PrivateNotificationShared.previewAccount] = Data("corrupt".utf8)
        XCTAssertTrue(try XCTUnwrap(WidgetPulseStore.load()).privateMode)
        XCTAssertTrue(try XCTUnwrap(WidgetPulseStore.load()).items.isEmpty)
    }

    func testHardSizeCapTrimsDeterministicallyUnder4096Bytes() throws {
        var value = sample()
        let oversized = String(repeating: "👨‍👩‍👧‍👦" + String(repeating: "\u{0301}", count: 70), count: 40)
        value.items = (0..<8).map { index in
            .init(id: "item-\(index)", hostId: "host-a", status: "working", agent: "codex",
                  title: oversized, project: oversized, updatedAt: index)
        }
        value.hosts[0].name = oversized
        let clean = value.sanitized()
        XCTAssertEqual(clean, value.sanitized())
        XCTAssertEqual(clean, clean.sanitized())
        XCTAssertLessThanOrEqual(try JSONEncoder().encode(clean).count, 4096)
        XCTAssertTrue(WidgetPulseStore.save(value))
        XCTAssertEqual(WidgetPulseStore.load(), clean)
    }

    func testCorruptOrUnsupportedVersionLoadsNil() throws {
        records[WidgetPulseConstants.keychainAccount] = Data("bad".utf8)
        XCTAssertNil(WidgetPulseStore.load())
        var value = sample()
        value.v = 2
        records[WidgetPulseConstants.keychainAccount] = try JSONEncoder().encode(value)
        XCTAssertNil(WidgetPulseStore.load())
    }

    func testKeychainFailureReturnsNilFailClosed() {
        XCTAssertTrue(WidgetPulseStore.save(sample()))
        refuseReads = true
        refuseWrites = true
        XCTAssertNil(WidgetPulseStore.load())
        XCTAssertFalse(WidgetPulseStore.save(sample()))
    }

    func testContentEqualityIgnoresUpdatedAtTimestamp() {
        let original = sample()
        var changed = original
        changed.updatedAt += 60
        XCTAssertTrue(original.isContentEqual(to: changed))
        changed.items[0].updatedAt += 1
        XCTAssertFalse(original.isContentEqual(to: changed))
    }

    func testInvalidHostIDRejectedAndCountsClamped() {
        var value = sample()
        value.hosts.append(.init(hostId: "/bad", name: "Bad", working: 3, needsYou: 0, failed: 0))
        value.items[0].hostId = "/bad"
        value.hosts[0].working = -1
        value.totalWorking = -2
        let clean = value.sanitized()
        XCTAssertEqual(clean.hosts.count, 1)
        XCTAssertTrue(clean.items.isEmpty)
        XCTAssertEqual(clean.hosts[0].working, 0)
        XCTAssertEqual(clean.totalWorking, 0)
    }
}
