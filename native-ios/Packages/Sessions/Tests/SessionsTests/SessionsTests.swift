import XCTest
@testable import Sessions

final class SessionsTests: XCTestCase {
    func testEchoSourceConformsToProtocol() {
        let source: any RemoteTerminalSource = EchoSource()
        XCTAssertEqual(source.state, .idle)
    }
}
