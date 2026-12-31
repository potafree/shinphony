import XCTest
@testable import ShinStore

final class ShinStoreTests: XCTestCase {
    func testSkeletonPlaceholder() {
        XCTAssertEqual(ShinStoreSkeleton.packageName, "ShinStore")
    }
}
