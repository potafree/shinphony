import Foundation
import Sessions
import ShinModels

public struct HcHostScope: Hashable, Sendable {
    public let serverID: String
    public let coreID: String?
    public let session: String
    public let socket: String?

    public init(serverID: String, coreID: String?, session: String, socket: String?) {
        self.serverID = serverID
        self.coreID = coreID
        self.session = session
        self.socket = socket
    }

    public init(serverID: String, target: RemoteSessionTarget) {
        self.init(serverID: serverID, coreID: target.hcCoreId, session: target.hcSession, socket: target.hcSocket)
    }

    fileprivate func sameEndpoint(as other: Self) -> Bool {
        serverID == other.serverID && session == other.session && socket == other.socket
    }
}

public enum HerdrHelperSlot: Equatable, Sendable {
    case none
    case helpers(count: Int, blocked: Int, working: Int)
    case parentBreadcrumb(parentTitle: String, parentAddress: String, blockedSiblings: Int)
}

public struct HerdrTreeSnapshot: Equatable, Sendable {
    public let rows: [HcTerminalRow]
    public let epoch: UInt64
    public let updatedAt: Date
    public let isStale: Bool
    /// Rich list metadata is kept separately because hc ls has only flattened rows.
    public let entries: [String: HcListEntry]
}

/// Synchronous, in-memory write-through of already requested hc lists. Request epochs are reserved
/// before I/O, so the order in which replies finish cannot regress the tree.
public final class HerdrTreeStore: @unchecked Sendable {
    public enum Source: Int, Sendable {
        case pushHint, attachCheck, discoveryRead, helpersViewer
    }

    public static let shared = HerdrTreeStore()
    private struct Record {
        var snapshot: HerdrTreeSnapshot
        var source: Source
        var hintEpochs: [String: UInt64] = [:]
    }
    private let lock = NSLock()
    private var sequence: UInt64 = 0
    private var records: [HcHostScope: Record] = [:]
    private var minimumServerEpoch: [String: UInt64] = [:]
    private var listener: (@Sendable (HcHostScope) -> Void)?

    public init() {}

    public var onChange: (@Sendable (HcHostScope) -> Void)? {
        get { lock.withLock { listener } }
        set { lock.withLock { listener = newValue } }
    }

    public func beginEpoch() -> UInt64 {
        lock.withLock {
            sequence += 1
            return sequence
        }
    }

    private func key(for scope: HcHostScope) -> HcHostScope? {
        if records[scope] != nil { return scope }
        return records.keys.first {
            $0.sameEndpoint(as: scope) && ($0.coreID == nil || scope.coreID == nil)
        }
    }

    public func snapshot(for target: RemoteSessionTarget, serverID: String) -> HerdrTreeSnapshot? {
        guard target.manager == .hc else { return nil }
        return lock.withLock {
            key(for: HcHostScope(serverID: serverID, target: target)).flatMap { records[$0]?.snapshot }
        }
    }

    /// The latest accepted endpoint record, with its actual scope. Unlike hierarchy lookup,
    /// callers can distinguish a replaced core and unknown core from an exact match.
    public func livenessSnapshot(for target: RemoteSessionTarget, serverID: String)
        -> (scope: HcHostScope, snapshot: HerdrTreeSnapshot, source: Source)? {
        guard target.manager == .hc else { return nil }
        let scope = HcHostScope(serverID: serverID, target: target)
        return lock.withLock {
            guard let key = records.keys.first(where: { $0.sameEndpoint(as: scope) }),
                  let record = records[key] else { return nil }
            return (key, record.snapshot, record.source)
        }
    }

    /// Compatibility for callers that only know the core ID. Ambiguous matches never choose a computer.
    public func uniqueScope(for target: RemoteSessionTarget) -> HcHostScope? {
        guard target.manager == .hc, let coreID = target.hcCoreId else { return nil }
        return lock.withLock {
            let matches = records.keys.filter {
                $0.coreID == coreID && $0.session == target.hcSession && $0.socket == target.hcSocket
            }
            return matches.count == 1 ? matches.first : nil
        }
    }

    /// Adopt provisional scopes once wiring learns the saved computer ID.
    public func adoptServerID(_ serverID: String, replacing provisionalID: String) {
        let changed = lock.withLock { () -> [HcHostScope] in
            let provisional = records.keys.filter { $0.serverID == provisionalID }
            var changed: [HcHostScope] = []
            for scope in provisional {
                guard let record = records.removeValue(forKey: scope),
                      record.snapshot.epoch >= (minimumServerEpoch[serverID] ?? 0) else { continue }
                let destination = HcHostScope(serverID: serverID, coreID: scope.coreID,
                                              session: scope.session, socket: scope.socket)
                if let existing = records.keys.first(where: { $0.sameEndpoint(as: destination) }),
                   let current = records[existing] {
                    guard current.snapshot.epoch < record.snapshot.epoch,
                          existing.coreID == nil || existing.coreID == destination.coreID else { continue }
                    records.removeValue(forKey: existing)
                }
                records[destination] = record
                changed.append(destination)
            }
            return changed
        }
        for scope in changed { onChange?(scope) }
    }

    public func record(
        rows: [HcTerminalRow], for target: RemoteSessionTarget, serverID: String,
        source: Source, startedEpoch: UInt64, entries: [HcListEntry] = []
    ) {
        guard target.manager == .hc else { return }
        let scope = HcHostScope(serverID: serverID, target: target)
        let changed = lock.withLock { () -> HcHostScope? in
            sequence = max(sequence, startedEpoch)
            guard startedEpoch >= (minimumServerEpoch[serverID] ?? 0) else { return nil }
            let oldKey = records.keys.first { $0.sameEndpoint(as: scope) }
            let old = oldKey.flatMap { records[$0] }
            let sameCore = oldKey?.coreID == nil || scope.coreID == nil || oldKey?.coreID == scope.coreID
            if source == .pushHint {
                guard sameCore, let oldKey, var old else { return nil }
                let hints = Dictionary(rows.map { ($0.address, $0) }, uniquingKeysWith: { first, _ in first })
                var projected = old.snapshot.rows
                for index in projected.indices {
                    let address = projected[index].address
                    guard let hint = hints[address], projected[index].isLive,
                          hint.activity == "blocked" || hint.activity == "error" || hint.activity == "done",
                          startedEpoch >= old.snapshot.epoch,
                          startedEpoch >= (old.hintEpochs[address] ?? 0),
                          hint.turn == nil || hint.turn == projected[index].turn
                    else { continue }
                    projected[index].activity = hint.activity
                    old.hintEpochs[address] = startedEpoch
                }
                let changed = old.snapshot.rows != projected
                old.snapshot = HerdrTreeSnapshot(rows: projected, epoch: old.snapshot.epoch,
                                                  updatedAt: old.snapshot.updatedAt, isStale: old.snapshot.isStale,
                                                  entries: old.snapshot.entries)
                records[oldKey] = old
                return changed ? oldKey : nil
            }
            // The attach target's core ID is a saved identity, not a negotiated hello.
            if !sameCore && source == .attachCheck { return nil }
            if let old, startedEpoch < old.snapshot.epoch ||
                (startedEpoch == old.snapshot.epoch && source.rawValue < old.source.rawValue) {
                return nil
            }
            let resolved = scope.coreID == nil && sameCore ? (oldKey ?? scope) : scope
            var seen = Set<String>()
            var valid = rows.filter {
                RemoteSessionTarget.isValidHcAddress($0.address) && seen.insert($0.address).inserted
            }
            var metadata = Dictionary(entries.map { ($0.target.name, $0) }, uniquingKeysWith: { first, _ in first })
            // An attach check lists live terminals. Retain recent finished rows from the full list.
            if source == .attachCheck, sameCore, let old {
                let finished = old.snapshot.rows.filter { !$0.isLive && seen.insert($0.address).inserted }
                valid += finished
                for row in finished { metadata[row.address] = old.snapshot.entries[row.address] }
            }
            // Preserve attention hints received after this list was requested, on existing rows only.
            var hintEpochs: [String: UInt64] = [:]
            if sameCore, let old {
                let previous = Dictionary(old.snapshot.rows.map { ($0.address, $0) }, uniquingKeysWith: { first, _ in first })
                for index in valid.indices {
                    let address = valid[index].address
                    if let epoch = old.hintEpochs[address], epoch > startedEpoch, let row = previous[address],
                       row.turn == valid[index].turn, valid[index].isLive {
                        valid[index].activity = row.activity
                        hintEpochs[address] = epoch
                    }
                }
            }
            let snapshot = HerdrTreeSnapshot(rows: valid, epoch: startedEpoch, updatedAt: Date(),
                                             isStale: false, entries: metadata)
            if let oldKey, oldKey != resolved { records.removeValue(forKey: oldKey) }
            records[resolved] = Record(snapshot: snapshot, source: source, hintEpochs: hintEpochs)
            return oldKey != resolved || old?.snapshot.rows != snapshot.rows ||
                old?.snapshot.entries != snapshot.entries || old?.snapshot.isStale != false ? resolved : nil
        }
        if let changed { onChange?(changed) }
    }

    /// A saved profile changed. Keep the cached hierarchy for display, but invalidate
    /// all exact endpoint evidence and any reads that started against the old profile.
    public func markServerStale(_ serverID: String) {
        let changed = lock.withLock { () -> [HcHostScope] in
            sequence += 1
            minimumServerEpoch[serverID] = sequence
            let keys = records.keys.filter { $0.serverID == serverID }
            for key in keys {
                guard var record = records[key] else { continue }
                let old = record.snapshot
                record.snapshot = HerdrTreeSnapshot(rows: old.rows, epoch: sequence, updatedAt: old.updatedAt,
                                                    isStale: true, entries: old.entries)
                records[key] = record
            }
            return keys
        }
        for scope in changed { onChange?(scope) }
    }

    public func markStale(for target: RemoteSessionTarget, serverID: String, startedEpoch: UInt64) {
        let changed = lock.withLock { () -> HcHostScope? in
            let scope = HcHostScope(serverID: serverID, target: target)
            guard let key = key(for: scope) ?? records.keys.first(where: { $0.sameEndpoint(as: scope) }),
                  var record = records[key], startedEpoch >= record.snapshot.epoch else { return nil }
            let old = record.snapshot
            sequence = max(sequence, startedEpoch)
            record.snapshot = HerdrTreeSnapshot(rows: old.rows, epoch: startedEpoch, updatedAt: old.updatedAt,
                                                 isStale: true, entries: old.entries)
            records[key] = record
            return old.isStale ? nil : key
        }
        if let changed { onChange?(changed) }
    }

    public func ancestry(for target: RemoteSessionTarget, serverID: String) -> [HcTerminalRow] {
        snapshot(for: target, serverID: serverID)?.ancestry(for: target) ?? []
    }

    public func siblings(of target: RemoteSessionTarget, serverID: String) -> [HcTerminalRow] {
        guard let snapshot = snapshot(for: target, serverID: serverID),
              snapshot.matchesIncarnation(of: target),
              let parent = snapshot.parent(of: target), parent != target.name else { return [] }
        return snapshot.rows.filter { $0.parent == parent && $0.address != target.name }
    }

    public func descendantSummary(for target: RemoteSessionTarget, serverID: String) -> HelperSubtreeSummary {
        snapshot(for: target, serverID: serverID)?.descendantSummary(for: target) ?? HelperSubtreeSummary()
    }

    public func slot(for target: RemoteSessionTarget, serverID: String, parentTitle: String? = nil) -> HerdrHelperSlot? {
        guard let snapshot = snapshot(for: target, serverID: serverID),
              snapshot.matchesIncarnation(of: target) else { return nil }
        return snapshot.slot(for: target, parentTitle: parentTitle)
    }

    public func currentActivityBrief(for target: RemoteSessionTarget, serverID: String) -> String? {
        let snapshot = snapshot(for: target, serverID: serverID)
        guard snapshot?.matchesIncarnation(of: target) != false else { return nil }
        let entry = snapshot?.entry(for: target)
        let metadata = entry?.target ?? target
        let folder = metadata.directory.map { ($0 as NSString).lastPathComponent }
        let templateFolder = [entry?.template, folder].compactMap { $0 }.joined(separator: " · ")
        let candidates = [entry?.status?.title, metadata.hcTitle, metadata.hcMessage,
                          snapshot?.rows.first { $0.address == target.name }?.name, templateFolder]
        return candidates.lazy.compactMap { text -> String? in
            guard let text else { return nil }
            let clean = String(text.unicodeScalars.filter {
                !CharacterSet.controlCharacters.contains($0) && !CharacterSet.illegalCharacters.contains($0)
                    && !(0x202a...0x202e).contains($0.value) && !(0x2066...0x2069).contains($0.value)
            }).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, clean.lowercased() != "terminal", clean != target.name else { return nil }
            return String(clean.prefix(256))
        }.first
    }
}

extension HerdrTreeSnapshot {
    func matchesIncarnation(of target: RemoteSessionTarget) -> Bool {
        guard let created = target.hcCreatedMs, let current = entries[target.name]?.target.hcCreatedMs else { return true }
        return created == current
    }

    func entry(for target: RemoteSessionTarget) -> HcListEntry? {
        guard let entry = entries[target.name],
              target.hcCreatedMs == nil || target.hcCreatedMs == entry.target.hcCreatedMs else { return nil }
        return entry
    }

    func parent(of target: RemoteSessionTarget) -> String? {
        if let row = rows.first(where: { $0.address == target.name }) { return row.parent }
        return target.hcParent
    }

    func ancestry(for target: RemoteSessionTarget) -> [HcTerminalRow] {
        guard matchesIncarnation(of: target) else { return [] }
        let byAddress = Dictionary(rows.map { ($0.address, $0) }, uniquingKeysWith: { first, _ in first })
        var visited: Set<String> = [target.name]
        var result: [HcTerminalRow] = []
        var next = parent(of: target)
        for _ in 0..<3 {
            guard let address = next, visited.insert(address).inserted, let row = byAddress[address], row.isLive
            else { break }
            result.append(row)
            next = row.parent
        }
        return result
    }

    func descendantSummary(for target: RemoteSessionTarget) -> HelperSubtreeSummary {
        guard matchesIncarnation(of: target) else { return HelperSubtreeSummary() }
        var children: [String: [HcTerminalRow]] = [:]
        for row in rows {
            if let parent = row.parent, parent != row.address { children[parent, default: []].append(row) }
        }
        var visited: Set<String> = [target.name]
        var frontier = [target.name]
        var summary = HelperSubtreeSummary()
        for _ in 0..<3 {
            var next: [String] = []
            for address in frontier {
                for child in children[address] ?? [] where visited.insert(child.address).inserted {
                    let target = entries[child.address]?.target
                    if child.activity == "blocked" || child.activity == "error" || target?.isHcUnread == true {
                        summary.attention += 1
                    }
                    if child.isLive {
                        summary.count += 1
                        if child.activity == "blocked" { summary.blocked += 1 }
                        if child.activity == "working" { summary.working += 1 }
                        next.append(child.address)
                    }
                }
            }
            frontier = next
        }
        return summary
    }

    public func slot(for target: RemoteSessionTarget, parentTitle: String? = nil) -> HerdrHelperSlot {
        if let parent = parent(of: target), parent != target.name,
           rows.contains(where: { $0.address == parent }) || parentTitle != nil {
            let blocked = rows.filter { $0.parent == parent && $0.address != target.name && $0.isLive && $0.activity == "blocked" }.count
            return .parentBreadcrumb(parentTitle: parentTitle ?? rows.first { $0.address == parent }?.name ?? parent,
                                     parentAddress: parent, blockedSiblings: blocked)
        }
        let summary = descendantSummary(for: target)
        return summary.count == 0 ? .none : .helpers(count: summary.count, blocked: summary.blocked, working: summary.working)
    }
}
