import TerminalCore

/// Terminal colours as 0xAARRGGBB. `selection` keeps its alpha: it is a tint
/// drawn over the cell backgrounds and under the glyphs.
public struct TerminalTheme: Equatable {
    public var foreground: UInt32
    public var background: UInt32
    public var cursor: UInt32
    public var selection: UInt32
    public var ansi: [UInt32]

    public init(foreground: UInt32, background: UInt32, cursor: UInt32, selection: UInt32, ansi: [UInt32]) {
        precondition(ansi.count == 16, "a theme holds the 16 ANSI colours")
        self.foreground = foreground
        self.background = background
        self.cursor = cursor
        self.selection = selection
        self.ansi = ansi
    }

    /// The colours of `WorkspaceTheme.shinphonyDark` in lib/src/workspace_theme.dart.
    public static let shinphonyDark = TerminalTheme(
        foreground: 0xFFE4_E8E5,
        background: 0xFF10_1211,
        cursor: 0xFF80_C69A,
        selection: 0x4780_C69A,
        ansi: [
            0xFF17_1B18, 0xFFE7_8284, 0xFFA6_D189, 0xFFE5_C890,
            0xFF8C_AAEE, 0xFFCA_9EE6, 0xFF81_C8BE, 0xFFD8_E2DA,
            0xFF85_8D87, 0xFFEA_999C, 0xFFB5_DF9B, 0xFFF1_D99B,
            0xFFA4_BDF5, 0xFFD7_B5EF, 0xFF99_DED3, 0xFFF4_F7F4,
        ])

    /// The 16 theme colours followed by the xterm 6x6x6 cube and 24 greys.
    public func palette256() -> [UInt32] {
        var palette = ansi
        palette.reserveCapacity(256)
        let steps: [UInt32] = [0, 95, 135, 175, 215, 255]
        for red in steps {
            for green in steps {
                for blue in steps {
                    palette.append(0xFF00_0000 | (red << 16) | (green << 8) | blue)
                }
            }
        }
        for index in 0 ..< 24 {
            let level = UInt32(8 + index * 10)
            palette.append(0xFF00_0000 | (level << 16) | (level << 8) | level)
        }
        return palette
    }

    public func apply(to terminal: Terminal) throws {
        try terminal.setDefaultColors(
            foreground: foreground, background: background, cursor: cursor, palette: palette256())
    }
}
