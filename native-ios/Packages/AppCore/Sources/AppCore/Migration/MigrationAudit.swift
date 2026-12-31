import Foundation
import ShinL10n
import ShinModels
import ShinStore
#if canImport(UIKit)
import UIKit
#endif

/// Resolves the user-facing device noun ("iPad", "iPhone", or "device") for migration copy without
/// assuming MainActor isolation when called from background migration tasks.
public enum MigrationDeviceCopy {
    public static var currentDeviceName: String {
        #if canImport(UIKit)
        if Thread.isMainThread {
            let idiom = MainActor.assumeIsolated { UIDevice.current.userInterfaceIdiom }
            switch idiom {
            case .pad: return "iPad"
            case .phone: return "iPhone"
            default: return "device"
            }
        }
        #if targetEnvironment(simulator)
        if let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            if model.hasPrefix("iPad") { return "iPad" }
            if model.hasPrefix("iPhone") { return "iPhone" }
        }
        #endif
        var size = 0
        if sysctlbyname("hw.machine", nil, &size, nil, 0) == 0, size > 0 {
            var machine = [CChar](repeating: 0, count: size)
            if sysctlbyname("hw.machine", &machine, &size, nil, 0) == 0 {
                let bytes = machine.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                let identifier = String(decoding: bytes, as: UTF8.self)
                if identifier.hasPrefix("iPad") { return "iPad" }
                if identifier.hasPrefix("iPhone") { return "iPhone" }
            }
        }
        return "device"
        #else
        return "device"
        #endif
    }
}

/// One critical persisted store checked by the first-launch migration read (data_migration.md §2.1, §3).
public enum MigrationCategory: String, CaseIterable, Codable, Sendable {
    case serverProfiles = "U1"
    case sshKeyMetadata = "U2"
    case knownHosts = "U3"
    case terminalWorkspace = "U4"
    case faceIDPolicy = "U5"
    case deviceKeyFaceID = "U6"
    case hardwareMigrationJournal = "U7"
    case hardwareRouteSecrets = "U8"
    case protectedPasswordJournal = "U9"
    case revocationJournal = "U10"
    case serverPasswords = "K1"
    case privateKeys = "K2"
    case notificationOwnerCredentials = "K4"
    case phoneTagSecret = "K5"
    case protectedPasswords = "K8"
    case notificationE2EKeys = "K11"
    case deviceKeys = "E1"
}

/// The outcome of reading one category. `.unreadable` never changes, deletes or rewrites the stored bytes.
public enum MigrationCategoryStatus: Equatable, Sendable {
    case ok(count: Int)
    case absent
    case unreadable(reason: String)

    public var isUnreadable: Bool {
        if case .unreadable = self { return true }
        return false
    }
}

/// One entry of the U1 server profile array. A single broken entry leaves the rest of the list usable.
public enum MigratedServerProfileEntry: Equatable, Sendable {
    case ok(ServerProfile)
    case unreadable(index: Int, reason: String)

    public var profile: ServerProfile? {
        if case let .ok(profile) = self { return profile }
        return nil
    }
}

/// One migration's diagnostics: category -> status and count only, never stored content (data_migration.md §5.7).
public struct MigrationDiagnosticRecord: Equatable, Sendable, Encodable {
    public struct Entry: Equatable, Sendable, Codable {
        public let category: String
        public let status: String
        public let count: Int

        public init(category: String, status: String, count: Int) {
            self.category = category
            self.status = status
            self.count = count
        }
    }

    public static let schema = "shinphony.migration-audit.v1"
    public let schema: String
    public let entries: [Entry]

    public init(statuses: [MigrationCategory: MigrationCategoryStatus]) {
        schema = Self.schema
        entries = MigrationCategory.allCases.map { category in
            let status = statuses[category] ?? .absent
            switch status {
            case let .ok(count):
                return Entry(category: category.rawValue, status: "ok", count: count)
            case .absent:
                return Entry(category: category.rawValue, status: "absent", count: 0)
            case .unreadable:
                return Entry(category: category.rawValue, status: "unreadable", count: 1)
            }
        }
    }

    public var jsonString: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self), let text = String(data: data, encoding: .utf8) else {
            return "{\"schema\":\"\(Self.schema)\",\"entries\":[]}"
        }
        return text
    }
}

/// The complete first-launch read. `destructiveActionsAllowed` is true only after every category was inspected.
public struct MigrationAudit: Equatable, Sendable {
    public let statuses: [MigrationCategory: MigrationCategoryStatus]
    public let serverProfiles: [MigratedServerProfileEntry]
    public let faceIDPolicy: BiometricPolicySettings
    public let diagnostic: MigrationDiagnosticRecord
    public let destructiveActionsAllowed: Bool

    public init(
        statuses: [MigrationCategory: MigrationCategoryStatus],
        serverProfiles: [MigratedServerProfileEntry],
        faceIDPolicy: BiometricPolicySettings,
        destructiveActionsAllowed: Bool
    ) {
        self.statuses = statuses
        self.serverProfiles = serverProfiles
        self.faceIDPolicy = faceIDPolicy
        self.diagnostic = MigrationDiagnosticRecord(statuses: statuses)
        self.destructiveActionsAllowed = destructiveActionsAllowed
    }

    public func status(for category: MigrationCategory) -> MigrationCategoryStatus {
        statuses[category] ?? .absent
    }

    public var profiles: [ServerProfile] {
        serverProfiles.compactMap(\.profile)
    }

    public var serverProfilesWholeUnreadable: Bool {
        status(for: .serverProfiles).isUnreadable
    }

    public var credentialUseAllowed: Bool {
        let journals: [MigrationCategory] = [
            .hardwareMigrationJournal, .hardwareRouteSecrets, .protectedPasswordJournal, .revocationJournal,
        ]
        return !journals.contains { status(for: $0).isUnreadable }
    }
}

/// A user-visible recovery notice for one unreadable category or broken server entry.
public struct MigrationRecoveryItem: Equatable, Sendable, Identifiable {
    public enum Kind: String, Equatable, Sendable, CaseIterable {
        case serverNeedsRepair
        case passwordNeedsReentry
        case privateKeyNeedsReimport
        case deviceKeyNeedsPairing
        case knownHostsUnreadable
        case notificationsNeedSetup
        case securityReset
        case journalBlocksCredentials

        public var defaultTitle: String {
            switch self {
            case .serverNeedsRepair: return L10n.Migration.itemRepairTitle
            case .passwordNeedsReentry: return L10n.Migration.itemPasswordTitle
            case .privateKeyNeedsReimport: return L10n.Migration.itemKeyTitle
            case .deviceKeyNeedsPairing: return L10n.Migration.itemDeviceKeyTitle
            case .knownHostsUnreadable: return L10n.Migration.itemKnownHostsTitle
            case .notificationsNeedSetup: return L10n.Migration.itemNotificationsTitle
            case .securityReset: return L10n.Migration.itemSecurityTitle
            case .journalBlocksCredentials: return L10n.Migration.itemJournalTitle
            }
        }

        public var defaultMessage: String {
            defaultMessage(deviceName: MigrationDeviceCopy.currentDeviceName)
        }

        public func defaultMessage(deviceName: String) -> String {
            switch self {
            case .serverNeedsRepair:
                return L10n.Migration.itemRepairMessage
            case .passwordNeedsReentry:
                return L10n.Migration.itemPasswordMessage
            case .privateKeyNeedsReimport:
                return L10n.Migration.itemKeyMessage
            case .deviceKeyNeedsPairing:
                return L10n.Migration.itemDeviceKeyMessage(deviceName)
            case .knownHostsUnreadable:
                return L10n.Migration.itemKnownHostsMessage
            case .notificationsNeedSetup:
                return L10n.Migration.itemNotificationsMessage(deviceName)
            case .securityReset:
                return L10n.Migration.itemSecurityMessage
            case .journalBlocksCredentials:
                return L10n.Migration.itemJournalMessage
            }
        }

        public var blocksCredentialUse: Bool {
            self == .journalBlocksCredentials
        }
    }

    public let id: String
    public let kind: Kind
    public let title: String
    public let message: String
    public let blocksCredentialUse: Bool

    public init(
        id: String? = nil,
        kind: Kind,
        title: String? = nil,
        message: String? = nil,
        blocksCredentialUse: Bool? = nil
    ) {
        self.id = id ?? kind.rawValue
        self.kind = kind
        self.title = title ?? kind.defaultTitle
        self.message = message ?? kind.defaultMessage
        self.blocksCredentialUse = blocksCredentialUse ?? kind.blocksCredentialUse
    }

    public static func items(for audit: MigrationAudit) -> [MigrationRecoveryItem] {
        var items: [MigrationRecoveryItem] = []
        for entry in audit.serverProfiles {
            if case let .unreadable(index, _) = entry {
                items.append(MigrationRecoveryItem(id: "serverNeedsRepair-\(index)", kind: .serverNeedsRepair))
            }
        }
        if audit.status(for: .serverPasswords).isUnreadable || audit.status(for: .protectedPasswords).isUnreadable {
            items.append(MigrationRecoveryItem(kind: .passwordNeedsReentry))
        }
        if audit.status(for: .privateKeys).isUnreadable {
            items.append(MigrationRecoveryItem(kind: .privateKeyNeedsReimport))
        }
        if audit.status(for: .deviceKeys).isUnreadable {
            items.append(MigrationRecoveryItem(kind: .deviceKeyNeedsPairing))
        }
        if audit.status(for: .knownHosts).isUnreadable {
            items.append(MigrationRecoveryItem(kind: .knownHostsUnreadable))
        }
        if audit.status(for: .notificationOwnerCredentials).isUnreadable
            || audit.status(for: .phoneTagSecret).isUnreadable
            || audit.status(for: .notificationE2EKeys).isUnreadable {
            items.append(MigrationRecoveryItem(kind: .notificationsNeedSetup))
        }
        if audit.status(for: .faceIDPolicy).isUnreadable
            || audit.status(for: .deviceKeyFaceID).isUnreadable
            || audit.faceIDPolicy.resetToStrictest {
            items.append(MigrationRecoveryItem(kind: .securityReset))
        }
        if !audit.credentialUseAllowed {
            items.append(MigrationRecoveryItem(kind: .journalBlocksCredentials))
        }
        return items
    }
}
