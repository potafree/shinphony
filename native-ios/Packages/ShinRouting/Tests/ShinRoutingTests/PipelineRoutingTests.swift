import Foundation
import Inventory
import ShinModels
import XCTest
@testable import ShinRouting

/// The Hook's pipeline fixtures (fixtures/pipeline) played through the routing decision and the tab
/// book: the routing half of pipeline_invariants_test and tap_backlog_test (moved here from NR-37 / NR-43).
final class PipelineRoutingTests: XCTestCase {
    static let host = "host"
    static let fixtures: [String: PipelineFixture] = {
        let dir = FixturePaths.repoRoot.appendingPathComponent("fixtures/pipeline")
        return Dictionary(uniqueKeysWithValues: PipelineFixture.loadAll(directory: dir).map { ($0.scenario, $0) })
    }()

    /// One phone on a fake clock: delivered pushes, the tab book, the Agents store, the network.
    struct Phone {
        var book = TabBook()
        var store = AgentInventoryStore(clock: { Date(timeIntervalSince1970: 1_800_000_000) })
        var reachable = true
        var delivered: [(push: PipelineFixturePush, at: Date)] = []
        var panes: [String: TapPane] = [:]
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let privateMode: Bool

        init(privateMode: Bool) { self.privateMode = privateMode }

        mutating func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }

        mutating func hook(_ fixture: PipelineFixture, _ index: Int) {
            for push in fixture.steps[index].pushes {
                delivered.append((push, now))
                _ = store.recordPush(PipelineRoutingTests.host, input(push, at: now), now: now)
            }
            advance(2)
        }

        func input(_ push: PipelineFixturePush, at: Date?) -> AgentPushInput {
            AgentPushInput(hostId: PipelineRoutingTests.host, eventId: push.eventId, status: push.status,
                           project: push.project, context: push.route, category: push.category,
                           session: push.session, at: at)
        }

        /// The tap a delivered push makes: plaintext carries the route, private carries it sealed (opened here).
        func tap(_ push: PipelineFixturePush, liveActivity: Bool) -> (PushTap, TapPlan?) {
            let route = liveActivity ? push.liveActivityRoute : push.route
            var tap = PushTap(hostId: PipelineRoutingTests.host, eventId: push.eventId, status: push.status,
                              liveActivity: liveActivity, project: push.project,
                              session: liveActivity ? nil : push.session, category: push.category)
            if privateMode {
                tap.hostRef = TapFixtures.hostRef
                return (tap, route.map(TapPlan.open) ?? .list())
            }
            tap.context = route
            return (tap, nil)
        }

        struct Landing: Equatable {
            var destination: RouteDestination
            var paneKey: String?
            var tabs: [String]
        }

        /// Tap the newest delivered push (or the one at `index`), decide, and execute what routing owns.
        mutating func tapPush(liveActivity: Bool, index: Int? = nil) -> Landing {
            let (push, at) = delivered[index ?? delivered.count - 1]
            let (tap, plan) = tap(push, liveActivity: liveActivity)
            let snapshot = RoutingSnapshot(servers: [PipelineRoutingTests.host], tabs: book.routeTabs,
                                           frontTabId: book.activeTabId, panes: panes)
            let destination = decide(tap, plan: plan, in: snapshot)
            _ = store.recordPush(PipelineRoutingTests.host, input(push, at: liveActivity ? nil : at),
                                 planRoute: plan?.route, now: now)
            var pane: String?
            switch destination {
            case let .reuseTab(_, id, _):
                book.focus(id)
                pane = book.tab(id)?.remoteTarget.flatMap(TabBook.paneKey)
            case let .attach(spec):
                let id: String
                if spec.target.manager == .hc {
                    let resolved = reachable ? identity(spec.target) : nil
                    id = try! book.openHc(host: spec.hostId, hint: spec.target, resolved: resolved)
                } else {
                    id = try! book.openTmux(host: spec.hostId, target: spec.target)
                }
                if reachable { book.markConnected(id) }
                pane = book.tab(id)?.remoteTarget.flatMap(TabBook.paneKey)
            case let .serverList(list):
                pane = list.pick?.key
            case .home:
                break
            }
            advance(2)
            return Landing(destination: destination, paneKey: pane,
                           tabs: book.tabs.compactMap { $0.remoteTarget.flatMap(TabBook.paneKey) })
        }

        func identity(_ hint: RemoteSessionTarget) -> RemoteSessionTarget {
            RemoteSessionTarget(manager: .hc, name: hint.name, notificationEvent: hint.notificationEvent,
                                notificationBinary: hint.notificationBinary, hcCoreId: "core", hcCreatedMs: 100,
                                hcPid: 42)
        }

        mutating func tabsDown() { for tab in book.tabs { book.markDropped(tab.id) } }

        mutating func openPane(_ target: RemoteSessionTarget) {
            let id = try! book.openRemote(host: PipelineRoutingTests.host, target: target)
            book.markConnected(id)
        }

        func row(session: String) -> AgentConversation? {
            store.conversationsFor(PipelineRoutingTests.host).first { $0.agentSession == session }
        }
    }

    func play(_ name: String, privateMode: Bool) -> Phone {
        var phone = Phone(privateMode: privateMode)
        let fixture = Self.fixtures[name]!
        for index in fixture.steps.indices { phone.hook(fixture, index) }
        return phone
    }

    func testClaudeQuestionInSubfolderTheLiveActivityLandsInT7() {
        for privateMode in [true, false] {
            var phone = play("claude-question-in-subfolder", privateMode: privateMode)
            let landing = phone.tapPush(liveActivity: true)
            XCTAssertEqual(landing.destination.kind, .attach, "private: \(privateMode)")
            XCTAssertEqual(landing.paneKey, "hc:t7", "private: \(privateMode)")
        }
    }

    func testClaudeQuestionInSubfolderTheNotificationLandsInT7() {
        for privateMode in [true, false] {
            var phone = play("claude-question-in-subfolder", privateMode: privateMode)
            let landing = phone.tapPush(liveActivity: false)
            XCTAssertEqual(landing.paneKey, "hc:t7", "private: \(privateMode)")
            XCTAssertEqual(landing.tabs, ["hc:t7"])
        }
    }

    func testNeedsYouThenDoneTheDoneTapReplacesTheNeedsYouRow() {
        for privateMode in [true, false] {
            var phone = Phone(privateMode: privateMode)
            let fixture = Self.fixtures["needs-you-then-done"]!
            for index in fixture.steps.indices {
                phone.hook(fixture, index)
                if fixture.steps[index].pushes.contains(where: { $0.category == "question" }) {
                    _ = phone.tapPush(liveActivity: false)
                }
            }
            let done = phone.tapPush(liveActivity: true)
            XCTAssertEqual(done.paneKey, "hc:t7")
            let session = fixture.steps[0].pushes[0].session
            XCTAssertEqual(phone.row(session: session)?.state, .done, "private: \(privateMode)")
            XCTAssertFalse(phone.store.conversationsFor(Self.host).contains(where: \.needsYou), "no Needs you remains")
        }
    }

    func testAnOlderBannerTappedAfterANewerStateDoesNotRewindTheRow() {
        for privateMode in [true, false] {
            var phone = Phone(privateMode: privateMode)
            let fixture = Self.fixtures["needs-you-then-done"]!
            phone.hook(fixture, 1)
            _ = phone.tapPush(liveActivity: true)
            phone.hook(fixture, 2)
            let approval = phone.delivered.count - 1
            phone.hook(fixture, 3)
            _ = phone.tapPush(liveActivity: true)
            _ = phone.tapPush(liveActivity: false, index: approval)
            let session = fixture.steps[0].pushes[0].session
            XCTAssertEqual(phone.row(session: session)?.state, .working, "private: \(privateMode): the banner is older")
        }
    }

    func testClaudeTmuxSubfolderDoneArmedARoutelessNotificationLandsInTheInventoryPane() {
        for privateMode in [true, false] {
            var phone = Phone(privateMode: privateMode)
            phone.openPane(RemoteSessionTarget(manager: .hc, name: "t2", hcCoreId: "core", hcCreatedMs: 1, hcPid: 9))
            let fixture = Self.fixtures["claude-tmux-subfolder-done-armed"]!
            for index in fixture.steps.indices { phone.hook(fixture, index) }
            let session = fixture.steps.last!.pushes.last!.session
            phone.panes[session] = TapPane(mux: "tmux", name: "shinsoku")
            let landing = phone.tapPush(liveActivity: false)
            XCTAssertEqual(landing.destination.list?.pick, TapPane(mux: "tmux", name: "shinsoku"), "private: \(privateMode)")
            XCTAssertEqual(landing.destination.list?.reason, .decideListPane)
            XCTAssertEqual(landing.tabs, ["hc:t2"], "the front tab is not the agent's pane")
        }
    }

    func testNeedsYouThenDoneTheQuestionBannerOpensT7TheDoneBringsItForward() {
        for privateMode in [true, false] {
            var phone = Phone(privateMode: privateMode)
            let fixture = Self.fixtures["needs-you-then-done"]!
            var landings: [Phone.Landing] = []
            for index in fixture.steps.indices {
                phone.hook(fixture, index)
                if fixture.steps[index].pushes.contains(where: { $0.category == "question" }) {
                    landings.append(phone.tapPush(liveActivity: false))
                }
            }
            let done = phone.tapPush(liveActivity: true)
            XCTAssertEqual(landings.first?.paneKey, "hc:t7")
            XCTAssertEqual(done.paneKey, "hc:t7")
            XCTAssertEqual(done.destination.reason, .decideFrontRoute, "brought forward, not re-attached")
            XCTAssertEqual(done.tabs, ["hc:t7"])
        }
    }

    func testATabOnT7TheHostUnreachableAQuestionTappedTheT7TabIsReused() {
        for privateMode in [true, false] {
            var phone = Phone(privateMode: privateMode)
            phone.openPane(RemoteSessionTarget(manager: .hc, name: "t7", hcCoreId: "core", hcCreatedMs: 100, hcPid: 42))
            phone.reachable = false
            phone.tabsDown()
            let fixture = Self.fixtures["claude-hc-root-question"]!
            for index in fixture.steps.indices { phone.hook(fixture, index) }
            let landing = phone.tapPush(liveActivity: false)
            XCTAssertEqual(landing.tabs, ["hc:t7"], "private: \(privateMode)")
        }
    }

    func testTheHostUnreachableAQuestionThenADoneTappedOneTab() {
        for privateMode in [true, false] {
            var phone = Phone(privateMode: privateMode)
            phone.reachable = false
            let fixture = Self.fixtures["claude-hc-root-approval"]!
            var last: Phone.Landing?
            for index in fixture.steps.indices {
                phone.hook(fixture, index)
                last = phone.tapPush(liveActivity: true)
            }
            XCTAssertEqual(last?.tabs, ["hc:t7"], "private: \(privateMode)")
        }
    }

    func testAnHcHintIsNamedByItsTerminalAddressNeverByACommand() {
        func route(_ window: String) -> AgentRouteContext {
            AgentRouteContext(session: "claude-shinsoku", thread: "e1", route: "e1", binary: TapFixtures.binaryA,
                              multiplexer: "hc", window: window)
        }
        XCTAssertEqual(notificationTarget(for: route("t7")).name, "t7")
        XCTAssertEqual(notificationTarget(for: route("")).name, "hc task")
        XCTAssertEqual(notificationTarget(for: route("t7; rm -rf ~")).name, "hc task")
        XCTAssertFalse(notificationTarget(for: route("t7")).hasHcIdentity)
        XCTAssertTrue(notificationTarget(for: route("t7")).isValid)
    }

    func testAQuestionTappedTabDownHookUpdatedOrNotTheNextQuestionTappedOneTabOnThePane() {
        let fixture = Self.fixtures["claude-tmux-root-question"]!
        for binary in [String(repeating: "e", count: 64), String(repeating: "d", count: 64)] {
            for privateMode in [true, false] {
                for unreachable in [false, true] {
                    var phone = Phone(privateMode: privateMode)
                    for index in fixture.steps.indices { phone.hook(fixture, index) }
                    let first = phone.tapPush(liveActivity: false)
                    if unreachable { phone.reachable = false }
                    phone.tabsDown()
                    let next = Self.updated(fixture, binary: binary)
                    for index in next.steps.indices { phone.hook(next, index) }
                    let second = phone.tapPush(liveActivity: false)
                    let why = "binary \(binary.prefix(1)) private \(privateMode) unreachable \(unreachable)"
                    XCTAssertEqual(first.tabs, ["tmux:shinsoku"], why)
                    XCTAssertEqual(second.tabs, ["tmux:shinsoku"], why)
                }
            }
        }
    }

    /// The same scenario with new event ids and the Hook binary `binary` (a Hook update between two events).
    static func updated(_ fixture: PipelineFixture, binary: String) -> PipelineFixture {
        var copy = fixture
        for (s, step) in copy.steps.enumerated() {
            for (p, push) in step.pushes.enumerated() {
                var push = push
                push.eventId = "u" + String(push.eventId.prefix(40))
                if var route = push.route {
                    route.route = push.eventId
                    route.thread = push.eventId
                    route.binary = binary
                    push.route = route
                }
                push.liveActivityRoute = nil
                copy.steps[s].pushes[p] = push
            }
        }
        return copy
    }
}
