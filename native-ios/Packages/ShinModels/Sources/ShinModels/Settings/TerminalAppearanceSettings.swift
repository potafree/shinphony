import Foundation
import ShinL10n

public enum TerminalColorTheme: String, Equatable, Sendable, Codable, CaseIterable {
    case system
    case dark
    case light
    case solarizedDark
    case green

    public var label: String {
        switch self {
        case .system: return L10n.Models.terminalThemeSystem
        case .dark: return L10n.Models.terminalThemeDark
        case .light: return L10n.Models.terminalThemeLight
        case .solarizedDark: return "Solarized"
        case .green: return L10n.Models.terminalThemeGreen
        }
    }

    public static func byName(_ name: String?) -> TerminalColorTheme {
        guard let name, let theme = TerminalColorTheme(rawValue: name) else { return .system }
        return theme
    }
}

public enum TerminalFontFamily: String, Equatable, Sendable, Codable, CaseIterable {
    case system
    case jetBrainsMono
    case meslo
    case firaCode
    case hack

    public var label: String {
        switch self {
        case .system: return L10n.Models.fontSystem
        case .jetBrainsMono: return "JetBrains Mono Nerd"
        case .meslo: return "Meslo LG Nerd"
        case .firaCode: return "Fira Code Nerd"
        case .hack: return "Hack Nerd"
        }
    }

    public var flutterFamily: String? {
        switch self {
        case .system: return nil
        case .jetBrainsMono: return "JetBrainsMonoNerd"
        case .meslo: return "MesloLGSNerd"
        case .firaCode: return "FiraCodeNerd"
        case .hack: return "HackNerd"
        }
    }

    public static func byName(_ name: String?) -> TerminalFontFamily {
        guard let name, let family = TerminalFontFamily(rawValue: name) else { return .system }
        return family
    }
}

public struct TerminalAppearanceSettings: Equatable, Sendable {
    public var theme: TerminalColorTheme
    public var fontSize: Double
    public var fontFamily: TerminalFontFamily
    public var displayFrameRate: Int

    public init(
        theme: TerminalColorTheme = .system,
        fontSize: Double = TerminalAppearanceSettings.defaultFontSize,
        fontFamily: TerminalFontFamily = .system,
        displayFrameRate: Int = TerminalAppearanceSettings.defaultDisplayFrameRate
    ) {
        self.theme = theme
        self.fontSize = fontSize
        self.fontFamily = fontFamily
        self.displayFrameRate = displayFrameRate
    }

    public static let minFontSize: Double = 8.0
    public static let maxFontSize: Double = 32.0
    public static let defaultFontSize: Double = 13.0
    public static let defaultDisplayFrameRate = 30
    public static let displayFrameRateOptions = [15, 20, 30, 60]

    public static func normalizeDisplayFrameRate(_ value: Int) -> Int {
        return displayFrameRateOptions.contains(value) ? value : defaultDisplayFrameRate
    }

    public func normalized() -> TerminalAppearanceSettings {
        return TerminalAppearanceSettings(
            theme: theme,
            fontSize: min(max(fontSize, Self.minFontSize), Self.maxFontSize),
            fontFamily: fontFamily,
            displayFrameRate: Self.normalizeDisplayFrameRate(displayFrameRate)
        )
    }

    public func copyWith(
        theme: TerminalColorTheme? = nil,
        fontSize: Double? = nil,
        fontFamily: TerminalFontFamily? = nil,
        displayFrameRate: Int? = nil
    ) -> TerminalAppearanceSettings {
        return TerminalAppearanceSettings(
            theme: theme ?? self.theme,
            fontSize: fontSize ?? self.fontSize,
            fontFamily: fontFamily ?? self.fontFamily,
            displayFrameRate: displayFrameRate ?? self.displayFrameRate
        ).normalized()
    }
}

extension TerminalAppearanceSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case theme
        case fontSize
        case fontFamily
        case displayFrameRate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let themeName = try? container.decodeIfPresent(String.self, forKey: .theme)
        let rawFontSize = (try? container.decodeIfPresent(Double.self, forKey: .fontSize)) ?? nil
        let familyName = try? container.decodeIfPresent(String.self, forKey: .fontFamily)
        let rawFrameRate = ((try? container.decodeIfPresent(Int.self, forKey: .displayFrameRate)) ?? nil)
            ?? ((try? container.decodeIfPresent(Double.self, forKey: .displayFrameRate)) ?? nil).map { Int($0) }
        let value = TerminalAppearanceSettings(
            theme: TerminalColorTheme.byName(themeName ?? nil),
            fontSize: rawFontSize ?? Self.defaultFontSize,
            fontFamily: TerminalFontFamily.byName(familyName ?? nil),
            displayFrameRate: rawFrameRate ?? Self.defaultDisplayFrameRate
        ).normalized()
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let normalized = normalized()
        try container.encode(theme.rawValue, forKey: .theme)
        try container.encode(normalized.fontSize, forKey: .fontSize)
        try container.encode(fontFamily.rawValue, forKey: .fontFamily)
        try container.encode(normalized.displayFrameRate, forKey: .displayFrameRate)
    }
}
