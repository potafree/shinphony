import ShinDesign
import ShinModels

extension TerminalTheme {
    /// The terminal colours of an appearance preset, the same values as the
    /// Flutter app's presets. `.system` picks Dark or Light from `dark`. The
    /// selection comes from `ShinSelectionTint` with the preset's cursor as the
    /// accent, the rule the workspace palettes use.
    public static func preset(_ preset: TerminalColorTheme, dark: Bool) -> TerminalTheme {
        let table: [UInt32]
        switch preset {
        case .system: table = dark ? darkPreset : lightPreset
        case .dark: table = darkPreset
        case .light: table = lightPreset
        case .solarizedDark: table = solarizedDarkPreset
        case .green: table = greenPreset
        }
        let roles = table.map { ShinColor(hex: $0) }
        return TerminalTheme(
            foreground: argb(roles[0], opaque: true),
            background: argb(roles[1], opaque: true),
            cursor: argb(roles[2], opaque: true),
            selection: argb(ShinSelectionTint.terminal(accent: roles[2], foreground: roles[0], background: roles[1]), opaque: false),
            ansi: roles[3...].map { argb($0, opaque: true) })
    }

    /// Foreground, background, cursor, then the 16 ANSI entries.
    private static let darkPreset: [UInt32] = [
        0xF8F8F2, 0x000000, 0xF8F8F2,
        0x000000, 0xFF5555, 0x50FA7B, 0xF1FA8C, 0x8BE9FD, 0xFF79C6, 0x8BE9FD, 0xBBBBBB,
        0x555555, 0xFF6E6E, 0x69FF94, 0xFFFFA5, 0xD6ACFF, 0xFF92DF, 0xA4FFFF, 0xFFFFFF,
    ]

    private static let lightPreset: [UInt32] = [
        0x1F2328, 0xF7F7F1, 0x1F2328,
        0x24292F, 0xCF222E, 0x116329, 0x4D2D00, 0x0969DA, 0x8250DF, 0x1B7C83, 0xD0D7DE,
        0x57606A, 0xA40E26, 0x1A7F37, 0x9A6700, 0x218BFF, 0xA475F9, 0x3192AA, 0xFFFFFF,
    ]

    private static let solarizedDarkPreset: [UInt32] = [
        0x839496, 0x002B36, 0xB58900,
        0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0xEEE8D5,
        0x002B36, 0xCB4B16, 0x586E75, 0x657B83, 0x839496, 0x6C71C4, 0x93A1A1, 0xFDF6E3,
    ]

    private static let greenPreset: [UInt32] = [
        0xA8FFB0, 0x05140B, 0x6DFF7A,
        0x001F0F, 0xFF5F5F, 0x38FF7A, 0xD7FF5F, 0x5FD7FF, 0xFF87FF, 0x5FFFFF, 0xD7FFD7,
        0x355542, 0xFF8787, 0x6DFF7A, 0xFFFF87, 0x87D7FF, 0xFFAFFF, 0x87FFFF, 0xFFFFFF,
    ]
}
