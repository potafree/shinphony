import AppShell
import Foundation
import XCTest

final class ShellRestorationTests: XCTestCase {
    func testRestorationStateRoundTrips() throws {
        let state = ShellRestorationState(selectedEntry: "spike.connect", showsContent: true)
        let data = try XCTUnwrap(state.encoded())
        XCTAssertEqual(ShellRestorationState(data: data), state)
    }

    func testGarbageOrNewerStateRestoresInitial() {
        XCTAssertEqual(ShellRestorationState(data: Data("not json".utf8)), .initial)
        XCTAssertEqual(ShellRestorationState(data: nil), .initial)
        let newer = Data(#"{"version":99,"selectedEntry":"x","showsContent":true}"#.utf8)
        XCTAssertEqual(ShellRestorationState(data: newer), .initial)
        let partial = Data(#"{"version":1}"#.utf8)
        XCTAssertEqual(ShellRestorationState(data: partial), .initial)
    }

    func testActivityTypeIsTheDeclaredSceneActivity() {
        XCTAssertEqual(ShellRestorationState.activityType, "net.potafree.shinphony.scene")
    }
}
