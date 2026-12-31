@testable import AppCore
import Foundation
import ShinKitTesting
import ShinModels
import XCTest

/// #979 PW-D5: tab visibility and app background/foreground transitions drive `RemoteTerminalSource.setForegroundVisible`
/// through `OpenSessionRegistry` and `LiveSession`, so hidden/background Mosh sessions quiesce idle UDP heartbeats.
final class RegistryVisibilityTests: XCTestCase {
    func testSetVisibleSessionShowsFrontTabAndHidesOthers() async {
        let world = World()
        _ = await world.registry.restore(connect: false)
        let tabA = await world.open(World.prod, entry: .restore)
        let tabB = await world.open(World.staging, entry: .restore)
        let sourceA = try? XCTUnwrap(world.sources.last(tabA.id))
        let sourceB = try? XCTUnwrap(world.sources.last(tabB.id))
        XCTAssertNotNil(sourceA)
        XCTAssertNotNil(sourceB)

        await world.registry.setVisibleSession(tabA.id)
        XCTAssertEqual(sourceA?.isForegroundVisible, true)
        XCTAssertEqual(sourceB?.isForegroundVisible, false)

        await world.registry.setVisibleSession(tabB.id)
        XCTAssertEqual(sourceA?.isForegroundVisible, false)
        XCTAssertEqual(sourceB?.isForegroundVisible, true)

        await world.registry.setVisibleSession(nil)
        XCTAssertEqual(sourceA?.isForegroundVisible, false)
        XCTAssertEqual(sourceB?.isForegroundVisible, false)
    }

    func testBackgroundHidesAllAndForegroundRestoresOnlyVisibleTab() async throws {
        let world = World()
        world.settings.set(BackgroundKeepAliveSettings(scope: .all))
        _ = await world.registry.restore(connect: false)
        let tabA = await world.open(World.prod, entry: .restore)
        let tabB = await world.open(World.staging, entry: .restore)
        let sourceA = try XCTUnwrap(world.sources.last(tabA.id))
        let sourceB = try XCTUnwrap(world.sources.last(tabB.id))

        await world.registry.setVisibleSession(tabA.id)
        XCTAssertTrue(sourceA.isForegroundVisible)
        XCTAssertFalse(sourceB.isForegroundVisible)

        await world.registry.phaseChanged(.background)
        XCTAssertFalse(sourceA.isForegroundVisible, "background must hide the visible tab")
        XCTAssertFalse(sourceB.isForegroundVisible, "background keeps hidden tabs hidden")

        // Visibility updates while in background must keep every session hidden.
        await world.registry.setVisibleSession(tabA.id)
        XCTAssertFalse(sourceA.isForegroundVisible)
        XCTAssertFalse(sourceB.isForegroundVisible)

        await world.registry.phaseChanged(.active)
        XCTAssertTrue(sourceA.isForegroundVisible, "foreground restores the visible tab")
        XCTAssertFalse(sourceB.isForegroundVisible, "foreground keeps non-visible tabs hidden")
    }

    func testLiveSessionAttachWhileHiddenForwardsFalseToNewSource() async {
        let session = LiveSession(
            id: "s1", clock: ManualClock(), policy: SessionPolicy()
        ) { _ in }
        await session.setForegroundVisible(false)

        let source = FakeSource()
        let attempt = await session.beginAttempt()
        let attached = await session.attach(source.bundle(), attempt: attempt)
        XCTAssertTrue(attached)
        XCTAssertFalse(source.isForegroundVisible)
        XCTAssertEqual(source.visibilityLog, [false])

        await session.setForegroundVisible(true)
        XCTAssertTrue(source.isForegroundVisible)
        XCTAssertEqual(source.visibilityLog, [false, true])
    }
}
