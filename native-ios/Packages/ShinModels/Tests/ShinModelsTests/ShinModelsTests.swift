import XCTest
@testable import ShinModels

final class ShinModelsTests: XCTestCase {
    func testSkeletonPlaceholder() {
        XCTAssertEqual(ShinModelsSkeleton.packageName, "ShinModels")
    }
}
