import Foundation
import ShinModels

public enum SessionCustomTitleStore {
    public static let maxLength = SessionTitleSanitizer.maxLength

    public static func sanitize(_ raw: String?) -> String? {
        SessionTitleSanitizer.sanitize(raw)
    }

    public static func targetKey(for target: RemoteSessionTarget) -> String {
        SessionTitleSanitizer.targetKey(for: target)
    }

    public static func readAll(defaults: DefaultsStore) async -> [String: [String: String]] {
        guard case let .ok(.object(root)) = await defaults.read(DefaultsKeys.sessionCustomTitles) else {
            return [:]
        }
        var result: [String: [String: String]] = [:]
        for (serverID, value) in root {
            guard !serverID.isEmpty, case let .object(targets) = value else { continue }
            var serverMap: [String: String] = [:]
            for (targetKey, rawTitle) in targets {
                guard !targetKey.isEmpty, case let .string(raw) = rawTitle,
                      let title = sanitize(raw) else { continue }
                serverMap[targetKey] = title
            }
            if !serverMap.isEmpty { result[serverID] = serverMap }
        }
        return result
    }

    public static func set(
        title: String, serverID: String, targetKey: String, defaults: DefaultsStore, receipt: MigrationReceipt
    ) async {
        guard !serverID.isEmpty, !targetKey.isEmpty, let clean = sanitize(title) else { return }
        await defaults.updateSessionCustomTitles(receipt: receipt) { root in
            var serverMap: [String: JSONValue]
            if case let .object(existing)? = root[serverID] {
                serverMap = existing
            } else {
                serverMap = [:]
            }
            serverMap[targetKey] = .string(clean)
            root[serverID] = .object(serverMap)
        }
    }

    public static func set(
        title: String, serverID: String, target: RemoteSessionTarget, defaults: DefaultsStore, receipt: MigrationReceipt
    ) async {
        guard !serverID.isEmpty, let clean = sanitize(title) else { return }
        let exact = targetKey(for: target)
        await defaults.updateSessionCustomTitles(receipt: receipt) { root in
            var serverMap: [String: JSONValue]
            if case let .object(existing)? = root[serverID] {
                serverMap = existing
            } else {
                serverMap = [:]
            }
            for stale in SessionTitleSanitizer.matchingPartialKeys(for: target, in: serverMap.keys) {
                serverMap.removeValue(forKey: stale)
            }
            serverMap[exact] = .string(clean)
            root[serverID] = .object(serverMap)
        }
    }

    public static func remove(
        serverID: String, targetKey: String, defaults: DefaultsStore, receipt: MigrationReceipt
    ) async {
        guard !serverID.isEmpty, !targetKey.isEmpty else { return }
        await defaults.updateSessionCustomTitles(receipt: receipt) { root in
            guard case var .object(serverMap)? = root[serverID] else { return }
            serverMap.removeValue(forKey: targetKey)
            if serverMap.isEmpty {
                root.removeValue(forKey: serverID)
            } else {
                root[serverID] = .object(serverMap)
            }
        }
    }

    public static func removeServer(
        serverID: String, defaults: DefaultsStore, receipt: MigrationReceipt
    ) async {
        guard !serverID.isEmpty else { return }
        await defaults.updateSessionCustomTitles(receipt: receipt) { root in
            root.removeValue(forKey: serverID)
        }
    }

    @discardableResult
    public static func invalidateEditedServers(
        previous: [ServerProfile], current: [ServerProfile],
        defaults: DefaultsStore, receipt: MigrationReceipt
    ) async -> Set<String> {
        let oldByID = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
        var invalidated: Set<String> = []
        for server in current {
            guard let old = oldByID[server.id] else { continue }
            if old.host != server.host || old.port != server.port || old.username != server.username {
                invalidated.insert(server.id)
            }
        }
        let toRemove = invalidated
        guard !toRemove.isEmpty else { return [] }
        await defaults.updateSessionCustomTitles(receipt: receipt) { root in
            for id in toRemove { root.removeValue(forKey: id) }
        }
        return toRemove
    }

    public static func keep(
        only validServerIDs: Set<String>, defaults: DefaultsStore, receipt: MigrationReceipt
    ) async {
        await defaults.updateSessionCustomTitles(receipt: receipt) { root in
            root = root.filter { validServerIDs.contains($0.key) }
        }
    }
}
