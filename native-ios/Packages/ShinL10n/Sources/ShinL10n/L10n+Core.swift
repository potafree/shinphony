import Foundation

/// Typed strings, grouped by domain (#906). Raw keys stay inside this package.
public enum L10n {
    public enum Common {
        public static var done: String { ShinL10n.tr("common.done", fallback: "Done") }
        public static var cancel: String { ShinL10n.tr("common.cancel", fallback: "Cancel") }
        public static var close: String { ShinL10n.tr("common.close", fallback: "Close") }
        public static var selected: String { ShinL10n.tr("common.selected", fallback: "Selected") }
    }

    public enum Settings {
        public static var title: String { ShinL10n.tr("settings.title", fallback: "Settings") }
        public static var language: String { ShinL10n.tr("settings.language", fallback: "Language") }
        public static var languageFooter: String {
            ShinL10n.tr(
                "settings.language.footer",
                fallback: "Updates the app interface immediately. Active terminal sessions and remote shells stay connected.")
        }

        /// #952: the Language picker's first row.
        public static var followSystem: String {
            ShinL10n.tr("settings.language.followSystem", fallback: "Follow System")
        }

        /// The name of `language` in the active UI language ("Simplified Chinese" in English, "简体中文" in zh-Hans).
        public static func languageExonym(_ language: AppLanguage) -> String {
            switch language {
            case .english: ShinL10n.tr("settings.language.name.en", fallback: "English")
            case .simplifiedChinese: ShinL10n.tr("settings.language.name.zh-Hans", fallback: "Simplified Chinese")
            case .traditionalChinese: ShinL10n.tr("settings.language.name.zh-Hant", fallback: "Traditional Chinese")
            case .japanese: ShinL10n.tr("settings.language.name.ja", fallback: "Japanese")
            case .korean: ShinL10n.tr("settings.language.name.ko", fallback: "Korean")
            case .german: ShinL10n.tr("settings.language.name.de", fallback: "German")
            case .french: ShinL10n.tr("settings.language.name.fr", fallback: "French")
            case .spanish: ShinL10n.tr("settings.language.name.es", fallback: "Spanish")
            }
        }
    }

    /// Every key PR 1 defines; the catalog test checks each one in every language.
    static let coreKeys = [
        "common.done", "common.cancel", "common.close", "common.selected",
        "settings.title", "settings.language", "settings.language.footer",
        "settings.language.name.en", "settings.language.name.zh-Hans", "settings.language.name.zh-Hant",
        "settings.language.name.ja", "settings.language.name.ko", "settings.language.name.de",
        "settings.language.name.fr", "settings.language.name.es",
    ]
}
