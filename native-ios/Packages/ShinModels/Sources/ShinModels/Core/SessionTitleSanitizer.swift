import Foundation

public enum SessionTitleSanitizer {
    public static let maxLength = 120

    public static func sanitize(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = String(raw.unicodeScalars.filter { scalar in
            !(scalar.value < 32 || scalar.value == 127
              || (0x202a...0x202e).contains(scalar.value)
              || (0x2066...0x2069).contains(scalar.value))
        })
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let bounded = String(trimmed.prefix(maxLength)).trimmingCharacters(in: .whitespacesAndNewlines)
        return bounded.isEmpty ? nil : bounded
    }

    public static func targetKey(for target: RemoteSessionTarget) -> String {
        target.withoutNotification().identity
    }

    public static func customTitle(for target: RemoteSessionTarget, in serverMap: [String: String]) -> String? {
        let exact = targetKey(for: target)
        if let value = serverMap[exact] { return value }
        guard let fallbackKey = matchingPartialKeys(for: target, in: serverMap.keys).sorted().first else {
            return nil
        }
        return serverMap[fallbackKey]
    }

    public static func matchingPartialKeys<S: Sequence>(
        for target: RemoteSessionTarget, in keys: S
    ) -> [String] where S.Element == String {
        let exact = targetKey(for: target)
        return keys.filter { $0 != exact && matchesPartialKey($0, target: target) }
    }

    public static func matchesPartialKey(_ key: String, target: RemoteSessionTarget) -> Bool {
        let normalized = target.withoutNotification()
        switch normalized.manager {
        case .tmux, .byobu:
            let legacy = "\(normalized.manager.rawValue):\(normalized.name)"
            if key == legacy { return true }
            let prefix = "tmux:["
            guard normalized.manager == .tmux,
                  let sessionID = normalized.sessionId,
                  let serverPID = normalized.serverPid,
                  key.hasPrefix(prefix),
                  let array = decodeJSONArray(String(key.dropFirst("tmux:".count))),
                  array.count == 3,
                  case let .int(pid) = array[0],
                  case let .string(sid) = array[1],
                  pid == serverPID, sid == sessionID
            else { return false }
            let storedCreated: Int?
            if case let .int(created) = array[2] { storedCreated = created } else { storedCreated = nil }
            if let a = storedCreated, let b = normalized.sessionCreated { return a == b }
            return storedCreated == nil || normalized.sessionCreated == nil
        case .hc:
            if key == "hc:\(normalized.name)" { return true }
            guard key.hasPrefix("hc:["),
                  let array = decodeJSONArray(String(key.dropFirst("hc:".count))),
                  array.count == 5,
                  case let .string(session) = array[0],
                  case let .string(name) = array[3],
                  session == normalized.hcSession,
                  name == normalized.name
            else { return false }
            let storedSocket: String? = { if case let .string(v) = array[1] { return v }; return nil }()
            let storedCore: String? = { if case let .string(v) = array[2] { return v }; return nil }()
            let storedCreated: Int? = { if case let .int(v) = array[4] { return v }; return nil }()
            if let a = storedSocket, let b = normalized.hcSocket, a != b { return false }
            if let a = storedCore, let b = normalized.hcCoreId, a != b { return false }
            if let a = storedCreated, let b = normalized.hcCreatedMs, a != b { return false }
            let storedPartial = storedSocket == nil || storedCore == nil || storedCreated == nil
            let targetPartial = normalized.hcSocket == nil || normalized.hcCoreId == nil || normalized.hcCreatedMs == nil
            return storedPartial || targetPartial
        default:
            return false
        }
    }

    private static func decodeJSONArray(_ json: String) -> [JSONValue]? {
        guard let data = json.data(using: .utf8),
              case let .array(values) = try? JSONDecoder().decode(JSONValue.self, from: data)
        else { return nil }
        return values
    }
}
