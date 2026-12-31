@testable import AppCore
import Foundation
import ShinConnect
import ShinKit
import ShinModels
import XCTest

/// #740 point 1: while a session's connect keeps retrying, the session carries the cause of its last failed round,
/// so the terminal page can say it. It is gone as soon as the connect ends either way.
final class RegistryRetryCauseTests: XCTestCase {
    private let dns = ConnectFailure(hop: .target, stage: .session, cause: .dns)

    func testASessionCarriesTheCauseWhileItsConnectRetriesAndDropsItWhenTheConnectEnds() async {
        let world = World()
        await world.ensurer.gate("shell")
        let opening = Task { await world.open(World.prod) }
        await eventually("connect in flight") { await world.ensurer.waitingCount("shell") == 1 }
        let id = await world.registry.snapshot().sessions.first?.id ?? ""
        let before = await world.session(id)
        XCTAssertEqual(before.status, .connecting)
        XCTAssertNil(before.retrying)

        await world.registry.connectRetrying([id: dns])
        let retrying = await world.session(id)
        XCTAssertEqual(retrying.status, .connecting)
        XCTAssertEqual(retrying.retrying, dns)

        await world.registry.connectRetrying([:])
        let cleared = await world.session(id)
        XCTAssertNil(cleared.retrying)

        await world.registry.connectRetrying([id: dns])
        await world.ensurer.release("shell", .failed(EnsureFailure(cause: .connect(dns), attach: nil, rounds: 3)))
        _ = await opening.value
        let failed = await world.session(id)
        XCTAssertEqual(failed.status, .failed)
        XCTAssertEqual(failed.failure, .connect(dns))
        XCTAssertNil(failed.retrying, "the final state shows the failure, not a retry")
    }

    func testACauseForASessionThatIsNotConnectingIsIgnored() async {
        let world = World()
        let session = await world.open(World.prod)
        let connected = await world.session(session.id)
        XCTAssertEqual(connected.status, .connected)
        await world.registry.connectRetrying([session.id: dns, "unknown": dns])
        let after = await world.session(session.id)
        XCTAssertNil(after.retrying)
    }
}
