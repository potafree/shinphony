import Foundation
import ShinL10n
import ShinStore

/// Where Settings › General › Language is stored (#906). Production: `DefaultsAppLanguageStore`; tests use fakes.
/// #952: the stored value is a selection, Follow System by default.
public protocol LanguagePersisting: Sendable {
    func loadSelection() async -> AppLanguageSelection
    func saveSelection(_ selection: AppLanguageSelection) async
}

/// `shinphony.appLanguage.v1` through `ShinStore`, mirrored to the app's own `AppleLanguages` so iOS Settings and
/// the system menus follow the pick. Absent, `system` or unknown values read as Follow System; picking Follow
/// System stores `system` and clears the per-app `AppleLanguages`.
public actor DefaultsAppLanguageStore: LanguagePersisting {
    private let store: DefaultsStore
    private let preferences: (any AppLanguagePreferences)?

    /// `preferences` nil skips the per-app `AppleLanguages` mirror (previews).
    public init(store: DefaultsStore, preferences: (any AppLanguagePreferences)?) {
        self.store = store
        self.preferences = preferences
    }

    public func loadSelection() async -> AppLanguageSelection {
        guard case let .ok(value) = await store.read(DefaultsKeys.appLanguage) else { return .default }
        return AppLanguageSelection(storedCode: value)
    }

    public func saveSelection(_ selection: AppLanguageSelection) async {
        let receipt = await store.migrationRead().receipt
        try? await store.write(selection.storedCode, to: DefaultsKeys.appLanguage, receipt: receipt)
        if let preferences { AppLanguageBootstrap.mirrorSelection(selection, preferences: preferences) }
    }
}

/// The app side of a language switch: relabels Home, open terminals and screens in place, without reconnecting.
@MainActor
public protocol LanguageApplying: AnyObject {
    func applyLanguage(_ language: AppLanguage)
}

/// Holds the UI language choice. A change of the shown language switches `ShinL10n` (posting
/// `.shinLanguageDidChange`) and tells the applier once on the same run-loop turn; every new selection persists in
/// the background; picking the current selection does nothing.
@MainActor
public final class LanguageSettingsModel {
    /// What the person picked (#952: Follow System by default).
    public private(set) var selection: AppLanguageSelection
    /// The language the UI shows.
    public private(set) var current: AppLanguage
    private let store: any LanguagePersisting
    public weak var applier: (any LanguageApplying)?
    private var persistTask: Task<Void, Never>?
    private let detectSystem: () -> AppLanguage

    private let launchArguments: [String]

    /// `launchArguments` defaults to the process's; a `-ShinAppLanguage` there pins the running language.
    /// `systemLanguage` is what Follow System resolves to (the device's languages and region; English in XCTest).
    public init(
        store: any LanguagePersisting, applier: (any LanguageApplying)? = nil,
        launchArguments: [String] = ProcessInfo.processInfo.arguments,
        systemLanguage: @escaping () -> AppLanguage = { AppLanguageBootstrap.detectSystemLanguage() }
    ) {
        self.store = store
        self.applier = applier
        self.launchArguments = launchArguments
        detectSystem = systemLanguage
        selection = .default
        current = ShinL10n.currentLanguage
    }

    /// The language Follow System shows right now.
    public var systemLanguage: AppLanguage { detectSystem() }

    /// The picker's rows: Follow System, then every language.
    public var options: [AppLanguageSelection] { AppLanguageSelection.allOptions }

    /// Reads the stored choice. When the app was launched with `-ShinAppLanguage`, the language the bootstrap
    /// already switched to stays current (the row must not show the stored value the UI is not using).
    public func load() async {
        if launchArguments.contains(AppLanguageBootstrap.launchArgument) {
            current = ShinL10n.currentLanguage
            selection = .explicit(current)
            return
        }
        selection = await store.loadSelection()
        current = selection.resolved(system: systemLanguage)
    }

    @discardableResult
    public func select(_ language: AppLanguage) -> Bool {
        select(.explicit(language))
    }

    @discardableResult
    public func select(_ selection: AppLanguageSelection) -> Bool {
        guard selection != self.selection else { return false }
        self.selection = selection
        let language = selection.resolved(system: systemLanguage)
        if language != current || language != ShinL10n.currentLanguage {
            current = language
            ShinL10n.setLanguage(language, notify: true)
            applier?.applyLanguage(language)
        }
        let store = self.store
        persistTask = Task { await store.saveSelection(selection) }
        return true
    }

    /// Waits for the outstanding persist (tests read the value back afterwards).
    public func flush() async {
        await persistTask?.value
    }
}
