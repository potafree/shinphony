import Foundation
import XCTest
@testable import ShinStore

final class NativeWrittenSampleTests: XCTestCase {
    struct Sample {
        let row: FixtureRow
        let service: String?
        let account: String?
        let content: String

        var fileName: String {
            let safeKey = String(row.key.map { $0.isLetter || $0.isNumber || "._-".contains($0) ? $0 : "_" })
            return "\(row.group)-\(safeKey).json"
        }

        var manifestEntry: [String: String] {
            var entry = [
                "group": row.group,
                "key": row.key,
                "kind": row.kind,
                "status": "valid",
                "file": fileName,
                "sha256": Fixtures.sha256(content),
            ]
            entry["service"] = service
            entry["account"] = account
            return entry
        }
    }

    static var outputDirectory: URL {
        Fixtures.root.appendingPathComponent("native_written")
    }

    static func selected(_ row: FixtureRow, text: String) -> Bool {
        guard row.status == "valid" else { return false }
        if row.group.hasPrefix("U"), let number = Int(row.group.dropFirst()), number <= 10 { return true }
        let jsonKinds: Set<String> = ["defaults.string", "keychain.string", "keychain.json"]
        return jsonKinds.contains(row.kind) && (text.hasPrefix("{") || text.hasPrefix("["))
    }

    static func nativeSamples() async throws -> [Sample] {
        let keychain = Dictionary(
            try KeychainFixtureTests.keychainRows().map { ($0.row.file, ($0.service, $0.account)) },
            uniquingKeysWith: { first, _ in first }
        )
        var samples: [Sample] = []
        for row in try Fixtures.rows() {
            let text = try Fixtures.text(row)
            guard selected(row, text: text) else { continue }
            if let (service, account) = keychain[row.file] {
                let written = try await KeychainFixtureTests.decodeAndReencode(service: service, account: account, data: Data(text.utf8))
                let data = try XCTUnwrap(written, row.key)
                samples.append(Sample(row: row, service: service, account: account, content: String(decoding: data, as: UTF8.self)))
                continue
            }
            let entry = try XCTUnwrap(DefaultsCatalog.entry(forStoredName: row.storedName), row.key)
            guard case let .ok(written) = entry.migrationRead(try Fixtures.storedValue(row)) else {
                throw XCTSkip("not decoded: \(row.key)")
            }
            samples.append(Sample(row: row, service: nil, account: nil, content: try content(of: written)))
        }
        return samples
    }

    static func content(of value: DefaultsValue) throws -> String {
        switch value {
        case let .string(text): return text
        case let .bool(flag): return flag ? "true" : "false"
        case let .int(number): return String(number)
        case let .double(number): return String(number)
        case let .stringList(list):
            return String(decoding: try JSONSerialization.data(withJSONObject: list, options: [.withoutEscapingSlashes]), as: UTF8.self)
        case .data, .unsupported:
            throw XCTSkip("no Flutter shape for \(value)")
        }
    }

    func testExportNativeWrittenSamplesWhenExplicitlyEnabled() async throws {
        guard ProcessInfo.processInfo.environment["NATIVE_FIXTURE_EXPORT"] == "1" else {
            throw XCTSkip("set NATIVE_FIXTURE_EXPORT=1 to rewrite native/migration_fixtures/native_written/")
        }
        let samples = try await Self.nativeSamples()
        let directory = Self.outputDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for sample in samples {
            try Data(sample.content.utf8).write(to: directory.appendingPathComponent(sample.fileName))
        }
        let manifest: [String: Any] = ["fixtures": samples.map(\.manifestEntry)]
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try (data + Data("\n".utf8)).write(to: directory.appendingPathComponent("manifest.json"))
    }

    func testCommittedNativeSamplesMatchTheNativeWriters() async throws {
        let samples = try await Self.nativeSamples()
        XCTAssertEqual(samples.count, 31)
        let manifestData = try Data(contentsOf: Self.outputDirectory.appendingPathComponent("manifest.json"))
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        let rows = try XCTUnwrap(manifest["fixtures"] as? [[String: String]])
        XCTAssertEqual(rows.count, samples.count)
        let onDisk = try FileManager.default.contentsOfDirectory(atPath: Self.outputDirectory.path).filter { $0 != "manifest.json" }
        XCTAssertEqual(Set(onDisk), Set(samples.map(\.fileName)))
        for sample in samples {
            let row = try XCTUnwrap(rows.first { $0["file"] == sample.fileName }, sample.fileName)
            let committed = try String(contentsOf: Self.outputDirectory.appendingPathComponent(sample.fileName), encoding: .utf8)
            XCTAssertEqual(row["sha256"], Fixtures.sha256(committed), sample.fileName)
            XCTAssertEqual(row["key"], sample.row.key)
            XCTAssertEqual(row["kind"], sample.row.kind)
            XCTAssertTrue(
                Fixtures.semanticallyEqual(.string(committed), .string(sample.content)),
                "\(sample.fileName) differs from what the native writer produces"
            )
            XCTAssertTrue(
                Fixtures.semanticallyEqual(.string(committed), .string(try Fixtures.text(sample.row))),
                "\(sample.fileName) differs from the Flutter sample it was read from"
            )
        }
    }
}
