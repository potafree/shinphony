import ShinStore

/// The result of reading the known hosts. `unreadable` is not an empty book: the stored bytes stay untouched and the
/// trust question says that earlier records could not be read (data_migration §5).
public enum KnownHostsRead: Sendable, Equatable {
    case readable(KnownHostBook)
    case unreadable
}

/// The result of writing the known hosts.
public enum KnownHostsWrite: Sendable, Hashable {
    case saved
    /// Nothing was written (unreadable stored value, or the store refused); the decision holds for this app run only.
    case notSaved
}

/// Where trusted host keys live.
public protocol KnownHostRecords: Sendable {
    func load() async -> KnownHostsRead
    func save(_ book: KnownHostBook) async -> KnownHostsWrite
}

/// The known hosts in `ShinStore`'s U3 key, in the Flutter app's shape.
public struct StoredKnownHosts: KnownHostRecords {
    private let store: DefaultsStore
    private let receipt: MigrationReceipt

    public init(store: DefaultsStore, receipt: MigrationReceipt) {
        self.store = store
        self.receipt = receipt
    }

    public func load() async -> KnownHostsRead {
        switch await store.read(DefaultsKeys.knownHosts) {
        case .ok(let entries): .readable(KnownHostBook(entries))
        case .absent: .readable(KnownHostBook())
        case .unreadable: .unreadable
        }
    }

    public func save(_ book: KnownHostBook) async -> KnownHostsWrite {
        do {
            try await store.write(book.entries, to: DefaultsKeys.knownHosts, receipt: receipt)
            return .saved
        } catch {
            return .notSaved
        }
    }
}
