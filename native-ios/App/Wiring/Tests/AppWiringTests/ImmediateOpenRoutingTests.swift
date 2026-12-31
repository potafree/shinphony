import AppCore
import AppWiring
import Foundation
import Inventory
import ServerUI
import ShinConnect
import ShinModels
import XCTest

/// TF 235 (W2, #811) criterion 2: a Home/Sidebar tap pushes the terminal page at once, the LAN probe and the SSH
/// handshake run behind it, and a Back to Home is never hijacked when the connect finishes. `isConnecting` follows
/// the registry while the connect is in flight.
@MainActor
final class ImmediateOpenRoutingTests: XCTestCase {

    private func cancellationRouter(_ session: OpenSession, dispositions: [OpenPreparation.Disposition],
                                    gate: AsyncGate, closed: @MainActor @escaping (String) -> Void) -> ImmediateOpenRouter {
        var remaining = dispositions
        return ImmediateOpenRouter(dependencies: .init(
            prepareOpen: { _ in OpenPreparation(session: session, disposition: remaining.removeFirst()) },
            prepareFocus: { _ in session }, gate: { _ in await gate.wait(); return nil },
            connectOpened: { _, _ in }, disconnect: { _ in }, close: closed))
    }

    func testChangedMetadataCancelKeepsExistingTab() async {
        let gate = AsyncGate()
        let target = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "core", hcCreatedMs: 1, displayName: "New")
        let session = OpenSession(id: "existing", serverID: "s1", title: "Old", target: target, status: .connecting)
        var closed: [String] = []
        let router = cancellationRouter(session, dispositions: [.reused], gate: gate) { closed.append($0) }
        await router.tapOpen(OpenRequest(serverID: "s1", target: target, entry: .tap), host: "host", origin: .push)
        await router.cancelConnect(session.id)
        gate.open()
        XCTAssertEqual(closed, [])
    }

    func testFormerHolderCancelNeverClosesRestoredTab() async {
        let gate = AsyncGate()
        let session = OpenSession(id: "former", serverID: "s1", title: "Former", status: .connecting)
        var closed: [String] = []
        let router = cancellationRouter(session, dispositions: [.restored], gate: gate) { closed.append($0) }
        await router.tapOpen(OpenRequest(serverID: "s1", target: nil, entry: .tap), host: "host")
        await router.cancelConnect(session.id)
        gate.open()
        XCTAssertEqual(closed, [])
    }

    func testSuccessThenRetryCancelRetiresOriginalCloseRight() async {
        let gate = AsyncGate()
        let session = OpenSession(id: "new", serverID: "s1", title: "New", status: .connecting)
        var closed: [String] = []
        let router = cancellationRouter(session, dispositions: [.created], gate: gate) { closed.append($0) }
        await router.tapOpen(OpenRequest(serverID: "s1", target: nil, entry: .tap), host: "host")
        gate.open()
        await router.settle()
        await router.tapFocus(session.id, host: nil, entry: .retry)
        await router.cancelConnect(session.id)
        XCTAssertEqual(closed, [])
    }

    func testFirstCreatedFlightCancelClosesExactlyOnce() async {
        let gate = AsyncGate()
        let session = OpenSession(id: "new", serverID: "s1", title: "New", status: .connecting)
        var closed: [String] = []
        let router = cancellationRouter(session, dispositions: [.created, .reused], gate: gate) { closed.append($0) }
        let request = OpenRequest(serverID: "s1", target: nil, entry: .tap)
        await router.tapOpen(request, host: "host")
        await router.tapOpen(request, host: "host", origin: .push)
        await router.cancelConnect(session.id)
        await router.cancelConnect(session.id)
        gate.open()
        XCTAssertEqual(closed, [session.id])
    }


    func testPendingFocusIsProtectedDuringPreparationAndClearedAfterPresentationOrCancellation() async {
        let session = OpenSession(id: "disconnected", serverID: "s", title: "Disconnected", userDisconnected: true)
        var router: ImmediateOpenRouter!
        var cancel = false
        router = ImmediateOpenRouter(dependencies: .init(
            prepareOpen: { _ in nil }, prepareFocus: { _ in
                XCTAssertEqual(router.pendingFocusID, session.id)
                if cancel { router.didReturnHome() }
                return session
            }, gate: { _ in nil }, connectOpened: { _, _ in }, disconnect: { _ in }, close: { _ in }))
        router.showTerminal = { _ in XCTAssertEqual(router.pendingFocusID, session.id) }

        let intent = router.beginNavigation(focusing: session.id)
        XCTAssertEqual(router.pendingFocusID, session.id)
        let shown = await router.tapFocus(session.id, host: nil, entry: .switchTo, intent: intent)
        XCTAssertEqual(shown?.id, session.id)
        XCTAssertNil(router.pendingFocusID)
        XCTAssertEqual(router.destination, .terminal(session.id))

        cancel = true
        let ignored = await router.tapFocus(session.id, host: nil, entry: .switchTo)
        XCTAssertNil(ignored)
        XCTAssertNil(router.pendingFocusID)
        XCTAssertEqual(router.destination, .home)
    }

    func testQuickSwitchRejectsInvalidatedPresentationAfterPreparation() async {
        let destination = OpenSession(id: "destination", serverID: "s", title: "Destination", status: .connected)
        let router = ImmediateOpenRouter(dependencies: .init(
            prepareOpen: { _ in nil }, prepareFocus: { _ in nil }, gate: { _ in nil },
            connectOpened: { _, _ in }, disconnect: { _ in }, close: { _ in }))
        var shown = [String]()
        router.showTerminal = { shown.append($0.id) }
        var valid = true
        let intent = router.beginNavigation()
        let result = await router.quickSwitch(host: nil, intent: intent, prepare: {
            valid = false
            return destination
        }, permitsCommit: { valid })
        XCTAssertNil(result)
        XCTAssertTrue(shown.isEmpty)
    }

    func testQuickSwitchConnectUsesSwitchToAndPreservesOrigin() async {
        let destination = OpenSession(id: "destination", serverID: "s", title: "Destination", status: .connecting)
        var entries = [EnsureEntry]()
        let router = ImmediateOpenRouter(dependencies: .init(
            prepareOpen: { _ in nil }, prepareFocus: { _ in nil }, gate: { _ in nil },
            connectOpened: { _, entry in entries.append(entry) }, disconnect: { _ in }, close: { _ in }))
        let intent = router.beginNavigation()
        let result = await router.quickSwitch(host: nil, intent: intent, prepare: { destination }, permitsCommit: { true })
        await router.settle()
        XCTAssertEqual(result?.id, destination.id)
        XCTAssertEqual(router.entryOrigin, .quickSwitch)
        XCTAssertEqual(entries, [.switchTo])
    }

    private let studio = ServerProfile(id: "s1", name: "Studio", host: "studio.local", port: 22, username: "me")

    /// An async gate the test opens by hand, so a "3 s probe" or a "2 s handshake" never really waits.
    private final class AsyncGate: @unchecked Sendable {
        private let lock = NSLock()
        private var waiters: [CheckedContinuation<Void, Never>] = []
        private(set) var opened = false

        func wait() async {
            await withCheckedContinuation { continuation in
                lock.lock()
                if opened {
                    lock.unlock()
                    continuation.resume()
                } else {
                    waiters.append(continuation)
                    lock.unlock()
                }
            }
        }

        func open() {
            lock.lock()
            opened = true
            let pending = waiters
            waiters = []
            lock.unlock()
            for continuation in pending { continuation.resume() }
        }
    }

    func testTapNavigatesImmediatelyEvenWhileLanProbeAndSSHBlockAndNeverHijacksAfterBack() async {
        let hc = RemoteSessionTarget(manager: .hc, name: "t2sh", hcSpace: "Shinphony")
        let connecting = OpenSession(id: "uuid-hc", serverID: "s1", title: "t2sh", target: hc, status: .connecting)
        var sessions = [connecting]

        let lanProbe = AsyncGate()
        let sshHandshake = AsyncGate()

        let router = ImmediateOpenRouter(dependencies: .init(
            prepareOpen: { _ in .init(session: connecting, disposition: .created) },
            prepareFocus: { id in sessions.first { $0.id == id } },
            gate: { _ in
                await lanProbe.wait()
                return nil
            },
            connectOpened: { id, _ in
                await sshHandshake.wait()
                if let index = sessions.firstIndex(where: { $0.id == id }) { sessions[index].status = .connected }
            },
            disconnect: { _ in },
            close: { _ in }
        ))
        var shown: [String] = []
        router.showTerminal = { shown.append($0.id) }

        let request = OpenRequest(serverID: "s1", target: hc, entry: .tap)
        await router.tapOpen(request, host: "studio.local")

        // The page is up on the same turn; no probe or handshake has finished.
        XCTAssertEqual(router.destination, .terminal("uuid-hc"))
        XCTAssertEqual(shown, ["uuid-hc"])
        XCTAssertFalse(lanProbe.opened)
        XCTAssertFalse(sshHandshake.opened)

        // t = 1 s: the person taps Back. Home stays in front and the row keeps connecting.
        router.didReturnHome()
        XCTAssertEqual(router.destination, .home)
        let connectingTree = HomeTree.build(
            servers: [studio], snapshot: RegistrySnapshot(sessions: sessions), discovered: [:])
        XCTAssertEqual(connectingTree.location(of: hc.identity)?.conversation.isConnecting, true)

        // t = 5 s: probe and handshake finish. Home stays in front (0 hijack) and the session connects.
        lanProbe.open()
        sshHandshake.open()
        await router.settle()
        XCTAssertEqual(router.destination, .home)
        XCTAssertEqual(shown, ["uuid-hc"], "the router never pushes the terminal again after Back")
        let connectedTree = HomeTree.build(
            servers: [studio], snapshot: RegistrySnapshot(sessions: sessions), discovered: [:])
        XCTAssertEqual(connectedTree.location(of: hc.identity)?.conversation.isConnecting, false)
    }

    /// #811 round 2: a double tap joins the connect already in flight; the LAN probe and the SSH handshake each run
    /// once and a slow probe is never restarted from zero.
    func testDoubleTapJoinsTheSingleConnectFlight() async {
        let hc = RemoteSessionTarget(manager: .hc, name: "t2sh", hcSpace: "Shinphony")
        let connecting = OpenSession(id: "uuid-hc", serverID: "s1", title: "t2sh", target: hc, status: .connecting)
        let lanProbe = AsyncGate()
        let sshHandshake = AsyncGate()
        var gateCalls = 0
        var connectCalls = 0
        let router = ImmediateOpenRouter(dependencies: .init(
            prepareOpen: { _ in .init(session: connecting, disposition: .created) },
            prepareFocus: { _ in connecting },
            gate: { _ in
                gateCalls += 1
                await lanProbe.wait()
                return nil
            },
            connectOpened: { _, _ in
                connectCalls += 1
                await sshHandshake.wait()
            },
            disconnect: { _ in },
            close: { _ in }
        ))
        let request = OpenRequest(serverID: "s1", target: hc, entry: .tap)
        await router.tapOpen(request, host: "studio.local")
        await router.tapOpen(request, host: "studio.local")
        XCTAssertLessThanOrEqual(gateCalls, 1, "a double tap joins the LAN probe")
        XCTAssertLessThanOrEqual(connectCalls, 1, "a double tap joins the SSH connect")
        lanProbe.open()
        sshHandshake.open()
        await router.settle()
        XCTAssertEqual(gateCalls, 1)
        XCTAssertEqual(connectCalls, 1)
    }

    /// #818 (TF236-2) criterion 1: every explicit entry from Home/Switcher/Notification lands the terminal at
    /// the bottom. `onDidEnterTerminal` fires synchronously on the `tapOpen`/`tapFocus` presentation turn, but a
    /// background connect that finishes after the person already went Back to Home never fires it again.
    func testTapFocusAndTapOpenInvokeOnDidEnterTerminalOnPresentationTurnAndNotAfterBack() async {
        let hc = RemoteSessionTarget(manager: .hc, name: "t2sh", hcSpace: "Shinphony")
        let connecting = OpenSession(id: "uuid-hc", serverID: "s1", title: "t2sh", target: hc, status: .connecting)
        let lanProbe = AsyncGate()
        let sshHandshake = AsyncGate()
        let router = ImmediateOpenRouter(dependencies: .init(
            prepareOpen: { _ in .init(session: connecting, disposition: .created) },
            prepareFocus: { _ in connecting },
            gate: { _ in
                await lanProbe.wait()
                return nil
            },
            connectOpened: { _, _ in
                await sshHandshake.wait()
            },
            disconnect: { _ in },
            close: { _ in }
        ))
        var entered: [String] = []
        router.onDidEnterTerminal = { entered.append($0.id) }

        // A row/card tap fires on the presentation turn, before any await.
        await router.tapOpen(
            OpenRequest(serverID: "s1", target: hc, entry: .tap), host: "studio.local")
        XCTAssertEqual(entered, ["uuid-hc"], "tapOpen fires onDidEnterTerminal on the tap turn")

        // The person goes Back to Home while the connect is still in flight.
        router.didReturnHome()
        entered.removeAll()

        // A Switcher/Notification focus fires on its own presentation turn too.
        await router.tapFocus("uuid-hc", host: "studio.local")
        XCTAssertEqual(entered, ["uuid-hc"], "tapFocus fires onDidEnterTerminal on the tap turn")

        // Back to Home again; the connect then finishes and must not re-enter the terminal.
        router.didReturnHome()
        entered.removeAll()
        lanProbe.open()
        sshHandshake.open()
        await router.settle()
        XCTAssertEqual(entered, [], "a background connect that finishes after Back never re-enters")
    }

    /// TF237 PR-C (#826): tapping a session the person had disconnected must start a connect again with the `.tap`
    /// entry (which overrides the earlier Disconnect), not silently do nothing.
    func testTapFocusOnAUserDisconnectedSessionConnectsWithTheTapEntry() async {
        let hc = RemoteSessionTarget(manager: .hc, name: "t2sh", hcSpace: "Shinphony")
        let down = OpenSession(
            id: "uuid-hc", serverID: "s1", title: "t2sh", target: hc, status: .disconnected, userDisconnected: true)
        var connections: [EnsureEntry] = []
        let router = ImmediateOpenRouter(dependencies: .init(
            prepareOpen: { _ in .init(session: down, disposition: .reused) },
            prepareFocus: { _ in down },
            gate: { _ in nil },
            connectOpened: { _, entry in connections.append(entry) },
            disconnect: { _ in },
            close: { _ in }
        ))
        var shown: [String] = []
        router.showTerminal = { shown.append($0.id) }

        await router.tapFocus("uuid-hc", host: "studio.local")
        XCTAssertEqual(shown, ["uuid-hc"], "a tap on a disconnected session pushes the terminal page")
        XCTAssertEqual(router.destination, .terminal("uuid-hc"))
        await router.settle()
        XCTAssertEqual(connections, [.tap], "an explicit tap overrides the earlier disconnect")
    }

    /// #811 round 2: Cancel on a session the router first opened closes it and brings Home back.
    func testCancelClosesRouterOpenedSessionAndReturnsHome() async {
        let hc = RemoteSessionTarget(manager: .hc, name: "t2sh", hcSpace: "Shinphony")
        let connecting = OpenSession(id: "uuid-hc", serverID: "s1", title: "t2sh", target: hc, status: .connecting)
        let lanProbe = AsyncGate()
        var disconnected: [String] = []
        var closed: [String] = []
        let router = ImmediateOpenRouter(dependencies: .init(
            prepareOpen: { _ in .init(session: connecting, disposition: .created) },
            prepareFocus: { _ in connecting },
            gate: { _ in
                await lanProbe.wait()
                return nil
            },
            connectOpened: { _, _ in },
            disconnect: { disconnected.append($0) },
            close: { closed.append($0) }
        ))
        var returnedHome = 0
        router.onDidReturnHomeFromCancel = { returnedHome += 1 }
        await router.tapOpen(
            OpenRequest(serverID: "s1", target: hc, entry: .tap), host: "studio.local")
        XCTAssertEqual(router.destination, .terminal("uuid-hc"))

        await router.cancelConnect("uuid-hc")
        XCTAssertEqual(disconnected, ["uuid-hc"])
        XCTAssertEqual(closed, ["uuid-hc"], "a session the router opened is closed on Cancel")
        XCTAssertEqual(router.destination, .home)
        XCTAssertEqual(returnedHome, 1, "Cancel on a router-opened session brings Home back")
        lanProbe.open()
    }
    func testLatePrepareCannotHijackCommittedBack() async {
        let start = AsyncGate()
        let finish = AsyncGate()
        let session = OpenSession(id: "late", serverID: "s1", title: "Late", status: .connected)
        let router = ImmediateOpenRouter(dependencies: .init(
            prepareOpen: { _ in start.open(); await finish.wait(); return .init(session: session, disposition: .reused) },
            prepareFocus: { _ in session }, gate: { _ in nil },
            connectOpened: { _, _ in }, disconnect: { _ in }, close: { _ in }))
        var shown: [String] = []
        router.showTerminal = { shown.append($0.id) }
        let task = Task { await router.tapOpen(OpenRequest(serverID: "s1", target: nil, entry: .tap),
                                               host: nil) }
        await start.wait()
        router.didReturnHome()
        finish.open()
        let late = await task.value
        XCTAssertNil(late)
        XCTAssertEqual(router.destination, .home)
        XCTAssertEqual(shown, [])
    }

    func testFailedOrSupersededReturnKeepsChildTab() async {
        let parent = OpenSession(id: "parent", serverID: "s1", title: "Parent", status: .connected)
        let router = ImmediateOpenRouter(dependencies: .init(
            prepareOpen: { _ in nil }, prepareFocus: { _ in parent }, gate: { _ in nil },
            connectOpened: { _, _ in }, disconnect: { _ in }, close: { _ in }))
        var closed: [String] = []
        await router.returnToParent(childID: "child", prepare: { nil }, arrived: { _ in true },
                                    close: { closed.append($0) })
        await router.returnToParent(childID: "child", prepare: {
            await router.tapFocus("parent", host: nil, origin: .quickSwitch)
        }, arrived: { _ in router.didReturnHome(); return true }, close: { closed.append($0) })
        XCTAssertEqual(closed, [])
        await router.returnToParent(childID: "child", prepare: {
            await router.tapFocus("parent", host: nil, origin: .quickSwitch)
        }, arrived: { _ in true }, close: { closed.append($0) })
        XCTAssertEqual(closed, ["child"])
    }

    func testInTerminalQuickSwitchPreservesScrolledBackOffset() {
        XCTAssertFalse(TerminalEntryOrigin.quickSwitch.landsAtBottom(alreadyMounted: true, isFollowingOutput: false))
        XCTAssertTrue(TerminalEntryOrigin.quickSwitch.landsAtBottom(alreadyMounted: false, isFollowingOutput: false))
    }

    func testHomeAndPushEntryKeepBottomLanding() {
        for origin in [TerminalEntryOrigin.home, .push, .needsYou] {
            XCTAssertTrue(origin.landsAtBottom(alreadyMounted: true, isFollowingOutput: false))
        }
    }

    func testFollowingTerminalStaysAtBottomOnQuickSwitch() {
        XCTAssertTrue(TerminalEntryOrigin.quickSwitch.landsAtBottom(alreadyMounted: true, isFollowingOutput: true))
    }
    func testDeferredPrepareCanPresentAfterCancelledSwipe() async {
        let ready = AsyncGate()
        let release = AsyncGate()
        let session = OpenSession(id: "new", serverID: "s1", title: "New", status: .connected)
        let router = ImmediateOpenRouter(dependencies: .init(
            prepareOpen: { _ in ready.open(); await release.wait(); return .init(session: session, disposition: .created) },
            prepareFocus: { _ in session }, gate: { _ in nil },
            connectOpened: { _, _ in }, disconnect: { _ in }, close: { _ in }))
        var shown: [String] = []
        router.showTerminal = { shown.append($0.id) }
        router.beginInteractivePop()
        let task = Task { await router.tapOpen(OpenRequest(serverID: "s1", target: nil, entry: .tap),
                                               host: nil) }
        await ready.wait()
        release.open()
        router.endInteractivePop()
        let result = await task.value
        XCTAssertEqual(result?.id, "new")
        XCTAssertEqual(shown, ["new"])
    }

    func testNewerFocusSupersedesPreparedOpen() async {
        let ready = AsyncGate()
        let release = AsyncGate()
        let old = OpenSession(id: "old", serverID: "s1", title: "Old", status: .connected)
        let new = OpenSession(id: "new", serverID: "s1", title: "New", status: .connected)
        let router = ImmediateOpenRouter(dependencies: .init(
            prepareOpen: { _ in ready.open(); await release.wait(); return .init(session: old, disposition: .created) },
            prepareFocus: { _ in new }, gate: { _ in nil },
            connectOpened: { _, _ in }, disconnect: { _ in }, close: { _ in }))
        var shown: [String] = []
        router.showTerminal = { shown.append($0.id) }
        let task = Task { await router.tapOpen(OpenRequest(serverID: "s1", target: nil, entry: .tap),
                                               host: nil) }
        await ready.wait()
        await router.tapFocus("new", host: nil)
        release.open()
        let result = await task.value
        XCTAssertNil(result)
        XCTAssertEqual(shown, ["new"])
    }
    func testPreviousCommandKeepsAnExplicitlyDisconnectedTabDown() async {
        let down = OpenSession(id: "down", serverID: "s1", title: "Down", status: .disconnected, userDisconnected: true)
        var tapPreparations = 0
        var switchPreparations = 0
        var connections: [EnsureEntry] = []
        let router = ImmediateOpenRouter(dependencies: .init(
            prepareOpen: { _ in .init(session: down, disposition: .reused) },
            prepareFocus: { _ in tapPreparations += 1; return down },
            prepareSwitchFocus: { _ in switchPreparations += 1; return down },
            gate: { _ in nil }, connectOpened: { _, entry in connections.append(entry) },
            disconnect: { _ in }, close: { _ in }))
        await router.tapFocus("down", host: nil, origin: .quickSwitch, entry: .switchTo)
        await router.settle()
        XCTAssertEqual(router.destination, .terminal("down"))
        XCTAssertEqual(tapPreparations, 0)
        XCTAssertEqual(switchPreparations, 1)
        XCTAssertEqual(connections, [])
    }
}
