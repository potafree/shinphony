import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import XCTest

final class EnsureEntryTests: XCTestCase {
    private func ensured(_ world: EnsureWorld, trigger: EnsureEntry) -> [TraceEntry] {
        world.entries("connect.ensure").filter { $0.outcome == .ok && $0.data["trigger"] == .string(trigger.code) }
    }

    func testReturnToTheFrontCallsTheOneEnsure() async {
        let world = EnsureWorld()
        let target = EnsureWorld.target()
        _ = await world.ensure(target, .interactive, .restore).value
        await world.pool.connectionEnded(target.id)
        let outcome = await world.ensure(target, .silent, .foreground).value
        XCTAssertEqual(outcome.label, "connected")
        let dials = await world.connector.dials
        XCTAssertEqual(dials, 2)
        XCTAssertEqual(ensured(world, trigger: .foreground).count, 1)
    }

    func testSwitchingToASessionCallsTheOneEnsure() async {
        let world = EnsureWorld()
        let outcome = await world.ensure(EnsureWorld.target(attach: EnsureWorld.work), .interactive, .switchTo).value
        XCTAssertEqual(outcome.connected?.attach, EnsureWorld.work)
        let dials = await world.connector.dials
        XCTAssertEqual(dials, 1)
        XCTAssertEqual(ensured(world, trigger: .switchTo).count, 1)
    }

    func testATapCallsTheOneEnsureAndRedialsADeadConnection() async throws {
        let world = EnsureWorld()
        let target = EnsureWorld.target(attach: EnsureWorld.terminal)
        _ = await world.ensure(target, .interactive, .restore).value
        let first = try await XCTUnwrapAsync(await world.connector.connections.first)
        await first.fail(with: ConnectFailure(hop: .target, stage: .channel, cause: .closed))
        let outcome = await world.ensure(target, .interactive, .tap).value
        XCTAssertEqual(outcome.connected?.reused, false)
        XCTAssertEqual(outcome.connected?.attach, EnsureWorld.terminal)
        let dials = await world.connector.dials
        XCTAssertEqual(dials, 2)
        XCTAssertEqual(world.entries("connect.probe_failed").count, 1)
        XCTAssertEqual(ensured(world, trigger: .tap).count, 1)
        let closed = await first.closed
        XCTAssertTrue(closed)
    }

    /// #860: coming back to the front must probe the live connection too, not only a tap, so a session whose
    /// SSH socket died while the app was away is redialled instead of showing a fake green Connected forever.
    func testForegroundReturnProbesLiveConnectionAndRedialsWhenDead() async throws {
        let world = EnsureWorld()
        let target = EnsureWorld.target(attach: EnsureWorld.terminal)
        _ = await world.ensure(target, .interactive, .restore).value
        let first = try await XCTUnwrapAsync(await world.connector.connections.first)
        await first.fail(with: ConnectFailure(hop: .target, stage: .channel, cause: .closed))
        let outcome = await world.ensure(target, .silent, .foreground).value
        XCTAssertEqual(outcome.connected?.reused, false)
        XCTAssertEqual(outcome.connected?.attach, EnsureWorld.terminal)
        let dials = await world.connector.dials
        XCTAssertEqual(dials, 2)
        XCTAssertEqual(world.entries("connect.probe_failed").count, 1)
        XCTAssertEqual(ensured(world, trigger: .foreground).count, 1)
        let closed = await first.closed
        XCTAssertTrue(closed)
    }

    func testRetryCallsTheOneEnsure() async {
        let world = EnsureWorld(connector: ScriptConnector([.fail(.authRejected)]))
        let target = EnsureWorld.target()
        let failed = await world.ensure(target, .interactive, .switchTo).value
        XCTAssertEqual(failed.label, "failed")
        let outcome = await world.ensure(target, .interactive, .retry).value
        XCTAssertEqual(outcome.label, "connected")
        let dials = await world.connector.dials
        XCTAssertEqual(dials, 2)
        XCTAssertEqual(ensured(world, trigger: .retry).count, 1)
    }

    func testRestoreCallsTheOneEnsure() async {
        let world = EnsureWorld()
        let outcome = await world.ensure(EnsureWorld.target(attach: EnsureWorld.work), .silent, .restore).value
        XCTAssertEqual(outcome.connected?.attach, EnsureWorld.work)
        let checks = await world.check.checks
        XCTAssertEqual(checks, [EnsureWorld.work])
        XCTAssertEqual(ensured(world, trigger: .restore).count, 1)
    }

    func testEveryEntryReachesTheSameDialSite() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/ShinConnect/Ensure")
        let files = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
        let dialSites = try files.filter { $0.pathExtension == "swift" }.map { file in
            try String(contentsOf: file, encoding: .utf8).components(separatedBy: "connector.connect(").count - 1
        }.reduce(0, +)
        XCTAssertEqual(dialSites, 1)
        XCTAssertEqual(EnsureEntry.allCases.map(\.code), ["return", "focus", "tap", "retry", "restore", "poll"])
    }
}
