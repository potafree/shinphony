import ShinConnect
import ShinKit
import ShinModels
import XCTest

/// #740 point 1: a connect that keeps retrying (D9) says why its last round failed, so a surface can show the cause
/// while the rounds go on. The retry policy itself is not changed here.
final class ConnectionRetryTests: XCTestCase {
    private func nextNonEmpty(
        _ updates: inout AsyncStream<[String: ConnectFailure]>.AsyncIterator
    ) async -> [String: ConnectFailure]? {
        while let next = await updates.next() {
            if !next.isEmpty { return next }
        }
        return nil
    }

    func testCauseIsPublishedAfterTheFirstFailedDialWhileRoundsContinue() async {
        for entry in [EnsureEntry.tap, .retry, .switchTo, .restore] {
            let world = EnsureWorld(connector: ScriptConnector([], then: .fail(.dns)))
            var updates = await world.pool.retryUpdates().makeAsyncIterator()
            let first = await updates.next()
            XCTAssertEqual(first, [:], entry.code)
            let started = world.clock.uptime
            let task = world.ensure(EnsureWorld.target("home:s1"), .interactive, entry)
            let retrying = await nextNonEmpty(&updates)
            XCTAssertEqual(retrying?["home:s1"]?.cause, .dns, entry.code)
            // Published at the first failed dial, before any pause between rounds.
            XCTAssertLessThanOrEqual(world.clock.uptime - started, .seconds(6), entry.code)
            let dialsThen = await world.connector.dials
            XCTAssertEqual(dialsThen, 1, entry.code)

            let outcome = await world.drive(task)
            XCTAssertEqual(outcome.label, "failed", entry.code)
            // D9 untouched: the rounds went on after the cause was shown.
            let dials = await world.connector.dials
            XCTAssertGreaterThan(dials, 1, entry.code)
            var last = retrying
            while let next = await updates.next() {
                last = next
                if next.isEmpty { break }
            }
            XCTAssertEqual(last, [:], "the cause is cleared when the connect ends (\(entry.code))")
        }
    }

    func testCauseIsClearedWhenALaterRoundConnects() async {
        let world = EnsureWorld(connector: ScriptConnector([.fail(.unreachable)]))
        var updates = await world.pool.retryUpdates().makeAsyncIterator()
        _ = await updates.next()
        let task = world.ensure(EnsureWorld.target("session-1"), .interactive, .tap)
        let retrying = await nextNonEmpty(&updates)
        XCTAssertEqual(retrying?["session-1"]?.cause, .unreachable)
        let outcome = await world.drive(task)
        XCTAssertEqual(outcome.label, "connected")
        let cleared = await updates.next()
        XCTAssertEqual(cleared, [:])
    }

    func testAConnectThatEndsAtItsFirstFailurePublishesNothing() async {
        // Sign-in rejected is not retried: the outcome carries the cause.
        let world = EnsureWorld(connector: ScriptConnector([.fail(.authRejected)]))
        let outcome = await world.drive(world.ensure(EnsureWorld.target(), .interactive, .tap))
        XCTAssertEqual(outcome.label, "failed")
        var updates = await world.pool.retryUpdates().makeAsyncIterator()
        let now = await updates.next()
        XCTAssertEqual(now, [:])
    }

    func testNetworkCopyNamesTheHostAndTheNextCheck() {
        func failure(_ cause: ConnectCause, hop: HopScope = .target) -> ConnectFailure {
            ConnectFailure(hop: hop, stage: .session, cause: cause)
        }
        let home = ConnectPeer(host: "mini.local", port: 22, isLocal: true, device: "iPhone")
        let cloud = ConnectPeer(host: "build.example.com", port: 2222, isLocal: false, device: "iPad")
        XCTAssertEqual(ConnectFailureCopy.network(failure(.dns), peer: home),
                       ConnectFailureCopy(status: "Can't find mini.local", detail: "Are you on its network or VPN?"))
        XCTAssertEqual(ConnectFailureCopy.network(failure(.unreachable), peer: home),
                       ConnectFailureCopy(status: "Can't reach mini.local", detail: "Are you on its network or VPN?"))
        XCTAssertEqual(ConnectFailureCopy.network(failure(.timeout), peer: home)?.status, "Can't reach mini.local")
        XCTAssertEqual(ConnectFailureCopy.network(failure(.unreachable), peer: cloud),
                       ConnectFailureCopy(status: "Can't reach build.example.com", detail: "Check this iPad's connection."))
        XCTAssertEqual(ConnectFailureCopy.network(failure(.timeout), peer: cloud)?.detail, "Check this iPad's connection.")
        XCTAssertEqual(ConnectFailureCopy.network(failure(.refused), peer: cloud),
                       ConnectFailureCopy(status: "build.example.com refused the connection",
                                          detail: "Is SSH running on port 2222?"))
        // Other causes, and a jump host's failure (the saved address is not the one that failed), keep their own copy.
        XCTAssertNil(ConnectFailureCopy.network(failure(.authRejected), peer: home))
        XCTAssertNil(ConnectFailureCopy.network(failure(.dns, hop: .jump(index: 0)), peer: home))
    }
}
