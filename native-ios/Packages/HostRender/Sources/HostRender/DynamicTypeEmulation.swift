#if canImport(UIKit) && targetEnvironment(macCatalyst)
import ObjectiveC
import UIKit

/// Mac Catalyst returns the Large sizes for every content size category. On Catalyst only, `HostRender.host` installs
/// this emulation once: text style fonts and `UIFontMetrics` scaling follow the iOS Dynamic Type size table.
/// Source: Apple Human Interface Guidelines, Typography › Specifications › iOS, iPadOS Dynamic Type sizes,
/// https://developer.apple.com/design/human-interface-guidelines/typography#iOS-iPadOS-Dynamic-Type-sizes
public enum DynamicTypeEmulation {
    static let categories: [UIContentSizeCategory] = [
        .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
        .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge, .accessibilityExtraExtraLarge,
        .accessibilityExtraExtraExtraLarge,
    ]

    static let sizes: [UIFont.TextStyle: [CGFloat]] = [
        .largeTitle: [31, 32, 33, 34, 36, 38, 40, 44, 48, 52, 56, 60],
        .title1: [25, 26, 27, 28, 30, 32, 34, 38, 43, 48, 53, 58],
        .title2: [19, 20, 21, 22, 24, 26, 28, 34, 39, 44, 50, 56],
        .title3: [17, 18, 19, 20, 22, 24, 26, 31, 37, 43, 49, 55],
        .headline: [14, 15, 16, 17, 19, 21, 23, 28, 33, 40, 47, 53],
        .body: [14, 15, 16, 17, 19, 21, 23, 28, 33, 40, 47, 53],
        .callout: [13, 14, 15, 16, 18, 20, 22, 26, 32, 38, 44, 51],
        .subheadline: [12, 13, 14, 15, 17, 19, 21, 25, 30, 36, 42, 48],
        .footnote: [12, 12, 12, 13, 15, 17, 19, 23, 27, 33, 38, 44],
        .caption1: [11, 11, 11, 12, 14, 16, 18, 22, 26, 32, 37, 43],
        .caption2: [11, 11, 11, 11, 13, 15, 17, 20, 24, 29, 34, 40],
    ]

    /// The iOS point size of `style` at `category`, or nil for an unknown style or category.
    public static func pointSize(for style: UIFont.TextStyle, category: UIContentSizeCategory) -> CGFloat? {
        guard let row = sizes[style], let index = categories.firstIndex(of: category) else { return nil }
        return row[index]
    }

    static func scale(for style: UIFont.TextStyle, category: UIContentSizeCategory) -> CGFloat {
        guard let size = pointSize(for: style, category: category),
              let base = pointSize(for: style, category: .large) else { return 1 }
        return size / base
    }

    public private(set) static var isInstalled = false

    /// Installs the emulation. Idempotent.
    @MainActor
    public static func installIfNeeded() {
        guard !isInstalled else { return }
        isInstalled = true
        swapClassMethod(
            UIFontDescriptor.self,
            #selector(UIFontDescriptor.preferredFontDescriptor(withTextStyle:compatibleWith:)),
            #selector(UIFontDescriptor.hostRender_preferredFontDescriptor(withTextStyle:compatibleWith:))
        )
        swapClassMethod(
            UIFont.self,
            #selector(UIFont.preferredFont(forTextStyle:compatibleWith:)),
            #selector(UIFont.hostRender_preferredFont(forTextStyle:compatibleWith:))
        )
        swapClassMethod(
            UIFont.self,
            #selector(UIFont.preferredFont(forTextStyle:)),
            #selector(UIFont.hostRender_preferredFont(forTextStyle:))
        )
        swapInstanceMethod(
            UIFont.self,
            NSSelectorFromString("_fontAdjustedForContentSizeCategoryCompatibleWithTraitCollection:"),
            #selector(UIFont.hostRender_fontAdjusted(compatibleWith:))
        )
        swapInstanceMethod(
            UIFontMetrics.self,
            #selector(UIFontMetrics.scaledFont(for:compatibleWith:)),
            #selector(UIFontMetrics.hostRender_scaledFont(for:compatibleWith:))
        )
        swapInstanceMethod(
            UIFontMetrics.self,
            #selector(UIFontMetrics.scaledValue(for:compatibleWith:)),
            #selector(UIFontMetrics.hostRender_scaledValue(for:compatibleWith:))
        )
    }

    static func swapClassMethod(_ cls: AnyClass, _ original: Selector, _ replacement: Selector) {
        guard let a = class_getClassMethod(cls, original), let b = class_getClassMethod(cls, replacement) else { return }
        method_exchangeImplementations(a, b)
    }

    static func swapInstanceMethod(_ cls: AnyClass, _ original: Selector, _ replacement: Selector) {
        guard let a = class_getInstanceMethod(cls, original), let b = class_getInstanceMethod(cls, replacement) else { return }
        method_exchangeImplementations(a, b)
    }

    static func category(of traits: UITraitCollection?) -> UIContentSizeCategory {
        let category = (traits ?? UITraitCollection.current).preferredContentSizeCategory
        return category == .unspecified ? .large : category
    }
}

extension UIFontDescriptor {
    @objc dynamic class func hostRender_preferredFontDescriptor(
        withTextStyle style: UIFont.TextStyle,
        compatibleWith traits: UITraitCollection?
    ) -> UIFontDescriptor {
        let base = hostRender_preferredFontDescriptor(withTextStyle: style, compatibleWith: traits)
        guard let size = DynamicTypeEmulation.pointSize(for: style, category: DynamicTypeEmulation.category(of: traits)) else {
            return base
        }
        return base.withSize(size)
    }
}

extension UIFont {
    @objc dynamic class func hostRender_preferredFont(
        forTextStyle style: UIFont.TextStyle,
        compatibleWith traits: UITraitCollection?
    ) -> UIFont {
        let base = hostRender_preferredFont(forTextStyle: style, compatibleWith: traits)
        guard let size = DynamicTypeEmulation.pointSize(for: style, category: DynamicTypeEmulation.category(of: traits)) else {
            return base
        }
        return base.withSize(size)
    }

    @objc dynamic func hostRender_fontAdjusted(compatibleWith traits: UITraitCollection?) -> UIFont {
        let adjusted = hostRender_fontAdjusted(compatibleWith: traits)
        let category = DynamicTypeEmulation.category(of: traits)
        if let scaling = value(forKey: "textStyleForScaling") as? String {
            let base = (value(forKey: "pointSizeForScaling") as? CGFloat).flatMap { $0 > 0 ? $0 : nil } ?? adjusted.pointSize
            let factor = DynamicTypeEmulation.scale(for: UIFont.TextStyle(rawValue: scaling), category: category)
            return adjusted.withSize((base * factor).rounded())
        }
        if let style = value(forKey: "_textStyle") as? String,
           let size = DynamicTypeEmulation.pointSize(for: UIFont.TextStyle(rawValue: style), category: category) {
            return adjusted.withSize(size)
        }
        return adjusted
    }

    @objc dynamic class func hostRender_preferredFont(forTextStyle style: UIFont.TextStyle) -> UIFont {
        UIFont.preferredFont(forTextStyle: style, compatibleWith: UITraitCollection.current)
    }
}

extension UIFontMetrics {
    private var hostRenderTextStyle: UIFont.TextStyle {
        (value(forKey: "textStyle") as? String).map(UIFont.TextStyle.init(rawValue:)) ?? .body
    }

    @objc dynamic func hostRender_scaledFont(for font: UIFont, compatibleWith traits: UITraitCollection?) -> UIFont {
        let factor = DynamicTypeEmulation.scale(for: hostRenderTextStyle, category: DynamicTypeEmulation.category(of: traits))
        return font.withSize((font.pointSize * factor).rounded())
    }

    @objc dynamic func hostRender_scaledValue(for value: CGFloat, compatibleWith traits: UITraitCollection?) -> CGFloat {
        value * DynamicTypeEmulation.scale(for: hostRenderTextStyle, category: DynamicTypeEmulation.category(of: traits))
    }
}
#endif
