import Foundation
import ShinModels
import ShinStore

/// The terminal frame rate choice lives in `ShinModels` so non-UI packages can budget frames from it.
public typealias TerminalFrameRateSetting = ShinModels.TerminalFrameRateSetting

/// Where the terminal frame rate lives. Production is the defaults store;
/// tests use an in-memory backend.
public protocol TerminalFrameRatePersisting: Sendable {
    func loadTerminalFrameRate() async -> TerminalFrameRateSetting
    func saveTerminalFrameRate(_ setting: TerminalFrameRateSetting) async
}

/// `shinphony.terminalFrameRate.v1` through the NR-09 `DefaultsStore`, grouped
/// with the terminal appearance (U13). An absent or unreadable value reads as
/// Auto.
public actor DefaultsTerminalFrameRateStore: TerminalFrameRatePersisting {
    public static let key = DefaultsKey<String>(
        "shinphony.terminalFrameRate.v1",
        .u13,
        .oneOf(Set(TerminalFrameRateSetting.allCases.map(\.rawValue))))

    private let store: DefaultsStore

    public init(store: DefaultsStore) {
        self.store = store
    }

    public func loadTerminalFrameRate() async -> TerminalFrameRateSetting {
        switch await store.read(Self.key) {
        case let .ok(value): return TerminalFrameRateSetting(rawValue: value) ?? .auto
        case .unreadable, .absent: return .auto
        }
    }

    public func saveTerminalFrameRate(_ setting: TerminalFrameRateSetting) async {
        let receipt = await store.migrationRead().receipt
        try? await store.write(setting.rawValue, to: Self.key, receipt: receipt)
    }
}

/// Holds the terminal frame rate choice, persists every actual change and tells
/// observers once per change.
@MainActor
public final class TerminalFrameRateSettingsModel {
    public private(set) var current: TerminalFrameRateSetting = .auto

    private let store: any TerminalFrameRatePersisting
    private var observers: [(TerminalFrameRateSetting) -> Void] = []
    private var persistTask: Task<Void, Never>?

    public init(store: any TerminalFrameRatePersisting) {
        self.store = store
    }

    public func load() async {
        current = await store.loadTerminalFrameRate()
        observers.forEach { $0(current) }
    }

    public func observe(_ observer: @escaping (TerminalFrameRateSetting) -> Void) {
        observers.append(observer)
    }

    @discardableResult
    public func select(_ setting: TerminalFrameRateSetting) -> Bool {
        guard setting != current else { return false }
        current = setting
        observers.forEach { $0(setting) }
        let store = self.store
        let previous = persistTask
        persistTask = Task {
            await previous?.value
            await store.saveTerminalFrameRate(setting)
        }
        return true
    }

    public var summary: String { current.label }

    public func flush() async {
        await persistTask?.value
    }
}
