#if canImport(UIKit)
import UIKit

extension ShinColor {
    /// The UIKit colour for this token value.
    public var uiColor: UIColor {
        UIColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}

extension ShinContentSizeCategory {
    /// Maps a system content size category onto the three token categories (nearest at or below).
    public init(_ category: UIContentSizeCategory) {
        switch category {
        case .accessibilityExtraLarge, .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge:
            self = .accessibility3
        case .accessibilityMedium, .accessibilityLarge:
            self = .accessibility1
        default:
            self = .large
        }
    }
}

extension ShinTextStyle {
    /// The UIKit text style.
    public var uiTextStyle: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title1: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .body: .body
        case .callout: .callout
        case .subheadline: .subheadline
        case .footnote: .footnote
        case .caption1: .caption1
        case .caption2: .caption2
        }
    }
}

extension ShinTextRole {
    /// The Dynamic Type text style this role is bound to (D1).
    public var uiTextStyle: UIFont.TextStyle { textStyle.uiTextStyle }
}

extension ShinTypography {
    /// The font for a role in the given traits: the role's Large size and weight, scaled by
    /// `UIFontMetrics(forTextStyle:)` for its text style, so it matches the system text style at every category.
    @MainActor
    public static func font(for role: ShinTextRole, category: UIContentSizeCategory) -> UIFont {
        let spec = spec(role)
        let weight: UIFont.Weight = spec.weight >= 700 ? .bold : (spec.weight >= 600 ? .semibold : .regular)
        let base: UIFont = spec.isMonospaced
            ? UIFont.monospacedSystemFont(ofSize: spec.baseSize, weight: weight)
            : UIFont.systemFont(ofSize: spec.baseSize, weight: weight)
        let metrics = UIFontMetrics(forTextStyle: role.uiTextStyle)
        let traits = UITraitCollection(mutations: { traits in
            traits.preferredContentSizeCategory = category
        })
        return metrics.scaledFont(for: base, compatibleWith: traits)
    }

    /// The font for a role at the current Dynamic Type category.
    @MainActor
    public static func font(for role: ShinTextRole) -> UIFont {
        font(for: role, category: UITraitCollection.current.preferredContentSizeCategory)
    }
}
#endif
