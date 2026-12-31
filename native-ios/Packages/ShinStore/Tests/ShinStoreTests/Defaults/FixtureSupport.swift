import CryptoKit
import Foundation
import XCTest
@testable import ShinStore

struct FixtureRow {
    let group: String
    let key: String
    let kind: String
    let status: String
    let file: String
    let sha256: String

    var isDefaults: Bool { kind.hasPrefix("defaults.") }
    var storedName: String { "flutter." + key }
}

enum Fixtures {
    static var root: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<7 {
            url = url.deletingLastPathComponent()
        }
        return url.appendingPathComponent("native/migration_fixtures")
    }

    static func rows() throws -> [FixtureRow] {
        let data = try Data(contentsOf: root.appendingPathComponent("manifest.json"))
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let fixtures = try XCTUnwrap(manifest["fixtures"] as? [[String: Any]])
        return fixtures.map { row in
            FixtureRow(
                group: row["group"] as? String ?? "",
                key: row["key"] as? String ?? "",
                kind: row["kind"] as? String ?? "",
                status: row["status"] as? String ?? "",
                file: row["file"] as? String ?? "",
                sha256: row["sha256"] as? String ?? ""
            )
        }
    }

    static func validDefaults() throws -> [FixtureRow] {
        try rows().filter { $0.isDefaults && $0.status == "valid" }
    }

    static func corruptDefaults() throws -> [FixtureRow] {
        try rows().filter { $0.isDefaults && $0.status.hasPrefix("corrupt") }
    }

    static func text(_ row: FixtureRow) throws -> String {
        let data = try Data(contentsOf: root.appendingPathComponent(row.file))
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

    static func storedValue(_ row: FixtureRow) throws -> DefaultsValue {
        let text = try text(row)
        switch row.kind {
        case "defaults.string":
            return .string(text)
        case "defaults.bool":
            return .bool(try XCTUnwrap(["true": true, "false": false][text]))
        case "defaults.int":
            return .int(try XCTUnwrap(Int64(text)))
        case "defaults.stringList":
            return .stringList(try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String]))
        default:
            throw XCTSkip("not a UserDefaults fixture: \(row.kind)")
        }
    }

    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func semanticallyEqual(_ lhs: DefaultsValue, _ rhs: DefaultsValue) -> Bool {
        guard case let .string(left) = lhs, case let .string(right) = rhs else { return lhs == rhs }
        guard let leftJSON = try? JSONSerialization.jsonObject(with: Data(left.utf8), options: [.fragmentsAllowed]),
              let rightJSON = try? JSONSerialization.jsonObject(with: Data(right.utf8), options: [.fragmentsAllowed])
        else { return left == right }
        return (leftJSON as AnyObject).isEqual(rightJSON)
    }
}
