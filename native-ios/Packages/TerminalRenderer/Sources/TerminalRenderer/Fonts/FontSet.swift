import CoreGraphics
import CoreText
import Foundation

/// The cell grid in device pixels. Every value is integral so glyph quads,
/// backgrounds and decorations land on pixel boundaries.
public struct CellMetrics: Equatable {
    public let cellWidth: Int
    public let cellHeight: Int
    /// Pixels from the cell top down to the text baseline.
    public let baseline: Int
    public let underlineY: Int
    public let underlineThickness: Int
    public let strikeY: Int
}

public struct GlyphStyle: OptionSet, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let bold = GlyphStyle(rawValue: 1)
    public static let italic = GlyphStyle(rawValue: 2)
}

/// A font for one style. When the family has no bold or italic face the
/// regular face is used and the missing trait is synthesized at rasterization
/// (stroke for bold, shear for italic).
public struct StyledFont {
    public let font: CTFont
    public let syntheticBold: Bool
    public let syntheticItalic: Bool
}

/// The terminal font at one pixel size, its four style variants and the cell
/// metrics derived from it. A character the font lacks comes from the
/// fallback chain, CJK first, then emoji, then symbols, and only then from
/// CoreText's system cascade.
public final class FontSet {
    public let pixelSize: CGFloat
    public let metrics: CellMetrics
    /// PostScript names of the fallback chain fonts present on this system, in order.
    public let fallbackNames: [String]
    private let variants: [StyledFont]
    private let fallbacks: [CTFont]

    public static let syntheticItalicSkew: CGFloat = 0.2
    public static let fallbackChain = ["PingFangSC-Regular", "AppleColorEmoji", "AppleSymbols"]
    public var syntheticBoldStrokeWidth: CGFloat { max(0.5, pixelSize / 20) }

    var cacheKey: String { "\(CTFontCopyPostScriptName(variants[0].font))@\(pixelSize)" }

    public init(font: CTFont) {
        pixelSize = CTFontGetSize(font)
        fallbacks = FontSet.fallbackChain.compactMap { name in
            let candidate = CTFontCreateWithName(name as CFString, CTFontGetSize(font), nil)
            return (CTFontCopyPostScriptName(candidate) as String) == name ? candidate : nil
        }
        fallbackNames = fallbacks.map { CTFontCopyPostScriptName($0) as String }
        let cascade = CTFontDescriptorCreateWithAttributes([
            kCTFontCascadeListAttribute: fallbacks.map { CTFontCopyFontDescriptor($0) },
        ] as CFDictionary)
        let base = CTFontCreateCopyWithAttributes(font, CTFontGetSize(font), nil, cascade)
        variants = (0 ..< 4).map { FontSet.variant(of: base, style: GlyphStyle(rawValue: UInt8($0))) }
        metrics = FontSet.measure(font)
    }

    /// The font that draws `scalar` in `style`: the terminal font when it has
    /// the glyph, else the first fallback chain font that has it, else the
    /// system cascade.
    public func font(for scalar: UnicodeScalar, style: GlyphStyle = []) -> CTFont {
        let base = styled(style).font
        var units = Array(String(scalar).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        if CTFontGetGlyphsForCharacters(base, &units, &glyphs, units.count) { return base }
        for fallback in fallbacks where CTFontGetGlyphsForCharacters(fallback, &units, &glyphs, units.count) {
            return fallback
        }
        return CTFontCreateForString(base, String(scalar) as CFString, CFRange(location: 0, length: units.count))
    }

    public convenience init(fontURL: URL, pixelSize: CGFloat) throws {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(fontURL as CFURL) as? [CTFontDescriptor],
              let descriptor = descriptors.first
        else { throw TerminalRendererError.fontUnavailable(fontURL.path) }
        self.init(font: CTFontCreateWithFontDescriptor(descriptor, pixelSize, nil))
    }

    public convenience init(fontURL: URL, pointSize: CGFloat, scale: CGFloat) throws {
        try self.init(fontURL: fontURL, pixelSize: pointSize * scale)
    }

    public convenience init(familyName: String, pixelSize: CGFloat) throws {
        let font = CTFontCreateWithName(familyName as CFString, pixelSize, nil)
        guard (CTFontCopyFamilyName(font) as String) == familyName else {
            throw TerminalRendererError.fontUnavailable(familyName)
        }
        self.init(font: font)
    }

    public static func systemMonospace(pixelSize: CGFloat) throws -> FontSet {
        guard let font = CTFontCreateUIFontForLanguage(.userFixedPitch, pixelSize, nil) else {
            throw TerminalRendererError.fontUnavailable("system monospace")
        }
        return FontSet(font: font)
    }

    public func styled(_ style: GlyphStyle) -> StyledFont {
        variants[Int(style.rawValue & 3)]
    }

    private static func variant(of base: CTFont, style: GlyphStyle) -> StyledFont {
        var font = base
        var held: CTFontSymbolicTraits = []
        var syntheticBold = false
        var syntheticItalic = false
        func adopt(_ trait: CTFontSymbolicTraits) -> Bool {
            let wanted = held.union(trait)
            guard let copy = CTFontCreateCopyWithSymbolicTraits(font, 0, nil, wanted, wanted),
                  CTFontGetSymbolicTraits(copy).isSuperset(of: wanted) else { return false }
            font = copy
            held = wanted
            return true
        }
        if style.contains(.bold) { syntheticBold = !adopt(.traitBold) }
        if style.contains(.italic) { syntheticItalic = !adopt(.traitItalic) }
        return StyledFont(font: font, syntheticBold: syntheticBold, syntheticItalic: syntheticItalic)
    }

    private static func measure(_ font: CTFont) -> CellMetrics {
        var character: UniChar = 0x4D
        var glyph: CGGlyph = 0
        CTFontGetGlyphsForCharacters(font, &character, &glyph, 1)
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
        let ascent = CTFontGetAscent(font)
        let descent = CTFontGetDescent(font)
        let leading = CTFontGetLeading(font)
        let cellWidth = max(1, Int(advance.width.rounded()))
        let cellHeight = max(1, Int((ascent + descent + leading).rounded(.up)))
        let baseline = Int((ascent + leading / 2).rounded())
        let thickness = max(1, Int(CTFontGetUnderlineThickness(font).rounded()))
        let underlineOffset = Int((-CTFontGetUnderlinePosition(font)).rounded())
        let underlineY = min(cellHeight - thickness, baseline + max(1, underlineOffset))
        let strikeY = max(0, baseline - Int((CTFontGetXHeight(font) / 2).rounded()) - thickness / 2)
        return CellMetrics(
            cellWidth: cellWidth, cellHeight: cellHeight, baseline: baseline,
            underlineY: underlineY, underlineThickness: thickness, strikeY: strikeY)
    }
}
