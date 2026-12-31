#if DEBUG
import Foundation
import Security

/// One Keychain presence row of data_migration.md §3: identifiers and whether an item exists, never its value.
public struct DebugKeychainInventoryEntry: Equatable, Codable, Sendable {
    public let service: String
    public let account: String
    public let present: Bool

    public init(service: String, account: String, present: Bool) {
        self.service = service
        self.account = account
        self.present = present
    }

    private enum CodingKeys: String, CodingKey {
        case service
        case account
        case present
    }
}

/// Deterministic JSON summary written by the Debug-only `--dump-keychain-inventory <path>` runner.
public struct DebugKeychainInventory: Equatable, Encodable, Sendable {
    public static let schema = "shinphony.debug-keychain-inventory.v1"
    public let schema: String
    public let entries: [DebugKeychainInventoryEntry]

    public init(entries: [DebugKeychainInventoryEntry]) {
        schema = Self.schema
        self.entries = entries
    }

    public var jsonString: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self), let text = String(data: data, encoding: .utf8) else {
            return "{\"entries\":[],\"schema\":\"\(Self.schema)\"}\n"
        }
        return text + "\n"
    }
}

/// Attribute-only Keychain reader: it asks for service/account attributes and never for item data.
public protocol DebugKeychainInventoryReading: Sendable {
    func accounts(service: String) -> [String]
}

public struct SystemDebugKeychainInventoryReader: DebugKeychainInventoryReading {
    public init() {}

    public func accounts(service: String) -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return [] }
        let items: [[String: Any]]
        if let one = result as? [String: Any] {
            items = [one]
        } else if let many = result as? [[String: Any]] {
            items = many
        } else {
            return []
        }
        return items
            .compactMap { $0[kSecAttrAccount as String] as? String }
            .sorted()
    }
}

public enum DebugKeychainInventoryCatalog {
    public static let flutterSecureStorageService = "flutter_secure_storage_service"
    public static let protectedPasswordService = "net.potafree.shinphony.ssh-password.biometry.v1"
    public static let hardwareOpenService = "net.potafree.shinphony.hardware-ssh-open"
    public static let hardwarePublicService = "net.potafree.shinphony.hardware-ssh-public"
    public static let notifyE2EService = "shinphony.notify.e2e"
    public static let notifyMetaService = "shinphony.notify.meta"
    public static let activityService = "net.potafree.shinphony.activity"

    public static let services: [String] = [
        flutterSecureStorageService,
        protectedPasswordService,
        hardwareOpenService,
        hardwarePublicService,
        notifyE2EService,
        notifyMetaService,
        activityService,
    ]

    public static func expectedAccounts(
        serverIds: [String] = [],
        keyIds: [String] = [],
        hardwareKeyIds: [String] = [],
        routeSlots: [String] = [],
        hostIds: [String] = [],
        protectedSlots: [(id: String, binding: String)] = []
    ) -> [(service: String, account: String)] {
        var pairs: [(String, String)] = []
        for lane in ["sandbox", "testflight", "production"] {
            pairs.append((flutterSecureStorageService, "shinphony.taskNotifications.\(lane).owner.v1"))
        }
        pairs.append((flutterSecureStorageService, "shinphony.phoneTag.secret.v1"))
        pairs.append((flutterSecureStorageService, "ssh.pairing.pending.v1"))
        pairs.append((notifyMetaService, "preview"))
        for id in serverIds where !id.isEmpty {
            pairs.append((flutterSecureStorageService, "server.password.\(id)"))
        }
        for id in keyIds where !id.isEmpty {
            pairs.append((flutterSecureStorageService, "ssh.key.private.\(id)"))
        }
        for id in hardwareKeyIds where !id.isEmpty {
            pairs.append((hardwareOpenService, id))
            pairs.append((hardwarePublicService, id))
        }
        for slot in routeSlots where !slot.isEmpty {
            pairs.append((flutterSecureStorageService, "server.password.\(slot)"))
        }
        for hostId in hostIds where !hostId.isEmpty {
            pairs.append((notifyE2EService, hostId))
        }
        for slot in protectedSlots where !slot.id.isEmpty {
            pairs.append((protectedPasswordService, slot.id + "." + slot.binding))
        }
        return pairs.map { (service: $0.0, account: $0.1) }
    }
}

public enum DebugKeychainInventoryBuilder {
    private struct Target: Hashable, Sendable {
        let service: String
        let account: String
    }

    public static func build(
        reader: any DebugKeychainInventoryReading,
        expected: [(service: String, account: String)]
    ) -> DebugKeychainInventory {
        var present = Set<Target>()
        for service in DebugKeychainInventoryCatalog.services {
            for account in reader.accounts(service: service) {
                present.insert(Target(service: service, account: account))
            }
        }
        var targets = Set(expected.map { Target(service: $0.service, account: $0.account) })
        targets.formUnion(present)
        let entries = targets.sorted {
            $0.service == $1.service ? $0.account < $1.account : $0.service < $1.service
        }.map {
            DebugKeychainInventoryEntry(service: $0.service, account: $0.account, present: present.contains($0))
        }
        return DebugKeychainInventory(entries: entries)
    }
}

public enum DebugKeychainInventoryRunner {
    public static let argument = "--dump-keychain-inventory"

    public static func outputPath(arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: argument), index + 1 < arguments.count else { return nil }
        let path = arguments[index + 1]
        return path.isEmpty || path.hasPrefix("-") ? nil : path
    }

    public static func expectedAccounts(from defaults: UserDefaults = .standard) -> [(service: String, account: String)] {
        var serverIds: [String] = []
        var keyIds: [String] = []
        var hardwareKeyIds: [String] = []
        var routeSlots: [String] = []
        var protectedSlots: [(id: String, binding: String)] = []

        if let text = defaults.string(forKey: "flutter.shinphony.serverProfiles.v1"),
           let data = text.data(using: .utf8),
           let profiles = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for profile in profiles {
                if let id = profile["id"] as? String, !id.isEmpty {
                    serverIds.append(id)
                }
                if let ref = profile["protectedPasswordRef"] as? String, !ref.isEmpty {
                    protectedSlots.append((ref, profile["protectedPasswordBinding"] as? String ?? ""))
                }
                if let jumps = profile["jumpChain"] as? [[String: Any]] {
                    for jump in jumps {
                        if let ref = jump["protectedPasswordRef"] as? String, !ref.isEmpty {
                            protectedSlots.append((ref, jump["protectedPasswordBinding"] as? String ?? ""))
                        }
                    }
                }
            }
        }
        if let text = defaults.string(forKey: "flutter.shinphony.sshKeys.v1"),
           let data = text.data(using: .utf8),
           let keys = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for key in keys {
                guard let id = key["id"] as? String, !id.isEmpty else { continue }
                keyIds.append(id)
                if id.hasPrefix("se-p256:") { hardwareKeyIds.append(id) }
            }
        }
        for name in defaults.dictionaryRepresentation().keys.sorted()
        where name.hasPrefix("flutter.ssh.hardwareRouteSecrets.v1.") {
            if let list = defaults.stringArray(forKey: name) {
                routeSlots.append(contentsOf: list)
            }
        }
        return DebugKeychainInventoryCatalog.expectedAccounts(
            serverIds: serverIds,
            keyIds: keyIds,
            hardwareKeyIds: hardwareKeyIds,
            routeSlots: routeSlots,
            hostIds: serverIds,
            protectedSlots: protectedSlots)
    }

    @discardableResult
    public static func dump(
        path: String,
        reader: any DebugKeychainInventoryReading = SystemDebugKeychainInventoryReader(),
        expected: [(service: String, account: String)]
    ) -> Bool {
        let inventory = DebugKeychainInventoryBuilder.build(reader: reader, expected: expected)
        guard let data = inventory.jsonString.data(using: .utf8) else { return false }
        do {
            let url = URL(fileURLWithPath: path)
            let directory = url.deletingLastPathComponent()
            if !directory.path.isEmpty {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    public static func dumpIfRequested(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        reader: any DebugKeychainInventoryReading = SystemDebugKeychainInventoryReader(),
        expected: [(service: String, account: String)]? = nil
    ) -> Bool {
        guard let path = outputPath(arguments: arguments) else { return false }
        return dump(path: path, reader: reader, expected: expected ?? expectedAccounts())
    }
}
#endif
