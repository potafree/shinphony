import Foundation
import Inventory
import ShinModels
import ShinNotify
import ShinRouting
@testable import AppWiring

// NR-99c replay harness: the phone as the app builds it, on a fake clock. Every push goes through the app's own pieces:
// a banner's userInfo through `NotificationTapPayload.parse` (a Live Activity tap through `PushTap.parse`), then
// `planTap`, `decide` over a `RoutingSnapshot` (tabs, servers, `AppPushStatus.routingPanes`), then `AppPushStatus.record`
// into the `AgentInventoryStore`, the Home rows (`HomePushStatus`) and the delivered sweep (`DeliveredSweeper`).
// Port of flutter_test/support/pipeline_model.dart (`PipelineRun`) and replay_model.dart, without the Flutter widgets.

final class ReplayClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    init(_ start: Date) { value = start }
    var now: Date {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// Notification Center as the harness holds it: banners delivered and not tapped.
final class ReplayCenter: DeliveredNotificationCentering, @unchecked Sendable {
    private let lock = NSLock()
    private var notes: [(id: String, date: Date, userInfo: [AnyHashable: Any])] = []
    private var removedAll: [String] = []
    func deliver(id: String, date: Date, userInfo: [AnyHashable: Any]) {
        lock.withLock {
            notes.removeAll { $0.id == id }
            notes.append((id, date, userInfo))
        }
    }
    func take(_ id: String) { lock.withLock { notes.removeAll { $0.id == id } } }
    func delivered() async -> [(id: String, date: Date, userInfo: [AnyHashable: Any])] { lock.withLock { notes } }
    func removeDelivered(ids: [String]) {
        lock.withLock {
            removedAll += ids.filter { id in notes.contains { $0.id == id } }
            notes.removeAll { ids.contains($0.id) }
        }
    }
    /// Removals since the last call.
    func drainRemoved() -> [String] { lock.withLock { defer { removedAll = [] }; return removedAll } }
}

struct NoTrace: DeliveredSweepTracing {
    func record(_ record: SweepTraceRecord) {}
}

/// One push as the Hook sent it (fixture `pushes[]`, bundle `data.push`).
struct ReplayPush: @unchecked Sendable {
    let eventId: String
    let status: String
    let category: String
    let silent: Bool
    let details: [String: Any]
    let liveActivityRoute: [String: Any]?
    let raw: [String: Any]

    init(_ json: [String: Any]) {
        raw = json
        eventId = json["eventId"] as? String ?? ""
        status = json["status"] as? String ?? "completed"
        category = json["category"] as? String ?? ""
        silent = json["silent"] as? Bool ?? false
        details = json["details"] as? [String: Any] ?? [:]
        liveActivityRoute = json["liveActivityRoute"] as? [String: Any]
    }

    var route: [String: Any]? { details["route"] as? [String: Any] }
    var session: String? { details["session"] as? String }
    var project: String? { details["project"] as? String }

    var rexPaneKey: String? {
        let named = route ?? liveActivityRoute
        guard named?["multiplexer"] as? String == "rex", let window = named?["window"] as? String else { return nil }
        return "rex:\(window)"
    }

    /// Port of Dart `PipelinePush.state`.
    var state: AgentState {
        switch category {
        case "question": return .question
        case "approval_required": return .approval
        case "task_started": return .working
        case "task_complete": return .done
        case "task_failed", "failed": return .failed
        case "session_started": return .idle
        default:
            switch status {
            case "attention": return .question
            case "failed": return .failed
            default: return .done
            }
        }
    }
}

/// Where one tap went.
struct ReplayLanding {
    var eventId: String
    var pane: String?
    var listed = false
    var ignored = false
    var shown: [String] = []
    /// The tap went into the Agents store (`AppPushStatus.record`).
    var recorded = false
}

/// The host's panes (the world) and the phone: tabs, the store, the banners.
final class ReplayPhone {
    static let detailKeys: [(String, Int)] = [
        ("category", 32), ("agent", 32), ("title", 400), ("body", 1200), ("project", 64), ("session", 64),
    ]

    let host: String
    let clock: ReplayClock
    let center = ReplayCenter()
    let status: AppPushStatus
    var servers: Set<String>
    /// Open tabs, most recent first: id, the pane key, the target.
    private(set) var tabs: [(id: String, pane: String, target: RemoteSessionTarget)] = []
    private(set) var front: String?
    private var tabSerial = 0
    /// Panes the host has (`hc:t7`, `tmux:shinsoku`, `rex:block:…`).
    var panes: Set<String>
    /// A route id → the pane the host resolves it to (an hc route that names no window).
    var events: [String: String] = [:]
    /// When each event reached the phone (the tap's `at`).
    var deliveredAt: [String: Date] = [:]
    /// Every tab ever opened, for D13 after each tap.
    private(set) var landings: [ReplayLanding] = []

    init(host: String, start: Date, panes: Set<String>, servers: Set<String>? = nil, sweepOnLearn: Bool = true) async {
        self.host = host
        let clock = ReplayClock(start)
        self.clock = clock
        self.panes = panes
        self.servers = servers ?? [host]
        status = AppPushStatus(center: center, trace: NoTrace(), clock: { clock.now })
        await status.serversLoaded(self.servers)
        // A bundle replay checks rows and landings, not banners (B10 is the pipeline half's): it skips the sweep the
        // app runs after each store update, which costs ~2 s over the 900 seeds; launch and resume sweeps stay.
        if !sweepOnLearn { status.store.onLearned = nil }
    }

    var now: Date { clock.now }
    func advance(_ seconds: TimeInterval) { clock.now = clock.now.addingTimeInterval(seconds) }
    func advance(to date: Date) { if date > clock.now { clock.now = date } }

    var rows: [AgentConversation] { status.views([host])[host]?.conversations ?? [] }

    var tabPanes: [String] { tabs.map(\.pane) }

    // MARK: delivery

    /// A push reaches the phone: a banner unless silent.
    func deliver(_ push: ReplayPush, hostId: String? = nil, private sealed: Bool) {
        deliveredAt[push.eventId] = now
        guard !push.silent else { return }
        var inner = notificationTap(push, hostId: hostId ?? host, private: sealed)
        inner.removeValue(forKey: "at")
        var info: [AnyHashable: Any] = ["aps": ["alert": ["title": push.details["title"] ?? "", "body": push.details["body"] ?? ""]]]
        for key in ["hostRef", "contextJSON"] { if let value = inner.removeValue(forKey: key) { info[key] = value } }
        info["shinphony"] = inner
        center.deliver(id: push.eventId, date: now, userInfo: info)
    }

    // MARK: taps as native hands them over

    /// Port of Dart `_nativeTap(live: false)` (Flutter AppDelegate's mirror).
    func notificationTap(_ push: ReplayPush, hostId: String, private sealed: Bool) -> [String: Any] {
        var tap: [String: Any] = ["version": 1, "hostId": hostId, "eventId": push.eventId, "status": push.status]
        if let at = deliveredAt[push.eventId] { tap["at"] = Int((at.timeIntervalSince1970 * 1000).rounded()) }
        if !sealed, let route = push.route, route["multiplexer"] as? String != "rex" { tap["context"] = route }
        var kept: [String: String] = [:]
        for (key, max) in Self.detailKeys {
            if let value = push.details[key] as? String, value.utf8.count <= max { kept[key] = value }
        }
        if !kept.isEmpty { tap["details"] = kept }
        if sealed {
            tap["hostRef"] = "WBi3H4ssf9hb7_cJb6yMMn"
            if let route = push.route,
               let data = try? JSONSerialization.data(withJSONObject: route, options: [.sortedKeys]) {
                tap["contextJSON"] = String(decoding: data, as: UTF8.self)
            }
        }
        return tap
    }

    /// Port of Dart `_nativeTap(live: true)` (TaskActivityShared.payload).
    func liveActivityTap(_ push: ReplayPush, hostId: String, private sealed: Bool) -> [String: Any] {
        let route = push.liveActivityRoute
        var tap: [String: Any] = [
            "version": 2, "hostId": hostId, "eventId": push.eventId,
            "status": ["failed", "attention", "completed"].contains(push.status) ? push.status : "attention",
            "source": "liveActivity",
        ]
        if let at = deliveredAt[push.eventId] { tap["at"] = Int(at.timeIntervalSince1970) * 1000 }
        if sealed {
            tap["hostRef"] = "WBi3H4ssf9hb7_cJb6yMMn"
            if let route { tap["route"] = seal(route) }
        } else if let route, route["multiplexer"] as? String != "rex" {
            tap["context"] = route
        }
        var details: [String: Any] = [:]
        if let project = push.project, !project.isEmpty { details["project"] = project }
        if !push.category.isEmpty { details["category"] = push.category }
        if push.category == "question" {
            details = ["category": "question", "title": push.details["title"] ?? "", "body": push.details["body"] ?? "",
                       "project": push.project ?? "", "agent": push.details["agent"] ?? ""]
        }
        tap["details"] = details
        return tap
    }

    /// A stand-in envelope; `opened` is what this phone's key opens it to.
    private var opened: [String: [String: Any]] = [:]
    private func seal(_ route: [String: Any]) -> [String: Any] {
        let ct = "ct" + String(opened.count).padding(toLength: 40, withPad: "0", startingAt: 0)
        opened[ct] = route
        return ["v": 1, "epk": String(repeating: "A", count: 43), "n": String(repeating: "B", count: 16), "ct": ct]
    }

    // MARK: the tap path

    /// A notification or Live Activity tap, through the app's parse, plan, decision and store.
    @discardableResult
    func tap(_ push: ReplayPush, liveActivity: Bool, hostId: String? = nil, private sealed: Bool) async -> ReplayLanding {
        let hostId = hostId ?? host
        let parsed: PushTap?
        var question: String?
        if liveActivity {
            parsed = PushTap.parse(liveActivityTap(push, hostId: hostId, private: sealed))
        } else {
            var info: [AnyHashable: Any] = [:]
            var inner = notificationTap(push, hostId: hostId, private: sealed)
            for key in ["hostRef", "contextJSON"] { if let value = inner.removeValue(forKey: key) { info[key] = value } }
            info["shinphony"] = inner
            let payload = NotificationTapPayload.parse(info, deliveredAt: deliveredAt[push.eventId])
            parsed = payload?.tap
            question = payload?.question?.text
            center.take(push.eventId)
        }
        guard let tap = parsed else {
            return land(ReplayLanding(eventId: push.eventId, ignored: true, shown: ["dropped"]))
        }
        let opened = self.opened
        let plan = await planTap(tap) { _, envelope, _ in opened[envelope.ct] }
        let route = plan?.route ?? tap.context
        // The app asks the host whether the route's pane is there before it attaches (`openTappedSession`).
        let alive = route.map { paneKey(of: $0).map(panes.contains) ?? true } ?? true
        var snapshot = RoutingSnapshot(servers: servers, tabs: routeTabs, frontTabId: front)
        snapshot.panes = status.routingPanes([host])
        let destination = decide(tap, plan: plan, in: snapshot, sessionAlive: alive)
        // `handleTap` records first, then performs the destination (AppM4).
        var recorded = false
        if servers.contains(tap.hostId) {
            recorded = tap.hasEvent
            status.record(tap, body: push.details["body"] as? String, question: question, openedRoute: plan?.route)
        }
        var landing = execute(destination, eventId: push.eventId)
        landing.recorded = recorded
        return land(landing)
    }

    /// A Live Activity showing its own "Following" content (no event, no route): native reports `eventId: "activity"`
    /// (TF 177, R4). Port of Dart `TapIdleActivity`.
    @discardableResult
    func tapIdleActivity(hostId: String? = nil) async -> ReplayLanding {
        let push = ReplayPush(["eventId": PushTap.noEventId, "status": "attention", "details": [String: Any]()])
        return await tap(push, liveActivity: true, hostId: hostId, private: false)
    }

    /// Opening an Agents row (`decideRowOpen`), as Home does.
    @discardableResult
    func tapRow(_ row: AgentConversation) -> ReplayLanding {
        // A read row with no event route is a tree row on Home: it opens by its pane (`treeTarget`).
        let treeTarget = row.route == nil ? tapPane(of: row).flatMap { panes.contains($0.key) ? Self.target(of: $0.key) : nil }
            : nil
        let open = decideRowOpen(row: row, hostId: host, hostKnown: servers.contains(host), treeTarget: treeTarget,
                                 tabs: routeTabs, frontTabId: front)
        if open.marksGone { status.store.markSessionGone(host, row, now: now) }
        return land(execute(open.destination, eventId: row.route?.route ?? ""))
    }

    /// A tab the user opened on a pane (a restore, or an earlier visit).
    func openPane(_ key: String) {
        guard !tabs.contains(where: { $0.pane == key }), let target = Self.target(of: key) else { return }
        addTab(key, target)
    }

    var routeTabs: [RouteTab] {
        tabs.map { RouteTab(id: $0.id, hostId: host, target: $0.target, connected: true) }
    }

    private func land(_ landing: ReplayLanding) -> ReplayLanding {
        landings.append(landing)
        return landing
    }

    private func execute(_ destination: RouteDestination, eventId: String) -> ReplayLanding {
        var landing = ReplayLanding(eventId: eventId)
        switch destination {
        case let .reuseTab(_, tabId, _):
            guard let index = tabs.firstIndex(where: { $0.id == tabId }) else { break }
            let tab = tabs.remove(at: index)
            tabs.insert(tab, at: 0)
            front = tab.id
            landing.pane = tab.pane
            landing.shown = ["tab_focused"]
        case let .attach(spec):
            guard let key = paneKey(of: spec) else { landing.shown = ["nothing"]; break }
            // The tab already on that pane comes forward (D13); else one new tab.
            if let index = tabs.firstIndex(where: { $0.pane == key }) {
                let tab = tabs.remove(at: index)
                tabs.insert(tab, at: 0)
                front = tab.id
            } else {
                addTab(key, spec.target)
            }
            landing.pane = key
            // The new tab is in front (Dart traces `execute.opened` then `shown.tab_focused`).
            landing.shown = ["tab_focused"]
        case let .serverList(spec):
            if let pick = spec.pick, panes.contains(pick.key) {
                // The list picks the one pane the inventory names.
                let target = Self.target(of: pick.key)!
                if case let .reuseTab(_, tabId, _) = decideListPick(hostId: host, target: target, tabs: routeTabs),
                   let index = tabs.firstIndex(where: { $0.id == tabId }) {
                    let tab = tabs.remove(at: index)
                    tabs.insert(tab, at: 0)
                    front = tab.id
                } else {
                    addTab(pick.key, target)
                }
                landing.pane = pick.key
                landing.shown = ["auto_pick"]
            } else {
                landing.listed = true
                landing.shown = ["list"]
            }
        case let .home(reason):
            // A plaintext push with no route: Flutter asked in a dialog; native lands on Home and the person picks
            // the host (NR-40 open decision 1). The same outcome as Dart's `picker_choice`.
            landing.ignored = reason == .hostRemoved || reason == .nothingToOpen
            landing.shown = reason == .noRoute ? ["picker_choice"] : ["home"]
        }
        return landing
    }

    private func addTab(_ key: String, _ target: RemoteSessionTarget) {
        tabSerial += 1
        let id = "tab-\(tabSerial)"
        tabs.insert((id, key, target), at: 0)
        front = id
    }

    func paneKey(of route: AgentRouteContext) -> String? {
        switch route.multiplexer {
        case "hc":
            if !route.window.isEmpty { return "hc:\(route.window)" }
            return events[route.route]
        case "tmux": return route.session.isEmpty ? nil : "tmux:\(route.session)"
        case "rex": return route.window.isEmpty ? nil : "rex:\(route.window)"
        default: return nil
        }
    }

    private func paneKey(of spec: AttachSpec) -> String? {
        if let route = spec.route, let key = paneKey(of: route) { return key }
        return "\(spec.target.manager.rawValue):\(spec.target.name)"
    }

    static func target(of key: String) -> RemoteSessionTarget? {
        guard let colon = key.firstIndex(of: ":") else { return nil }
        let mux = String(key[..<colon])
        let name = String(key[key.index(after: colon)...])
        let manager: RemoteSessionManager = mux == "hc" ? .hc : mux == "rex" ? .rex : .tmux
        return RemoteSessionTarget(manager: manager, name: name)
    }

    // MARK: reads and the sweep

    func read(_ inventory: AgentInventory) {
        status.store.setLive(host, inventory)
    }

    /// The app comes back: the delivered sweep runs. Returns the banners it removed.
    func resume() async -> [String] {
        await status.resumed()
        return center.drainRemoved()
    }
}
