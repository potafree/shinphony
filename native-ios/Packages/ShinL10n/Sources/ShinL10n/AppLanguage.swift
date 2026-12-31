import Foundation

/// Supported UI languages for Shinphony (#906). Raw values are canonical BCP-47 / Apple `.lproj` identifiers.
public enum AppLanguage: String, CaseIterable, Codable, Sendable, Equatable, Hashable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case japanese = "ja"
    case korean = "ko"
    case german = "de"
    case french = "fr"
    case spanish = "es"

    /// Issue #906: English is always the default when unset or unrecognized.
    public static let `default`: AppLanguage = .english

    /// Maps a stored or system language code to a supported language; anything unknown is English.
    public static func byCode(_ raw: String?) -> AppLanguage {
        supported(raw) ?? .default
    }

    /// The supported language a code names (`zh-Hant-TW`, `en-GB`, `fr-CA`, bare `zh` = Simplified), or nil when it
    /// names none (`pt`, empty).
    public static func supported(_ raw: String?) -> AppLanguage? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = AppLanguage(rawValue: trimmed) { return exact }
        let lower = trimmed.lowercased().replacingOccurrences(of: "_", with: "-")
        if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") || lower.hasPrefix("zh-hk") || lower.hasPrefix("zh-mo") {
            return .traditionalChinese
        }
        if lower.hasPrefix("zh-hans") || lower.hasPrefix("zh-cn") || lower.hasPrefix("zh-sg") || lower == "zh"
            || lower.hasPrefix("zh-") {
            return .simplifiedChinese
        }
        let base = lower.split(separator: "-", maxSplits: 1).first.map(String.init) ?? lower
        return languagesByBase[base]
    }

    /// Base language subtag → language, for every language that is not Chinese.
    static let languagesByBase: [String: AppLanguage] = [
        "en": .english, "ja": .japanese, "ko": .korean, "de": .german, "fr": .french, "es": .spanish,
    ]

    /// #952 PR 3: the region fallback when no preferred language is supported. Multilingual regions (CH, CA, BE, …)
    /// are absent on purpose: the region alone does not say which language the person reads.
    static let languagesByRegion: [String: AppLanguage] = [
        "TW": .traditionalChinese, "HK": .traditionalChinese, "MO": .traditionalChinese,
        "CN": .simplifiedChinese, "SG": .simplifiedChinese,
        "JP": .japanese, "KR": .korean, "DE": .german, "AT": .german, "FR": .french,
        "ES": .spanish, "MX": .spanish, "AR": .spanish, "CO": .spanish, "CL": .spanish, "PE": .spanish,
    ]

    /// #952: the language Follow System shows. The first entry of `preferredLanguages` (device order) that names a
    /// supported language wins; bare `zh` is Traditional in Taiwan, Hong Kong and Macao. With none, the region
    /// decides (`languagesByRegion`), else English. Pure: never reads the process locale.
    public static func resolve(preferredLanguages: [String], regionCode: String?) -> AppLanguage {
        let region = regionCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        for code in preferredLanguages {
            let lower = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower == "zh", let region, traditionalRegions.contains(region) { return .traditionalChinese }
            if let language = supported(code) { return language }
        }
        if let region, let language = languagesByRegion[region] { return language }
        return .default
    }

    static let traditionalRegions: Set<String> = ["TW", "HK", "MO"]

    /// The language's own name, shown the same in every UI language so nobody gets stranded.
    public var endonym: String {
        switch self {
        case .english: "English"
        case .simplifiedChinese: "简体中文"
        case .traditionalChinese: "繁體中文"
        case .japanese: "日本語"
        case .korean: "한국어"
        case .german: "Deutsch"
        case .french: "Français"
        case .spanish: "Español"
        }
    }

    public var locale: Locale { Locale(identifier: rawValue) }
}

/// #952: what Settings › General › Language holds. Follow System is the default (unset or `system` stored); an
/// explicit pick overrides it.
public enum AppLanguageSelection: Equatable, Hashable, Sendable {
    case system
    case explicit(AppLanguage)

    public static let `default`: AppLanguageSelection = .system
    /// The stored value of Follow System (`flutter.shinphony.appLanguage.v1`).
    public static let systemCode = "system"

    /// Follow System first, then every language (the picker's rows).
    public static var allOptions: [AppLanguageSelection] { [.system] + AppLanguage.allCases.map { .explicit($0) } }

    /// nil, empty, `system` or a language Shinphony does not ship read as Follow System.
    public init(storedCode raw: String?) {
        guard let raw, raw.trimmingCharacters(in: .whitespacesAndNewlines) != Self.systemCode,
              let language = AppLanguage.supported(raw) else {
            self = .system
            return
        }
        self = .explicit(language)
    }

    public var storedCode: String {
        switch self {
        case .system: Self.systemCode
        case let .explicit(language): language.rawValue
        }
    }

    /// The language this selection shows when the device resolves to `system`.
    public func resolved(system: AppLanguage) -> AppLanguage {
        switch self {
        case .system: system
        case let .explicit(language): language
        }
    }
}

public extension Notification.Name {
    /// Posted on the main thread with the new `AppLanguage` as the object after the UI language changed.
    static let shinLanguageDidChange = Notification.Name("net.potafree.shinphony.languageDidChange")
}
