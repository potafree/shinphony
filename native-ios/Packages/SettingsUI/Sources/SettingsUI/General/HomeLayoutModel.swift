import Foundation
import ShinModels
import ShinStore

/// Where Settings › Home layout is stored (R2a, D4). Production: `DefaultsHomeLayoutStore`; tests use it on memory.
public protocol HomeLayoutPersisting: Sendable {
    func loadHomeLayout() async -> HomeLayout
    func saveHomeLayout(_ layout: HomeLayout) async
}

/// `shinphony.homeLayout.v1` through `ShinStore`. Absent or unknown values read as Cards.
public actor DefaultsHomeLayoutStore: HomeLayoutPersisting {
    private let store: DefaultsStore

    public init(store: DefaultsStore) {
        self.store = store
    }

    public func loadHomeLayout() async -> HomeLayout {
        guard case let .ok(value) = await store.read(DefaultsKeys.homeLayout) else { return .default }
        return HomeLayout.byName(value)
    }

    public func saveHomeLayout(_ layout: HomeLayout) async {
        let receipt = await store.migrationRead().receipt
        try? await store.write(layout.rawValue, to: DefaultsKeys.homeLayout, receipt: receipt)
    }
}

/// Holds the Home layout choice, persists changes and tells Home once per actual change.
@MainActor
public final class HomeLayoutSettingsModel {
    public private(set) var current: HomeLayout = .default
    private let store: any HomeLayoutPersisting
    private let onChange: ((HomeLayout) -> Void)?
    private var persistTask: Task<Void, Never>?

    public init(store: any HomeLayoutPersisting, onChange: ((HomeLayout) -> Void)? = nil) {
        self.store = store
        self.onChange = onChange
    }

    public func load() async {
        current = await store.loadHomeLayout()
    }

    @discardableResult
    public func select(_ layout: HomeLayout) -> Bool {
        guard layout != current else { return false }
        current = layout
        onChange?(layout)
        let store = self.store
        persistTask = Task { await store.saveHomeLayout(layout) }
        return true
    }

    public func flush() async {
        await persistTask?.value
    }
}
