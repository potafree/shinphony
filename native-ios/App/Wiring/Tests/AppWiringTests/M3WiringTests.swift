import AppCore
import AppWiring
import Inventory
import ServerUI
import SettingsUI
import ShinDesign
import ShinModels
import ShinPlatform
import ShinRouting
import ShinStore
import TerminalScreen
import XCTest

@MainActor
final class TerminalAppearanceWiringTests: XCTestCase {
    func testAnAppearanceChangeReachesTheOpenTerminalOnce() async {
        let fanout = TerminalAppearanceFanout(current: TerminalAppearance())
        let open = RecordingTerminal()
        fanout.register(open)
        let model = TerminalAppearanceSettingsModel(
            store: MemoryTerminalAppearanceStore(), applier: fanout)

        model.setFont(.firaCode)
        model.setFont(.firaCode)
        model.prepareFontChoices()

        XCTAssertEqual(open.applied.map(\.fontFamily), [TerminalAppearance.defaultFontFamily, .firaCode])
        XCTAssertEqual(open.prepared.count, TerminalBundledFont.allCases.count)
        let late = RecordingTerminal()
        fanout.register(late)
        XCTAssertEqual(late.applied.map(\.fontFamily), [.firaCode], "a terminal opened later starts with the choice")
        fanout.unregister(open)
        model.setFontSize(18)
        XCTAssertEqual(open.applied.count, 2, "a closed terminal hears nothing")
        XCTAssertEqual(late.applied.last?.fontSize, 18)
    }

    /// #721: choosing Nord recolours every open terminal once; Automatic keeps the dark/light mapping.
    func testAPaletteChoiceReachesEveryOpenTerminalOnce() async {
        let fanout = TerminalAppearanceFanout(current: TerminalAppearance(), dark: true)
        let first = RecordingTerminal()
        let second = RecordingTerminal()
        fanout.register(first)
        fanout.register(second)
        XCTAssertEqual(first.palettes, [ShinTheme.shinphonyDark.terminal], "Automatic in Dark: Shinphony Dark")
        let model = TerminalAppearanceSettingsModel(store: MemoryTerminalAppearanceStore(), applier: fanout)

        model.setPalette(.nord)
        model.setPalette(.nord)
        model.setFontSize(15)
        XCTAssertEqual(fanout.palette, ShinTerminalPaletteID.nord.palette)
        for open in [first, second] {
            XCTAssertEqual(open.palettes, [ShinTheme.shinphonyDark.terminal, ShinTheme.nord.terminal],
                           "one recolour per terminal; a font change does not recolour")
        }
        fanout.setDark(false)
        XCTAssertEqual(first.palettes.count, 2, "a fixed palette ignores the App appearance")

        model.setPalette(.automatic)
        XCTAssertEqual(first.palettes.last, ShinTheme.lightModern.terminal, "Automatic in Light: the light palette")
        fanout.setDark(true)
        fanout.setDark(true)
        XCTAssertEqual(second.palettes.last, ShinTheme.shinphonyDark.terminal)
        XCTAssertEqual(second.palettes.count, 4)
        let late = RecordingTerminal()
        fanout.register(late)
        XCTAssertEqual(late.palettes, [ShinTheme.shinphonyDark.terminal])
    }
}

final class LocalNetworkGateTests: XCTestCase {
    func testALanConnectProbesFirstAndADeniedProbeShowsTheSettingsExplanation() async {
        let events = EventLog()
        let granted = LocalNetworkConnectGate(prober: FakeProber(answer: .granted, log: events))
        let allowed = await granted.connect(host: "192.168.200.1") { await events.add("connect") }
        XCTAssertNil(allowed)
        let order = await events.items
        XCTAssertEqual(order, ["probe 192.168.200.1", "connect"])

        let blocked = EventLog()
        let denied = LocalNetworkConnectGate(prober: FakeProber(answer: .denied, log: blocked))
        let page = await denied.connect(host: "studio.local") { await blocked.add("connect") }
        let deniedEvents = await blocked.items
        XCTAssertEqual(deniedEvents, ["probe studio.local"], "a denied probe never connects")
        XCTAssertEqual(page?.explanation, LocalNetworkPermission.denied.deniedSettingsExplanation)
        XCTAssertEqual(page?.failureClass, .onThisDevice)
        XCTAssertEqual(page?.code, "local_network_denied")
        _ = await denied.connect(host: "studio.local") {}
        let reprobed = await blocked.items
        XCTAssertEqual(reprobed.filter { $0.hasPrefix("probe") }.count, 2, "denied is asked again: Settings may have changed")
    }

    func testAnAnswerThatIsNotDeniedIsNotProbedAgainThisLaunch() async {
        let events = EventLog()
        let gate = LocalNetworkConnectGate(prober: FakeProber(answer: .unknown, log: events))
        _ = await gate.connect(host: "10.42.0.8") { await events.add("connect") }
        _ = await gate.connect(host: "10.42.0.9") { await events.add("connect") }
        let items = await events.items
        XCTAssertEqual(items, ["probe 10.42.0.8", "connect", "connect"], "a 3 s probe runs once, not before every connect")
    }
}

final class SessionRoutingTests: XCTestCase {
    func testAListPickOfAnOpenTargetReusesItsSessionThroughShinRouting() {
        let tmux = RemoteSessionTarget(manager: .tmux, name: "s0")
        let open = OpenSession(id: "open-1", serverID: "s1", title: "s0", target: tmux, status: .connected)
        let snapshot = RegistrySnapshot(sessions: [open], activeID: nil, previousID: nil)

        XCTAssertEqual(SessionRouting.tabs(snapshot), [RouteTab(id: "open-1", hostId: "s1", target: tmux, connected: true)])
        XCTAssertEqual(SessionRouting.pick(serverID: "s1", target: tmux, snapshot: snapshot), .focus(sessionID: "open-1"))
        let other = RemoteSessionTarget(manager: .tmux, name: "s1")
        XCTAssertEqual(SessionRouting.pick(serverID: "s1", target: other, snapshot: snapshot),
                       .open(serverID: "s1", target: other))
        XCTAssertEqual(SessionRouting.pick(serverID: "s2", target: tmux, snapshot: snapshot),
                       .open(serverID: "s2", target: tmux), "the same pane on another computer is another session")
    }
}

@MainActor
final class KeyBarWiringTests: XCTestCase {
    func testAKeyBarOrderPersistsAcrossANewAppComposition() async {
        let backend = InMemoryDefaultsBackend()
        let first = AppPreferences(defaults: DefaultsStore(backend: backend))
        let editor = await first.keyBarModel()
        let original = editor.activeActions
        XCTAssertTrue(editor.moveActive(from: 0, to: original.count - 1))
        await editor.save()

        let relaunched = AppPreferences(defaults: DefaultsStore(backend: backend))
        let restored = await relaunched.keyBar()
        XCTAssertEqual(restored.activeActions, Array(original.dropFirst()) + [original[0]])
        XCTAssertNotEqual(restored.activeActions, original)
    }

    func testPinnedActionsPersistAcrossFreshAppComposition() async {
        let backend = InMemoryDefaultsBackend()
        let first = AppPreferences(defaults: DefaultsStore(backend: backend))
        let editor = await first.keyBarModel()
        XCTAssertEqual(editor.pinnedActions, [.switcher, .voice, .enter])
        XCTAssertTrue(editor.moveBetweenPinnedAndActive(fromSection: .active, fromIndex: 3, toSection: .pinned, toIndex: 0))
        await editor.save()

        let relaunched = AppPreferences(defaults: DefaultsStore(backend: backend))
        let restored = await relaunched.keyBar()
        XCTAssertEqual(restored.pinnedActions, [.attach, .switcher, .voice])
        XCTAssertEqual(restored.activeActions.first, .enter)
    }

    func testSwitcherBadgeCountsNonCurrentOnAndOffRailUrgentOnly() {
        let store = HerdrTreeStore()
        let root = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "core")
        let leaf = RemoteSessionTarget(manager: .hc, name: "t2", hcCoreId: "core", hcParent: "t1")
        let tabs = [
            OpenSession(id: "cur", serverID: "s1", title: "Current", target: root, status: .connected),
            OpenSession(id: "other1", serverID: "s1", title: "Other 1", status: .connected),
            OpenSession(id: "leaf", serverID: "s1", title: "Leaf", target: leaf, status: .connected),
            OpenSession(id: "otherHost", serverID: "s2", title: "Other Host", status: .connected),
        ]
        let wiring = QuickSwitcherAppWiring()
        let proj = wiring.project(
            sessions: tabs, currentID: "cur", previousID: "other1", treeStore: store,
            needsYouIDs: ["cur", "other1"], serverIDs: ["s1", "s2"],
            additionalScopedUrgentIDs: ["hc:helper:1"])
        // "cur" excluded; "other1" (on-rail) + "hc:helper:1" (off-rail) = 2.
        XCTAssertEqual(QuickSwitcherAppWiring.switcherBadgeCount(projection: proj, urgentIDs: ["cur", "other1"]), 2)
        // Current-only urgent -> 0.
        let curOnly = wiring.project(
            sessions: tabs, currentID: "cur", previousID: "other1", treeStore: store,
            needsYouIDs: ["cur"], serverIDs: ["s1", "s2"])
        XCTAssertEqual(QuickSwitcherAppWiring.switcherBadgeCount(projection: curOnly, urgentIDs: ["cur"]), 0)
    }
}


@MainActor
private final class RecordingTerminal: TerminalAppearanceTarget {
    var applied: [TerminalAppearance] = []
    var prepared: [TerminalAppearance] = []
    func applyTerminalAppearance(_ appearance: TerminalAppearance) { applied.append(appearance) }
    func prepareTerminalAppearances(_ appearances: [TerminalAppearance]) { prepared += appearances }
    var palettes: [ShinTerminalPalette] = []
    func applyTerminalPalette(_ palette: ShinTerminalPalette) { palettes.append(palette) }
}

private actor MemoryTerminalAppearanceStore: TerminalAppearancePersisting {
    var value = TerminalAppearance()
    func loadTerminalAppearance() async -> TerminalAppearance { value }
    func saveTerminalAppearance(_ appearance: TerminalAppearance) async { value = appearance }
}

actor EventLog {
    private(set) var items: [String] = []
    func add(_ item: String) { items.append(item) }
}

private struct FakeProber: LocalNetworkProbing {
    let answer: LocalNetworkPermission
    let log: EventLog
    func probe() async -> LocalNetworkPermission { answer }
    func probeIfNeeded(host: String) async -> LocalNetworkPermission {
        await log.add("probe \(host)")
        return answer
    }
}

/// D13 list picks (list_pick_pane_dedupe_test.dart): a tab a notification opened is the same pane as a list row.
final class ListPickDedupeTests: XCTestCase {
    private let pushed = RemoteSessionTarget(
        manager: .tmux, name: "s1", notificationEvent: "evt1", notificationBinary: String(repeating: "a", count: 64))
    private let listed = RemoteSessionTarget(manager: .tmux, name: "s1")

    private func snapshot(_ status: SessionStatus, target: RemoteSessionTarget) -> RegistrySnapshot {
        RegistrySnapshot(sessions: [OpenSession(id: "tab", serverID: "host", title: "s1", target: target, status: status)])
    }

    func testD13AListPickReusesTheTabANotificationOpenedOnThatTmuxSession() {
        XCTAssertEqual(SessionRouting.pick(serverID: "host", target: listed, snapshot: snapshot(.connecting, target: pushed)),
                       .focus(sessionID: "tab"))
    }

    func testD13AListPickWithTheSessionIdReusesTheConnectedTabOnThatTmuxSession() {
        let withID = RemoteSessionTarget(
            manager: .tmux, name: "s1", sessionId: "$1", serverPid: 4242, sessionCreated: 1_765_400_000)
        XCTAssertEqual(SessionRouting.pick(serverID: "host", target: withID, snapshot: snapshot(.connected, target: listed)),
                       .focus(sessionID: "tab"))
    }

    func testD13AListPickAfterTheNotificationTabFailedReusesItOnThePickedSession() {
        let failed = snapshot(.failed, target: pushed)
        XCTAssertEqual(SessionRouting.pick(serverID: "host", target: listed, snapshot: failed), .focus(sessionID: "tab"))
        let other = RemoteSessionTarget(manager: .tmux, name: "s2")
        XCTAssertEqual(SessionRouting.pick(serverID: "host", target: other, snapshot: failed),
                       .open(serverID: "host", target: other), "another tmux session is another tab")
    }
}
