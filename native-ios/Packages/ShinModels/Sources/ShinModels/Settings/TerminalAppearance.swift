import Foundation
import ShinL10n

/// The four Nerd Fonts bundled in `TerminalRenderer/Fonts/Resources`, in picker order.
public enum TerminalBundledFont: String, Equatable, Hashable, Sendable, CaseIterable {
    case jetBrainsMono = "JetBrains Mono"
    case hack = "Hack"
    case mesloLGS = "Meslo LGS"
    case firaCode = "Fira Code"

    /// A stored name; an unknown name is the default font.
    public init(name: String?) {
        self = name.flatMap(TerminalBundledFont.init(rawValue:)) ?? TerminalAppearance.defaultFontFamily
    }

    public var displayName: String { rawValue }

    /// The font file name (without `.ttf`) in the renderer's resources.
    public var resourceName: String {
        switch self {
        case .jetBrainsMono: return "JetBrainsMonoNerdFont-Regular"
        case .hack: return "HackNerdFont-Regular"
        case .mesloLGS: return "MesloLGSNerdFont-Regular"
        case .firaCode: return "FiraCodeNerdFont-Regular"
        }
    }

    public var rendererFamily: TerminalFontFamily {
        switch self {
        case .jetBrainsMono: return .jetBrainsMono
        case .hack: return .hack
        case .mesloLGS: return .meslo
        case .firaCode: return .firaCode
        }
    }
}

public enum TerminalCursorStyle: String, Equatable, Hashable, Sendable, CaseIterable {
    case block
    case bar
    case underline

    public var title: String {
        switch self {
        case .block: return L10n.Models.cursorBlock
        case .bar: return L10n.Models.cursorBar
        case .underline: return L10n.Models.cursorUnderline
        }
    }
}

/// The terminal colour palette chosen in Settings ▸ Terminal ▸ Colors (#721). `automatic` follows the App's
/// Dark/Light appearance (Shinphony Dark / the light palette); the others are fixed palettes (ShinDesign
/// `ShinTerminalPaletteID`, same raw values). Raw values are persisted; never rename a case.
public enum TerminalPaletteChoice: String, Equatable, Hashable, Sendable, CaseIterable {
    case automatic
    case shinphonyDark
    case nord
    case solarizedDark
    case solarizedLight
    case dracula
    case oneDark
    case gruvboxDark
    case tokyoNight
    case catppuccinMocha
    case catppuccinLatte
    case githubLight

    /// A stored name; an unknown name is `automatic`.
    public init(name: String?) {
        self = name.flatMap(TerminalPaletteChoice.init(rawValue:)) ?? .automatic
    }

    public var displayName: String {
        switch self {
        case .automatic: return L10n.Models.paletteAutomatic
        case .shinphonyDark: return "Shinphony Dark"
        case .nord: return "Nord"
        case .solarizedDark: return "Solarized Dark"
        case .solarizedLight: return "Solarized Light"
        case .dracula: return "Dracula"
        case .oneDark: return "One Dark"
        case .gruvboxDark: return "Gruvbox Dark"
        case .tokyoNight: return "Tokyo Night"
        case .catppuccinMocha: return "Catppuccin Mocha"
        case .catppuccinLatte: return "Catppuccin Latte"
        case .githubLight: return "GitHub Light"
        }
    }
}

/// The terminal font, size, cursor and colour palette chosen in Settings.
/// `fontSize` is always within 9…24 pt in 0.5 pt steps.
public struct TerminalAppearance: Equatable, Hashable, Sendable {
    public static let defaultFontFamily: TerminalBundledFont = .jetBrainsMono
    public static let defaultFontSize: Double = 13
    public static let fontSizeRange: ClosedRange<Double> = 9 ... 24
    public static let fontSizeStep: Double = 0.5
    public static let `default` = TerminalAppearance()

    public var fontFamily: TerminalBundledFont
    public var fontSize: Double {
        get { storedFontSize }
        set { storedFontSize = Self.clampedFontSize(newValue) }
    }
    public var cursorStyle: TerminalCursorStyle
    public var cursorBlink: Bool
    public var palette: TerminalPaletteChoice
    private var storedFontSize: Double

    public init(
        fontFamily: TerminalBundledFont = TerminalAppearance.defaultFontFamily,
        fontSize: Double = TerminalAppearance.defaultFontSize,
        cursorStyle: TerminalCursorStyle = .block,
        cursorBlink: Bool = true,
        palette: TerminalPaletteChoice = .automatic
    ) {
        self.fontFamily = fontFamily
        storedFontSize = Self.clampedFontSize(fontSize)
        self.cursorStyle = cursorStyle
        self.cursorBlink = cursorBlink
        self.palette = palette
    }

    public static func clampedFontSize(_ value: Double) -> Double {
        guard value.isFinite else { return defaultFontSize }
        let stepped = (value / fontSizeStep).rounded() * fontSizeStep
        return min(max(stepped, fontSizeRange.lowerBound), fontSizeRange.upperBound)
    }
}

extension TerminalAppearance: Codable {
    private enum CodingKeys: String, CodingKey {
        case fontFamily, fontSize, cursorStyle, cursorBlink, palette
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let family = (try? container.decodeIfPresent(String.self, forKey: .fontFamily)) ?? nil
        let size = (try? container.decodeIfPresent(Double.self, forKey: .fontSize)) ?? nil
        let cursor = (try? container.decodeIfPresent(String.self, forKey: .cursorStyle)) ?? nil
        let blink = (try? container.decodeIfPresent(Bool.self, forKey: .cursorBlink)) ?? nil
        let palette = (try? container.decodeIfPresent(String.self, forKey: .palette)) ?? nil
        self.init(
            fontFamily: TerminalBundledFont(name: family),
            fontSize: size ?? Self.defaultFontSize,
            cursorStyle: cursor.flatMap(TerminalCursorStyle.init(rawValue:)) ?? .block,
            cursorBlink: blink ?? true,
            palette: TerminalPaletteChoice(name: palette)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(fontFamily.rawValue, forKey: .fontFamily)
        try container.encode(fontSize, forKey: .fontSize)
        try container.encode(cursorStyle.rawValue, forKey: .cursorStyle)
        try container.encode(cursorBlink, forKey: .cursorBlink)
        try container.encode(palette.rawValue, forKey: .palette)
    }
}

// MARK: - Migration from the Flutter app (U12/U13, #721)

extension TerminalAppearance {
    /// The first native appearance for a Flutter install, from the values 1.2.11 used to draw the terminal:
    /// the U13 `terminalAppearanceSettings.v1` (size, family, preset) and the U12 workspace theme
    /// (`workspaceTheme.v1`, `systemWorkspaceThemes.v1`), which won over the U13 preset when set.
    /// Reads only; the caller never writes a Flutter key.
    public static func migrated(
        terminalSettings: TerminalAppearanceSettings?, workspaceTheme: String?, systemThemes: SystemWorkspaceThemes?
    ) -> TerminalAppearance {
        var appearance = TerminalAppearance()
        if let terminalSettings {
            appearance.fontSize = terminalSettings.fontSize
            appearance.fontFamily = Self.bundledFont(for: terminalSettings.fontFamily)
        }
        appearance.palette = migratedPalette(
            preset: terminalSettings?.theme, workspaceTheme: workspaceTheme, systemThemes: systemThemes)
        return appearance
    }

    /// 1.2.11 drew the terminal with the resolved workspace theme when there was one (following the system pair,
    /// else the pinned theme) and fell back to the U13 preset. Following the system maps to Automatic; a name native
    /// does not offer (Light Modern, the Dark/Light/Green presets, unknown) maps to Automatic.
    static func migratedPalette(
        preset: TerminalColorTheme?, workspaceTheme: String?, systemThemes: SystemWorkspaceThemes?
    ) -> TerminalPaletteChoice {
        if systemThemes?.enabled == true { return .automatic }
        if let workspaceTheme {
            switch WorkspaceTheme.byName(workspaceTheme) {
            case .nord: return .nord
            case .shinphonyDark: return .shinphonyDark
            case .solarizedLight: return .solarizedLight
            case .lightModern, nil: return .automatic
            }
        }
        return preset == .solarizedDark ? .solarizedDark : .automatic
    }

    /// The Flutter family as a bundled native font; the system monospace face maps to the default font.
    static func bundledFont(for family: TerminalFontFamily) -> TerminalBundledFont {
        switch family {
        case .system, .jetBrainsMono: return .jetBrainsMono
        case .meslo: return .mesloLGS
        case .firaCode: return .firaCode
        case .hack: return .hack
        }
    }
}
