import Foundation
import HomeUI
import ShinStore

/// #748 (TF 228): where Home's collapsed computers are kept. The Dart phone Home stores a collapsed computer in
/// `conversationTree.collapsedGroups` (u27, string list) as `machine:<serverId>` beside its collapsed group ids
/// (`lib/src/home_sections.dart`; absent = expanded). Only the `machine:` entries are ours to change.
public protocol HomeCollapsedMachinesPersisting: Sendable {
    /// The stored `machine:<id>` ids; `nil` when the key was never written (a fresh install: all expanded).
    func loadCollapsedMachines() async -> Set<String>?
    /// Replaces only the `machine:` entries, leaving every other entry byte-for-byte and in order.
    func saveCollapsedMachines(_ ids: Set<String>) async
}

/// `conversationTree.collapsedGroups` through `ShinStore`. `expandedMachines` is not touched: it belongs to the
/// conversation switcher (`machinesStartCollapsed: true`), not the phone Home.
public actor DefaultsCollapsedGroupsStore: HomeCollapsedMachinesPersisting {
    private let store: DefaultsStore

    public init(store: DefaultsStore) {
        self.store = store
    }

    public func loadCollapsedMachines() async -> Set<String>? {
        guard case let .ok(value) = await store.read(DefaultsKeys.collapsedGroups) else { return nil }
        return Set(value.compactMap(Self.machineID))
    }

    public func saveCollapsedMachines(_ ids: Set<String>) async {
        let receipt = await store.migrationRead().receipt
        let stored = (await store.read(DefaultsKeys.collapsedGroups)).value ?? []
        var remaining = ids
        var out: [String] = []
        for entry in stored {
            guard let id = Self.machineID(entry) else {
                out.append(entry)   // a group entry: untouchable, byte-for-byte and in order
                continue
            }
            if remaining.contains(id) { out.append(entry); remaining.remove(id) }   // still collapsed: in place
            // no longer collapsed: the entry is dropped
        }
        out.append(contentsOf: remaining.sorted().map { "machine:\($0)" })
        try? await store.write(out, to: DefaultsKeys.collapsedGroups, receipt: receipt)
    }

    /// `machine:<id>` (a collapsed computer), or `nil` for a group entry.
    static func machineID(_ entry: String) -> String? {
        guard entry.hasPrefix("machine:") else { return nil }
        let id = String(entry.dropFirst("machine:".count))
        return id.isEmpty ? nil : id
    }
}

/// Holds the person's collapsed computers and persists every change. The app hands the list every saved computer
/// except these on its first apply.
@MainActor
public final class HomeExpansionModel {
    public private(set) var collapsedMachines: Set<String> = []
    private let store: any HomeCollapsedMachinesPersisting
    private var persistTask: Task<Void, Never>?

    public init(store: any HomeCollapsedMachinesPersisting) {
        self.store = store
    }

    public func load() async {
        guard let stored = await store.loadCollapsedMachines() else { return }
        collapsedMachines = stored
    }

    /// The expansion to hand the list on its first apply: every saved computer except the stored collapsed ones.
    public func seed(serverIds: Set<String>) -> Set<String> {
        serverIds.subtracting(collapsedMachines)
    }

    /// The list reports the collapsed computers after a toggle; store them. Writes are chained so two quick
    /// toggles cannot land out of order (the last one wins).
    public func update(_ collapsed: Set<String>) {
        guard collapsed != collapsedMachines else { return }
        collapsedMachines = collapsed
        let store = self.store
        let previous = persistTask
        persistTask = Task {
            await previous?.value
            await store.saveCollapsedMachines(collapsed)
        }
    }

    public func flush() async {
        await persistTask?.value
    }
}
