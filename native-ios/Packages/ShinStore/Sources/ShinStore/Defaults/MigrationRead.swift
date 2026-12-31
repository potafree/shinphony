import Foundation

/// The outcome of a migration read. `unreadable` never rewrites or removes the stored value.
public enum MigrationRead<Value: Sendable>: Sendable {
    case ok(Value)
    case unreadable(MigrationProblem)
    case absent

    public var value: Value? {
        if case let .ok(value) = self { return value }
        return nil
    }

    public var status: MigrationStatus {
        switch self {
        case .ok: return .ok
        case .unreadable: return .unreadable
        case .absent: return .absent
        }
    }
}

extension MigrationRead: Equatable where Value: Equatable {}

public enum MigrationStatus: String, Equatable, Sendable, CaseIterable {
    case ok
    case unreadable
    case absent
}

/// Why a stored value could not be read. Carries no stored content.
public enum MigrationProblem: Equatable, Sendable {
    case wrongType(expected: DefaultsKind)
    case empty
    case malformed
}

/// Proof that `DefaultsStore.migrationRead()` has completed on one store. Only that call can create it,
/// so a write or delete cannot be written before the migration read (M91, M93).
public struct MigrationReceipt: Sendable, Equatable {
    let storeID: UUID
    let unreadableKeys: Set<String>

    fileprivate init(storeID: UUID, unreadableKeys: Set<String>) {
        self.storeID = storeID
        self.unreadableKeys = unreadableKeys
    }

    static func issue(storeID: UUID, unreadableKeys: Set<String>) -> MigrationReceipt {
        MigrationReceipt(storeID: storeID, unreadableKeys: unreadableKeys)
    }

    public func isUnreadable(_ storedName: String) -> Bool {
        unreadableKeys.contains(storedName)
    }
}

/// Per-group outcome of a migration read: status and counts only, no content (data_migration.md §5.7).
public struct MigrationGroupResult: Equatable, Sendable {
    public let group: DefaultsGroup
    public let readable: Int
    public let unreadable: Int

    public var status: MigrationStatus {
        if unreadable > 0 { return .unreadable }
        return readable > 0 ? .ok : .absent
    }
}

public struct MigrationReport: Sendable {
    public let receipt: MigrationReceipt
    public let groups: [MigrationGroupResult]

    public func result(for group: DefaultsGroup) -> MigrationGroupResult {
        groups.first { $0.group == group } ?? MigrationGroupResult(group: group, readable: 0, unreadable: 0)
    }
}

public enum DefaultsStoreError: Error, Equatable, Sendable {
    case foreignReceipt
    case unreadableValueIsProtected(String)
    case encodingFailed(String)
}
