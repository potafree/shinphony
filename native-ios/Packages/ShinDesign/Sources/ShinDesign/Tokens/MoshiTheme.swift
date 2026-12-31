import Foundation

/// Why a Moshi v1 theme file was rejected. The mode must be declared explicitly; it is never guessed.
public enum ShinMoshiError: Error, Equatable, Sendable {
    case missingMode
    case invalidMode(String)
    case unsupportedVersion(Int)
    case missingColor(String)
    case invalidColor(String)
}

/// Imports a Moshi v1 theme JSON (`v`, `name`, `mode`, `colors` with background, foreground, cursor,
/// the 16 ANSI colours, selectionBackground and bold) into a `ShinTheme`. Frame, raised and hairline are
/// derived from the background/foreground by the DESIGN.md rule; the imported file never sets them.
public enum ShinMoshiTheme {
    static let ansiKeys: [[String]] = [
        ["black"], ["red"], ["green"], ["yellow"], ["blue"], ["magenta", "purple"], ["cyan"], ["white"],
        ["brightBlack", "brightGray", "brightGrey", "gray", "grey"],
        ["brightRed"], ["brightGreen"], ["brightYellow"], ["brightBlue"],
        ["brightMagenta", "brightPurple"], ["brightCyan"], ["brightWhite", "brightForeground"],
    ]

    /// Imports one Moshi v1 theme from a parsed JSON object.
    public static func importTheme(jsonObject: [String: Any]) throws -> ShinTheme {
        if let rawVersion = jsonObject["v"] as? NSNumber, rawVersion.intValue != 1 {
            throw ShinMoshiError.unsupportedVersion(rawVersion.intValue)
        }
        guard let mode = jsonObject["mode"] as? String else { throw ShinMoshiError.missingMode }
        let isDark: Bool
        switch mode {
        case "dark": isDark = true
        case "light": isDark = false
        default: throw ShinMoshiError.invalidMode(mode)
        }
        let colors = jsonObject["colors"] as? [String: Any] ?? [:]
        func required(_ key: String) throws -> ShinColor {
            guard let raw = colors[key] else { throw ShinMoshiError.missingColor(key) }
            guard let text = raw as? String, let color = ShinColor(css: text) else {
                throw ShinMoshiError.invalidColor(key)
            }
            return color
        }
        func optional(_ keys: [String], fallback: ShinColor) -> ShinColor {
            for key in keys {
                if let text = colors[key] as? String, let color = ShinColor(css: text) { return color }
            }
            return fallback
        }
        let background = try required("background")
        let foreground = try required("foreground")
        let cursor = optional(["cursor"], fallback: foreground)
        let selectionBackground = optional(["selectionBackground", "selection"], fallback: cursor)
        var ansi: [ShinColor] = []
        for keys in ansiKeys {
            let key = keys.first { colors[$0] != nil } ?? keys[0]
            ansi.append(try required(key))
        }
        _ = selectionBackground
        let frame: ShinColor
        let raised: ShinColor
        let hairlineAlpha: Double
        if isDark {
            frame = background.oklchLightnessShifted(by: 0.02)
            raised = background.oklchLightnessShifted(by: 0.045)
            hairlineAlpha = 0.08
        } else {
            frame = background.oklchLightnessShifted(by: -0.03)
            raised = background.oklchLightnessShifted(by: 0.015, clampLightnessTo: 0...1)
            hairlineAlpha = 0.12
        }
        let hairline = foreground.withAlpha(hairlineAlpha)
        let secondary = foreground.withAlpha(0.72).composited(over: background)
        let accentSubtle = cursor.withAlpha(0.25).composited(over: raised)
        let terminal = ShinTerminalPalette(
            background: background, foreground: foreground, cursor: cursor,
            selection: selectionBackground,
            ansi: ansi,
            searchHitBackground: ShinColor(css: "#ffd33d")!,
            searchHitBackgroundCurrent: ShinColor(css: "#fb8500")!,
            searchHitForeground: ShinColor(css: "#101211")!
        )
        return ShinTheme(
            canvas: background, frame: frame, raised: raised, hairline: hairline,
            border: foreground.withAlpha(0.16).composited(over: frame),
            text: foreground, textSecondary: secondary, textTertiary: secondary.withAlpha(0.8),
            accent: cursor, accentSubtle: accentSubtle,
            success: ansi[2], warning: ansi[3], danger: ansi[1], info: cursor, conflict: ansi[5],
            error: ansi[9], isDark: isDark, isBuiltIn: false, terminal: terminal
        )
    }

    /// Imports one Moshi v1 theme from JSON data.
    public static func importTheme(data: Data) throws -> ShinTheme {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ShinMoshiError.missingMode
        }
        return try importTheme(jsonObject: object)
    }
}
