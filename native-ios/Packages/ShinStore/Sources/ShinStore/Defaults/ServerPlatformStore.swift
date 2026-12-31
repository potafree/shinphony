import Foundation
import ShinModels

/// Canonical OS tokens stored under the Flutter-compatible U23 key.
public enum ServerPlatformStore {
    public static func normalize(_ raw: String?) -> String? {
        guard let token = raw?.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty }),
              token.range(of: #"^[A-Za-z][A-Za-z0-9_.-]{0,31}$"#, options: .regularExpression) != nil
        else { return nil }
        switch token.lowercased() {
        case "darwin", "macos": return "Darwin"
        case "linux": return "Linux"
        case "windows": return "Windows"
        case let name where ["mingw", "msys", "cygwin"].contains(where: { name.hasPrefix($0) }): return "Windows"
        default: return token
        }
    }

    public static func read(serverID: String, defaults: DefaultsStore) async -> String? {
        guard !serverID.isEmpty, case let .ok(value) = await defaults.read(DefaultsKeys.serverPlatforms),
              case let .object(map) = value, case let .string(raw)? = map[serverID]
        else { return nil }
        return normalize(raw)
    }

    public static func record(serverID: String, platform: String?, defaults: DefaultsStore, receipt: MigrationReceipt) async {
        guard !serverID.isEmpty, let name = normalize(platform) else { return }
        await defaults.updateServerPlatforms(receipt: receipt) { $0[serverID] = .string(name) }
    }

    public static func remove(serverID: String, defaults: DefaultsStore, receipt: MigrationReceipt) async {
        await defaults.updateServerPlatforms(receipt: receipt) { $0.removeValue(forKey: serverID) }
    }

    public static func keep(only ids: Set<String>, defaults: DefaultsStore, receipt: MigrationReceipt) async {
        await defaults.updateServerPlatforms(receipt: receipt) { $0 = $0.filter { ids.contains($0.key) } }
    }
}
