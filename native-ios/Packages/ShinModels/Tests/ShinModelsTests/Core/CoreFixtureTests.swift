import CryptoKit
import Foundation
import XCTest
@testable import ShinModels

func fixtureRoot() -> URL {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<7 {
        url = url.deletingLastPathComponent()
    }
    return url.appendingPathComponent("native/migration_fixtures")
}

func fixtureData(_ relative: String) throws -> Data {
    try Data(contentsOf: fixtureRoot().appendingPathComponent(relative))
}

func fixtureSHA256(_ relative: String) throws -> String {
    SHA256.hash(data: try fixtureData(relative)).map { String(format: "%02x", $0) }.joined()
}

func manifestSHA256(file: String) throws -> String {
    let manifest = try decoderValue(fixtureData("manifest.json"))
    let rows = manifest.objectValue?["fixtures"]?.arrayValue ?? []
    for row in rows {
        guard case let .object(fields) = row,
              fields["file"] == .string(file),
              case let .string(sha) = fields["sha256"]
        else { continue }
        return sha
    }
    XCTFail("missing manifest row for \(file)")
    return ""
}

extension JSONValue {
    var arrayValue: [JSONValue]? {
        if case let .array(value) = self { return value }
        return nil
    }
}

final class CoreFixtureTests: XCTestCase {
    func testU01ServerProfilesFixtureRoundTrips() throws {
        let relative = "valid/U01-shinphony.serverProfiles.v1.json"
        XCTAssertEqual(try fixtureSHA256(relative), try manifestSHA256(file: relative))
        let profiles = try JSONDecoder().decode([ServerProfile].self, from: fixtureData(relative))
        XCTAssertEqual(profiles.count, 2)
        XCTAssertEqual(try encodedValue(profiles), try decoderValue(fixtureData(relative)))
    }

    func testU02SshKeysFixtureRoundTrips() throws {
        let relative = "valid/U02-shinphony.sshKeys.v1.json"
        XCTAssertEqual(try fixtureSHA256(relative), try manifestSHA256(file: relative))
        let keys = try JSONDecoder().decode([StoredSshKey].self, from: fixtureData(relative))
        XCTAssertEqual(keys.count, 2)
        XCTAssertEqual(try encodedValue(keys), try decoderValue(fixtureData(relative)))
    }

    func testU04TerminalWorkspaceFixtureRoundTrips() throws {
        let relative = "valid/U04-shinphony.terminalWorkspace.v1.json"
        XCTAssertEqual(try fixtureSHA256(relative), try manifestSHA256(file: relative))
        let layout = try JSONDecoder().decode(TerminalWorkspaceLayout.self, from: fixtureData(relative))
        XCTAssertEqual(layout.tabs.count, 3)
        XCTAssertEqual(try encodedValue(layout), try decoderValue(fixtureData(relative)))
    }

    func testU01ServerProfilesFixtureUnknownFieldPreserved() throws {
        let relative = "valid/U01-shinphony.serverProfiles.v1.json"
        let original = try decoderValue(fixtureData(relative))
        guard case .array(var elements) = original, case .object(var first) = elements[0] else {
            XCTFail("unexpected U01 shape")
            return
        }
        first["futureField"] = .object(["nested": .array([.int(1), .bool(true), .null])])
        elements[0] = .object(first)
        let injected = JSONValue.array(elements)
        let data = try JSONEncoder().encode(injected)
        let profiles = try JSONDecoder().decode([ServerProfile].self, from: data)
        XCTAssertEqual(try encodedValue(profiles), injected)
    }

    func testU02SshKeysFixtureUnknownFieldPreserved() throws {
        let relative = "valid/U02-shinphony.sshKeys.v1.json"
        let original = try decoderValue(fixtureData(relative))
        guard case .array(var elements) = original, case .object(var first) = elements[0] else {
            XCTFail("unexpected U02 shape")
            return
        }
        first["futureField"] = .string("x")
        elements[0] = .object(first)
        let injected = JSONValue.array(elements)
        let data = try JSONEncoder().encode(injected)
        let keys = try JSONDecoder().decode([StoredSshKey].self, from: data)
        XCTAssertEqual(try encodedValue(keys), injected)
    }

    func testU04TerminalWorkspaceFixtureUnknownFieldPreserved() throws {
        let relative = "valid/U04-shinphony.terminalWorkspace.v1.json"
        let original = try decoderValue(fixtureData(relative))
        guard case .object(var fields) = original else {
            XCTFail("unexpected U04 shape")
            return
        }
        fields["futureField"] = .int(7)
        let injected = JSONValue.object(fields)
        let data = try JSONEncoder().encode(injected)
        let layout = try JSONDecoder().decode(TerminalWorkspaceLayout.self, from: data)
        XCTAssertEqual(try encodedValue(layout), injected)
    }
}
