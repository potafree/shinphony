import Foundation
import ShinModels
import ShinStore

public actor AgentUnreadStore {
    public static let maxEntries = 500

    private let store: DefaultsStore
    private let enabled: Bool

    public init(store: DefaultsStore) {
        self.store = store
        enabled = true
    }

    public static func disabled(store: DefaultsStore) -> AgentUnreadStore {
        AgentUnreadStore(store: store, enabled: false)
    }

    private init(store: DefaultsStore, enabled: Bool) {
        self.store = store
        self.enabled = enabled
    }

    public func load() async -> [String: Date] {
        guard enabled else { return [:] }
        let read = await store.read(DefaultsKeys.agentsLastSeen)
        guard case let .ok(value) = read, case let .object(object) = value else { return [:] }
        var result: [String: Date] = [:]
        for (id, entry) in object {
            switch entry {
            case let .int(seconds):
                result[id] = Date(timeIntervalSince1970: TimeInterval(seconds))
            case let .double(seconds):
                result[id] = Date(timeIntervalSince1970: TimeInterval(seconds.rounded()))
            default:
                continue
            }
        }
        return result
    }

    public func save(_ lastSeen: [String: Date]) async {
        guard enabled else { return }
        let kept = Self.bounded(lastSeen)
        let object: [String: JSONValue] = kept.mapValues { date in
            .int(Int(date.timeIntervalSince1970.rounded()))
        }
        let receipt = await store.migrationRead().receipt
        try? await store.write(.object(object), to: DefaultsKeys.agentsLastSeen, receipt: receipt)
    }

    private static func bounded(_ lastSeen: [String: Date]) -> [String: Date] {
        guard lastSeen.count > maxEntries else { return lastSeen }
        let sorted = lastSeen.sorted { $0.value > $1.value }
        return Dictionary(uniqueKeysWithValues: sorted.prefix(maxEntries).map { ($0.key, $0.value) })
    }
}
