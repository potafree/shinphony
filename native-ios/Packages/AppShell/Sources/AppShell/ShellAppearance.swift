import ShinDesign

/// D3 (R1b): which theme the UI and the terminal get for a light/dark App appearance. The UI gets `appDark` /
/// `appLight`; terminal renderers keep the built-in palettes they used before the redesign.
public enum ShellAppearance {
    /// The App appearance for every non-terminal surface.
    public static func uiTheme(dark: Bool) -> ShinTheme {
        ShinAppAppearance(dark: dark).theme()
    }

    /// The terminal palette for the renderer: Shinphony Dark in Dark, VS Code Light Modern in Light.
    public static func terminalTheme(dark: Bool) -> ShinThemeID {
        dark ? .shinphonyDark : .lightModern
    }

    /// The terminal palette for an App appearance theme.
    public static func terminalTheme(for theme: ShinTheme) -> ShinThemeID {
        terminalTheme(dark: theme.isDark)
    }
}

#if canImport(UIKit)
import UIKit

extension ShellAppearance {
    /// R7d: the App tint, the accent of the light or dark App appearance, resolved from the traits. Presented
    /// controllers (sheets, alerts, pickers) inherit the window's tint, so without it their bar buttons and links
    /// were system blue.
    public static let tintColor = UIColor { traits in
        uiTheme(dark: traits.userInterfaceStyle == .dark).accent.uiColor.resolvedColor(with: traits)
    }

    /// Sets the tint to `tintColor` on the scene's window (a view; everything below it and every controller
    /// presented in it inherits it). Called once when the window is made.
    @MainActor public static func applyTint(to window: UIView) {
        window.tintColor = tintColor
    }
}
#endif
