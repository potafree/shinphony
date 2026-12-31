import Foundation
import ShinL10n
import ShinModels
import ShinNotify
import ShinStore

public struct LiveTaskActivityState: Equatable, Sendable {
    public var supported: Bool
    public var enabled: Bool
    public var activityId: String?
    public var hostId: String?
    public var hostName: String?
    public var phase: String
    public var pushToStart: Bool
    public var startToken: String?
    public var build: String

    public init(
        supported: Bool = false,
        enabled: Bool = true,
        activityId: String? = nil,
        hostId: String? = nil,
        hostName: String? = nil,
        phase: String = "off",
        pushToStart: Bool = false,
        startToken: String? = nil,
        build: String = ""
    ) {
        self.supported = supported
        self.enabled = enabled
        self.activityId = activityId
        self.hostId = hostId
        self.hostName = hostName
        self.phase = phase
        self.pushToStart = pushToStart
        self.startToken = startToken
        self.build = build
    }
}

@MainActor
public protocol LiveTaskActivityBridging: AnyObject {
    func status() async throws -> LiveTaskActivityState
    func start(hostId: String, hostName: String) async throws -> String
    func bind(activityId: String, ticket: String, prefix: String) async throws
    func stop(activityId: String) async throws
    func openSettings() async throws
}

public struct LiveActivityAutoRequest: Equatable, Sendable {
    public let hostId: String
    public let enabled: Bool
    public let hostName: String?
    public let startToken: String?
    public let prefix: String?

    public init(
        hostId: String,
        enabled: Bool,
        hostName: String? = nil,
        startToken: String? = nil,
        prefix: String? = nil
    ) {
        self.hostId = hostId
        self.enabled = enabled
        self.hostName = hostName
        self.startToken = startToken
        self.prefix = prefix
    }
}

@MainActor
public protocol LiveTaskRelaying: AnyObject {
    var pathPrefix: String { get }
    func beginLiveActivity(hostId: String, activityId: String) async throws -> String
    func endLiveActivity(_ activityId: String) async throws
    func setAutoLiveActivity(_ request: LiveActivityAutoRequest) async throws
}

@MainActor
public final class NotificationClientLiveTaskRelay: LiveTaskRelaying {
    private let client: TaskNotificationClient

    public init(client: TaskNotificationClient) {
        self.client = client
    }

    public var pathPrefix: String { client.lane.pathPrefix }

    public func beginLiveActivity(hostId: String, activityId: String) async throws -> String {
        try await client.beginLiveActivity(hostId: hostId, activityId: activityId)
    }

    public func endLiveActivity(_ activityId: String) async throws {
        try await client.endLiveActivity(activityId)
    }

    public func setAutoLiveActivity(_ request: LiveActivityAutoRequest) async throws {
        try await client.setAutoLiveActivity(
            hostId: request.hostId,
            enabled: request.enabled,
            hostName: request.hostName,
            startToken: request.startToken)
    }
}

@MainActor
public protocol LiveTaskStatusStoring: AnyObject {
    func auto(hostId: String) async -> Bool
    func setAuto(hostId: String, on: Bool) async
    func sentStartToken() async -> String?
    func setSentStartToken(_ token: String?) async
}

@MainActor
public final class MemoryLiveTaskStatusStore: LiveTaskStatusStoring {
    private var autos: [String: Bool] = [:]
    private var sentToken: String?

    public init() {}

    public func autoOn(hostId: String) -> Bool { autos[hostId] ?? false }

    public func auto(hostId: String) async -> Bool { autoOn(hostId: hostId) }

    public func setAuto(hostId: String, on: Bool) async {
        autos[hostId] = on
    }

    public func sentStartToken() async -> String? { sentToken }

    public func setSentStartToken(_ token: String?) async {
        sentToken = token
    }
}

@MainActor
public final class DefaultsLiveTaskStatusStore: LiveTaskStatusStoring {
    private let store: DefaultsStore
    private let receipt: MigrationReceipt

    public init(store: DefaultsStore, receipt: MigrationReceipt) {
        self.store = store
        self.receipt = receipt
    }

    public func auto(hostId: String) async -> Bool {
        await store.read(DefaultsKeys.liveActivityAuto.key(hostId)).value ?? false
    }

    public func setAuto(hostId: String, on: Bool) async {
        try? await store.write(
            on, to: DefaultsKeys.liveActivityAuto.key(hostId), receipt: receipt)
    }

    public func sentStartToken() async -> String? {
        await store.read(DefaultsKeys.liveActivityAutoStartToken).value
    }

    public func setSentStartToken(_ token: String?) async {
        if let token {
            try? await store.write(
                token, to: DefaultsKeys.liveActivityAutoStartToken, receipt: receipt)
        } else {
            try? await store.remove(
                DefaultsKeys.liveActivityAutoStartToken, receipt: receipt)
        }
    }
}

@MainActor
public final class LiveTaskStatusCenter {
    private var observers: [UUID: () -> Void] = [:]

    public init() {}

    public func addChangeObserver(_ observer: @escaping () -> Void) -> UUID {
        let token = UUID()
        observers[token] = observer
        return token
    }

    public func removeChangeObserver(_ token: UUID) {
        observers[token] = nil
    }

    public func changed() {
        for observer in Array(observers.values) { observer() }
    }
}

@MainActor
public final class LiveTaskStatusModel {
    public let hostId: String
    public let hostName: String
    public var canStart: Bool
    public private(set) var status: LiveTaskActivityState
    public private(set) var busy = false
    public private(set) var justFollowed = false
    public private(set) var error: String?
    public private(set) var autoOn = false
    public private(set) var autoBusy = false

    private let bridge: any LiveTaskActivityBridging
    private let relay: any LiveTaskRelaying
    private let store: any LiveTaskStatusStoring
    private let center: LiveTaskStatusCenter?
    private let hasPro: () -> Bool
    private var centerToken: UUID?
    private var changeObservers: [UUID: () -> Void] = [:]

    public init(
        hostId: String,
        hostName: String,
        canStart: Bool = true,
        bridge: any LiveTaskActivityBridging,
        relay: any LiveTaskRelaying,
        store: any LiveTaskStatusStoring,
        center: LiveTaskStatusCenter? = nil,
        hasPro: @escaping () -> Bool = { true },
        initialStatus: LiveTaskActivityState = LiveTaskActivityState()
    ) {
        self.hostId = hostId
        self.hostName = hostName
        self.canStart = canStart
        self.bridge = bridge
        self.relay = relay
        self.store = store
        self.center = center
        self.hasPro = hasPro
        self.status = initialStatus
        if let center {
            centerToken = center.addChangeObserver { [weak self] in
                Task { @MainActor [weak self] in await self?.refresh() }
            }
        }
    }

    isolated deinit {
        if let centerToken { center?.removeChangeObserver(centerToken) }
    }

    public func addChangeObserver(_ observer: @escaping () -> Void) -> UUID {
        let token = UUID()
        changeObservers[token] = observer
        return token
    }

    public func removeChangeObserver(_ token: UUID) {
        changeObservers[token] = nil
    }

    public var isVisible: Bool {
        let active = status.activityId != nil
        let other = active && status.hostId != hostId
        if !status.supported { return false }
        if !canStart && !(active && !other) { return false }
        return true
    }

    public var isFollowingOther: Bool {
        isVisible && status.activityId != nil && status.hostId != hostId
    }

    public var showsAutoSwitch: Bool {
        isVisible && !isFollowingOther && status.pushToStart && status.enabled && canStart
    }

    public var autoSubtitle: String {
        autoOn ? L10n.Settings.LiveActivity.startsAuto(hostName) : L10n.Settings.LiveActivity.startAuto(hostName)
    }

    public var isFollowing: Bool {
        let active = status.activityId != nil
        let other = active && status.hostId != hostId
        return active && !other && status.phase != "failed" && status.phase != "starting"
    }

    public var titleText: String {
        isFollowing ? L10n.Settings.LiveActivity.following(hostName) : L10n.Settings.LiveActivity.liveActivity
    }

    public var messageText: String {
        if !status.enabled && status.activityId == nil {
            return L10n.Settings.LiveActivity.turnOnFirst
        }
        if status.phase == "failed" {
            return L10n.Settings.LiveActivity.stoppedConnecting
        }
        if status.phase == "starting" {
            return L10n.Settings.LiveActivity.connecting
        }
        if isFollowing {
            return justFollowed
                ? L10n.Settings.LiveActivity.goHome
                : L10n.Settings.LiveActivity.shown
        }
        return L10n.Settings.LiveActivity.seeWhat(hostName)
    }

    public var otherHostText: String? {
        guard isFollowingOther else { return nil }
        return L10n.Settings.LiveActivity.followingOther(status.hostName ?? L10n.Settings.LiveActivity.anotherHost)
    }

    public var switchActionTitle: String { L10n.Settings.LiveActivity.switchAction }

    public var toggleTitle: String? {
        guard isVisible else { return nil }
        if busy { return L10n.Settings.LiveActivity.pleaseWait }
        if status.activityId != nil { return L10n.Settings.LiveActivity.stop }
        if !status.enabled { return L10n.Settings.LiveActivity.openIOSSettings }
        return L10n.Settings.LiveActivity.showOnLockScreen
    }

    public var needsStartingPoll: Bool { status.phase == "starting" }

    public var allVisibleText: [String] {
        guard isVisible else { return [] }
        if isFollowingOther {
            return [L10n.Settings.LiveActivity.liveActivity, otherHostText ?? "", switchActionTitle]
        }
        var texts: [String] = []
        if isFollowing { texts.append(titleText) }
        texts.append(messageText)
        if let error { texts.append(error) }
        if showsAutoSwitch {
            texts.append(L10n.Settings.LiveActivity.showAutomatically)
            texts.append(autoSubtitle)
        }
        if let toggleTitle { texts.append(toggleTitle) }
        return texts
    }

    public func refresh() async {
        let value: LiveTaskActivityState
        do {
            value = try await bridge.status()
        } catch {
            return
        }
        status = value
        if value.pushToStart {
            autoOn = await store.auto(hostId: hostId)
            if autoOn { await syncStartToken(value) }
        }
        notify()
    }

    private func syncStartToken(_ value: LiveTaskActivityState) async {
        guard autoOn, value.supported, let token = value.startToken else { return }
        if await store.sentStartToken() == token { return }
        let request = LiveActivityAutoRequest(
            hostId: hostId,
            enabled: true,
            hostName: Self.cleanHostName(hostName),
            startToken: token,
            prefix: relay.pathPrefix)
        do {
            try await relay.setAutoLiveActivity(request)
            await store.setSentStartToken(token)
        } catch {
        }
    }

    public func setAuto(_ on: Bool) async {
        guard !autoBusy else { return }
        autoBusy = true
        error = nil
        notify()
        let token = status.startToken
        if on && token == nil {
            error = L10n.Settings.LiveActivity.notReady
            autoBusy = false
            notify()
            return
        }
        let request = LiveActivityAutoRequest(
            hostId: hostId,
            enabled: on,
            hostName: on ? Self.cleanHostName(hostName) : nil,
            startToken: on ? token : nil,
            prefix: on ? relay.pathPrefix : nil)
        do {
            try await relay.setAutoLiveActivity(request)
            await store.setAuto(hostId: hostId, on: on)
            if on { await store.setSentStartToken(token) }
            autoOn = on
        } catch {
            self.error = L10n.Settings.LiveActivity.changeFailed
        }
        autoBusy = false
        notify()
    }

    public func change() async {
        guard !busy else { return }
        busy = true
        error = nil
        notify()
        let current = status.activityId
        let switching = current != nil && status.hostId != hostId
        let stopping = current != nil && !switching
        do {
            if let current {
                try await followStop(current)
            }
            if current == nil || switching {
                if !canStart {
                    finishChange()
                    return
                }
                if !status.enabled {
                    try await bridge.openSettings()
                } else {
                    guard hasPro() else { throw LiveTaskFailure.proRequired }
                    let created = try await bridge.start(hostId: hostId, hostName: hostName)
                    do {
                        let ticket = try await relay.beginLiveActivity(
                            hostId: hostId, activityId: created)
                        try await bridge.bind(
                            activityId: created, ticket: ticket, prefix: relay.pathPrefix)
                    } catch {
                        try? await bridge.stop(activityId: created)
                        try? await relay.endLiveActivity(created)
                        throw error
                    }
                    justFollowed = true
                }
            }
        } catch {
            self.error = stopping
                ? L10n.Settings.LiveActivity.stopFailed
                : L10n.Settings.LiveActivity.startFailed
        }
        await refresh()
        finishChange()
    }

    private func followStop(_ activityId: String) async throws {
        try await bridge.stop(activityId: activityId)
        try? await relay.endLiveActivity(activityId)
    }

    private func finishChange() {
        busy = false
        notify()
    }

    private static func cleanHostName(_ value: String) -> String {
        let cleaned = value
            .replacingOccurrences(
                of: "[\\x00-\\x1f\\x7f]", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let capped = String(decoding: Array(cleaned.utf16.prefix(64)), as: UTF16.self)
        return capped.isEmpty ? value : capped
    }

    private func notify() {
        for observer in changeObservers.values { observer() }
    }
}

enum LiveTaskFailure: Error {
    case proRequired
}

public struct LiveTaskRouteEnvelope: Equatable, Sendable {
    public let v: Int
    public let epk: String
    public let n: String
    public let ct: String
}

public struct LiveTaskPushTap: Equatable, Sendable {
    public let hostId: String
    public let eventId: String
    public let status: String
    public let liveActivity: Bool
    public let route: LiveTaskRouteEnvelope?

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: "\\A(?:\(pattern))\\z", options: .regularExpression) != nil
    }

    public static func parse(_ value: Any?) -> LiveTaskPushTap? {
        guard let map = value as? [String: Any],
              let version = map["version"] as? Int, version == 1 || version == 2,
              let host = map["hostId"] as? String,
              let event = map["eventId"] as? String,
              matches(host, "[A-Za-z0-9_-]{1,64}"),
              matches(event, "[A-Za-z0-9_-]{1,64}"),
              let status = map["status"] as? String,
              ["completed", "failed", "attention"].contains(status)
        else { return nil }
        return LiveTaskPushTap(
            hostId: host,
            eventId: event,
            status: status,
            liveActivity: (map["source"] as? String) == "liveActivity",
            route: parseRoute(map["route"]))
    }

    private static func parseRoute(_ value: Any?) -> LiveTaskRouteEnvelope? {
        guard let map = value as? [String: Any],
              let version = map["v"] as? Int, version == 1,
              let epk = map["epk"] as? String,
              let n = map["n"] as? String,
              let ct = map["ct"] as? String
        else { return nil }
        func text(_ value: String, _ minLength: Int, _ maxLength: Int) -> Bool {
            value.count >= minLength && value.count <= maxLength
                && matches(value, "[A-Za-z0-9_-]+")
        }
        guard text(epk, 43, 43), text(n, 16, 16), text(ct, 40, 1100) else { return nil }
        return LiveTaskRouteEnvelope(v: 1, epk: epk, n: n, ct: ct)
    }
}
