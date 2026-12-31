import XCTest
import ShinModels
@testable import Sessions

/// Port of test/rex_discovery_test.dart (3) and the Rex parts of
/// flutter_test/rex_tree_test.dart (3).
final class RexDiscoveryTests: XCTestCase {
    private final class Attached: @unchecked Sendable {
        let lock = NSLock()
        var sessions = Set<String>()
    }

    /// Rex preview.25: `session.view` answers `conflict` unless this
    /// connection attached the session.
    private func fakeRex(refuseAttach: Bool = false) -> RexFakeControl {
        let attached = Attached()
        return RexFakeControl { _, method, payload in
            let id = payload["session_id"] as? String ?? ""
            switch method {
            case "session.list":
                return .payload(["sessions": [["session_id": RexExample.session, "label": "shy-cedar"]]])
            case "session.attach":
                if refuseAttach { return .error("conflict") }
                attached.lock.withLock { _ = attached.sessions.insert(id) }
                return .payload(["client_id": "client:example", "view": RexExample.view()])
            case "session.view":
                return attached.lock.withLock { attached.sessions.contains(id) }
                    ? .payload(RexExample.view()) : .error("conflict")
            default:
                return .error("not_found")
            }
        }
    }

    func testDiscoveryListsASessionRexOnlyShowsToAnAttachedStream() async throws {
        let control = try await fakeRex().connect()
        let targets = try await RexProvider.listTargets(control, server: RexExample.server)
        XCTAssertEqual(targets.map(\.block), [RexExample.block])
        XCTAssertEqual(targets.first?.sessionLabel, "shy-cedar")
        await control.close()
    }

    func testAWindowOnlyRouteFindsItsBlockOnAnAttachOnlyServer() async throws {
        let control = try await fakeRex().connect()
        let found = try await RexProvider.locate(
            block: RexExample.block,
            sessions: { [RexExample.session] },
            view: { id in
                try RexProvider.targets(view: try await RexProvider.readView(control, session: id),
                                        socket: RexExample.socket, instance: RexExample.instance,
                                        host: RexExample.host)
            })
        XCTAssertEqual(found.sessionId, RexExample.session)
        await control.close()
    }

    func testWhenNoSessionCanBeShownTheFailureKeepsRexOwnCode() async throws {
        let control = try await fakeRex(refuseAttach: true).connect()
        do {
            _ = try await RexProvider.listTargets(control, server: RexExample.server)
            XCTFail("expected view_unavailable")
        } catch let failure as RexFailure {
            XCTAssertEqual(failure.code, "view_unavailable")
            XCTAssertEqual(failure.cause, "conflict")
        }
        XCTAssertEqual(RexFailure("view_unavailable", cause: "conflict").message,
                       "Rex could not show this session right now (Rex: conflict). Refresh to try again.")
        await control.close()
    }

    func testAnEmptyRexListsNoTargetsWithoutAFailure() async throws {
        let control = try await RexFakeControl { _, method, _ in
            method == "session.list" ? .payload(["sessions": [Any]()]) : .error("not_found")
        }.connect()
        let targets = try await RexProvider.listTargets(control, server: RexExample.server)
        XCTAssertEqual(targets, [])
        await control.close()
    }

    func testMoreThan128SessionsIsASessionLimit() async throws {
        let rows = (0..<129).map { ["session_id": String(format: "session:01a21798-2270-7290-9f15-%012d", $0)] }
        let control = try await RexFakeControl { _, method, _ in
            method == "session.list" ? .payload(["sessions": rows]) : .error("not_found")
        }.connect()
        do {
            _ = try await RexProvider.listTargets(control, server: RexExample.server)
            XCTFail("expected session_limit")
        } catch let failure as RexFailure {
            XCTAssertEqual(failure.code, "session_limit")
        }
        await control.close()
    }

    func testARexPaneKeepsItsSessionLabel() throws {
        let target = try XCTUnwrap(try RexProvider.targets(
            view: RexExample.view(label: "example"), socket: RexExample.socket,
            instance: RexExample.instance, host: RexExample.host).first)
        XCTAssertEqual(target.sessionLabel, "example")
        let saved = target.remoteSessionTarget
        XCTAssertEqual(saved.manager, .rex)
        XCTAssertEqual(saved.name, RexExample.block)
        let reloaded = try JSONDecoder().decode(RemoteSessionTarget.self, from: try JSONEncoder().encode(saved))
        let back = try XCTUnwrap(RexTarget(reloaded))
        XCTAssertEqual(back.sessionLabel, "example")
        XCTAssertTrue(back.sameTerminal(target))
        XCTAssertNil(RexTarget(RemoteSessionTarget(manager: .tmux, name: "work")))
    }
}

final class RexDiscoveryPaceTests: XCTestCase {
    private final class World: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_795_000_000)
        var fetches = 0
        var failWith: Error?
        func fetch() async throws -> [RexTarget] {
            fetches += 1
            if let failWith { throw failWith }
            return [RexTarget(block: RexExample.block, socket: RexExample.socket, sessionId: RexExample.session)]
        }
    }

    func testTheDiscoveryCadenceIs30SecondsAndAFailureWaitsFiveMinutes() {
        XCTAssertEqual(RexDiscoveryPace.interval, 30)
        XCTAssertEqual(RexDiscoveryPace.failureBackoff, 300)
    }

    func testPollsInsideTheIntervalReuseTheLastRead() async throws {
        let world = World()
        let pace = RexDiscoveryPace(clock: { world.now })
        _ = try await pace.load(world.fetch)
        world.now += RexDiscoveryPace.interval - 1
        let reused = try await pace.load(world.fetch)
        XCTAssertEqual(reused.count, 1)
        XCTAssertEqual(world.fetches, 1)
        world.now += 1
        _ = try await pace.load(world.fetch)
        XCTAssertEqual(world.fetches, 2)
    }

    func testAHostWithoutAUsableRexIsAskedAgainOnlyAfterTheBackoff() async throws {
        let world = World()
        let pace = RexDiscoveryPace(clock: { world.now })
        world.failWith = RexFailure("not_installed")
        do {
            _ = try await pace.load(world.fetch)
            XCTFail("expected not_installed")
        } catch {
            XCTAssertEqual((error as? RexFailure)?.code, "not_installed")
        }
        world.now += RexDiscoveryPace.interval
        do {
            _ = try await pace.load(world.fetch)
            XCTFail("expected the cached failure")
        } catch {
            XCTAssertEqual((error as? RexFailure)?.code, "not_installed")
        }
        XCTAssertEqual(world.fetches, 1)
        world.now += RexDiscoveryPace.failureBackoff
        world.failWith = nil
        let targets = try await pace.load(world.fetch)
        XCTAssertEqual(targets.count, 1)
        XCTAssertEqual(world.fetches, 2)
    }
}
