import Foundation
import XCTest
@testable import ShinTrace

final class TapTraceStoreTests: XCTestCase {
    private var suite = ""

    override func setUp() {
        super.setUp()
        suite = "mg1.tap-trace.\(UUID().uuidString)"
    }

    override func tearDown() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testTheFlutterKeyNameHoldsTheTrace() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(["{\"v\":1}"], forKey: "flutter.tapTrace.v1")
        let store = UserDefaultsTapTraceStore(defaults: defaults)

        XCTAssertEqual(try store.load(), ["{\"v\":1}"])

        try store.save(["line-a", "line-b"])
        XCTAssertEqual(defaults.stringArray(forKey: "flutter.tapTrace.v1"), ["line-a", "line-b"])
        XCTAssertNil(defaults.object(forKey: "tapTrace.v1"))

        try store.clear()
        XCTAssertNil(defaults.object(forKey: "flutter.tapTrace.v1"))
    }

    func testAnEmptyStoreReadsAsNoTrace() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(try UserDefaultsTapTraceStore(defaults: defaults).load(), [])
    }
}
