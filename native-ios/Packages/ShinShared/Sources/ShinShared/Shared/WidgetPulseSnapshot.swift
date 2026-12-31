import Foundation

public enum WidgetPulseConstants {
    public static let widgetKind = "ShinphonyHostPulseWidget"
    public static let keychainAccount = "widget.pulse.v1"
    public static let maxEncodedBytes = 4096
}

public struct WidgetPulseSnapshot: Codable, Equatable, Sendable {
    public struct HostSummary: Codable, Equatable, Sendable {
        public var hostId: String
        public var name: String
        public var working: Int
        public var needsYou: Int
        public var failed: Int

        public init(hostId: String, name: String, working: Int, needsYou: Int, failed: Int) {
            self.hostId = hostId
            self.name = name
            self.working = working
            self.needsYou = needsYou
            self.failed = failed
        }
    }

    public struct PulseItem: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var hostId: String
        public var status: String
        public var agent: String?
        public var title: String
        public var project: String?
        public var updatedAt: Int

        public init(id: String, hostId: String, status: String, agent: String?, title: String, project: String?, updatedAt: Int) {
            self.id = id
            self.hostId = hostId
            self.status = status
            self.agent = agent
            self.title = title
            self.project = project
            self.updatedAt = updatedAt
        }
    }

    public var v: Int = 1
    public var updatedAt: Int
    public var privateMode: Bool
    public var totalWorking: Int
    public var totalNeedsYou: Int
    public var totalFailed: Int
    public var totalCompleted: Int
    public var hosts: [HostSummary]
    public var items: [PulseItem]

    public init(updatedAt: Int, privateMode: Bool, totalWorking: Int = 0, totalNeedsYou: Int = 0,
                totalFailed: Int = 0, totalCompleted: Int = 0, hosts: [HostSummary] = [], items: [PulseItem] = []) {
        self.updatedAt = updatedAt
        self.privateMode = privateMode
        self.totalWorking = totalWorking
        self.totalNeedsYou = totalNeedsYou
        self.totalFailed = totalFailed
        self.totalCompleted = totalCompleted
        self.hosts = hosts
        self.items = items
    }

    private static let statuses = ["attention", "failed", "working", "completed"]
    private static let agents: Set<String> = ["claude", "codex", "agy", "dsh", "pi", "omp"]

    public func sanitized() -> WidgetPulseSnapshot {
        var out = self
        out.totalWorking = max(0, totalWorking)
        out.totalNeedsYou = max(0, totalNeedsYou)
        out.totalFailed = max(0, totalFailed)
        out.totalCompleted = max(0, totalCompleted)
        out.hosts = Array(hosts.filter { PrivateNotificationShared.identifier($0.hostId) }.map {
            HostSummary(hostId: $0.hostId, name: String($0.name.prefix(32)),
                        working: max(0, $0.working), needsYou: max(0, $0.needsYou), failed: max(0, $0.failed))
        }.sorted(by: Self.hostPrecedes).prefix(3))
        if privateMode {
            out.items = []
        } else {
            out.items = Array(items.filter {
                PrivateNotificationShared.identifier($0.hostId) && Self.statuses.contains($0.status)
            }.compactMap { item -> PulseItem? in
                var item = item
                item.id = String(item.id.prefix(16))
                guard PrivateNotificationShared.identifier(item.id) else { return nil }
                item.title = String(item.title.prefix(40))
                item.project = item.project.map { String($0.prefix(20)) }
                item.agent = item.agent.flatMap { Self.agents.contains($0) ? $0 : nil }
                return item
            }.sorted {
                let a = Self.statuses.firstIndex(of: $0.status) ?? Self.statuses.count
                let b = Self.statuses.firstIndex(of: $1.status) ?? Self.statuses.count
                if a != b { return a < b }
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                if $0.hostId != $1.hostId { return $0.hostId < $1.hostId }
                return $0.id < $1.id
            }.prefix(4))
        }

        // Character limits alone do not bound UTF-8 (one grapheme can contain
        // an arbitrary number of scalars). Measure the actual encoded payload.
        let encoder = JSONEncoder()
        func tooLarge() -> Bool {
            ((try? encoder.encode(out).count) ?? Int.max) > WidgetPulseConstants.maxEncodedBytes
        }
        if tooLarge() {
            for index in out.items.indices { out.items[index].project = nil }
        }
        while tooLarge(), out.items.count > 1 { out.items.removeLast() }
        if tooLarge(), !out.items.isEmpty {
            out.items[0].title = String(decoding: out.items[0].title.utf8.prefix(160), as: UTF8.self)
        }
        if tooLarge(), !out.items.isEmpty { out.items.removeLast() }
        if tooLarge() {
            for index in out.hosts.indices {
                out.hosts[index].name = String(decoding: out.hosts[index].name.utf8.prefix(128), as: UTF8.self)
            }
        }
        while tooLarge(), !out.hosts.isEmpty { out.hosts.removeLast() }
        out.hosts.sort(by: Self.hostPrecedes)
        return out
    }

    private static func hostPrecedes(_ a: HostSummary, _ b: HostSummary) -> Bool {
        if a.needsYou != b.needsYou { return a.needsYou > b.needsYou }
        if a.failed != b.failed { return a.failed > b.failed }
        if a.working != b.working { return a.working > b.working }
        if a.name != b.name { return a.name < b.name }
        return a.hostId < b.hostId
    }

    public func isContentEqual(to other: WidgetPulseSnapshot) -> Bool {
        var rhs = other
        rhs.updatedAt = updatedAt
        return self == rhs
    }
}

public enum WidgetPulseStore {
    public static func load() -> WidgetPulseSnapshot? {
        guard case let .data(data) = PrivateNotificationShared.read(
            service: PrivateNotificationShared.metaService, account: WidgetPulseConstants.keychainAccount),
            data.count <= WidgetPulseConstants.maxEncodedBytes,
            var value = try? JSONDecoder().decode(WidgetPulseSnapshot.self, from: data),
            value.v == 1 else { return nil }
        if PrivateNotificationShared.preview() == "none" { value.privateMode = true }
        return value.sanitized()
    }

    @discardableResult
    public static func save(_ snapshot: WidgetPulseSnapshot) -> Bool {
        var value = snapshot
        if PrivateNotificationShared.preview() == "none" { value.privateMode = true }
        guard value.v == 1, let data = try? JSONEncoder().encode(value.sanitized()),
              data.count <= WidgetPulseConstants.maxEncodedBytes else { return false }
        return PrivateNotificationShared.write(data, service: PrivateNotificationShared.metaService,
                                               account: WidgetPulseConstants.keychainAccount)
    }

    @discardableResult
    public static func clear() -> Bool {
        PrivateNotificationShared.delete(service: PrivateNotificationShared.metaService,
                                         account: WidgetPulseConstants.keychainAccount)
    }
}
