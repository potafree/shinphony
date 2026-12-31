#if canImport(UIKit)
import UIKit
import XCTest
@testable import ShinDesign

@MainActor
final class R7fBarMinimizationTests: XCTestCase {
    func testNeverMinimizeSetsOnlyTheBehaviour() throws {
        let item = UINavigationItem(title: "Key Bar")
        item.shinNeverMinimizeBar()
        XCTAssertTrue(item.shinBarNeverMinimizes)
        #if compiler(>=6.4)
        guard #available(iOS 27.0, macCatalyst 27.0, *) else { return }
        XCTAssertEqual(item.navigationBarMinimization.minimizationBehavior, .never)
        XCTAssertEqual(item.navigationBarMinimization.safeAreaAdjustment, UIBarMinimization().safeAreaAdjustment)
        XCTAssertEqual(item.navigationBarMinimization.restorationBehavior, UIBarMinimization().restorationBehavior)
        item.shinNeverMinimizeBar()
        XCTAssertEqual(item.navigationBarMinimization.minimizationBehavior, .never, "idempotent")
        #endif
    }

    func testABrowsingPageKeepsTheSystemBehaviour() throws {
        #if compiler(>=6.4)
        guard #available(iOS 27.0, macCatalyst 27.0, *) else { throw XCTSkip("iOS 27+") }
        XCTAssertFalse(UINavigationItem(title: "Home").shinBarNeverMinimizes)
        #else
        throw XCTSkip("iOS 27 SDK requires Swift 6.4+")
        #endif
    }
}
#endif
