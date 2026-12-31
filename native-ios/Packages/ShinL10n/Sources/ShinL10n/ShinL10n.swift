import Foundation
import os

/// Thread-safe localization runtime usable from both `logic` and `ui` packages (#906 §1.2).
///
/// The active language starts as English and changes only through `setLanguage` or `withLanguage`; strings come
/// from the explicit `<lang>.lproj` sub-bundles of this package, never from the process locale, so a Chinese host
/// Mac or iPhone does not change what tests and a fresh install show.
public enum ShinL10n {
    private static let state = OSAllocatedUnfairLock<AppLanguage>(initialState: .default)

    private static let missing = "\u{0000}__MISSING__\u{0000}"

    private static let bundles: [AppLanguage: Bundle] = {
        var map: [AppLanguage: Bundle] = [:]
        for language in AppLanguage.allCases {
            if let path = Bundle.module.path(forResource: language.rawValue, ofType: "lproj"),
               let bundle = Bundle(path: path) {
                map[language] = bundle
            }
        }
        return map
    }()

    public static var currentLanguage: AppLanguage {
        state.withLock { $0 }
    }

    public static var currentLocale: Locale {
        currentLanguage.locale
    }

    /// Sets the active language. When it changed and `notify` is true, posts `.shinLanguageDidChange` on the main
    /// thread (synchronously when called there). Returns whether the language changed.
    @discardableResult
    public static func setLanguage(_ language: AppLanguage, notify: Bool = true) -> Bool {
        let changed = state.withLock { current -> Bool in
            guard current != language else { return false }
            current = language
            return true
        }
        guard changed, notify else { return changed }
        if Thread.isMainThread {
            NotificationCenter.default.post(name: .shinLanguageDidChange, object: language)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .shinLanguageDidChange, object: language)
            }
        }
        return changed
    }

    /// Runs `body` with `language` active and restores the previous language afterwards (tests and renders).
    public static func withLanguage<T>(_ language: AppLanguage, perform body: () throws -> T) rethrows -> T {
        let previous = state.withLock { current -> AppLanguage in
            let old = current
            current = language
            return old
        }
        defer { state.withLock { $0 = previous } }
        return try body()
    }

    /// `key` in `language` (the active one when nil), then in English, then `fallback`.
    public static func tr(_ key: StaticString, fallback: String, language: AppLanguage? = nil) -> String {
        let target = language ?? currentLanguage
        let name = "\(key)"
        if let found = lookup(name, language: target) { return found }
        if target != .english, let found = lookup(name, language: .english) { return found }
        return fallback
    }

    /// A positional format (`%1$@`, `%2$lld`) looked up like `tr` and formatted with the language's locale.
    public static func trFormat(_ key: StaticString, fallback: String, language: AppLanguage? = nil, _ args: CVarArg...) -> String {
        let target = language ?? currentLanguage
        let format = tr(key, fallback: fallback, language: target)
        return String(format: format, locale: target.locale, arguments: args)
    }

    static func lookup(_ key: String, language: AppLanguage) -> String? {
        guard let bundle = bundles[language] else { return nil }
        let found = bundle.localizedString(forKey: key, value: missing, table: "Localizable")
        return found == missing || found.isEmpty ? nil : found
    }
}
