import Foundation
import ShinModels
import ShinStore

/// What this phone remembers about one host's Hook (`notification.daemon.<host>`, U22): opaque ids and a hash only.
public struct HookRegistryRow: Equatable, Sendable {
    public var binary: String
    public var profile: String
    public var platform: String
    public var revoked: Bool

    public init(binary: String, profile: String, platform: String = "posix", revoked: Bool = false) {
        self.binary = binary
        self.profile = profile
        self.platform = platform
        self.revoked = revoked
    }

    public var windows: Bool { platform == "windows" }

    /// A row that can address a helper: a hash and the profile this device's installation uses.
    public var usable: Bool { HookRelease.isHash(binary) && !profile.isEmpty }

    init?(json: JSONValue) {
        guard case let .object(fields) = json else { return nil }
        func text(_ key: String) -> String? {
            if case let .string(value)? = fields[key] { return value }
            return nil
        }
        binary = text("binary") ?? ""
        profile = text("profile") ?? ""
        platform = text("platform") ?? "posix"
        revoked = text("revoked") == "true"
    }

    var json: JSONValue {
        var fields: [String: JSONValue] = ["binary": .string(binary), "profile": .string(profile), "platform": .string(platform)]
        if revoked { fields["revoked"] = .string("true") }
        return .object(fields)
    }
}

/// The Hook registry. Writes come only from a Hook's own `status.executable` or a finished setup (R13).
public protocol HookRegistry: Sendable {
    func read(_ host: String) async -> HookRegistryRow?
    func save(_ host: String, _ row: HookRegistryRow) async throws
}

/// `HookRegistry` on the migrated UserDefaults, in the Flutter app's shape.
public struct DefaultsHookRegistry: HookRegistry {
    private let defaults: DefaultsStore
    private let receipt: MigrationReceipt

    public init(defaults: DefaultsStore, receipt: MigrationReceipt) {
        self.defaults = defaults
        self.receipt = receipt
    }

    public func read(_ host: String) async -> HookRegistryRow? {
        (await defaults.read(DefaultsKeys.notificationDaemon.key(host))).value.flatMap(HookRegistryRow.init(json:))
    }

    public func save(_ host: String, _ row: HookRegistryRow) async throws {
        try await defaults.write(row.json, to: DefaultsKeys.notificationDaemon.key(host), receipt: receipt)
    }
}
