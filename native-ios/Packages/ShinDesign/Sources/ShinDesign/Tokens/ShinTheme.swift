import Foundation

/// The terminal palette: background, foreground, cursor, selection and the 16 ANSI colours, plus search highlights.
public struct ShinTerminalPalette: Sendable, Hashable {
    public var background: ShinColor
    public var foreground: ShinColor
    public var cursor: ShinColor
    public var selection: ShinColor
    /// The 16 ANSI colours in terminal order (black through brightWhite).
    public var ansi: [ShinColor]
    public var searchHitBackground: ShinColor
    public var searchHitBackgroundCurrent: ShinColor
    public var searchHitForeground: ShinColor

    public init(
        background: ShinColor, foreground: ShinColor, cursor: ShinColor, selection: ShinColor,
        ansi: [ShinColor], searchHitBackground: ShinColor, searchHitBackgroundCurrent: ShinColor,
        searchHitForeground: ShinColor
    ) {
        self.background = background
        self.foreground = foreground
        self.cursor = cursor
        self.selection = selection
        self.ansi = ansi
        self.searchHitBackground = searchHitBackground
        self.searchHitBackgroundCurrent = searchHitBackgroundCurrent
        self.searchHitForeground = searchHitForeground
    }

    /// The 256-colour palette: the 16 theme colours (white repeated at 15), the 6x6x6 cube, then 24 greys.
    public func palette256() -> [ShinColor] {
        var out: [ShinColor] = []
        out.reserveCapacity(256)
        out.append(contentsOf: ansi.prefix(15))
        out.append(ansi.count > 7 ? ansi[7] : (ansi.last ?? .black))
        let levels: [Double] = [0, 95, 135, 175, 215, 255]
        for r in levels {
            for g in levels {
                for b in levels {
                    out.append(ShinColor(red: r, green: g, blue: b))
                }
            }
        }
        for i in 0..<24 {
            let v = 8.0 + Double(i) * 10.0
            out.append(ShinColor(red: v, green: v, blue: v))
        }
        return out
    }
}

/// Derives the terminal selection tint: the accent at 28% alpha over the background, stepped down to the
/// faintest alpha that is still visible (1.25:1 against the background) while the foreground stays readable.
public enum ShinSelectionTint {
    public static func terminal(accent: ShinColor, foreground: ShinColor, background: ShinColor) -> ShinColor {
        var faintestVisible: ShinColor?
        for step in stride(from: 28, through: 10, by: -1) {
            let tint = accent.withAlpha(Double(step) / 100)
            let tinted = tint.composited(over: background)
            if tinted.contrast(with: background) < 1.25 { continue }
            faintestVisible = tint
            if foreground.contrast(with: tinted) >= 4.5 { return tint }
        }
        return faintestVisible ?? accent.withAlpha(0.1)
    }
}

/// Every colour role of one theme. Canvas is content; frame is all chrome as one area; raised is overlays and inputs.
public struct ShinTheme: Sendable, Hashable {
    public var canvas: ShinColor
    public var frame: ShinColor
    public var raised: ShinColor
    public var hairline: ShinColor
    public var border: ShinColor
    public var text: ShinColor
    public var textSecondary: ShinColor
    /// Secondary text at 80% alpha; composite over the surface it sits on before measuring contrast.
    public var textTertiary: ShinColor
    public var accent: ShinColor
    public var accentSubtle: ShinColor
    public var success: ShinColor
    public var warning: ShinColor
    public var danger: ShinColor
    public var info: ShinColor
    public var conflict: ShinColor
    /// The colour for UI error text; may differ from the terminal ANSI red so error text reaches 4.5:1.
    public var error: ShinColor
    public var isDark: Bool
    public var isBuiltIn: Bool
    public var terminal: ShinTerminalPalette
    /// Controls inside a card (D3 `app-surface-raised`); terminal themes use `raised`.
    public var surfaceRaised: ShinColor
    /// Text and glyphs on an accent fill (D3 `app-on-accent`); terminal themes use `canvas`.
    public var onAccent: ShinColor
    /// iPad sidebar and split-view base (D3 `app-sidebar`); terminal themes use `frame`.
    public var sidebar: ShinColor
    /// The 0.5pt card outline (D3: Light `#E5E5E5`, Dark none); terminal themes use `hairline`.
    public var cardBorder: ShinColor
    /// True for the built-in App appearances (`appLight` / `appDark`): selection and switches are neutral.
    public var isAppAppearance: Bool

    init(
        canvas: ShinColor, frame: ShinColor, raised: ShinColor, hairline: ShinColor, border: ShinColor,
        text: ShinColor, textSecondary: ShinColor, textTertiary: ShinColor, accent: ShinColor,
        accentSubtle: ShinColor, success: ShinColor, warning: ShinColor, danger: ShinColor,
        info: ShinColor, conflict: ShinColor, error: ShinColor, isDark: Bool, isBuiltIn: Bool,
        terminal: ShinTerminalPalette, surfaceRaised: ShinColor? = nil, onAccent: ShinColor? = nil,
        sidebar: ShinColor? = nil, cardBorder: ShinColor? = nil, isAppAppearance: Bool = false
    ) {
        self.canvas = canvas
        self.frame = frame
        self.raised = raised
        self.hairline = hairline
        self.border = border
        self.text = text
        self.textSecondary = textSecondary
        self.textTertiary = textTertiary
        self.accent = accent
        self.accentSubtle = accentSubtle
        self.success = success
        self.warning = warning
        self.danger = danger
        self.info = info
        self.conflict = conflict
        self.error = error
        self.isDark = isDark
        self.isBuiltIn = isBuiltIn
        self.terminal = terminal
        self.surfaceRaised = surfaceRaised ?? raised
        self.onAccent = onAccent ?? canvas
        self.sidebar = sidebar ?? frame
        self.cardBorder = cardBorder ?? hairline
        self.isAppAppearance = isAppAppearance
    }

    /// The selected fill: surface-raised in the App appearances (D3), else derived (see `ShinColor.selectionFill`).
    public var selectedSurface: ShinColor {
        isAppAppearance ? surfaceRaised : ShinColor.selectionFill(text: text, frame: frame, raised: raised)
    }

    /// The switch's on track: the text colour in the App appearances (D3, no hue), the accent in terminal themes.
    public var switchOnTint: ShinColor {
        isAppAppearance ? text : accent
    }

    /// Pointer hover fill: raised plus 4% of the text colour.
    public var hoverFill: ShinColor {
        text.withAlpha(0.04).composited(over: raised)
    }

    /// Disabled text colour: the text colour at 38% alpha.
    public var disabledText: ShinColor {
        text.withAlpha(0.38)
    }

    /// The surface a disabled primary button draws (#776): the neutral control fill, never the accent (a faded
    /// accent reads as an enabled button and, in App Light, white-on-white disappears).
    public var disabledSurface: ShinColor { raised }

    /// The label of a disabled button on `disabledSurface`: App tertiary, which Design D3 states is 4.64:1 on
    /// `#F4F4F4` and 4.51:1 on `#3A3A3A` (>= 3:1 in both appearances); terminal themes use secondary.
    public var disabledLabel: ShinColor { isAppAppearance ? textTertiary : textSecondary }

    /// The terminal selection tint for this theme.
    public var selectionTint: ShinColor {
        ShinSelectionTint.terminal(accent: accent, foreground: text, background: canvas)
    }

    /// The five automatic server identity colours (cool hues only, never status colours).
    public static let automaticIdentityColors: [ShinColor] = [
        ShinColor(css: "#8caaee")!, ShinColor(css: "#ca9ee6")!, ShinColor(css: "#81c8be")!,
        ShinColor(css: "#99d1db")!, ShinColor(css: "#a5adce")!,
    ]

    /// The automatic identity colour for a seed (server id, host, port), FNV-1a over the seed bytes.
    public static func automaticIdentityColor(seed: String) -> ShinColor {
        var hash: UInt32 = 0x811C9DC5
        for byte in seed.utf8 {
            hash ^= UInt32(byte)
            hash = (hash &* 0x01000193) & 0x7FFF_FFFF
        }
        return automaticIdentityColors[Int(hash % UInt32(automaticIdentityColors.count))]
    }
}

extension ShinTheme {
    static func fromPalette(id: ShinThemeID, ui: [ShinColor], ansi: [ShinColor], uiError: ShinColor?) -> ShinTheme {
        let canvas = ui[0]
        let frame = ui[1]
        let raised = id.isDark ? ui[2] : canvas.lerped(to: .white, t: 0.55)
        let hairline = ui[3].withAlpha(id.isDark ? 0.08 : 0.12)
        let danger = uiError ?? ansi[1]
        let terminal = ShinTerminalPalette(
            background: canvas, foreground: ui[3], cursor: ui[6],
            selection: ShinSelectionTint.terminal(accent: ui[6], foreground: ui[3], background: canvas),
            ansi: ansi,
            searchHitBackground: ShinColor(css: "#ffd33d")!,
            searchHitBackgroundCurrent: ShinColor(css: "#fb8500")!,
            searchHitForeground: ShinColor(css: "#101211")!
        )
        return ShinTheme(
            canvas: canvas, frame: frame, raised: raised, hairline: hairline, border: ui[5],
            text: ui[3], textSecondary: ui[4], textTertiary: ui[4].withAlpha(0.8),
            accent: ui[6], accentSubtle: ui[7],
            success: ansi[2], warning: ansi[3], danger: danger, info: ui[6], conflict: ansi[5],
            error: danger, isDark: id.isDark, isBuiltIn: id.isBuiltIn, terminal: terminal
        )
    }

    /// Shinphony Dark, the default theme.
    public static let shinphonyDark = ShinTheme.fromPalette(
        id: .shinphonyDark,
        ui: ["#101211", "#151716", "#1c1f1d", "#e4e8e5", "#b1bbb4", "#303831", "#80c69a", "#354c3d"].map { ShinColor(css: $0)! },
        ansi: ["#171b18", "#e78284", "#a6d189", "#e5c890", "#8caaee", "#ca9ee6", "#81c8be", "#d8e2da", "#858d87", "#ea999c", "#b5df9b", "#f1d99b", "#a4bdf5", "#d7b5ef", "#99ded3", "#f4f7f4"].map { ShinColor(css: $0)! },
        uiError: nil
    )

    /// Nord, the secondary dark theme.
    public static let nord = ShinTheme.fromPalette(
        id: .nord,
        ui: ["#2e3440", "#333b49", "#3b4252", "#eceff4", "#b6bfce", "#4c566a", "#88c0d0", "#434c5e"].map { ShinColor(css: $0)! },
        ansi: ["#3b4252", "#bf616a", "#a3be8c", "#ebcb8b", "#81a1c1", "#b48ead", "#88c0d0", "#e5e9f0", "#708098", "#bf616a", "#a3be8c", "#ebcb8b", "#81a1c1", "#b48ead", "#8fbcbb", "#eceff4"].map { ShinColor(css: $0)! },
        uiError: ShinColor(css: "#e9a4ac")!
    )

    /// Solarized Light, the only built-in light theme.
    public static let solarizedLight = ShinTheme.fromPalette(
        id: .solarizedLight,
        ui: ["#fdf6e3", "#eee8d5", "#e7dfc9", "#4c6168", "#51656d", "#d6cfbb", "#206889", "#dce8df"].map { ShinColor(css: $0)! },
        ansi: ["#073642", "#dc322f", "#647500", "#916d00", "#268bd2", "#d33682", "#16877e", "#657b83", "#586e75", "#cb4b16", "#647500", "#916d00", "#267ca3", "#6c71c4", "#16877e", "#073642"].map { ShinColor(css: $0)! },
        uiError: ShinColor(css: "#c12b29")!
    )

    /// VS Code Light Modern, kept loadable for saved preferences but no longer offered.
    public static let lightModern = ShinTheme.fromPalette(
        id: .lightModern,
        ui: ["#ffffff", "#f8f8f8", "#f0f0f0", "#3b3b3b", "#616161", "#e5e5e5", "#005fb8", "#dbeafa"].map { ShinColor(css: $0)! },
        ansi: ["#000000", "#cd3131", "#107c10", "#795e26", "#0451a5", "#bc05bc", "#0598bc", "#555555", "#666666", "#a31515", "#107c10", "#795e26", "#0451a5", "#7a3e9d", "#087e8b", "#3b3b3b"].map { ShinColor(css: $0)! },
        uiError: nil
    )
}

// MARK: - App appearances (DESIGN.md "Native iOS 2026" D3)

extension ShinTheme {
    /// D3 field mapping for App appearances: `canvas` = `frame` = app-background, `sidebar` = app-sidebar,
    /// `raised` = app-surface (cards, rows; Light outlines it with `cardBorder`), `surfaceRaised` =
    /// app-surface-raised (controls, inputs, selection),
    /// `onAccent` = app-on-accent. `terminal` carries the user's terminal palette; only terminal renderers read it.
    static func appAppearance(dark: Bool, terminal: ShinTerminalPalette) -> ShinTheme {
        // D3 revised 2026-12-15: monochrome (ChatGPT-like), no brand hue; the accent is the inverse of the page.
        // Dark tertiary #A3A3A3 and Light warning #A35600 keep every text/status pair >= 4.5:1 on surface-raised.
        func c(_ css: String) -> ShinColor { ShinColor(css: css)! }
        if dark {
            let canvas = c("#212121")
            let surface = c("#2F2F2F")
            let accent = c("#FFFFFF")
            let danger = c("#FF8A80")
            return ShinTheme(
                canvas: canvas, frame: canvas, raised: surface,
                hairline: ShinColor.white.withAlpha(0.10), border: c("#4A4A4A"),
                text: c("#ECECEC"), textSecondary: c("#B4B4B4"), textTertiary: c("#A3A3A3"),
                accent: accent, accentSubtle: accent.withAlpha(0.10).composited(over: surface),
                success: c("#30D158"), warning: c("#F0B455"), danger: danger, info: accent,
                conflict: c("#DA8FFF"), error: danger, isDark: true, isBuiltIn: true, terminal: terminal,
                surfaceRaised: c("#3A3A3A"), onAccent: c("#0D0D0D"),
                sidebar: c("#171717"), cardBorder: .transparent, isAppAppearance: true
            )
        }
        let canvas = c("#FFFFFF")
        let accent = c("#0D0D0D")
        let danger = c("#C62828")
        let line = c("#E5E5E5")
        return ShinTheme(
            canvas: canvas, frame: canvas, raised: canvas,
            hairline: line, border: c("#C9C9C9"),
            text: c("#0D0D0D"), textSecondary: c("#5D5D5D"), textTertiary: c("#6E6E6E"),
            accent: accent, accentSubtle: accent.withAlpha(0.06).composited(over: canvas),
            success: c("#1F7A35"), warning: c("#A35600"), danger: danger, info: accent,
            conflict: c("#8944AB"), error: danger, isDark: false, isBuiltIn: true, terminal: terminal,
            surfaceRaised: c("#F4F4F4"), onAccent: c("#FFFFFF"),
            sidebar: c("#F9F9F9"), cardBorder: line, isAppAppearance: true
        )
    }

    /// App appearance Light with its default terminal palette (VS Code Light Modern).
    public static let appLight = appAppearance(dark: false, terminal: ShinTheme.lightModern.terminal)

    /// App appearance Dark with its default terminal palette (Shinphony Dark).
    public static let appDark = appAppearance(dark: true, terminal: ShinTheme.shinphonyDark.terminal)

    /// This theme with another terminal palette; every UI colour is kept.
    public func withTerminal(_ palette: ShinTerminalPalette) -> ShinTheme {
        var copy = self
        copy.terminal = palette
        return copy
    }
}

extension ShinTheme {
    /// DESIGN D3 grouped page (grouped page): the page behind an `.insetGrouped` list or form. The canvas, unless the cards'
    /// raised surface is the canvas itself (App Light), where the borderless white cards sit on surface-raised grey.
    public var groupedListBackground: ShinColor { raised == canvas ? surfaceRaised : canvas }

    /// DESIGN D3 grouped page: an input inside a grouped card. App Light = the white background (with a hairline),
    /// not grey; otherwise surface-raised on the raised card.
    public var groupedFieldBackground: ShinColor { raised == canvas ? canvas : surfaceRaised }
}

/// The App appearance (D3): the light or dark UI for every non-terminal surface, independent of the terminal
/// palette. A separate type from `ShinThemeID` so persisted terminal theme names and pickers stay unchanged.
public enum ShinAppAppearance: String, CaseIterable, Sendable {
    case light
    case dark

    public init(dark: Bool) {
        self = dark ? .dark : .light
    }

    public var isDark: Bool { self == .dark }

    /// The terminal palette that keeps terminals looking as they did: Shinphony Dark in Dark, Light Modern in Light.
    public var defaultTerminal: ShinTerminalPalette {
        isDark ? ShinTheme.shinphonyDark.terminal : ShinTheme.lightModern.terminal
    }

    /// The App appearance theme carrying `terminal` (default: `defaultTerminal`).
    public func theme(terminal: ShinTerminalPalette? = nil) -> ShinTheme {
        let base = isDark ? ShinTheme.appDark : ShinTheme.appLight
        guard let terminal else { return base }
        return base.withTerminal(terminal)
    }
}

/// A workspace theme by its persisted name.
public enum ShinThemeID: String, CaseIterable, Sendable {
    case lightModern
    case solarizedLight
    case shinphonyDark
    case nord

    public var label: String {
        switch self {
        case .lightModern: "VS Code Light Modern"
        case .solarizedLight: "Solarized Light"
        case .shinphonyDark: "Shinphony Dark"
        case .nord: "Nord"
        }
    }

    public var isDark: Bool { self == .shinphonyDark || self == .nord }

    /// Built-in choices; Light Modern stays loadable but is not offered.
    public var isBuiltIn: Bool { self != .lightModern }

    public var theme: ShinTheme {
        switch self {
        case .lightModern: .lightModern
        case .solarizedLight: .solarizedLight
        case .shinphonyDark: .shinphonyDark
        case .nord: .nord
        }
    }

    /// The three built-in themes.
    public static var builtIns: [ShinThemeID] { [.shinphonyDark, .nord, .solarizedLight] }

    /// Looks up a theme by persisted name; unknown names (including nil) return nil.
    public static func byName(_ name: String?) -> ShinThemeID? {
        guard let name else { return nil }
        return allCases.first { $0.rawValue == name }
    }
}

/// The light/dark pair used when following the system. A dark palette never lands in the light slot.
public struct ShinSystemThemes: Sendable, Hashable {
    public var enabled: Bool
    public var light: ShinThemeID
    public var dark: ShinThemeID

    public init(enabled: Bool = false, light: ShinThemeID = .solarizedLight, dark: ShinThemeID = .shinphonyDark) {
        self.enabled = enabled
        self.light = light
        self.dark = dark
    }

    public func normalized() -> ShinSystemThemes {
        ShinSystemThemes(
            enabled: enabled,
            light: light.isDark ? .solarizedLight : light,
            dark: dark.isDark ? dark : .shinphonyDark
        )
    }
}

/// The user's theme choice: a manual theme, or follow-system with a light/dark pair. New installs start in Shinphony Dark.
public struct ShinThemeSelection: Sendable, Hashable {
    public var manual: ShinThemeID
    public var system: ShinSystemThemes

    public init(manual: ShinThemeID = .shinphonyDark, system: ShinSystemThemes = ShinSystemThemes()) {
        self.manual = manual
        self.system = system
    }

    /// Choosing a theme manually turns follow-system off.
    public mutating func setManual(_ theme: ShinThemeID) {
        manual = theme
        system.enabled = false
    }

    /// The active theme: the manual choice, or the system slot for the current brightness when following the system.
    public func resolve(dark: Bool) -> ShinTheme {
        if system.enabled {
            let pair = system.normalized()
            return (dark ? pair.dark : pair.light).theme
        }
        return manual.theme
    }
}
