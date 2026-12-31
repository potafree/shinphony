import Foundation
import ShinModels

/// The stored Home pin document (Phase 2, #835): one versioned JSON object, an ordered list of records.
///
/// A value whose version is not `currentVersion` is left untouched and reads as unreadable, so a future format is
/// never silently downgraded by an older build. Pins are never inferred from U16 keep-alive, snapshots, open tabs or
/// the recents list; the document is the only source.
public struct HomePinsDocument: Equatable, Sendable, Codable {
    public static let currentVersion = 1

    public var version: Int
    public var records: [HomePinRecord]

    public init(version: Int = HomePinsDocument.currentVersion, records: [HomePinRecord] = []) {
        self.version = version
        self.records = records
    }
}

/// The outcome of reading `DefaultsKeys.homePins`. `unreadable` carries no stored content and never overwrites.
public struct HomePinRead: Equatable, Sendable {
    public var records: [HomePinRecord]
    public var unreadable: Bool

    public init(records: [HomePinRecord] = [], unreadable: Bool = false) {
        self.records = records
        self.unreadable = unreadable
    }

    public var isEmpty: Bool { records.isEmpty }
}

/// Serial read/modify/write of the ordered Home pin list (`DefaultsKeys.homePins`, group U27).
///
/// The actor serialises callers so two writers can never interleave a read/modify/write. A missing key reads as an
/// empty list. A corrupted or unknown-version value is never overwritten: it reads as `unreadable` and every write
/// throws `DefaultsStoreError.unreadableValueIsProtected`. The order is the person's: `set` appends a new pin to the
/// end and removes only the exact target on unpin.
public actor HomePinStore {
    private let store: DefaultsStore
    private var cachedReceipt: MigrationReceipt?

    public init(store: DefaultsStore) {
        self.store = store
    }

    public func read() async -> HomePinRead {
        switch await store.read(DefaultsKeys.homePins) {
        case let .ok(document):
            return HomePinRead(records: document.records, unreadable: false)
        case .unreadable:
            return HomePinRead(records: [], unreadable: true)
        case .absent:
            return HomePinRead(records: [], unreadable: false)
        }
    }

    /// Replaces the whole ordered list. Needs the migration receipt; an unreadable current value is protected.
    public func write(_ records: [HomePinRecord]) async throws {
        let receipt = await receipt()
        try await store.write(HomePinsDocument(records: records), to: DefaultsKeys.homePins, receipt: receipt)
    }

    @discardableResult
    public func set(
        _ key: HomeTargetKey, desired: Bool, source: HomePinSource, shortTitle: String, now: Date? = nil
    ) async throws -> [HomePinRecord] {
        var records = (await read()).records
        if desired {
            if let index = records.firstIndex(where: { $0.key == key }) {
                records[index].source = source
                if !shortTitle.isEmpty { records[index].shortTitle = shortTitle }
                records[index].lastConfirmedAt = now
            } else {
                let rank = (records.map(\.rank).max() ?? -1) + 1
                records.append(HomePinRecord(key: key, source: source, rank: rank, shortTitle: shortTitle, lastConfirmedAt: now))
            }
        } else {
            records.removeAll { $0.key == key }
        }
        try await write(records)
        return records
    }

    /// Removes one computer's pins (an explicit computer delete). A transient offline or partial read never calls this.
    @discardableResult
    public func deleteServer(_ serverID: String) async throws -> [HomePinRecord] {
        let records = (await read()).records.filter { $0.key.serverID != serverID }
        try await write(records)
        return records
    }

    /// Removes the `.hostHC` records of one computer the host reported as no longer pinned. Local tmux / Rex records
    /// are untouched, and an incomplete read is expressed by passing `nil` to the caller (which removes nothing).
    @discardableResult
    public func reconcileHostPins(serverID: String, pinnedIdentities: Set<String>) async throws -> [HomePinRecord] {
        let records = (await read()).records.filter { record in
            guard record.source == .hostHC, record.key.serverID == serverID else { return true }
            return pinnedIdentities.contains(record.key.identity)
        }
        if records.count != (await read()).records.count {
            try await write(records)
        }
        return records
    }

    private func receipt() async -> MigrationReceipt {
        if let cachedReceipt { return cachedReceipt }
        let issued = await store.migrationRead().receipt
        cachedReceipt = issued
        return issued
    }
}
