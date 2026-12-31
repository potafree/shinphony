import XCTest

/// SP-01: the UI-test target exists and the shell launches. SP-12 grows
/// this into the external measurement harness.
final class ShinphonyUITests: XCTestCase {
    func testShellLaunches() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.otherElements["shinphony-root"].waitForExistence(timeout: 10))
    }
}
