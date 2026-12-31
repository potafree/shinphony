import Foundation

/// The terminal colour palettes offered in Settings ▸ Terminal ▸ Colors (#721). Terminal only: the App chrome keeps
/// following the system Light/Dark appearance (D3). Raw values are persisted; never rename a case.
public enum ShinTerminalPaletteID: String, CaseIterable, Sendable {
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

    public var label: String {
        switch self {
        case .shinphonyDark: "Shinphony Dark"
        case .nord: "Nord"
        case .solarizedDark: "Solarized Dark"
        case .solarizedLight: "Solarized Light"
        case .dracula: "Dracula"
        case .oneDark: "One Dark"
        case .gruvboxDark: "Gruvbox Dark"
        case .tokyoNight: "Tokyo Night"
        case .catppuccinMocha: "Catppuccin Mocha"
        case .catppuccinLatte: "Catppuccin Latte"
        case .githubLight: "GitHub Light"
        }
    }

    public var isDark: Bool { palette.background.luminance < 0.2 }

    public var palette: ShinTerminalPalette {
        switch self {
        // The three palettes the Flutter app shipped as workspace themes keep their exact colours, so a migrated
        // terminal looks the same as before (U12).
        case .shinphonyDark: ShinTheme.shinphonyDark.terminal
        case .nord: ShinTheme.nord.terminal
        case .solarizedLight: ShinTheme.solarizedLight.terminal
        case .solarizedDark: ShinTerminalPalettes.solarizedDark
        case .dracula: ShinTerminalPalettes.dracula
        case .oneDark: ShinTerminalPalettes.oneDark
        case .gruvboxDark: ShinTerminalPalettes.gruvboxDark
        case .tokyoNight: ShinTerminalPalettes.tokyoNight
        case .catppuccinMocha: ShinTerminalPalettes.catppuccinMocha
        case .catppuccinLatte: ShinTerminalPalettes.catppuccinLatte
        case .githubLight: ShinTerminalPalettes.githubLight
        }
    }
}

/// The published upstream colours of each palette: background, foreground, cursor and the 16 ANSI colours
/// (black, red, green, yellow, blue, magenta, cyan, white, then the bright eight). The selection is derived with
/// `ShinSelectionTint` from the palette's blue, so selected text stays readable in every palette.
enum ShinTerminalPalettes {
    static func make(background: String, foreground: String, cursor: String, ansi: [String]) -> ShinTerminalPalette {
        precondition(ansi.count == 16)
        let bg = ShinColor(css: background)!
        let fg = ShinColor(css: foreground)!
        let colours = ansi.map { ShinColor(css: $0)! }
        return ShinTerminalPalette(
            background: bg, foreground: fg, cursor: ShinColor(css: cursor)!,
            selection: ShinSelectionTint.terminal(accent: colours[4], foreground: fg, background: bg),
            ansi: colours,
            searchHitBackground: ShinColor(css: "#ffd33d")!,
            searchHitBackgroundCurrent: ShinColor(css: "#fb8500")!,
            searchHitForeground: ShinColor(css: "#101211")!
        )
    }

    // Solarized Dark — Ethan Schoonover, https://ethanschoonover.com/solarized/ (MIT License).
    // The canonical 16-colour terminal mapping (bright slots carry the base tones).
    static let solarizedDark = make(
        background: "#002b36", foreground: "#839496", cursor: "#93a1a1",
        ansi: ["#073642", "#dc322f", "#859900", "#b58900", "#268bd2", "#d33682", "#2aa198", "#eee8d5",
               "#002b36", "#cb4b16", "#586e75", "#657b83", "#839496", "#6c71c4", "#93a1a1", "#fdf6e3"])

    // Dracula — https://draculatheme.com/contribute (spec, terminal ANSI table) (MIT License).
    static let dracula = make(
        background: "#282a36", foreground: "#f8f8f2", cursor: "#f8f8f2",
        ansi: ["#21222c", "#ff5555", "#50fa7b", "#f1fa8c", "#bd93f9", "#ff79c6", "#8be9fd", "#f8f8f2",
               "#6272a4", "#ff6e6e", "#69ff94", "#ffffa5", "#d6acff", "#ff92df", "#a4ffff", "#ffffff"])

    // One Dark — Atom One Dark, terminal colours from joshdick/onedark.vim,
    // https://github.com/joshdick/onedark.vim (MIT License). Cursor: Atom One Dark's #528bff.
    static let oneDark = make(
        background: "#282c34", foreground: "#abb2bf", cursor: "#528bff",
        ansi: ["#282c34", "#e06c75", "#98c379", "#e5c07b", "#61afef", "#c678dd", "#56b6c2", "#abb2bf",
               "#5c6370", "#e06c75", "#98c379", "#d19a66", "#61afef", "#c678dd", "#56b6c2", "#ffffff"])

    // Gruvbox Dark (medium) — Pavel Pertsev, https://github.com/morhetz/gruvbox (MIT License).
    static let gruvboxDark = make(
        background: "#282828", foreground: "#ebdbb2", cursor: "#ebdbb2",
        ansi: ["#282828", "#cc241d", "#98971a", "#d79921", "#458588", "#b16286", "#689d6a", "#a89984",
               "#928374", "#fb4934", "#b8bb26", "#fabd2f", "#83a598", "#d3869b", "#8ec07c", "#ebdbb2"])

    // Tokyo Night (night) — folke, https://github.com/folke/tokyonight.nvim extras (Apache License 2.0).
    static let tokyoNight = make(
        background: "#1a1b26", foreground: "#c0caf5", cursor: "#c0caf5",
        ansi: ["#15161e", "#f7768e", "#9ece6a", "#e0af68", "#7aa2f7", "#bb9af7", "#7dcfff", "#a9b1d6",
               "#414868", "#f7768e", "#9ece6a", "#e0af68", "#7aa2f7", "#bb9af7", "#7dcfff", "#c0caf5"])

    // Catppuccin Mocha — https://github.com/catppuccin/catppuccin (palette), terminal mapping of
    // catppuccin/kitty (MIT License).
    static let catppuccinMocha = make(
        background: "#1e1e2e", foreground: "#cdd6f4", cursor: "#f5e0dc",
        ansi: ["#45475a", "#f38ba8", "#a6e3a1", "#f9e2af", "#89b4fa", "#f5c2e7", "#94e2d5", "#bac2de",
               "#585b70", "#f38ba8", "#a6e3a1", "#f9e2af", "#89b4fa", "#f5c2e7", "#94e2d5", "#a6adc8"])

    // Catppuccin Latte — https://github.com/catppuccin/catppuccin (palette), terminal mapping of
    // catppuccin/kitty (MIT License).
    static let catppuccinLatte = make(
        background: "#eff1f5", foreground: "#4c4f69", cursor: "#dc8a78",
        ansi: ["#5c5f77", "#d20f39", "#40a02b", "#df8e1d", "#1e66f5", "#ea76cb", "#179299", "#acb0be",
               "#6c6f85", "#d20f39", "#40a02b", "#df8e1d", "#1e66f5", "#ea76cb", "#179299", "#bcc0cc"])

    // GitHub Light (Light Default) — https://github.com/primer/github-vscode-theme, terminal.ansi* colours
    // (MIT License).
    static let githubLight = make(
        background: "#ffffff", foreground: "#1f2328", cursor: "#0969da",
        ansi: ["#24292f", "#cf222e", "#116329", "#4d2d00", "#0969da", "#8250df", "#1b7c83", "#6e7781",
               "#57606a", "#a40e26", "#1a7f37", "#633c01", "#218bff", "#a475f9", "#3192aa", "#8c959f"])
}
