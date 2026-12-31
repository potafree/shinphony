import Foundation
import ShinModels
import XCTest
@testable import ShinStore

final class FixtureMigrationTests: XCTestCase {
    private let sharedPrefixGroups: [String: String] = ["ssh.hardwareMigration.v1.00000000-0000-4000-8000-000000000010": "U07"]

    func testEveryValidDefaultsSampleDecodesAndRoundTrips() throws {
        let rows = try Fixtures.validDefaults()
        XCTAssertEqual(rows.count, 60)
        var decoded = 0
        for row in rows {
            let entry = try XCTUnwrap(DefaultsCatalog.entry(forStoredName: row.storedName), row.key)
            XCTAssertEqual(entry.group.rawValue, sharedPrefixGroups[row.key] ?? row.group, row.key)
            XCTAssertEqual("defaults." + entry.kind.rawValue, row.kind, row.key)
            let stored = try Fixtures.storedValue(row)
            guard case let .ok(written) = entry.migrationRead(stored) else {
                XCTFail("not decoded: \(row.key)")
                continue
            }
            decoded += 1
            XCTAssertTrue(Fixtures.semanticallyEqual(stored, written), "round trip differs: \(row.key)")
        }
        XCTAssertEqual(decoded, rows.count)
    }

    func testMigrationReadOfAllValidSamplesReportsEveryGroupReadable() async throws {
        let rows = try Fixtures.validDefaults()
        var seeded: [String: DefaultsValue] = [:]
        for row in rows {
            seeded[row.storedName] = try Fixtures.storedValue(row)
        }
        let backend = InMemoryDefaultsBackend(values: seeded)
        let report = await DefaultsStore(backend: backend).migrationRead()
        XCTAssertEqual(report.groups.map(\.readable).reduce(0, +), rows.count)
        XCTAssertEqual(report.groups.map(\.unreadable).reduce(0, +), 0)
        XCTAssertEqual(report.groups.filter { $0.status == .ok }.count, 33)
        let mutations = await backend.mutationCount
        let after = await backend.snapshot()
        XCTAssertEqual(mutations, 0)
        XCTAssertEqual(after, seeded)
    }

    func testTypedWriteBackKeepsTheFlutterShape() async throws {
        let rows = try Fixtures.validDefaults()
        let source = InMemoryDefaultsBackend(values: Dictionary(uniqueKeysWithValues: try rows.map { ($0.storedName, try Fixtures.storedValue($0)) }))
        let reader = DefaultsStore(backend: source)
        let target = InMemoryDefaultsBackend()
        let writer = DefaultsStore(backend: target)
        let receipt = await writer.migrationRead().receipt

        try await copy(DefaultsKeys.serverProfiles, from: reader, to: writer, receipt: receipt)
        try await copy(DefaultsKeys.sshKeys, from: reader, to: writer, receipt: receipt)
        try await copy(DefaultsKeys.knownHosts, from: reader, to: writer, receipt: receipt)
        try await copy(DefaultsKeys.terminalWorkspace, from: reader, to: writer, receipt: receipt)
        try await copy(DefaultsKeys.biometricAlwaysAsk, from: reader, to: writer, receipt: receipt)
        try await copy(DefaultsKeys.protectedPasswordTransactions, from: reader, to: writer, receipt: receipt)
        try await copy(DefaultsKeys.terminalCustomActions, from: reader, to: writer, receipt: receipt)
        try await copy(DefaultsKeys.voiceSettings, from: reader, to: writer, receipt: receipt)
        try await copy(DefaultsKeys.agentReleaseSequence, from: reader, to: writer, receipt: receipt)
        for (suffix, read) in await reader.read(DefaultsKeys.hardwareMigration) {
            try await writer.write(XCTUnwrap(read.value), to: DefaultsKeys.hardwareMigration.key(suffix), receipt: receipt)
        }

        let original = await source.snapshot()
        let written = await target.snapshot()
        XCTAssertEqual(written.count, 11)
        for (name, value) in written {
            let before = try XCTUnwrap(original[name], name)
            XCTAssertTrue(Fixtures.semanticallyEqual(before, value), "shape differs: \(name)")
        }
    }

    func testEveryCorruptSampleIsUnreadableAndItsBytesAreUnchanged() async throws {
        let rows = try Fixtures.corruptDefaults()
        XCTAssertEqual(rows.count, 30)
        for row in rows {
            let text = try Fixtures.text(row)
            XCTAssertEqual(Fixtures.sha256(text), row.sha256, row.file)
            let backend = InMemoryDefaultsBackend(values: [row.storedName: .string(text)])
            let store = DefaultsStore(backend: backend)
            let entry = try XCTUnwrap(DefaultsCatalog.entry(forStoredName: row.storedName), row.key)

            XCTAssertEqual(entry.migrationRead(.string(text)).status, .unreadable, row.file)
            let report = await store.migrationRead()
            let group = try XCTUnwrap(DefaultsGroup(rawValue: sharedPrefixGroups[row.key] ?? row.group))
            XCTAssertEqual(report.result(for: group).status, .unreadable, row.file)
            XCTAssertTrue(report.receipt.isUnreadable(row.storedName), row.file)

            let mutations = await backend.mutationCount
            XCTAssertEqual(mutations, 0, row.file)
            guard case let .string(after) = await backend.value(forKey: row.storedName) else {
                XCTFail("stored value changed type: \(row.file)")
                continue
            }
            XCTAssertEqual(Fixtures.sha256(after), row.sha256, row.file)
        }
    }

    func testUnreadableFaceIdPolicyFallsToEveryConnection() async throws {
        let corrupt = try XCTUnwrap(Fixtures.corruptDefaults().first { $0.file.hasSuffix("U05-security.biometricKeys-wrongtype.json") })
        let backend = InMemoryDefaultsBackend(values: [
            corrupt.storedName: .string(try Fixtures.text(corrupt)),
            DefaultsKeys.biometricPolicy.storedName: .string("keepWhileOpen"),
            DefaultsKeys.biometricKeepOpenHours.storedName: .int(4),
        ])
        let settings = await DefaultsStore(backend: backend).readBiometricPolicy()
        XCTAssertEqual(settings.policy, .everyConnection)
        XCTAssertTrue(settings.enabled)
        XCTAssertTrue(settings.resetToStrictest)
        XCTAssertNil(settings.keepOpenHours)
    }

    private func copy<Value>(_ key: DefaultsKey<Value>, from reader: DefaultsStore, to writer: DefaultsStore, receipt: MigrationReceipt) async throws {
        let valueRead = await reader.read(key).value
        let value = try XCTUnwrap(valueRead, key.name)
        try await writer.write(value, to: key, receipt: receipt)
    }
}
