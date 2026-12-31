import AppCore
import Foundation
import ShinKit
import ShinModels
import ShinStore

/// How the home list sees the saved servers. It never stays loading: an unreadable store ends loading too.
public enum HomeServersRead: Equatable, Sendable {
    case loading
    case servers([ServerProfile])
    case unreadable

    public var isLoading: Bool { self == .loading }
}

public struct StoredServerCatalog: ServerCatalog {
    public let store: DefaultsStore
    /// Pins of paired computers saved for later (NR-99); nil reads none.
    public let pins: (any HostPinSource)?

    public init(store: DefaultsStore, pins: (any HostPinSource)? = nil) {
        self.store = store
        self.pins = pins
    }

    public func servers() async -> [ServerProfile]? {
        switch await store.read(DefaultsKeys.serverProfiles) {
        case let .ok(servers): return servers
        case .absent: return []
        case .unreadable: return nil
        }
    }

    public func hostPins(serverID: String) async -> Set<String>? { await pins?.hostPins(serverID: serverID) }

    public func homeRead() async -> HomeServersRead {
        guard let servers = await servers() else { return .unreadable }
        return .servers(servers)
    }
}

public struct StoredWorkspace: WorkspaceStore {
    public let store: DefaultsStore
    public let receipt: MigrationReceipt

    public init(store: DefaultsStore, receipt: MigrationReceipt) {
        self.store = store
        self.receipt = receipt
    }

    public func loadWorkspace() async -> TerminalWorkspaceLayout? {
        await store.read(DefaultsKeys.terminalWorkspace).value
    }

    public func saveWorkspace(_ layout: TerminalWorkspaceLayout) async {
        try? await store.write(layout, to: DefaultsKeys.terminalWorkspace, receipt: receipt)
    }
}

public struct StoredBackgroundSettings: BackgroundSettingsSource {
    public let store: DefaultsStore

    public init(store: DefaultsStore) {
        self.store = store
    }

    public func backgroundSettings() async -> BackgroundKeepAliveSettings {
        await store.read(DefaultsKeys.backgroundKeepAliveSettings).value ?? BackgroundKeepAliveSettings()
    }
}

/// Multiplexer access fixed for the build: internal test builds of the spike bundle unlock it (R-6).
public struct FixedMultiplexerAccess: MultiplexerAccess {
    public let value: Tri

    public init(_ value: Tri) {
        self.value = value
    }

    public func current() async -> Tri { value }

    public func changes() async -> AsyncStream<Tri> {
        let value = value
        return AsyncStream { continuation in
            continuation.yield(value)
        }
    }
}
