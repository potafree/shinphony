import Foundation
import ShinL10n
import ShinModels
import ShinStore

public extension Notification.Name {
    static let keyBarSettingsChanged = Notification.Name("shinphony.keyBarSettingsChanged")
}

/// The persisted key bar layout (U14 `shinphony.terminalAccessoryActions.v1` + `shinphony.terminalPinnedActions.v1`
/// raw names plus U15 custom actions). Raw names keep unknown actions from a newer build alive across a write-back
/// (STATE-NR-09: raw strings).
public struct KeyBarSettingsSnapshot: Equatable, Sendable {
    public var activeRawNames: [String]
    public var customActions: [TerminalCustomAction]
    public var pinnedRawNames: [String]

    public init(
        activeRawNames: [String],
        customActions: [TerminalCustomAction],
        pinnedRawNames: [String] = TerminalAccessoryAction.defaultPinnedActions.map(\.rawValue)
    ) {
        self.activeRawNames = activeRawNames
        self.customActions = customActions
        self.pinnedRawNames = pinnedRawNames
    }

    public static var defaults: KeyBarSettingsSnapshot {
        KeyBarSettingsSnapshot(
            activeRawNames: TerminalAccessoryAction.defaultActions.map(\.rawValue),
            customActions: [],
            pinnedRawNames: TerminalAccessoryAction.defaultPinnedActions.map(\.rawValue))
    }

    /// The layout for names read from storage. A list whose *arrangeable* actions are exactly the old default
    /// order was not arranged by the person (the older app wrote it on reset), so it follows the current default
    /// (F1 #751; #776 P2). Any other order is kept.
    ///
    /// "Arrangeable" excludes `commandModifier`: the bar synthesises Ctrl/Alt and the editor does not let a person
    /// place Cmd, so a migrated bar that still carries `commandModifier` is an untouched legacy default. The
    /// promotion swaps the arrangeable names position-for-position (inserting `.attach` right after `.paste`), so
    /// `commandModifier` and unknown names from a newer build (NR-09) keep their slots, and the custom actions are
    /// untouched. A person who moved Paste keeps their order (the arrangeable sequence no longer matches).
    public static func stored(
        rawNames: [String],
        customActions: [TerminalCustomAction],
        pinnedRawNames: [String] = TerminalAccessoryAction.defaultPinnedActions.map(\.rawValue)
    ) -> KeyBarSettingsSnapshot {
        var names = rawNames
        if isUntouchedLegacyOrder(rawNames) {
            let defaults = TerminalAccessoryAction.defaultActions.map(\.rawValue)
            var next = 0
            var promoted: [String] = []
            promoted.reserveCapacity(rawNames.count + 1)
            for name in rawNames {
                guard let action = TerminalAccessoryAction.byName(name), action != .commandModifier else {
                    promoted.append(name)
                    continue
                }
                if next == 3, defaults.count > 4 {
                    promoted.append(defaults[3])
                    promoted.append(defaults[4])
                    next = 5
                } else if next < defaults.count {
                    promoted.append(defaults[next])
                    next += 1
                } else {
                    promoted.append(name)
                }
            }
            while next < defaults.count {
                promoted.append(defaults[next])
                next += 1
            }
            names = promoted
        }
        return KeyBarSettingsSnapshot(
            activeRawNames: names,
            customActions: customActions,
            pinnedRawNames: pinnedRawNames
        ).normalized()
    }

    /// True when the arrangeable actions (everything but `commandModifier`) are exactly the old default order.
    /// A name this build does not know stays out of the comparison but, like F1, leaves the whole bar alone (a
    /// newer build's key means the list is not a stock legacy default).
    private static func isUntouchedLegacyOrder(_ rawNames: [String]) -> Bool {
        var arrangeable: [String] = []
        for name in rawNames {
            if TerminalAccessoryAction.byName(name) == nil { return false }
            if name == TerminalAccessoryAction.commandModifier.rawValue { continue }
            arrangeable.append(name)
        }
        return arrangeable == TerminalAccessoryAction.legacyDefaultActions.map(\.rawValue)
    }

    public var pinnedActions: [TerminalAccessoryAction] {
        TerminalAccessoryAction.normalizePinnedActions(pinnedRawNames.compactMap(TerminalAccessoryAction.byName))
    }

    public var activeActions: [TerminalAccessoryAction] {
        let pinnedSet = Set(pinnedActions)
        return TerminalAccessoryAction.withRequiredDefaults(
            activeRawNames.compactMap(TerminalAccessoryAction.byName),
            excluding: pinnedSet)
    }

    func normalized() -> KeyBarSettingsSnapshot {
        // 1. Deduplicate known pinned actions (no commandModifier), cap at maxPinnedItems, spill overflow to active front.
        var seenPinned = Set<TerminalAccessoryAction>()
        var keptPinned: [TerminalAccessoryAction] = []
        var spilled: [TerminalAccessoryAction] = []
        for name in pinnedRawNames {
            guard let action = TerminalAccessoryAction.byName(name),
                  action != .commandModifier,
                  !seenPinned.contains(action) else { continue }
            seenPinned.insert(action)
            if keptPinned.count < TerminalAccessoryAction.maxPinnedItems {
                keptPinned.append(action)
            } else {
                spilled.append(action)
            }
        }
        var normalizedPinnedRaw = keptPinned.map(\.rawValue)
        var seenPinnedUnknown = Set<String>()
        for (index, name) in pinnedRawNames.enumerated()
        where TerminalAccessoryAction.byName(name) == nil && !seenPinnedUnknown.contains(name) {
            seenPinnedUnknown.insert(name)
            normalizedPinnedRaw.insert(name, at: min(index, normalizedPinnedRaw.count))
        }

        // 2. Keep active strictly disjoint from pinned; spilled pinned items go to front of active.
        let pinnedSet = Set(keptPinned)
        let activeKnownCandidates = spilled + activeRawNames.compactMap(TerminalAccessoryAction.byName)
        let knownActive = TerminalAccessoryAction.withRequiredDefaults(activeKnownCandidates, excluding: pinnedSet)
        var normalizedActiveRaw = knownActive.map(\.rawValue)
        var seenActiveUnknown = Set<String>()
        for (index, name) in activeRawNames.enumerated()
        where TerminalAccessoryAction.byName(name) == nil && !seenActiveUnknown.contains(name) && !seenPinnedUnknown.contains(name) {
            seenActiveUnknown.insert(name)
            normalizedActiveRaw.insert(name, at: min(index + spilled.count, normalizedActiveRaw.count))
        }

        return KeyBarSettingsSnapshot(
            activeRawNames: normalizedActiveRaw,
            customActions: Array(customActions.map { $0.normalized() }.filter(\.isRunnable)
                .prefix(TerminalCustomAction.maxCustomActions)),
            pinnedRawNames: normalizedPinnedRaw)
    }
}

public protocol KeyBarPersisting: Sendable {
    func loadKeyBarSettings() async -> KeyBarSettingsSnapshot
    func saveKeyBarSettings(_ snapshot: KeyBarSettingsSnapshot) async
    func trySaveKeyBarSettings(_ snapshot: KeyBarSettingsSnapshot) async throws
}

public extension KeyBarPersisting {
    func trySaveKeyBarSettings(_ snapshot: KeyBarSettingsSnapshot) async throws {
        await saveKeyBarSettings(snapshot)
    }
}

public actor DefaultsKeyBarSettingsStore: KeyBarPersisting {
    private let store: DefaultsStore

    public init(store: DefaultsStore) {
        self.store = store
    }

    public func loadKeyBarSettings() async -> KeyBarSettingsSnapshot {
        let names: [String]
        switch await store.read(DefaultsKeys.terminalAccessoryActions) {
        case let .ok(value) where !value.isEmpty: names = value
        default: names = TerminalAccessoryAction.defaultActions.map(\.rawValue)
        }
        let customs: [TerminalCustomAction]
        switch await store.read(DefaultsKeys.terminalCustomActions) {
        case let .ok(value): customs = value
        default: customs = []
        }
        let pinned: [String]
        switch await store.read(DefaultsKeys.terminalPinnedActions) {
        case let .ok(value): pinned = value
        default: pinned = TerminalAccessoryAction.defaultPinnedActions.map(\.rawValue)
        }
        return KeyBarSettingsSnapshot.stored(rawNames: names, customActions: customs, pinnedRawNames: pinned)
    }

    public func saveKeyBarSettings(_ snapshot: KeyBarSettingsSnapshot) async {
        try? await trySaveKeyBarSettings(snapshot)
    }

    public func trySaveKeyBarSettings(_ snapshot: KeyBarSettingsSnapshot) async throws {
        let normalized = snapshot.normalized()
        let receipt = await store.migrationRead().receipt
        let currentActive = await store.read(DefaultsKeys.terminalAccessoryActions)
        let currentCustom = await store.read(DefaultsKeys.terminalCustomActions)
        let currentPinned = await store.read(DefaultsKeys.terminalPinnedActions)

        if case let .ok(existing) = currentActive, existing == normalized.activeRawNames {
            // unchanged
        } else {
            try await store.write(normalized.activeRawNames, to: DefaultsKeys.terminalAccessoryActions, receipt: receipt)
        }

        if case let .ok(existing) = currentCustom, existing == normalized.customActions {
            // unchanged
        } else if case .absent = currentCustom, normalized.customActions.isEmpty {
            // unchanged default empty
        } else {
            try await store.write(normalized.customActions, to: DefaultsKeys.terminalCustomActions, receipt: receipt)
        }

        let defaultPinned = TerminalAccessoryAction.defaultPinnedActions.map(\.rawValue)
        if case let .ok(existing) = currentPinned, existing == normalized.pinnedRawNames {
            // unchanged
        } else if case .unreadable = currentPinned, normalized.pinnedRawNames == defaultPinned {
            // Leave an untouched protected unreadable pinned key alone during unrelated active/custom edits.
        } else {
            try await store.write(normalized.pinnedRawNames, to: DefaultsKeys.terminalPinnedActions, receipt: receipt)
        }
    }
}

/// Holds the key bar layout, edits it within the U14/U15 limits, persists through `KeyBarPersisting` and
/// posts `keyBarSettingsChanged` after each successful save so live terminal pages update without a relaunch.
@MainActor
public final class KeyBarSettingsModel {
    public enum MoveSection: Equatable, Sendable {
        case pinned
        case active
    }

    public private(set) var snapshot = KeyBarSettingsSnapshot.defaults
    public private(set) var lastSaveError: Error?

    private var persisting: (any KeyBarPersisting)?

    public init() {}

    public init(snapshot: KeyBarSettingsSnapshot) {
        self.snapshot = snapshot.normalized()
    }

    public var pinnedActions: [TerminalAccessoryAction] { snapshot.pinnedActions }
    public var activeActions: [TerminalAccessoryAction] { snapshot.activeActions }
    public var customActions: [TerminalCustomAction] { snapshot.customActions }
    public var totalItemCount: Int { activeActions.count + customActions.count }
    public var canAddMore: Bool { totalItemCount < TerminalAccessoryAction.maxActiveItems }

    public var availableActions: [TerminalAccessoryAction] {
        let used = Set(activeActions).union(pinnedActions)
        return TerminalAccessoryAction.allCases.filter { $0 != .commandModifier && !used.contains($0) }
    }

    public func load(from persisting: any KeyBarPersisting) async {
        self.persisting = persisting
        snapshot = await persisting.loadKeyBarSettings().normalized()
    }

    public func apply(snapshot: KeyBarSettingsSnapshot) {
        self.snapshot = snapshot.normalized()
    }

    @discardableResult
    public func save() async -> Bool {
        let normalized = snapshot.normalized()
        snapshot = normalized
        if let persisting {
            do {
                try await persisting.trySaveKeyBarSettings(normalized)
                lastSaveError = nil
            } catch {
                lastSaveError = error
                snapshot = await persisting.loadKeyBarSettings().normalized()
                return false
            }
        }
        NotificationCenter.default.post(
            name: .keyBarSettingsChanged, object: self,
            userInfo: [KeyBarSettingsSnapshot.notificationKey: normalized])
        return true
    }

    @discardableResult
    public func movePinned(from source: Int, to destination: Int) -> Bool {
        var known = pinnedActions
        guard known.indices.contains(source), known.indices.contains(destination) else { return false }
        let moved = known.remove(at: source)
        known.insert(moved, at: destination)
        snapshot = snapshot.replacingPinnedKnownOrder(known).normalized()
        return true
    }

    @discardableResult
    public func moveActive(from source: Int, to destination: Int) -> Bool {
        var known = activeActions
        guard known.indices.contains(source), known.indices.contains(destination) else { return false }
        let moved = known.remove(at: source)
        known.insert(moved, at: destination)
        snapshot = snapshot.replacingKnownOrder(known).normalized()
        return true
    }

    @discardableResult
    public func moveBetweenPinnedAndActive(
        fromSection: MoveSection, fromIndex: Int,
        toSection: MoveSection, toIndex: Int
    ) -> Bool {
        switch (fromSection, toSection) {
        case (.pinned, .pinned):
            return movePinned(from: fromIndex, to: toIndex)
        case (.active, .active):
            return moveActive(from: fromIndex, to: toIndex)
        case (.active, .pinned):
            var active = activeActions
            guard active.indices.contains(fromIndex) else { return false }
            let moved = active.remove(at: fromIndex)
            guard moved != .commandModifier else { return false }
            var pinned = pinnedActions
            let clamped = pinned.count >= TerminalAccessoryAction.maxPinnedItems
                ? max(0, min(toIndex, TerminalAccessoryAction.maxPinnedItems - 1))
                : max(0, min(toIndex, pinned.count))
            pinned.insert(moved, at: clamped)
            if pinned.count > TerminalAccessoryAction.maxPinnedItems {
                let spilled = pinned.removeLast()
                active.insert(spilled, at: 0)
            }
            snapshot = snapshot
                .replacingPinnedKnownOrder(pinned)
                .replacingKnownOrder(active)
                .normalized()
            return true
        case (.pinned, .active):
            var pinned = pinnedActions
            guard pinned.indices.contains(fromIndex), canAddMore else { return false }
            let moved = pinned.remove(at: fromIndex)
            var active = activeActions
            let clamped = max(0, min(toIndex, active.count))
            active.insert(moved, at: clamped)
            snapshot = snapshot
                .replacingPinnedKnownOrder(pinned)
                .replacingKnownOrder(active)
                .normalized()
            return true
        }
    }

    @discardableResult
    public func removePinned(at index: Int) -> Bool {
        let pinned = pinnedActions
        guard pinned.indices.contains(index) else { return false }
        return removePinned(pinned[index])
    }

    @discardableResult
    public func removePinned(_ action: TerminalAccessoryAction) -> Bool {
        guard !TerminalAccessoryAction.requiredDefaultActions.contains(action),
              pinnedActions.contains(action) else { return false }
        snapshot.pinnedRawNames.removeAll { $0 == action.rawValue }
        snapshot = snapshot.normalized()
        return true
    }

    @discardableResult
    public func addToPinned(_ action: TerminalAccessoryAction) -> Bool {
        guard action != .commandModifier, !pinnedActions.contains(action) else { return false }
        var active = activeActions
        let wasActive = active.contains(action)
        if !wasActive && pinnedActions.count >= TerminalAccessoryAction.maxPinnedItems && !canAddMore {
            return false
        }
        active.removeAll { $0 == action }
        var pinned = pinnedActions
        pinned.append(action)
        if pinned.count > TerminalAccessoryAction.maxPinnedItems {
            let spilled = pinned.removeLast()
            active.insert(spilled, at: 0)
        }
        snapshot = snapshot
            .replacingPinnedKnownOrder(pinned)
            .replacingKnownOrder(active)
            .normalized()
        return true
    }

    @discardableResult
    public func addActive(_ action: TerminalAccessoryAction) -> Bool {
        addAvailable(action)
    }

    @discardableResult
    public func addAvailable(_ action: TerminalAccessoryAction) -> Bool {
        guard action != .commandModifier, canAddMore,
              !activeActions.contains(action), !pinnedActions.contains(action) else { return false }
        snapshot.activeRawNames.append(action.rawValue)
        snapshot = snapshot.normalized()
        return true
    }

    @discardableResult
    public func removeActive(_ action: TerminalAccessoryAction) -> Bool {
        guard !TerminalAccessoryAction.requiredDefaultActions.contains(action),
              activeActions.contains(action) else { return false }
        snapshot.activeRawNames.removeAll { $0 == action.rawValue }
        snapshot = snapshot.normalized()
        return true
    }

    public func reset() {
        snapshot = KeyBarSettingsSnapshot.defaults
    }

    @discardableResult
    public func moveCustom(from source: Int, to destination: Int) -> Bool {
        guard snapshot.customActions.indices.contains(source),
              snapshot.customActions.indices.contains(destination) else { return false }
        let moved = snapshot.customActions.remove(at: source)
        snapshot.customActions.insert(moved, at: destination)
        return true
    }

    public func addValidationReason(_ action: TerminalCustomAction) -> String? {
        Self.validationReason(for: action, existingCount: customActions.count,
                              totalCount: totalItemCount, isNew: true)
    }

    @discardableResult
    public func addCustom(_ action: TerminalCustomAction) -> String? {
        if let reason = Self.validationReason(for: action, existingCount: customActions.count,
                                               totalCount: totalItemCount, isNew: true) {
            return reason
        }
        snapshot.customActions.append(action.normalized())
        return nil
    }

    @discardableResult
    public func updateCustom(_ action: TerminalCustomAction) -> String? {
        guard let index = snapshot.customActions.firstIndex(where: { $0.id == action.id }) else {
            return L10n.Terminal.customMissing
        }
        if let reason = Self.validationReason(for: action, existingCount: customActions.count,
                                               totalCount: totalItemCount, isNew: false) {
            return reason
        }
        snapshot.customActions[index] = action.normalized()
        return nil
    }

    @discardableResult
    public func deleteCustom(id: String) -> Bool {
        let before = snapshot.customActions.count
        snapshot.customActions.removeAll { $0.id == id }
        return snapshot.customActions.count != before
    }

    public static func validationReason(
        for action: TerminalCustomAction, existingCount: Int, totalCount: Int, isNew: Bool = true
    ) -> String? {
        let label = action.label.trimmingCharacters(in: .whitespacesAndNewlines)
        if label.isEmpty { return L10n.Terminal.nameRequired }
        if label.count > TerminalCustomAction.maxLabelLength {
            return L10n.Terminal.nameTooLong(TerminalCustomAction.maxLabelLength)
        }
        if action.kind == .text, action.text.isEmpty { return L10n.Terminal.enterText }
        if isNew, existingCount >= TerminalCustomAction.maxCustomActions {
            return L10n.Terminal.customLimit(TerminalCustomAction.maxCustomActions)
        }
        if isNew, totalCount >= TerminalAccessoryAction.maxActiveItems {
            return L10n.Terminal.toolbarFull(TerminalAccessoryAction.maxActiveItems)
        }
        return nil
    }
}

extension KeyBarSettingsSnapshot {
    public static let notificationKey = "keyBarSettingsSnapshot"

    func replacingKnownOrder(_ known: [TerminalAccessoryAction]) -> KeyBarSettingsSnapshot {
        var queue = known.makeIterator()
        var result: [String] = []
        for name in activeRawNames {
            if TerminalAccessoryAction.byName(name) == nil {
                result.append(name)
            } else if let next = queue.next() {
                result.append(next.rawValue)
            }
        }
        while let next = queue.next() {
            result.append(next.rawValue)
        }
        return KeyBarSettingsSnapshot(
            activeRawNames: result,
            customActions: customActions,
            pinnedRawNames: pinnedRawNames)
    }

    func replacingPinnedKnownOrder(_ known: [TerminalAccessoryAction]) -> KeyBarSettingsSnapshot {
        var queue = known.makeIterator()
        var result: [String] = []
        for name in pinnedRawNames {
            if TerminalAccessoryAction.byName(name) == nil {
                result.append(name)
            } else if let next = queue.next() {
                result.append(next.rawValue)
            }
        }
        while let next = queue.next() {
            result.append(next.rawValue)
        }
        return KeyBarSettingsSnapshot(
            activeRawNames: activeRawNames,
            customActions: customActions,
            pinnedRawNames: result)
    }
}
