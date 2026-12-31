import Foundation

/// UI type roles (DESIGN.md "Native iOS 2026" D1). Each role binds one iOS text style and takes that style's Large
/// size; the UIKit bridge scales it with `UIFontMetrics(forTextStyle:)`.
public enum ShinTextRole: CaseIterable, Sendable {
    case largeTitle
    case title1
    case title2
    case title3
    case headline
    case body
    case callout
    case subheadline
    case footnote
    case caption
    case monoMeta
    /// Deprecated alias (removed in R5): use `headline`.
    case pageTitle
    /// Deprecated alias (removed in R5): use `headline`.
    case title
    /// Deprecated alias (removed in R5): use `subheadline`.
    case secondary
    /// Deprecated alias (removed in R5): system grouped section headers replace it; footnote at 600.
    case sectionLabel

    /// The eleven D1 roles, largest first.
    public static let designRoles: [ShinTextRole] = [
        .largeTitle, .title1, .title2, .title3, .headline, .body, .callout, .subheadline, .footnote, .caption, .monoMeta,
    ]

    /// The pre-D1 role names, kept so every screen moves to D1 sizes at once; call sites migrate in R2–R5.
    public static let deprecatedAliases: [ShinTextRole] = [.pageTitle, .title, .secondary, .sectionLabel]

    /// The iOS text style this role is bound to.
    public var textStyle: ShinTextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title1: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline, .pageTitle, .title: .headline
        case .body: .body
        case .callout: .callout
        case .subheadline, .secondary: .subheadline
        case .footnote, .monoMeta, .sectionLabel: .footnote
        case .caption: .caption1
        }
    }
}

/// The iOS text styles (mirrors `UIFont.TextStyle` for the UIKit-free token layer).
public enum ShinTextStyle: CaseIterable, Sendable {
    case largeTitle
    case title1
    case title2
    case title3
    case headline
    case body
    case callout
    case subheadline
    case footnote
    case caption1
    case caption2

    /// The iOS point size at a Dynamic Type category. Source: Apple HIG, Typography › iOS, iPadOS Dynamic Type sizes
    /// (the same table `HostRender.DynamicTypeEmulation` uses on Catalyst).
    public func pointSize(_ category: ShinContentSizeCategory) -> Double {
        let row: (Double, Double, Double)
        switch self {
        case .largeTitle: row = (34, 44, 52)
        case .title1: row = (28, 38, 48)
        case .title2: row = (22, 34, 44)
        case .title3: row = (20, 31, 43)
        case .headline, .body: row = (17, 28, 40)
        case .callout: row = (16, 26, 38)
        case .subheadline: row = (15, 25, 36)
        case .footnote: row = (13, 23, 33)
        case .caption1: row = (12, 22, 32)
        case .caption2: row = (11, 20, 29)
        }
        switch category {
        case .large: return row.0
        case .accessibility1: return row.1
        case .accessibility3: return row.2
        }
    }
}

/// The Dynamic Type sizes the token layer distinguishes: Large, AX1 (accessibilityMedium) and AX3
/// (accessibilityExtraLarge). The UIKit bridge maps every system category onto these; UIKit fonts scale exactly.
public enum ShinContentSizeCategory: CaseIterable, Sendable {
    case large
    case accessibility1
    case accessibility3
}

/// One type role at its Large size: point size, font weight, letter tracking in points and line-height factor.
public struct ShinTypeSpec: Sendable, Hashable {
    public var baseSize: Double
    public var weight: Int
    public var tracking: Double
    public var lineHeightFactor: Double
    public var isMonospaced: Bool

    public init(baseSize: Double, weight: Int, tracking: Double, lineHeightFactor: Double, isMonospaced: Bool) {
        self.baseSize = baseSize
        self.weight = weight
        self.tracking = tracking
        self.lineHeightFactor = lineHeightFactor
        self.isMonospaced = isMonospaced
    }
}

/// Type roles and their Dynamic Type scaling (D1). Sizes follow the role's iOS text style.
public enum ShinTypography {
    public static func spec(_ role: ShinTextRole) -> ShinTypeSpec {
        let size = role.textStyle.pointSize(.large)
        switch role {
        case .largeTitle, .title1, .title2:
            return ShinTypeSpec(baseSize: size, weight: 700, tracking: 0, lineHeightFactor: 1.2, isMonospaced: false)
        case .title3:
            return ShinTypeSpec(baseSize: size, weight: 600, tracking: 0, lineHeightFactor: 1.25, isMonospaced: false)
        case .headline, .pageTitle, .title, .sectionLabel:
            return ShinTypeSpec(baseSize: size, weight: 600, tracking: 0, lineHeightFactor: 1.3, isMonospaced: false)
        case .body, .callout, .subheadline, .secondary:
            return ShinTypeSpec(baseSize: size, weight: 400, tracking: 0, lineHeightFactor: 1.35, isMonospaced: false)
        case .footnote, .caption:
            return ShinTypeSpec(baseSize: size, weight: 400, tracking: 0, lineHeightFactor: 1.3, isMonospaced: false)
        case .monoMeta:
            return ShinTypeSpec(baseSize: size, weight: 400, tracking: 0, lineHeightFactor: 1.3, isMonospaced: true)
        }
    }

    /// The role's point size at a Dynamic Type category, scaled from its Large size by its text style's table ratio.
    public static func scaledSize(_ role: ShinTextRole, category: ShinContentSizeCategory) -> Double {
        let style = role.textStyle
        return spec(role).baseSize * style.pointSize(category) / style.pointSize(.large)
    }
}

/// Spacing tokens (DESIGN.md frontmatter).
public enum ShinSpacing {
    public static let xs: Double = 4
    public static let sm: Double = 8
    public static let md: Double = 12
    public static let lg: Double = 16
    public static let xl: Double = 24
}

/// Corner radius tokens: control, canvas, card, sheet, pill (DESIGN.md frontmatter).
public enum ShinRadius {
    public static let control: Double = 10
    public static let canvas: Double = 12
    public static let card: Double = 14
    public static let sheet: Double = 28
    public static let pill: Double = 999
    /// D2: cards and groups, drawn with `.continuous` corners.
    public static let cardContinuous: Double = 16
    /// D2: controls, drawn with `.continuous` corners.
    public static let controlContinuous: Double = 12
}

/// The minimum touch hit size in points.
public enum ShinHitSize {
    public static let touch: Double = 44
}

/// Layout tokens shared by pages.
public enum ShinLayout {
    /// Max body width of detail pages on wide screens.
    public static let readableWidth: Double = 640
    /// The minimum control height on touch (iOS).
    public static let minControlHeight: Double = 44

    /// Control height for a font size at a Dynamic Type category: the scaled line height plus padding,
    /// floored at 44 and rounded up, so chrome grows with accessibility text instead of shrinking it.
    public static func controlHeight(fontSize: Double, category: ShinContentSizeCategory) -> Double {
        let scale = ShinTypography.scaledSize(.body, category: category) / ShinTypography.spec(.body).baseSize
        let text = fontSize * scale * 1.4
        return ceil(max(minControlHeight, text + 16))
    }
}
