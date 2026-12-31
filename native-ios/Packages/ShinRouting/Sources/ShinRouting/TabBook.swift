import Foundation
import ShinModels

public enum TabStatus: Sendable, Equatable, CaseIterable {
    case disconnected, connecting, reconnecting, connected
}

/// One terminal tab as routing sees it.
public struct BookTab: Sendable, Equatable {
    public let id: String
    public let hostId: String
    /// What the next connect attaches to: a verified route (with its event), a plain target, or nil (a plain shell).
    public var remoteTarget: RemoteSessionTarget?
    /// The last notification route this tab took (Dart `_lastNotificationTarget`).
    public var lastNotification: RemoteSessionTarget?
    /// The hc event the tab's current attach came from, once the one-shot route was consumed.
    public var hcNotificationEvent: String?
    public var status: TabStatus = .disconnected
    /// The tab holds a live binding (a connection object).
    public var bound = false
    public var title: String
    /// The tty the shell reported; the host can verify a focus-event against it.
    public var tty: String?
    /// Monotonic recency: higher is more recent.
    public var lastActive: Int

    public var connected: Bool { status == .connected && bound }
}

/// The tab registry routing reasons over, and the TapTabs transitions (formal/push/TapTabs.tla) as Swift: every
/// `open*` is one atomic step with no await inside, as in the model. D13: one tab per pane.
public struct TabBook: Sendable, Equatable {
    public private(set) var tabs: [BookTab] = []
    public private(set) var activeTabId: String?
    private var clock = 0
    private var nextId = 0

    public init() {}

    public func tab(_ id: String) -> BookTab? { tabs.first { $0.id == id } }

    /// The host's tabs, most recent first.
    public func tabs(on host: String) -> [BookTab] {
        tabs.filter { $0.hostId == host }.sorted { $0.lastActive > $1.lastActive }
    }

    /// The registry as the decision's snapshot rows (most recent first).
    public var routeTabs: [RouteTab] {
        tabs.sorted { $0.lastActive > $1.lastActive }
            .map { RouteTab(id: $0.id, hostId: $0.hostId, target: $0.remoteTarget, connected: $0.connected) }
    }

    @discardableResult
    public mutating func create(host: String, remoteTarget: RemoteSessionTarget?, title: String? = nil) -> String {
        nextId += 1
        clock += 1
        let id = "tab-\(nextId)"
        tabs.append(BookTab(id: id, hostId: host, remoteTarget: remoteTarget,
                            title: title ?? remoteTarget?.title ?? "Shell", lastActive: clock))
        activeTabId = id
        return id
    }

    public mutating func focus(_ id: String) {
        guard let index = index(id) else { return }
        clock += 1
        tabs[index].lastActive = clock
        activeTabId = id
    }

    public mutating func update(_ id: String, _ body: (inout BookTab) -> Void) {
        guard let index = index(id) else { return }
        body(&tabs[index])
    }

    public mutating func close(_ id: String) {
        tabs.removeAll { $0.id == id }
        if activeTabId == id { activeTabId = nil }
    }

    /// TapTabs `Connect`: the shell came up. A one-shot notification route is consumed: the tab now names its pane
    /// without the event (an ordinary reconnect never replays an old notification).
    public mutating func markConnected(_ id: String) {
        update(id) { tab in
            tab.status = .connected
            tab.bound = true
            if let target = tab.remoteTarget, let event = target.notificationEvent {
                if target.manager == .hc { tab.hcNotificationEvent = event }
                tab.remoteTarget = target.withoutNotification()
            }
        }
    }

    /// TapTabs `Drop`: the connection went away (EOF, suspend, a cold start restoring tabs).
    public mutating func markDropped(_ id: String) {
        update(id) { tab in
            tab.status = .disconnected
            tab.bound = false
        }
    }

    /// `openRemoteTerminalTab`: a tab already holding this identity comes forward; otherwise a new tab.
    public mutating func openRemote(host: String, target: RemoteSessionTarget) throws -> String {
        guard target.isValid else { throw InvalidRouteTarget() }
        if let existing = tabs.first(where: { $0.hostId == host && $0.remoteTarget?.sameIdentity(target) == true }) {
            focus(existing.id)
            return existing.id
        }
        return create(host: host, remoteTarget: target)
    }

    /// TapTabs `OpenTmux`, after its awaits. `verifiedTabId` is the tab the host confirmed is focused on this
    /// event (`focus-event` over the tab's sideband); names and titles alone are never proof.
    public mutating func openTmux(host: String, target: RemoteSessionTarget, verifiedTabId: String? = nil) throws -> String {
        guard target.isValid, target.notificationEvent != nil else { throw InvalidRouteTarget() }
        if let verified = verifiedTabId, tab(verified)?.hostId == host {
            retarget(verified, last: target)
            return verified
        }
        let own = tabs.filter { $0.hostId == host }
        if let pending = own.first(where: { !$0.connected && Self.sameEvent($0.remoteTarget, target) }) {
            retarget(pending.id, last: target)
            return pending.id
        }
        if let down = tabs(on: host).first(where: {
            !$0.connected && $0.status != .connecting && $0.status != .reconnecting
                && Self.sameEvent($0.lastNotification, target)
        }) {
            update(down.id) { $0.remoteTarget = target }
            retarget(down.id, last: target)
            return down.id
        }
        if Self.namesSession(target) {
            let onPane = tabs(on: host).filter { $0.remoteTarget?.manager == .tmux && $0.remoteTarget?.name == target.name }
            if let tab = onPane.first(where: \.connected) ?? onPane.first {
                if !tab.connected {
                    update(tab.id) { tab in
                        if tab.status == .connecting || tab.status == .reconnecting { tab.status = .disconnected }
                        tab.remoteTarget = target
                    }
                }
                retarget(tab.id, last: target)
                return tab.id
            }
        }
        let id = try openRemote(host: host, target: target)
        update(id) { $0.lastNotification = target }
        return id
    }

    /// TapTabs `OpenHc`, after its awaits. `resolved` is the host's verified answer for the hint (nil when the host
    /// could not be asked: the hint still opens, by its terminal address). `parent` is the conversation a helper
    /// works for: the tap opens the parent (user decision: helpers notify, the tap opens the parent).
    public mutating func openHc(
        host: String, hint: RemoteSessionTarget, resolved: RemoteSessionTarget?, parent: RemoteSessionTarget? = nil
    ) throws -> String {
        guard hint.isValid, hint.notificationEvent != nil else { throw InvalidRouteTarget() }
        let helper = resolved ?? hint
        let destination = parent ?? helper
        let opensHelper = parent == nil
        let address = resolved?.name ?? hint.name
        let candidates = tabs(on: host)
        func onAddress(_ tab: BookTab) -> Bool {
            guard let current = tab.remoteTarget, current.manager == .hc, current.name == address,
                  RemoteSessionTarget.isValidHcAddress(address) else { return false }
            return resolved == nil || !current.hasHcIdentity || HcResolve.sameTerminal(current, resolved)
        }
        let existing: BookTab?
        if opensHelper {
            existing = candidates.first { tab in
                onAddress(tab)
                    || (resolved != nil && HcResolve.sameTerminal(tab.remoteTarget, resolved))
                    || (tab.lastNotification?.manager == .hc && Self.sameEvent(tab.lastNotification, hint))
                    || (tab.remoteTarget?.manager == .hc && Self.sameEvent(tab.remoteTarget, hint))
            }
        } else {
            existing = candidates.first { $0.remoteTarget?.sameIdentity(destination) == true }
        }
        if let existing {
            if !existing.bound && (existing.status == .connecting || existing.status == .reconnecting) {
                focus(existing.id)
                return existing.id
            }
            update(existing.id) { tab in
                if opensHelper {
                    tab.bound = false
                    tab.status = .disconnected
                    tab.remoteTarget = helper
                } else {
                    tab.remoteTarget = destination.withoutNotification()
                }
                tab.lastNotification = helper
            }
            focus(existing.id)
            return existing.id
        }
        let id = try openRemote(host: host, target: opensHelper ? helper : destination.withoutNotification())
        update(id) { $0.lastNotification = helper }
        return id
    }

    /// D13 as a checkable fact: the panes that have more than one tab (hc by address, tmux by session, Rex by block).
    public var panesWithSeveralTabs: [String] {
        var count: [String: Int] = [:]
        for tab in tabs {
            guard let target = tab.remoteTarget, let key = Self.paneKey(target) else { continue }
            count["\(tab.hostId)|\(key)", default: 0] += 1
        }
        return count.filter { $0.value > 1 }.map(\.key).sorted()
    }

    static func paneKey(_ target: RemoteSessionTarget) -> String? {
        switch target.manager {
        case .hc: return RemoteSessionTarget.isValidHcAddress(target.name) ? "hc:\(target.name)" : nil
        case .tmux: return namesSession(target) ? "tmux:\(target.name)" : nil
        case .rex: return "rex:\(target.name)"
        default: return nil
        }
    }

    static func namesSession(_ target: RemoteSessionTarget) -> Bool {
        target.manager == .tmux && !target.name.isEmpty && target.name != "Task session"
    }

    static func sameEvent(_ a: RemoteSessionTarget?, _ b: RemoteSessionTarget) -> Bool {
        guard let a else { return false }
        return a.manager == b.manager && a.notificationEvent == b.notificationEvent
            && a.notificationBinary == b.notificationBinary
    }

    private mutating func retarget(_ id: String, last: RemoteSessionTarget) {
        update(id) { $0.lastNotification = last }
        focus(id)
    }

    private func index(_ id: String) -> Int? { tabs.firstIndex { $0.id == id } }
}

/// Serializes `TabBook` opens the way the app does: concurrent taps for one event share one pending open; hc opens
/// run one at a time per host; the host's answers (focus-event, resolve-event) are awaited outside the atomic step.
public actor NotificationTabOpener {
    public private(set) var book: TabBook
    private let verifyFocus: @Sendable (BookTab, RemoteSessionTarget) async -> Bool
    private let resolveHc: @Sendable (String, RemoteSessionTarget) async -> RemoteSessionTarget?
    private let hostKnown: @Sendable (String) -> Bool
    private var inflight: [String: Task<String, Error>] = [:]
    private var hcTail: [String: Task<Void, Never>] = [:]

    public init(
        book: TabBook = TabBook(),
        verifyFocus: @escaping @Sendable (BookTab, RemoteSessionTarget) async -> Bool = { _, _ in false },
        resolveHc: @escaping @Sendable (String, RemoteSessionTarget) async -> RemoteSessionTarget? = { _, _ in nil },
        hostKnown: @escaping @Sendable (String) -> Bool = { _ in true }
    ) {
        self.book = book
        self.verifyFocus = verifyFocus
        self.resolveHc = resolveHc
        self.hostKnown = hostKnown
    }

    public func mutate<T: Sendable>(_ body: @Sendable (inout TabBook) throws -> T) rethrows -> T {
        try body(&book)
    }

    /// The tab a notification route opens or reuses.
    public func open(host: String, target: RemoteSessionTarget) async throws -> String {
        let key = "\(host):\(target.manager.rawValue):\(target.notificationEvent ?? ""):\(target.notificationBinary ?? "")"
        if let running = inflight[key] { return try await running.value }
        let task: Task<String, Error>
        if target.manager == .hc {
            let previous = hcTail[host]
            task = Task { [weak self] in
                _ = await previous?.value
                guard let self else { throw CancellationError() }
                return try await self.performHc(host: host, hint: target)
            }
            hcTail[host] = Task { _ = await task.result }
        } else {
            task = Task { [weak self] in
                guard let self else { throw CancellationError() }
                return try await self.performTmux(host: host, target: target)
            }
        }
        inflight[key] = task
        defer { if inflight[key] == task { inflight[key] = nil } }
        return try await task.value
    }

    private func performTmux(host: String, target: RemoteSessionTarget) async throws -> String {
        guard target.isValid, target.notificationEvent != nil else { throw InvalidRouteTarget() }
        for candidate in book.tabs(on: host) {
            guard candidate.bound, let tty = candidate.tty,
                  RoutePattern.matches(tty, "/dev/[A-Za-z0-9/_-]{1,100}") else { continue }
            if await verifyFocus(candidate, target),
               let now = book.tab(candidate.id), now.bound, now.tty == tty {
                return try book.openTmux(host: host, target: target, verifiedTabId: candidate.id)
            }
        }
        return try book.openTmux(host: host, target: target)
    }

    private func performHc(host: String, hint: RemoteSessionTarget) async throws -> String {
        guard hint.isValid, hint.notificationEvent != nil else { throw InvalidRouteTarget() }
        let resolved = await resolveHc(host, hint)
        guard hostKnown(host) else { throw OpenFailure.unreachable }
        return try book.openHc(host: host, hint: hint, resolved: resolved)
    }
}
