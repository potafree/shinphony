import Foundation
import ShinL10n
import ShinModels
import ShinStore

/// The three appearance choices offered by Settings (U-1: System / Dark / Light only;
/// there is no theme list or theme import in the native app).
public enum SettingsAppearanceOption: CaseIterable, Sendable, Hashable {
    case system
    case dark
    case light

    public var mode: AppColorMode {
        switch self {
        case .system: return .system
        case .dark: return .dark
        case .light: return .light
        }
    }

    public var title: String {
        switch self {
        case .system: return L10n.Settings.appearanceSystem
        case .dark: return L10n.Settings.appearanceDark
        case .light: return L10n.Settings.appearanceLight
        }
    }

    public init(mode: AppColorMode) {
        switch mode {
        case .system: self = .system
        case .dark: self = .dark
        case .light: self = .light
        }
    }

    /// Display order in the Appearance page.
    public static var allCases: [SettingsAppearanceOption] { [.system, .dark, .light] }
}

/// Where the appearance choice is persisted. The production store is
/// `DefaultsAppearanceStore` (the NR-09 `DefaultsStore`, key U11); tests use fakes.
public protocol AppearancePersisting: Sendable {
    func loadAppearance() async -> AppColorMode
    func saveAppearance(_ mode: AppColorMode) async
}

/// `shinphony.appColorMode.v1` through `ShinStore`. Absent or unreadable values read as System.
public actor DefaultsAppearanceStore: AppearancePersisting {
    private let store: DefaultsStore

    public init(store: DefaultsStore) {
        self.store = store
    }

    public func loadAppearance() async -> AppColorMode {
        let read = await store.read(DefaultsKeys.appColorMode)
        guard case let .ok(value) = read else { return .system }
        return AppColorMode.byName(value)
    }

    public func saveAppearance(_ mode: AppColorMode) async {
        let receipt = await store.migrationRead().receipt
        try? await store.write(mode.rawValue, to: DefaultsKeys.appColorMode, receipt: receipt)
    }
}

/// The narrow seam to the app shell: applying a choice switches the app theme on the
/// next frame. NR-98 adapts this to the app's `overrideUserInterfaceStyle` wiring;
/// tests use a fake that records every call.
@MainActor
public protocol ThemeApplying: AnyObject {
    func applyAppearance(_ mode: AppColorMode)
}

/// Holds the current appearance choice, persists changes, and notifies the theme
/// applier exactly once per actual change.
@MainActor
public final class AppearanceSettingsModel {
    public private(set) var current: AppColorMode = .system

    private let store: any AppearancePersisting
    private let applier: (any ThemeApplying)?

    public init(store: any AppearancePersisting, applier: (any ThemeApplying)? = nil) {
        self.store = store
        self.applier = applier
    }

    public func load() async {
        current = await store.loadAppearance()
    }

    private var persistTask: Task<Void, Never>?

    /// Applies `mode` once (so the switch lands on the next frame through the
    /// applier) and persists it. Selecting the current choice is a no-op.
    @discardableResult
    public func select(_ mode: AppColorMode) -> Bool {
        guard mode != current else { return false }
        current = mode
        applier?.applyAppearance(mode)
        let store = self.store
        persistTask = Task { await store.saveAppearance(mode) }
        return true
    }

    /// Waits for the outstanding persist (tests read the value back afterwards).
    public func flush() async {
        await persistTask?.value
    }
}
