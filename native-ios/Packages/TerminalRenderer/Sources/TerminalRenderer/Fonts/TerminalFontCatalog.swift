import CoreGraphics
import Foundation
import ShinModels

/// The four Nerd Fonts the terminal ships: the same files as the Flutter
/// app's `assets/fonts` (the package resources are links to them).
public enum TerminalFontCatalog {
    /// The bundled font file for a family; `nil` for `.system`.
    public static func fontURL(for family: TerminalFontFamily) -> URL? {
        guard let name = fileName(family) else { return nil }
        return Bundle.module.url(forResource: name, withExtension: "ttf")
    }

    static func fileName(_ family: TerminalFontFamily) -> String? {
        switch family {
        case .system: return nil
        case .jetBrainsMono: return "JetBrainsMonoNerdFont-Regular"
        case .meslo: return "MesloLGSNerdFont-Regular"
        case .firaCode: return "FiraCodeNerdFont-Regular"
        case .hack: return "HackNerdFont-Regular"
        }
    }
}

extension FontSet {
    /// The font set for a family at a pixel size; `.system` is the system monospace font.
    public static func bundled(_ family: TerminalFontFamily, pixelSize: CGFloat) throws -> FontSet {
        guard let url = TerminalFontCatalog.fontURL(for: family) else {
            return try systemMonospace(pixelSize: pixelSize)
        }
        return try FontSet(fontURL: url, pixelSize: pixelSize)
    }
}
