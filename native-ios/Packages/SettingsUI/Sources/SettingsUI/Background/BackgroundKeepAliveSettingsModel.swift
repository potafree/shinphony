import Foundation
import ShinModels
import ShinStore

/// Where the Background Keepalive page persists U16. Production is
/// `DefaultsBackgroundKeepAliveStore`; tests use the same store with an
/// in-memory backend.
public protocol BackgroundKeepAliveSettingsPersisting: Sendable {
    func loadBackgroundKeepAlive() async -> BackgroundKeepAliveSettings
    func saveBackgroundKeepAlive(_ settings: BackgroundKeepAliveSettings) async
}

/// `shinphony.backgroundKeepAliveSettings.v1` through the NR-09 `DefaultsStore`.
/// An absent or unreadable value reads as the defaults; the App wires the model
/// to the live keep-alive coordinator.
public actor DefaultsBackgroundKeepAliveStore: BackgroundKeepAliveSettingsPersisting {
    public static let key = DefaultsKeys.backgroundKeepAliveSettings

    private let store: DefaultsStore

    public init(store: DefaultsStore) {
        self.store = store
    }

    public func loadBackgroundKeepAlive() async -> BackgroundKeepAliveSettings {
        switch await store.read(Self.key) {
        case let .ok(value): return value
        case .unreadable, .absent: return BackgroundKeepAliveSettings()
        }
    }

    public func saveBackgroundKeepAlive(_ settings: BackgroundKeepAliveSettings) async {
        let receipt = await store.migrationRead().receipt
        try? await store.write(settings, to: Self.key, receipt: receipt)
    }
}

/// Holds the U16 background keep-alive settings, persists every actual change
/// and tells observers once per change. The page (and the App) read `current`.
@MainActor
public final class BackgroundKeepAliveSettingsModel {
    public private(set) var current = BackgroundKeepAliveSettings()

    private let store: any BackgroundKeepAliveSettingsPersisting
    private var observers: [(BackgroundKeepAliveSettings) -> Void] = []
    private var persistTask: Task<Void, Never>?

    public init(store: any BackgroundKeepAliveSettingsPersisting) {
        self.store = store
    }

    public func load() async {
        current = await store.loadBackgroundKeepAlive()
        observers.forEach { $0(current) }
    }

    public func observe(_ observer: @escaping (BackgroundKeepAliveSettings) -> Void) {
        observers.append(observer)
    }

    @discardableResult
    public func setScope(_ scope: BackgroundKeepAliveScope) -> Bool {
        guard scope != current.scope else { return false }
        var next = current
        next.scope = scope
        return commit(next)
    }

    @discardableResult
    public func setStrategy(_ strategy: BackgroundTerminalStrategy) -> Bool {
        guard strategy != current.strategy else { return false }
        var next = current
        next.strategy = strategy
        return commit(next)
    }

    @discardableResult
    public func setNotificationsEnabled(_ enabled: Bool) -> Bool {
        guard enabled != current.notificationsEnabled else { return false }
        var next = current
        next.notificationsEnabled = enabled
        return commit(next)
    }

    @discardableResult
    public func setReconnectOnReturn(_ reconnect: Bool) -> Bool {
        guard reconnect != current.reconnectOnReturn else { return false }
        var next = current
        next.reconnectOnReturn = reconnect
        return commit(next)
    }

    public var summary: String {
        "\(current.scope.label) · \(current.strategy.label)"
    }

    /// The Settings root row's value: only the scope, so the legacy `.value1` row stays on one line (#826).
    /// VoiceOver and the Background Keepalive page keep the full `summary`.
    public var shortSummary: String { current.scope.label }

    public func flush() async {
        await persistTask?.value
    }

    private func commit(_ next: BackgroundKeepAliveSettings) -> Bool {
        current = next
        observers.forEach { $0(next) }
        let store = self.store
        let previous = persistTask
        persistTask = Task {
            await previous?.value
            await store.saveBackgroundKeepAlive(next)
        }
        return true
    }
}
