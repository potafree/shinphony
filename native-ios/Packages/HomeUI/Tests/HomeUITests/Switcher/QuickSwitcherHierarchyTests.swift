import XCTest
@testable import HomeUI

final class QuickSwitcherHierarchyTests: XCTestCase {
    func testSameNamedComputersAndNestedLeaf() {
        let leaf = SwitcherSession(id: "leaf", name: "Worker", hostName: "Mac", serverID: "one",
                                   parentSessionID: "root", ancestry: ["Coordinator"])
        let other = SwitcherSession(id: "other", name: "Worker", hostName: "Mac", serverID: "two")
        let root = SwitcherSession(id: "root", name: "Coordinator", hostName: "Mac", serverID: "one")
        let sections = switcherSections([leaf, other, root], query: "").filter { $0.kind != .recent }
        XCTAssertEqual(sections.count, 2)
        XCTAssertEqual(sections.first?.rows.map(\.id), ["root", "leaf"])
        XCTAssertEqual(sections.first?.rows.last?.depth, 1)
        XCTAssertEqual(filterSwitcherSessions([leaf, other, root], query: "Coordinator").map(\.id), ["leaf", "root"])
    }
}
