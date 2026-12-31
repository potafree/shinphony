import Foundation

/// One colour value, channels normalised to 0...1. This is the only colour type the token layer exposes;
/// views convert it to `UIColor` through the UIKit bridge in Tokens.
public struct ShinColor: Sendable, Hashable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    /// Creates a colour from 0...255 channels.
    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = min(1, max(0, red / 255))
        self.green = min(1, max(0, green / 255))
        self.blue = min(1, max(0, blue / 255))
        self.alpha = min(1, max(0, alpha))
    }

    init(normalizedRed r: Double, green g: Double, blue b: Double, alpha a: Double = 1) {
        red = min(1, max(0, r))
        green = min(1, max(0, g))
        blue = min(1, max(0, b))
        alpha = min(1, max(0, a))
    }

    /// Creates an opaque colour from a `0xRRGGBB` value.
    public init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF), green: Double((hex >> 8) & 0xFF), blue: Double(hex & 0xFF))
    }

    /// Parses `#RGB`, `#RRGGBB`, `#AARRGGBB`, `RRGGBB` and `0xRRGGBB` (8 digit forms are alpha first).
    public init?(css: String) {
        var text = css.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        if text.hasPrefix("0x") || text.hasPrefix("0X") { text.removeFirst(2) }
        let digits = Array(text)
        func pair(_ i: Int) -> UInt32? { UInt32(String(digits[i..<(i + 2)]), radix: 16) }
        func nibble(_ i: Int) -> UInt32? { UInt32(String(digits[i]), radix: 16) }
        switch digits.count {
        case 3:
            guard let r = nibble(0), let g = nibble(1), let b = nibble(2) else { return nil }
            self.init(red: Double(r * 17), green: Double(g * 17), blue: Double(b * 17))
        case 6:
            guard let r = pair(0), let g = pair(2), let b = pair(4) else { return nil }
            self.init(red: Double(r), green: Double(g), blue: Double(b))
        case 8:
            guard let a = pair(0), let r = pair(2), let g = pair(4), let b = pair(6) else { return nil }
            self.init(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a) / 255)
        default:
            return nil
        }
    }

    /// The channels as 0...255 values.
    public var rgb: [Double] { [red * 255, green * 255, blue * 255] }

    public var luminance: Double {
        func channel(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
    }

    /// The WCAG contrast ratio against another colour. Semi-transparent colours should be composited first.
    public func contrast(with other: ShinColor) -> Double {
        let a = luminance
        let b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    public func withAlpha(_ value: Double) -> ShinColor {
        ShinColor(normalizedRed: red, green: green, blue: blue, alpha: value)
    }

    /// Blends this colour over an opaque background (standard alpha compositing).
    public func composited(over bg: ShinColor) -> ShinColor {
        ShinColor(
            normalizedRed: red * alpha + bg.red * (1 - alpha),
            green: green * alpha + bg.green * (1 - alpha),
            blue: blue * alpha + bg.blue * (1 - alpha)
        )
    }

    public func lerped(to other: ShinColor, t: Double) -> ShinColor {
        ShinColor(
            normalizedRed: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t,
            alpha: alpha + (other.alpha - alpha) * t
        )
    }

    /// Source-over blends `fg` (which may carry alpha) over `bg`.
    public static func alphaBlend(_ fg: ShinColor, over bg: ShinColor) -> ShinColor {
        fg.composited(over: bg)
    }

    /// The selection fill: one step toward the text colour from whichever of frame or raised is closer to it.
    public static func selectionFill(text: ShinColor, frame: ShinColor, raised: ShinColor) -> ShinColor {
        let t = text.luminance
        let base = abs(frame.luminance - t) < abs(raised.luminance - t) ? frame : raised
        return text.withAlpha(0.08).composited(over: base)
    }

    func linearChannels() -> (Double, Double, Double) {
        func convert(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return (convert(red), convert(green), convert(blue))
    }

    /// OKLCH components of the colour (Björn Ottosson matrices), the space DESIGN.md derives surfaces in.
    public var oklch: (lightness: Double, chroma: Double, hue: Double) {
        let (r, g, b) = linearChannels()
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let b2 = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        return (lightness, hypot(a, b2), atan2(b2, a))
    }

    /// The colour with its OKLCH lightness shifted, hue and chroma kept, clamped into sRGB at 8 bit steps.
    public func oklchLightnessShifted(by delta: Double, clampLightnessTo: ClosedRange<Double>? = nil) -> ShinColor {
        var components = oklch
        var lightness = components.lightness + delta
        if let clampLightnessTo { lightness = min(clampLightnessTo.upperBound, max(clampLightnessTo.lowerBound, lightness)) }
        components.lightness = lightness
        let a = components.chroma * cos(components.hue)
        let b = components.chroma * sin(components.hue)
        let l = lightness + 0.3963377774 * a + 0.2158037573 * b
        let m = lightness - 0.1055613458 * a - 0.0638541728 * b
        let s = lightness - 0.0894841775 * a - 1.2914855480 * b
        let (lr, mg, sb) = (l * l * l, m * m * m, s * s * s)
        let r = 4.0767416621 * lr - 3.3077115913 * mg + 0.2309699292 * sb
        let g = -1.2684380046 * lr + 2.6097574011 * mg - 0.3413193965 * sb
        let b2 = -0.0041960863 * lr - 0.7034186147 * mg + 1.7076147010 * sb
        func gamma(_ v: Double) -> Double {
            let clamped = min(1, max(0, v))
            return clamped <= 0.0031308 ? 12.92 * clamped : 1.055 * pow(clamped, 1.0 / 2.4) - 0.055
        }
        func eighth(_ v: Double) -> Double { (gamma(v) * 255).rounded() / 255 }
        return ShinColor(normalizedRed: eighth(r), green: eighth(g), blue: eighth(b2), alpha: alpha)
    }

    /// CIE Lab ΔE76 between two colours, for comparing derived colours across implementations.
    public func deltaE(to other: ShinColor) -> Double {
        func lab(_ c: ShinColor) -> (Double, Double, Double) {
            let (r, g, b) = c.linearChannels()
            var x = (0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / 0.95047
            var y = (0.2126729 * r + 0.7151522 * g + 0.0721750 * b) / 1.0
            var z = (0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / 1.08883
            func f(_ v: Double) -> Double { v > 0.008856 ? cbrt(v) : 7.787 * v + 16.0 / 116.0 }
            x = f(x)
            y = f(y)
            z = f(z)
            return (116 * y - 16, 500 * (x - y), 200 * (y - z))
        }
        let (l1, a1, b1) = lab(self)
        let (l2, a2, b2) = lab(other)
        return sqrt((l1 - l2) * (l1 - l2) + (a1 - a2) * (a1 - a2) + (b1 - b2) * (b1 - b2))
    }

    public static let white = ShinColor(hex: 0xFFFFFF)
    public static let black = ShinColor(hex: 0x000000)
    public static let transparent = ShinColor(normalizedRed: 0, green: 0, blue: 0, alpha: 0)
}

func cbrt(_ v: Double) -> Double {
    v >= 0 ? pow(v, 1.0 / 3.0) : -pow(-v, 1.0 / 3.0)
}
