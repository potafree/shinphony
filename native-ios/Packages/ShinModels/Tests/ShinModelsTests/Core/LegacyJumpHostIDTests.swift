import Foundation
import XCTest
@testable import ShinModels

final class LegacyJumpHostIDTests: XCTestCase {
    private func decode(_ json: String) throws -> SshJumpHost {
        try JSONDecoder().decode(SshJumpHost.self, from: Data(json.utf8))
    }

    func testAHopWithoutAnIdGetsTheDartUuidV5() throws {
        let golden = [
            (#"{"host":"old.invalid","username":"legacy"}"#, "d4d463b2-c1ac-597c-bb32-b1364d92466f"),
            (#"{"host":"jump.example","port":2222,"username":"alex","linkedServerId":"saved-jump"}"#,
             "3bbfe22e-112a-5b5f-87c5-804f02329c8f"),
            (#"{"host":"hé.example"}"#, "419892ec-2e07-51d5-bc30-b2971502dbc5"),
        ]
        for (json, id) in golden {
            XCTAssertEqual(try decode(json).id, id, json)
        }
    }

    func testDecodingTheSameLegacyHopTwiceGivesTheSameId() throws {
        let json = #"{"host":"old.invalid","username":"legacy"}"#
        let first = try decode(json)
        XCTAssertEqual(first.id, try decode(json).id)
        let roundTrip = try JSONDecoder().decode(SshJumpHost.self, from: JSONEncoder().encode(first))
        XCTAssertEqual(roundTrip.id, first.id)
        XCTAssertEqual(try decode(#"{"id":"kept","host":"old.invalid"}"#).id, "kept")
    }
}
