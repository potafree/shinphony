import Foundation
import XCTest
@testable import ShinModels

/// FU-391: JSON number kind must survive a text round trip the way Dart's `jsonDecode`
/// keeps it — `86400` is an int, `86400.0` / `1.5` / `1e3` are doubles. Foundation's
/// `JSONDecoder` container cannot tell `86400` from `86400.0` (both decode as Int and as
/// Double), so these go through JSONValue's lexical text API.
final class JSONValueNumberTests: XCTestCase {
    func testFractionalNumbersDecodeAsDouble() throws {
        XCTAssertEqual(try JSONValue(parsingJSON: "86400.0"), .double(86_400))
        XCTAssertEqual(try JSONValue(parsingJSON: "1.5"), .double(1.5))
        XCTAssertEqual(try JSONValue(parsingJSON: "-0.5"), .double(-0.5))
    }

    func testExponentNumbersDecodeAsDouble() throws {
        XCTAssertEqual(try JSONValue(parsingJSON: "1e3"), .double(1000))
        XCTAssertEqual(try JSONValue(parsingJSON: "1.0E2"), .double(100))
    }

    func testIntegerNumbersDecodeAsInt() throws {
        XCTAssertEqual(try JSONValue(parsingJSON: "86400"), .int(86_400))
        XCTAssertEqual(try JSONValue(parsingJSON: "0"), .int(0))
        XCTAssertEqual(try JSONValue(parsingJSON: "-42"), .int(-42))
        XCTAssertEqual(try JSONValue(parsingJSON: "9007199254740993"), .int(9_007_199_254_740_993))
    }

    func testNestedNumbersKeepTheirKind() throws {
        let value = try JSONValue(parsingJSON: #"{"a":86400.0,"b":[86400,1.5],"c":"86400.0"}"#)
        XCTAssertEqual(value, .object([
            "a": .double(86_400),
            "b": .array([.int(86_400), .double(1.5)]),
            "c": .string("86400.0"),
        ]))
    }

    func testRoundTripKeepsNumberKind() throws {
        let values: [JSONValue] = [
            .int(86_400),
            .double(86_400),
            .double(1.5),
            .double(0),
            .int(0),
            .double(-2.5),
            .object(["whole": .double(86_400), "count": .int(3)]),
            .array([.double(1000), .int(1000)]),
        ]
        for value in values {
            let text = try value.jsonString()
            let reparsed = try JSONValue(parsingJSON: text)
            XCTAssertEqual(reparsed, value, "round trip changed \(value) via \(text)")
        }
    }

    func testIntegralDoubleSerializesWithFraction() throws {
        XCTAssertEqual(try JSONValue.double(86_400).jsonString(), "86400.0")
        XCTAssertEqual(try JSONValue.int(86_400).jsonString(), "86400")
        XCTAssertEqual(try JSONValue.double(1.5).jsonString(), "1.5")
    }

    func testStoredSshKeyCreatedAtFromShintermNumber() throws {
        let parsed = try JSONValue(parsingJSON: #"{"id":"k","name":"n","createdAt":86400.0,"comment":null}"#)
        let object = try XCTUnwrap(parsed.objectValue)
        let key = StoredSshKey(object: object)
        XCTAssertEqual(key.createdAt, Date(timeIntervalSinceReferenceDate: 86_400))
    }

    func testStoredSshKeyCreatedAtFromFractionalShintermNumber() throws {
        let parsed = try JSONValue(parsingJSON: #"{"id":"k","name":"n","createdAt":725000000.5,"comment":null}"#)
        let object = try XCTUnwrap(parsed.objectValue)
        let key = StoredSshKey(object: object)
        XCTAssertEqual(key.createdAt.timeIntervalSince1970, 978_307_200 + 725_000_000.5, accuracy: 0.001)
    }

    func testStoredSshKeyCreatedAtFromEpochMillisIntStaysEpochMillis() throws {
        // Dart parity: a JSON int date is epoch milliseconds (see _dateTimeFromJson).
        let parsed = try JSONValue(parsingJSON: #"{"id":"k","name":"n","createdAt":1704067200000,"comment":null}"#)
        let object = try XCTUnwrap(parsed.objectValue)
        let key = StoredSshKey(object: object)
        XCTAssertEqual(key.createdAt, Date(timeIntervalSince1970: 1_704_067_200))
    }

    func testMalformedJSONThrows() {
        XCTAssertThrowsError(try JSONValue(parsingJSON: #"{not json"#))
        XCTAssertThrowsError(try JSONValue(parsingJSON: ""))
    }
}
