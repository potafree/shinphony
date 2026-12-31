import Foundation
import XCTest

enum SettingsTestHelpers {
    static func jsonObject(_ data: Data) throws -> Any {
        return try JSONSerialization.jsonObject(with: data, options: [.allowFragments])
    }

    static func structurallyEqual(_ lhs: Any, _ rhs: Any) -> Bool {
        if let lhsDict = lhs as? NSDictionary, let rhsDict = rhs as? NSDictionary {
            return lhsDict.isEqual(rhsDict)
        }
        if let lhsArray = lhs as? NSArray, let rhsArray = rhs as? NSArray {
            return lhsArray.isEqual(rhsArray)
        }
        if let lhsString = lhs as? NSString, let rhsString = rhs as? NSString {
            return lhsString.isEqual(rhsString)
        }
        if let lhsNumber = lhs as? NSNumber, let rhsNumber = rhs as? NSNumber {
            return lhsNumber.doubleValue == rhsNumber.doubleValue
        }
        return false
    }

    static func assertRoundTrips<T: Codable>(_ type: T.Type, sample: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let sampleObject = try jsonObject(Data(sample.utf8))
        let decoded = try JSONDecoder().decode(T.self, from: Data(sample.utf8))
        let encodedObject = try jsonObject(JSONEncoder().encode(decoded))
        XCTAssertTrue(structurallyEqual(sampleObject, encodedObject), "round trip mismatch: \(encodedObject) != \(sampleObject)", file: file, line: line)
    }

    static func encode<T: Encodable>(_ value: T) throws -> Any {
        return try jsonObject(JSONEncoder().encode(value))
    }

    static func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        return try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }
}
