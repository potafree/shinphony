import ShinDesign

extension TerminalTheme {
    /// The terminal colours of a design-token palette: opaque foreground,
    /// background, cursor and ANSI colours; the selection keeps its alpha.
    public init(palette: ShinTerminalPalette) {
        self.init(
            foreground: TerminalTheme.argb(palette.foreground, opaque: true),
            background: TerminalTheme.argb(palette.background, opaque: true),
            cursor: TerminalTheme.argb(palette.cursor, opaque: true),
            selection: TerminalTheme.argb(palette.selection, opaque: false),
            ansi: palette.ansi.map { TerminalTheme.argb($0, opaque: true) })
    }

    /// The terminal colours of a built-in workspace theme.
    public static func builtIn(_ id: ShinThemeID) -> TerminalTheme {
        TerminalTheme(palette: id.theme.terminal)
    }

    static func argb(_ colour: ShinColor, opaque: Bool) -> UInt32 {
        func byte(_ value: Double) -> UInt32 { UInt32((min(1, max(0, value)) * 255).rounded()) }
        let alpha = opaque ? 0xFF : byte(colour.alpha)
        return (alpha << 24) | (byte(colour.red) << 16) | (byte(colour.green) << 8) | byte(colour.blue)
    }
}
