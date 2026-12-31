import Foundation
import ShinL10n

/// The values the startup language is resolved from (#906 §1.3). The production source reads `UserDefaults` and the
/// app's own `AppleLanguages` preference domain; tests use `InMemoryAppLanguagePreferences`.
public protocol AppLanguagePreferences: AnyObject, Sendable {
    /// `flutter.shinphony.appLanguage.v1`: the language last picked in Settings › General › Language.
    var storedLanguageCode: String? { get set }
    /// `AppleLanguages` in the app's own domain only, which iOS Settings › Apps › Shinphony › Language writes;
    /// never the device-wide list.
    var perAppAppleLanguages: [String]? { get set }
    /// The per-app `AppleLanguages` first entry Shinphony itself last wrote or adopted.
    var syncedAppleLanguage: String? { get set }
}

/// `UserDefaults` plus the app's own `AppleLanguages` domain through CFPreferences.
public final class SystemAppLanguagePreferences: AppLanguagePreferences, @unchecked Sendable {
    static let syncedAppleKey = "flutter.shinphony.appLanguage.syncedApple.v1"
    private static var appleLanguagesKey: CFString { "AppleLanguages" as CFString }

    private let defaults: UserDefaults
    private let readsPerAppDomain: Bool

    /// `readsPerAppDomain: false` keeps the CFPreferences domain untouched (tests on a suite).
    public init(defaults: UserDefaults = .standard, readsPerAppDomain: Bool = true) {
        self.defaults = defaults
        self.readsPerAppDomain = readsPerAppDomain
    }

    public var storedLanguageCode: String? {
        get { defaults.string(forKey: DefaultsKeys.appLanguage.storedName) }
        set {
            if let newValue { defaults.set(newValue, forKey: DefaultsKeys.appLanguage.storedName) }
            else { defaults.removeObject(forKey: DefaultsKeys.appLanguage.storedName) }
        }
    }

    public var perAppAppleLanguages: [String]? {
        get {
            guard readsPerAppDomain else { return nil }
            return CFPreferencesCopyValue(
                Self.appleLanguagesKey, kCFPreferencesCurrentApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
            ) as? [String]
        }
        set {
            guard readsPerAppDomain else { return }
            CFPreferencesSetValue(
                Self.appleLanguagesKey, newValue as CFArray?, kCFPreferencesCurrentApplication,
                kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            CFPreferencesSynchronize(kCFPreferencesCurrentApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
    }

    public var syncedAppleLanguage: String? {
        get { defaults.string(forKey: Self.syncedAppleKey) }
        set {
            if let newValue { defaults.set(newValue, forKey: Self.syncedAppleKey) }
            else { defaults.removeObject(forKey: Self.syncedAppleKey) }
        }
    }
}

/// In-memory preferences for tests and previews; counts writes.
public final class InMemoryAppLanguagePreferences: AppLanguagePreferences, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?
    private var perApp: [String]?
    private var synced: String?
    private var writes = 0
    /// The device-wide language list. Resolution never reads it; it exists so tests can prove that.
    public let globalAppleLanguages: [String]

    public init(globalAppleLanguages: [String] = ["en-US"]) {
        self.globalAppleLanguages = globalAppleLanguages
    }

    public var writeCount: Int { lock.withLock { writes } }

    public var storedLanguageCode: String? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue; writes += 1 } }
    }

    public var perAppAppleLanguages: [String]? {
        get { lock.withLock { perApp } }
        set { lock.withLock { perApp = newValue; writes += 1 } }
    }

    public var syncedAppleLanguage: String? {
        get { lock.withLock { synced } }
        set { lock.withLock { synced = newValue; writes += 1 } }
    }
}

/// Resolves the UI language synchronously before the first frame and keeps iOS's per-app language aligned (#906).
/// #952: unset or `system` follows the device (`AppLanguage.resolve`); an in-app or iOS Settings pick overrides it.
public enum AppLanguageBootstrap {
    /// The launch argument UI tests use to start in a given language (`-ShinAppLanguage zh-Hans`).
    public static let launchArgument = "-ShinAppLanguage"

    public typealias PreferredLanguages = () -> [String]
    public typealias RegionCode = () -> String?

    /// The startup language: the launch argument, then English inside XCTest, then `resolveStartupLanguage`.
    public static func bootstrapStartupLanguage(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        arguments: [String] = ProcessInfo.processInfo.arguments,
        preferences: @autoclosure () -> any AppLanguagePreferences = SystemAppLanguagePreferences(),
        systemPreferredLanguages: PreferredLanguages = { AppLanguageBootstrap.devicePreferredLanguages() },
        systemRegionCode: RegionCode = { AppLanguageBootstrap.deviceRegionCode() }
    ) -> AppLanguage {
        if let index = arguments.firstIndex(of: launchArgument), arguments.indices.contains(index + 1) {
            return AppLanguage.byCode(arguments[index + 1])
        }
        if environment["XCTestConfigurationFilePath"] != nil { return .english }
        return resolveStartupLanguage(
            preferences: preferences(), systemPreferredLanguages: systemPreferredLanguages,
            systemRegionCode: systemRegionCode)
    }

    /// A per-app language changed in iOS Settings since Shinphony last synced wins (and is stored as an explicit
    /// pick); otherwise the stored in-app pick; otherwise (unset or `system`) the device's languages and region.
    public static func resolveStartupLanguage(
        preferences: any AppLanguagePreferences,
        systemPreferredLanguages: PreferredLanguages = { AppLanguageBootstrap.devicePreferredLanguages() },
        systemRegionCode: RegionCode = { AppLanguageBootstrap.deviceRegionCode() }
    ) -> AppLanguage {
        if let perApp = preferences.perAppAppleLanguages?.first, !perApp.isEmpty,
           perApp != preferences.syncedAppleLanguage {
            let adopted = AppLanguage.byCode(perApp)
            preferences.storedLanguageCode = adopted.rawValue
            preferences.syncedAppleLanguage = perApp
            return adopted
        }
        return storedSelection(preferences: preferences).resolved(
            system: AppLanguage.resolve(preferredLanguages: systemPreferredLanguages(), regionCode: systemRegionCode()))
    }

    /// The stored selection (Follow System when unset, `system` or unknown).
    public static func storedSelection(preferences: any AppLanguagePreferences) -> AppLanguageSelection {
        AppLanguageSelection(storedCode: preferences.storedLanguageCode)
    }

    /// The language Follow System shows now: English inside XCTest, so tests never depend on the host's locale.
    public static func detectSystemLanguage(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        preferredLanguages: PreferredLanguages = { AppLanguageBootstrap.devicePreferredLanguages() },
        regionCode: RegionCode = { AppLanguageBootstrap.deviceRegionCode() }
    ) -> AppLanguage {
        if environment["XCTestConfigurationFilePath"] != nil { return .english }
        return AppLanguage.resolve(preferredLanguages: preferredLanguages(), regionCode: regionCode())
    }

    /// The device-wide language list. `Locale.preferredLanguages` puts the app's own `AppleLanguages` first, which
    /// an explicit pick writes, so the global domain is read first; it falls back to `Locale.preferredLanguages`.
    public static func devicePreferredLanguages() -> [String] {
        if let global = CFPreferencesCopyValue(
            "AppleLanguages" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost) as? [String], !global.isEmpty {
            return global
        }
        return Locale.preferredLanguages
    }

    public static func deviceRegionCode() -> String? {
        Locale.current.region?.identifier
    }

    /// Records an in-app pick: stores it and mirrors it to the per-app `AppleLanguages`, so iOS Settings and the
    /// system menus follow it on the next launch.
    public static func recordChoice(_ language: AppLanguage, preferences: any AppLanguagePreferences) {
        recordSelection(.explicit(language), preferences: preferences)
    }

    /// #952: records a selection; Follow System stores `system` and clears the per-app `AppleLanguages`.
    public static func recordSelection(_ selection: AppLanguageSelection, preferences: any AppLanguagePreferences) {
        preferences.storedLanguageCode = selection.storedCode
        mirrorSelection(selection, preferences: preferences)
    }

    /// Mirrors a pick already written through `DefaultsStore` to the per-app `AppleLanguages`.
    public static func mirrorChoice(_ language: AppLanguage, preferences: any AppLanguagePreferences) {
        mirrorSelection(.explicit(language), preferences: preferences)
    }

    /// An explicit pick becomes the per-app `AppleLanguages`; Follow System removes it so iOS Settings, the system
    /// menus and the extensions follow the device language again.
    public static func mirrorSelection(_ selection: AppLanguageSelection, preferences: any AppLanguagePreferences) {
        switch selection {
        case let .explicit(language):
            preferences.perAppAppleLanguages = [language.rawValue]
            preferences.syncedAppleLanguage = language.rawValue
        case .system:
            preferences.perAppAppleLanguages = nil
            preferences.syncedAppleLanguage = nil
        }
    }
}
