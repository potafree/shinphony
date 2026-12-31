import XCTest

final class G3CatalogTests: XCTestCase {
    func testCatalogHasFourteenMockups() {
        XCTAssertEqual(G3Catalog.allMockups.count, 14)
        XCTAssertEqual(G3Catalog.flutterMockups.count, 4)
        XCTAssertEqual(G3Catalog.nativeMockups.count, 10)
    }

    func testCatalogMatrixAndFileNames() {
        let names = G3Catalog.allMockups.map(\.fileName)
        XCTAssertEqual(Set(names).count, 14)
        XCTAssertEqual(Set(G3Catalog.allMockups.filter { $0.scene == "one-list-a" }.map(\.deviceName)), ["iphone", "ipad"])
        XCTAssertEqual(Set(G3Catalog.allMockups.filter { $0.scene == "one-list-b" }.map(\.themeName)), ["shinphony-dark", "solarized-light"])
        XCTAssertEqual(G3Catalog.allMockups.filter { $0.scene == "terminal-page" }.count, 2)
        XCTAssertTrue(G3Catalog.allMockups.allSatisfy { $0.fileName.hasSuffix(".png") })
        XCTAssertTrue(G3Catalog.allMockups.filter { $0.deviceName == "iphone" }.allSatisfy { $0.width == 390 && $0.height == 844 })
        XCTAssertTrue(G3Catalog.allMockups.filter { $0.deviceName == "ipad" }.allSatisfy { $0.width == 1180 && $0.height == 820 })
    }

    func testExampleDataUsesDocumentationAddressesAndExampleUser() {
        XCTAssertEqual(G3ExampleData.user, "alex")
        XCTAssertEqual(G3ExampleData.macMiniHost, "192.0.2.10")
        XCTAssertEqual(G3ExampleData.devboxHost, "192.0.2.20")
    }
}
