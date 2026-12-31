import Foundation
import ShinModels

/// The original Swift Shinterm app's un-prefixed `shinterm.*` UserDefaults values (UTF-8 `Data`, or plain values).
/// Each read uses the old key only while the new key is absent, copies the result to the new key, and never deletes
/// the old key, so a rollback to the Flutter build still finds it (data_migration.md §2.4).
public actor ShintermLegacyDefaults {
    public static let serverProfilesKey = "shinterm.serverProfiles.v1"
    public static let sshKeysKey = "shinterm.sshKeys.v1"
    public static let accessoryProfileKey = "shinterm.terminalAccessoryProfile.v1"
    public static let quickKeysKey = "shinterm.quickKeys.v1"
    public static let backgroundStrategyKey = "shinterm.backgroundTerminalStrategy"
    public static let backgroundScopeKey = "shinterm.backgroundKeepAliveScope"
    public static let backgroundNotificationKey = "shinterm.backgroundKeepAliveNotification"

    private let store: DefaultsStore
    private let backend: any DefaultsBackend

    public init(store: DefaultsStore, backend: any DefaultsBackend) {
        self.store = store
        self.backend = backend
    }

    public func serverProfiles(receipt: MigrationReceipt) async throws -> MigrationRead<[ServerProfile]> {
        try await migrateJSON(DefaultsKeys.serverProfiles, legacyKey: Self.serverProfilesKey, receipt: receipt)
    }

    public func sshKeys(receipt: MigrationReceipt) async throws -> MigrationRead<[StoredSshKey]> {
        let current = await store.read(DefaultsKeys.sshKeys)
        guard case .absent = current else { return current }
        guard let text = await legacyText(Self.sshKeysKey), !text.isEmpty else { return .absent }
        // Shinterm wrote `createdAt` as fractional seconds since 2001-01-01, so it must be
        // parsed lexically (FU-391): `86400.0` reaches StoredSshKey as `.double` (reference
        // date), not as an epoch-millis `.int`. `JSONDecoder` containers cannot keep that
        // distinction, which is why this path does not use the generic codec migration.
        guard let parsed = try? JSONValue(parsingJSON: text),
              case let .array(items) = parsed,
              items.allSatisfy({ $0.objectValue != nil })
        else { return .unreadable(.malformed) }
        let keys = items.compactMap { $0.objectValue.map(StoredSshKey.init(object:)) }
        try await store.write(keys, to: DefaultsKeys.sshKeys, receipt: receipt)
        if keys.isEmpty { return .absent }
        return .ok(keys)
    }

    public func backgroundKeepAlive(receipt: MigrationReceipt) async throws -> MigrationRead<BackgroundKeepAliveSettings> {
        let current = await store.read(DefaultsKeys.backgroundKeepAliveSettings)
        guard case .absent = current else { return current }
        let strategy = await legacyText(Self.backgroundStrategyKey)
        let scope = await legacyText(Self.backgroundScopeKey)
        let notification = await legacyBool(Self.backgroundNotificationKey)
        guard strategy != nil || scope != nil || notification != nil else { return .absent }
        let settings = BackgroundKeepAliveSettings(
            strategy: BackgroundTerminalStrategy.byName(strategy),
            scope: BackgroundKeepAliveScope.byName(scope),
            notificationsEnabled: notification ?? false
        )
        try await store.write(settings, to: DefaultsKeys.backgroundKeepAliveSettings, receipt: receipt)
        return .ok(settings)
    }

    /// Accessory bar actions from the legacy profile (copied to the new key) or legacy quick keys (not copied).
    public func accessoryActions(receipt: MigrationReceipt) async throws -> [TerminalAccessoryAction]? {
        if case let .ok(names) = await store.read(DefaultsKeys.terminalAccessoryActions), !names.isEmpty { return nil }
        if let profile = await accessoryProfile(), !profile.systemActions.isEmpty {
            let migrated = TerminalAccessoryAction.normalizeActiveActions(profile.systemActions)
            try await store.write(migrated.map(\.rawValue), to: DefaultsKeys.terminalAccessoryActions, receipt: receipt)
            return migrated
        }
        let quickKeyActions = await quickKeys().compactMap(ShintermQuickKey.systemAction)
        return quickKeyActions.isEmpty ? nil : TerminalAccessoryAction.withRequiredDefaults(quickKeyActions)
    }

    /// Custom actions from the legacy profile (copied to the new key) or legacy quick keys (not copied).
    public func customActions(receipt: MigrationReceipt) async throws -> [TerminalCustomAction]? {
        if case .ok = await store.read(DefaultsKeys.terminalCustomActions) { return nil }
        if case .unreadable = await store.read(DefaultsKeys.terminalCustomActions) { return nil }
        if let profile = await accessoryProfile(), !profile.customActions.isEmpty {
            try await store.write(profile.customActions, to: DefaultsKeys.terminalCustomActions, receipt: receipt)
            return profile.customActions
        }
        let actions = await quickKeys()
            .filter { ShintermQuickKey.systemAction($0) == nil }
            .compactMap(ShintermQuickKey.customAction)
            .filter(\.isRunnable)
            .prefix(TerminalCustomAction.maxCustomActions)
        return actions.isEmpty ? nil : Array(actions)
    }

    private func migrateJSON<Value>(
        _ key: DefaultsKey<Value>,
        legacyKey: String,
        receipt: MigrationReceipt
    ) async throws -> MigrationRead<Value> {
        let current = await store.read(key)
        guard case .absent = current else { return current }
        guard let text = await legacyText(legacyKey), !text.isEmpty else { return .absent }
        let legacy = DefaultsDecoding.decode(.string(text), with: key.codec)
        if case let .ok(value) = legacy {
            try await store.write(value, to: key, receipt: receipt)
        }
        return legacy
    }

    private func legacyValue(_ key: String) async -> DefaultsValue? {
        if let value = await backend.value(forKey: DefaultsKey<String>.storagePrefix + key) { return value }
        return await backend.value(forKey: key)
    }

    private func legacyText(_ key: String) async -> String? {
        switch await legacyValue(key) {
        case let .string(text)?: return text
        case let .data(data)?: return String(data: data, encoding: .utf8)
        default: return nil
        }
    }

    private func legacyBool(_ key: String) async -> Bool? {
        switch await legacyValue(key) {
        case let .bool(value)?: return value
        case let .int(value)?: return value != 0
        default: return nil
        }
    }

    private func accessoryProfile() async -> ShintermAccessoryProfile? {
        guard let text = await legacyText(Self.accessoryProfileKey), !text.isEmpty else { return nil }
        return ShintermAccessoryProfile(json: text)
    }

    private func quickKeys() async -> [[String: JSONValue]] {
        guard let text = await legacyText(Self.quickKeysKey), !text.isEmpty,
              case let .array(items)? = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        else { return [] }
        return items.compactMap(\.objectValue)
    }
}

struct ShintermAccessoryProfile {
    let systemActions: [TerminalAccessoryAction]
    let customActions: [TerminalCustomAction]

    init?(json: String) {
        guard let profile = (try? JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))?.objectValue else { return nil }
        let items: [[String: JSONValue]]
        if case let .array(active)? = profile["activeItems"] { items = active.compactMap(\.objectValue) } else { items = [] }
        systemActions = items.compactMap { Self.associatedValue($0, "system").flatMap(TerminalAccessoryAction.byName) }
        let activeOrder = Dictionary(
            items.compactMap { Self.associatedValue($0, "custom") }.enumerated().map { ($1, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var stored: [[String: JSONValue]] = []
        if case let .array(list)? = profile["customActions"] { stored = list.compactMap(\.objectValue) }
        let kept = stored
            .filter { $0["deletedAt"] == nil || $0["deletedAt"] == .null }
            .filter { activeOrder.isEmpty || activeOrder[Self.string($0["id"]) ?? ""] != nil }
            .sorted { lhs, rhs in
                let left = activeOrder[Self.string(lhs["id"]) ?? ""]
                let right = activeOrder[Self.string(rhs["id"]) ?? ""]
                if left != nil || right != nil {
                    guard let left else { return false }
                    guard let right else { return true }
                    return left < right
                }
                let leftUpdated = Self.updatedAt(lhs["updatedAt"])
                let rightUpdated = Self.updatedAt(rhs["updatedAt"])
                if leftUpdated != rightUpdated { return leftUpdated > rightUpdated }
                return (Self.string(lhs["id"]) ?? "") < (Self.string(rhs["id"]) ?? "")
            }
        customActions = Array(
            kept.compactMap(Self.customAction).filter(\.isRunnable).prefix(TerminalCustomAction.maxCustomActions)
        )
        if systemActions.isEmpty && customActions.isEmpty { return nil }
    }

    static func string(_ value: JSONValue?) -> String? {
        if case let .string(text)? = value { return text }
        return nil
    }

    static func associatedValue(_ json: [String: JSONValue], _ key: String) -> String? {
        switch json[key] {
        case let .string(text)?:
            return text
        case let .object(payload)?:
            return string(payload["_0"]) ?? string(payload[key])
        default:
            return nil
        }
    }

    static func updatedAt(_ value: JSONValue?) -> Double {
        switch value {
        case let .int(number)?: return Double(number)
        case let .double(number)?: return number
        case let .string(text)?:
            if let date = ISO8601DateFormatter().date(from: text) { return date.timeIntervalSince1970 * 1000 }
            return Double(text) ?? 0
        default: return 0
        }
    }

    static func customAction(_ json: [String: JSONValue]) -> TerminalCustomAction? {
        let id = string(json["id"])
        let title = string(json["title"]) ?? "Macro"
        switch string(json["kind"]) {
        case "command":
            return TerminalCustomAction(
                id: id,
                label: title,
                kind: .text,
                text: string(json["commandContent"]) ?? "",
                appendEnter: string(json["commandSendMode"]) == "insertAndEnter"
            ).normalized()
        case "shortcut":
            let keyName = string(json["shortcutKey"]) == "backquote" ? "backtick" : string(json["shortcutKey"])
            return TerminalCustomAction(
                id: id,
                label: title,
                kind: .shortcut,
                shortcutKey: TerminalShortcutKey.byName(keyName) ?? .r,
                shortcutModifiers: modifiers(json["shortcutModifiers"])
            ).normalized()
        default:
            return nil
        }
    }

    static func modifiers(_ value: JSONValue?) -> TerminalShortcutModifiers {
        guard case let .object(flags)? = value else { return TerminalShortcutModifiers() }
        return TerminalShortcutModifiers(
            control: flags["control"] == .bool(true),
            alt: flags["alternate"] == .bool(true) || flags["alt"] == .bool(true),
            shift: flags["shift"] == .bool(true),
            meta: flags["command"] == .bool(true) || flags["meta"] == .bool(true)
        )
    }
}

enum ShintermQuickKey {
    static func action(_ item: [String: JSONValue]) -> (kind: String, value: String) {
        guard case let .object(action)? = item["action"], let kind = action.keys.sorted().first else { return ("", "") }
        switch action[kind] {
        case let .object(payload)?: return (kind, ShintermAccessoryProfile.string(payload["_0"]) ?? "")
        case let .string(text)?: return (kind, text)
        default: return (kind, "")
        }
    }

    static func systemAction(_ item: [String: JSONValue]) -> TerminalAccessoryAction? {
        let (kind, value) = action(item)
        switch kind {
        case "paste": return .paste
        case "control": return controlActions[value.uppercased()]
        case "sequence": return sequenceActions[value]
        default: return nil
        }
    }

    static func customAction(_ item: [String: JSONValue]) -> TerminalCustomAction? {
        let label = ShintermAccessoryProfile.string(item["label"]) ?? "Macro"
        let id = ShintermAccessoryProfile.string(item["id"])
        let (kind, value) = action(item)
        switch kind {
        case "text", "sequence":
            return TerminalCustomAction(id: id, label: label, text: value).normalized()
        case "control":
            guard let key = TerminalShortcutKey.byName(value.lowercased()) else { return nil }
            return TerminalCustomAction(
                id: id,
                label: label,
                kind: .shortcut,
                shortcutKey: key,
                shortcutModifiers: TerminalShortcutModifiers(control: true)
            ).normalized()
        default:
            return nil
        }
    }

    static let controlActions: [String: TerminalAccessoryAction] = [
        "A": .ctrlA, "C": .ctrlC, "D": .ctrlD, "E": .ctrlE, "K": .ctrlK, "L": .ctrlL, "U": .ctrlU, "Z": .ctrlZ,
    ]

    static let sequenceActions: [String: TerminalAccessoryAction] = [
        "\u{02}[": .tmux, "\u{1b}": .escape, "\t": .tab, "\r": .enter,
        "\u{1b}[A": .arrowUp, "\u{1b}[B": .arrowDown, "\u{1b}[C": .arrowRight, "\u{1b}[D": .arrowLeft,
        "\u{1b}[H": .home, "\u{1b}[F": .end, "\u{1b}[5~": .pageUp, "\u{1b}[6~": .pageDown,
    ]
}
