@testable import AppCore
import Foundation
import ShinConnect
import ShinKit
import ShinKitTesting
import ShinModels
import XCTest

/// #944 (P0, 1.3.1 Build 248): after a Face ID cold open + Retry, and after a lock-screen drop + wake reconnect, the
/// terminal looked connected but typing reached nothing. These run the real deferred `HcAttachSource` the app builds
/// for an hc target (it opens its attach PTY at the first grid it is given) over an echoing fake PTY.
final class Issue944ReconnectInputTests: XCTestCase {
    private let host = ServerProfile(id: "demo-host", name: "demo-host", host: "example.test", port: 22, username: "user")

    private func restoredHc() async -> World {
        let tab = TerminalWorkspaceTabState(id: "a", serverId: "demo-host", title: "agent", remoteTarget: hc())
        let world = World(servers: [host], layout: TerminalWorkspaceLayout(tabs: [tab], activeSessionId: "a"))
        world.sources.useRealHcAttach()
        _ = await world.registry.restore(connect: false)
        return world
    }

    private func live(_ world: World) async -> LiveSession {
        guard let live = await world.registry.terminal(of: "a") as? LiveSession else {
            XCTFail("no terminal")
            fatalError()
        }
        return live
    }

    private func settle() async {
        for _ in 0..<2_000 { await Task.yield() }
    }

    /// Scenario 1: Home on a cold launch, nothing connected, the key behind Face ID. The launch restore runs silent
    /// and cannot use the key; the person taps the session, Face ID runs for the tap, passes, they tap Retry.
    func testScenario1FaceIDColdOpenNeverFlashesAFailureAndRetryTypesIntoTheNewPTY() async {
        let world = await restoredHc()
        let registry = world.registry
        let terminal = await live(world)
        let reader = OutputReader()
        await reader.read(terminal)
        let statuses = Log<SessionStatus>()
        let updates = await registry.updates()
        let watcher = Task { for await snapshot in updates { if let s = snapshot.session("a") { statuses.add(s.status) } } }
        defer { watcher.cancel() }
        // The page was pushed and laid out on the tap: the view reported its grid once (TF-239 latches it after).
        await terminal.resize(columns: 100, rows: 40)

        await world.ensurer.gate("t1zp")
        let restore = Task { await registry.connectRestored() }
        await eventually("silent restore in flight") { await world.ensurer.waitingCount("t1zp") == 1 }
        _ = await registry.prepareFocus("a", overridesDisconnect: true)
        let tapStart = statuses.values.count
        let tap = Task { await registry.connectOpened("a", entry: .tap) }
        await settle()
        // The silent restore needs the person (Face ID): the tap's interactive connect takes over at once.
        await world.ensurer.release("t1zp", .needsUser(.target))
        await eventually("interactive connect in flight (Face ID up)") {
            let interactive = await world.ensurer.calls.filter { $0.intent == .interactive }.count
            let waiting = await world.ensurer.waitingCount("t1zp")
            return interactive == 1 && waiting == 1
        }
        await settle()
        let whileFaceID = Array(statuses.values.dropFirst(tapStart))
        XCTAssertFalse(
            whileFaceID.contains { if case .needsUser = $0 { true } else { $0 == .failed || $0 == .disconnected } },
            "no failure line while the tap's Face ID is in flight: \(whileFaceID)")
        let midFlight = await world.session("a").status
        XCTAssertEqual(midFlight, .connecting)

        await world.ensurer.ungate("t1zp")
        await world.ensurer.release("t1zp")
        await tap.value
        await restore.value
        await eventually("connected") { await world.session("a").isConnected }
        // The person taps Retry on the page anyway.
        await registry.retry("a")
        let retried = await world.session("a").status
        XCTAssertEqual(retried, .connected)

        await terminal.send("echo hi\r")
        await terminal.flushInput()
        await settle()
        let ptys = world.sources.hcPTYs("a")
        XCTAssertEqual(ptys.count, 1, "the hc attach PTY opened")
        XCTAssertEqual(ptys.last?.openedAt, TerminalSize(columns: 100, rows: 40), "at the grid the view reported")
        XCTAssertEqual(ptys.last?.stdin, "echo hi\r", "typing reaches the connected PTY's stdin")
        await eventually("echo rendered") { reader.text.contains("echo hi") }
    }

    /// Scenario 2: an active hc session, the phone locked ~10 s, the socket closed by the system, the app returns and
    /// reconnects by itself. The grid did not change (TF-239 latch), so no resize comes after the reconnect.
    func testScenario2LockScreenDropAndWakeReconnectTypesIntoTheReconnectedPTY() async {
        let world = await restoredHc()
        let registry = world.registry
        let terminal = await live(world)
        let reader = OutputReader()
        await reader.read(terminal)
        await terminal.resize(columns: 100, rows: 40)
        await registry.retry("a")
        await eventually("connected") { await world.session("a").isConnected }
        // First open: the status line goes away and the latched grid grows once; that resize opens the attach.
        await terminal.resize(columns: 100, rows: 42)
        await terminal.send("pwd\r")
        await terminal.flushInput()
        await eventually("first PTY took input") { world.sources.hcPTYs("a").first?.stdin == "pwd\r" }

        await registry.phaseChanged(.inactive)
        await registry.phaseChanged(.background)
        world.sources.hcPTYs("a").first?.drop()
        await world.ensurer.drop("a")
        await eventually("lost in the background") { await world.session("a").reconnectOnForeground }
        await registry.phaseChanged(.inactive)
        await registry.phaseChanged(.active)
        await eventually("reconnected") { await world.session("a").isConnected }
        await settle()

        await terminal.send("ls\r")
        await terminal.flushInput()
        await settle()
        let ptys = world.sources.hcPTYs("a")
        XCTAssertEqual(ptys.count, 2, "the reconnect opened a new attach PTY")
        XCTAssertEqual(ptys.last?.openedAt, TerminalSize(columns: 100, rows: 42), "at the grid the view holds")
        XCTAssertEqual(ptys.last?.stdin, "ls\r", "zero dropped writes: typing reaches the reconnected PTY")
        XCTAssertEqual(ptys.first?.stdin, "pwd\r", "nothing went to the dead PTY")
        let session = await world.session("a")
        XCTAssertEqual(session.status, .connected)
        await eventually("ls rendered") { reader.text.hasSuffix("ls\r") }
    }

    /// The SP-15 contract stays: a source that is attached before the view ever reported a grid waits for it,
    /// instead of opening the hc attach at a made-up 80 x 24.
    func testAnAttachBeforeAnyGridStillWaitsForTheFirstResize() async {
        let world = await restoredHc()
        let terminal = await live(world)
        await world.registry.retry("a")
        await eventually("connected") { await world.session("a").isConnected }
        await settle()
        XCTAssertEqual(world.sources.hcPTYs("a").count, 0)
        await terminal.resize(columns: 90, rows: 30)
        XCTAssertEqual(world.sources.hcPTYs("a").map(\.openedAt), [TerminalSize(columns: 90, rows: 30)])
    }
}
