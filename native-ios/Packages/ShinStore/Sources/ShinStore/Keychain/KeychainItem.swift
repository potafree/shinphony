import Foundation
import Security

/// `kSecAttrAccessible` values the Flutter build and its Swift code use. Only applied when an item is created.
public enum KeychainAccessibility: String, Equatable, Sendable, CaseIterable {
    case whenUnlocked
    case whenUnlockedThisDeviceOnly
    case afterFirstUnlock
    case afterFirstUnlockThisDeviceOnly
    case whenPasscodeSetThisDeviceOnly

    var secValue: CFString {
        switch self {
        case .whenUnlocked: return kSecAttrAccessibleWhenUnlocked
        case .whenUnlockedThisDeviceOnly: return kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        case .afterFirstUnlock: return kSecAttrAccessibleAfterFirstUnlock
        case .afterFirstUnlockThisDeviceOnly: return kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        case .whenPasscodeSetThisDeviceOnly: return kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        }
    }
}

/// Which access group an item lives in. `appDefault` items are written without `kSecAttrAccessGroup`, so they land
/// in the first entitlement group, as `flutter_secure_storage` and the Flutter build's Swift code do.
public enum KeychainAccessGroup: Equatable, Sendable {
    case appDefault
    case shared
}

/// The two keychain access groups of the app entitlement, in entitlement order (data_migration.md §1).
public struct KeychainAccessGroups: Equatable, Sendable {
    public static let defaultSuffix = "net.potafree.shinphony"
    public static let sharedSuffix = "net.potafree.shinphony.shared"
    public static let sharedComponent = ".shared"

    public let groups: [String]

    public init(teamPrefix: String, bundleIdentifier: String = KeychainAccessGroups.defaultSuffix) {
        groups = ["\(teamPrefix).\(bundleIdentifier)", "\(teamPrefix).\(bundleIdentifier)\(Self.sharedComponent)"]
    }

    private static func isASCIIAlnum(_ scalar: UnicodeScalar) -> Bool {
        (scalar.value >= 0x30 && scalar.value <= 0x39)
            || (scalar.value >= 0x41 && scalar.value <= 0x5A)
            || (scalar.value >= 0x61 && scalar.value <= 0x7A)
    }

    /// Validates an Apple 10-character alphanumeric Team ID prefix (e.g. `DKSW9646HG` or `TEAM123456`).
    public static func isValidTeamID(_ value: String) -> Bool {
        value.count == 10 && value.unicodeScalars.allSatisfy(isASCIIAlnum)
    }

    /// Validates a reverse-DNS bundle identifier with at least two dot-separated labels (e.g. `com.example.shinphony`).
    public static func isValidReverseDNS(_ value: String) -> Bool {
        let labels = value.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        return labels.allSatisfy { label in
            guard !label.isEmpty,
                  let first = label.unicodeScalars.first,
                  let last = label.unicodeScalars.last,
                  isASCIIAlnum(first), isASCIIAlnum(last) else { return false }
            return label.unicodeScalars.allSatisfy { isASCIIAlnum($0) || $0 == "-" }
        }
    }

    /// The groups of the app entitlement, from the shared group `ShinphonyKeychainAccessGroup` names in Info.plist.
    /// Accepts any valid `<10-char-alnum-TeamID>.<reverse-DNS-bundle-id>.shared` (including official
    /// `net.potafree.shinphony`, spike builds, and custom fork bundle IDs configured via `Local.xcconfig`).
    /// Rejects unstamped `$(…)` values, invalid Team IDs, or malformed identifiers.
    public init?(sharedGroup: String) {
        guard !sharedGroup.contains("$("),
              sharedGroup.hasSuffix(Self.sharedComponent) else { return nil }
        let defaultCandidate = String(sharedGroup.dropLast(Self.sharedComponent.count))
        guard let firstDot = defaultCandidate.firstIndex(of: ".") else { return nil }
        let teamID = String(defaultCandidate[..<firstDot])
        let bundleID = String(defaultCandidate[defaultCandidate.index(after: firstDot)...])
        guard Self.isValidTeamID(teamID), Self.isValidReverseDNS(bundleID) else { return nil }
        self.init(teamPrefix: teamID, bundleIdentifier: bundleID)
    }

    /// `ShinphonyKeychainAccessGroup` as Info.plist states it (e.g. `DKSW9646HG.net.potafree.shinphony.shared`
    /// or `TEAM123456.com.example.shinphony.shared`).
    public static func sharedGroup(fromInfo info: [String: Any]) -> String? {
        guard let value = info["ShinphonyKeychainAccessGroup"] as? String,
              KeychainAccessGroups(sharedGroup: value) != nil else { return nil }
        return value
    }

    /// Validates an entitlement list: the app's default group first, the matching `.shared` group second, nothing else.
    public init(entitlementOrder: [String]) throws {
        guard entitlementOrder.count == 2,
              entitlementOrder[1] == "\(entitlementOrder[0])\(Self.sharedComponent)",
              KeychainAccessGroups(sharedGroup: entitlementOrder[1]) != nil
        else { throw KeychainError.accessGroupOrder }
        groups = entitlementOrder
    }

    public var defaultGroup: String { groups[0] }
    public var sharedGroup: String { groups[1] }

    func attribute(for group: KeychainAccessGroup) -> String? {
        switch group {
        case .appDefault: return nil
        case .shared: return sharedGroup
        }
    }
}

/// One generic-password item: service + account in an access group.
public struct KeychainItemID: Hashable, Sendable {
    public let service: String
    public let account: String
    public let group: KeychainAccessGroup

    public init(service: String, account: String, group: KeychainAccessGroup = .appDefault) {
        self.service = service
        self.account = account
        self.group = group
    }
}

public enum KeychainError: Error, Equatable, Sendable {
    case status(Int32)
    case accessGroupOrder
}

/// Why an item is deleted. Only the explicit user-action APIs of `KeychainStore` can create one, so migration
/// and read paths cannot delete anything (data_migration.md §5.5).
public struct KeychainDeletion: Equatable, Sendable {
    public enum Reason: String, Equatable, Sendable {
        case userDeletedServerPassword
        case userDeletedPrivateKey
        case userRemovedItem
    }

    public let reason: Reason

    init(_ reason: Reason) {
        self.reason = reason
    }
}
