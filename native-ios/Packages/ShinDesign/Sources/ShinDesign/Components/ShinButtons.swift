#if canImport(UIKit)
import UIKit

/// An SF Symbol sized from a type role, so the glyph grows with Dynamic Type like its label.
func shinScaledSymbol(_ name: String, role: ShinTextRole, basePointSize: CGFloat, category: UIContentSizeCategory) -> UIImage? {
    let spec = ShinTypography.spec(role)
    let scaled = ShinTypography.scaledSize(role, category: ShinContentSizeCategory(category))
    let pointSize = scaled * Double(basePointSize) / spec.baseSize
    return UIImage(
        systemName: name,
        withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: .regular))
        ?? UIImage(systemName: name)
}

@MainActor
public class ShinButtonBase: UIButton {
    var dynCategory: UIContentSizeCategory?
    public let componentTheme: ShinTheme
    public let symbolName: String?
    public var onTap: (() -> Void)?
    private var minimumHeightConstraint: NSLayoutConstraint?
    private var appliedCategory: UIContentSizeCategory?

    public init(theme: ShinTheme, title: String?, systemImage: String?, onTap: (() -> Void)?) {
        componentTheme = theme
        symbolName = systemImage
        self.onTap = onTap
        super.init(frame: .zero)
        contentHorizontalAlignment = .center
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        if let systemImage {
            configuration.image = UIImage(systemName: systemImage)
            configuration.imagePadding = 8
        }
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        configuration.background.cornerRadius = ShinRadius.control
        configuration.cornerStyle = .fixed
        configuration.titleLineBreakMode = .byWordWrapping
        configuration.titleAlignment = .center
        self.configuration = configuration
        titleLabel?.numberOfLines = 0
        titleLabel?.lineBreakMode = .byWordWrapping
        titleLabel?.textAlignment = .center
        let minHeight = heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch)
        minHeight.isActive = true
        minimumHeightConstraint = minHeight
        widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        setContentCompressionResistancePriority(.required, for: .vertical)
        accessibilityLabel = title
        isAccessibilityElement = true
        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.dynCategory = self.traitCollection.preferredContentSizeCategory
            self.refreshAppearance()
        }
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func handleTap() {
        guard isEnabled else { return }
        onTap?()
    }

    /// Replaces the title and its VoiceOver label (an in-app language switch); size and style are kept.
    public func setTitleText(_ title: String) {
        var configuration = self.configuration ?? .plain()
        configuration.title = title
        self.configuration = configuration
        accessibilityLabel = title
        refreshAppearance()
    }

    /// The owner's size category, for a button whose own traits lag behind its page (a page hosted without a
    /// window keeps `.large` in its subviews, so a host render drew 17 pt titles at every size; F6a round 2).
    public func setContentSizeCategory(_ category: UIContentSizeCategory) {
        guard dynCategory != category else { return }
        dynCategory = category
        refreshAppearance()
        appliedCategory = traitCollection.preferredContentSizeCategory
    }

    public func buttonFont() -> UIFont {
        ShinTypography.font(for: .body, category: (dynCategory ?? traitCollection.preferredContentSizeCategory))
    }

    /// Tells a button built before its page's trait override reached it which size to draw at (hosted pages).
    /// The button keeps its own role, weight and size cap; only the category changes.
    public func applyContentSizeCategory(_ category: UIContentSizeCategory) {
        guard dynCategory != category else { return }
        dynCategory = category
        refreshAppearance()
    }

    /// The smallest height for a titled button with `font`; subclasses with their own sizing rule override it.
    func minimumHeight(for font: UIFont) -> CGFloat {
        max(CGFloat(ShinHitSize.touch), ceil(font.lineHeight + 24))
    }

    override public var intrinsicContentSize: CGSize {
        var size = super.intrinsicContentSize
        if let title = configuration?.title, !title.isEmpty {
            let neededHeight = minimumHeight(for: buttonFont())
            if size.height < neededHeight { size.height = neededHeight }
            if size.width < ShinHitSize.touch { size.width = ShinHitSize.touch }
        }
        return size
    }

    public func refreshAppearance() {
        appliedCategory = traitCollection.preferredContentSizeCategory
        let font = buttonFont()
        titleLabel?.font = font
        guard var configuration else { return }
        if let symbolName {
            configuration.image = shinScaledSymbol(
                symbolName, role: .body, basePointSize: 20,
                category: (dynCategory ?? traitCollection.preferredContentSizeCategory))
        }
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { _ in
            var container = AttributeContainer()
            container.font = font
            return container
        }
        self.configuration = configuration
        minimumHeightConstraint?.constant = configuration.title == nil ? ShinHitSize.touch : minimumHeight(for: font)
        invalidateIntrinsicContentSize()
    }

    override public func layoutSubviews() {
        // A trait override set after the button was built (a hosted page, a form sheet) reaches the button during
        // layout; refresh here as well so the label never keeps the size it was built with.
        if appliedCategory != traitCollection.preferredContentSizeCategory {
            dynCategory = traitCollection.preferredContentSizeCategory
            refreshAppearance()
        }
        super.layoutSubviews()
        guard let label = titleLabel, configuration?.title != nil else { return }
        let imageWidth = imageView.flatMap { $0.isHidden ? nil : $0.bounds.width } ?? 0
        let padding = imageWidth > 0 ? (configuration?.imagePadding ?? 0) : 0
        let groupWidth = imageWidth + padding + label.bounds.width
        let startX = (bounds.width - groupWidth) / 2
        if imageWidth > 0 {
            imageView?.frame.origin.x = startX
        }
        label.frame.origin.x = startX + imageWidth + padding
    }

    override public var isEnabled: Bool {
        didSet { refreshEnabledAppearance() }
    }

    /// How a disabled button reads. The base fades the button; a prominent button overrides this (#776) because a
    /// faded accent is nearly invisible in App Light.
    func refreshEnabledAppearance() {
        alpha = isEnabled ? 1 : 0.38
    }

    override public var accessibilityTraits: UIAccessibilityTraits {
        get {
            var traits = super.accessibilityTraits.union(.button)
            if isSelected { traits.insert(.selected) }
            if !isEnabled { traits.insert(.notEnabled) }
            return traits
        }
        set { super.accessibilityTraits = newValue }
    }

    public func tapForTesting() {
        handleTap()
    }
}

/// The one strong action, accent fill (DESIGN.md Buttons).
public final class ShinPrimaryButton: ShinButtonBase {
    public init(theme: ShinTheme, title: String, systemImage: String? = nil, onTap: (() -> Void)? = nil) {
        super.init(theme: theme, title: title, systemImage: systemImage, onTap: onTap)
        var configuration = configuration ?? UIButton.Configuration.plain()
        configuration.baseForegroundColor = theme.onAccent.uiColor
        configuration.background.backgroundColor = theme.accent.uiColor
        self.configuration = configuration
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Raised fill, no outline (DESIGN.md Buttons).
public final class ShinSecondaryButton: ShinButtonBase {
    public init(theme: ShinTheme, title: String, systemImage: String? = nil, onTap: (() -> Void)? = nil) {
        super.init(theme: theme, title: title, systemImage: systemImage, onTap: onTap)
        var configuration = configuration ?? UIButton.Configuration.plain()
        configuration.baseForegroundColor = theme.text.uiColor
        configuration.background.backgroundColor = theme.raised.uiColor
        self.configuration = configuration
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Transparent text action; confirm uses semibold, link uses the accent (DESIGN.md Buttons).
public final class ShinTextAction: ShinButtonBase {
    public let confirm: Bool
    public let link: Bool

    public init(theme: ShinTheme, title: String, confirm: Bool = false, link: Bool = false, onTap: (() -> Void)? = nil) {
        self.confirm = confirm
        self.link = link
        super.init(theme: theme, title: title, systemImage: nil, onTap: onTap)
        var configuration = configuration ?? UIButton.Configuration.plain()
        configuration.baseForegroundColor = link ? theme.accent.uiColor : theme.text.uiColor
        configuration.background.backgroundColor = .clear
        self.configuration = configuration
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func buttonFont() -> UIFont {
        let font = ShinTypography.font(for: .body, category: (dynCategory ?? traitCollection.preferredContentSizeCategory))
        // D3: a text link is `app-text` at 600 weight (no colour, no underline); so is a bar confirm.
        if confirm || link {
            return UIFont.systemFont(ofSize: font.pointSize, weight: .semibold)
        }
        return font
    }
}

/// Quiet icon action: 36pt visible glyph box inside a 44pt target (DESIGN.md Buttons).
public final class ShinIconButton: ShinButtonBase {
    public init(theme: ShinTheme, systemImage: String, label: String, onTap: (() -> Void)? = nil) {
        super.init(theme: theme, title: nil, systemImage: systemImage, onTap: onTap)
        accessibilityLabel = label
        var configuration = configuration ?? UIButton.Configuration.plain()
        configuration.baseForegroundColor = theme.textSecondary.uiColor
        configuration.background.backgroundColor = .clear
        configuration.contentInsets = .zero
        let tint = theme.textSecondary.uiColor
        configuration.imageColorTransformer = UIConfigurationColorTransformer { _ in tint }
        self.configuration = configuration
        widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// How a `ShinGlassButton` is drawn (D2).
public enum ShinGlassButtonRendering: Sendable, Equatable {
    /// iOS 26+ `UIButton.Configuration.prominentGlass()` with the neutral inverse (accent = black/white in D3).
    case systemProminentGlass
    /// iOS 26+ `UIButton.Configuration.glass()`.
    case systemGlass
    /// Fallback for prominent: accent fill (black on Light, white on Dark), on-accent text.
    case opaqueFilled
    /// Fallback for glass: app-surface fill with a 0.5pt hairline (D2 fallback), text colour. Surface-raised is not
    /// used because in Light it equals the grouped background and the button would vanish.
    case opaqueSurface
}

/// D2 function-layer button: primary = prominent glass, secondary = glass; iOS 17–25 and Reduce Transparency fall back
/// to an accent fill or an app-surface fill with a hairline. Continuous 12pt corners, 50pt minimum, label follows Dynamic Type
/// up to accessibilityMedium (R6), one primary per screen.
public final class ShinGlassButton: ShinButtonBase {
    public let prominent: Bool
    public private(set) var rendering: ShinGlassButtonRendering = .opaqueSurface

    public init(
        theme: ShinTheme, title: String, systemImage: String? = nil, prominent: Bool,
        environment: ShinGlassEnvironment? = nil, onTap: (() -> Void)? = nil
    ) {
        self.prominent = prominent
        super.init(theme: theme, title: title, systemImage: systemImage, onTap: onTap)
        let env = environment ?? .current
        var configuration: UIButton.Configuration
        if env.usesGlass, #available(iOS 26, *) {
            configuration = prominent ? .prominentGlass() : .glass()
            rendering = prominent ? .systemProminentGlass : .systemGlass
            if prominent {
                configuration.baseBackgroundColor = theme.accent.uiColor
                configuration.baseForegroundColor = theme.onAccent.uiColor
            } else {
                configuration.baseForegroundColor = theme.text.uiColor
            }
        } else {
            configuration = .plain()
            rendering = prominent ? .opaqueFilled : .opaqueSurface
            configuration.background.backgroundColor = (prominent ? theme.accent : theme.raised).uiColor
            configuration.baseForegroundColor = (prominent ? theme.onAccent : theme.text).uiColor

        }
        let previous = self.configuration
        configuration.title = previous?.title
        configuration.image = previous?.image
        configuration.imagePadding = previous?.imagePadding ?? 8
        configuration.contentInsets = NSDirectionalEdgeInsets(
            top: Self.verticalInset, leading: 16, bottom: Self.verticalInset, trailing: 16)
        configuration.titleLineBreakMode = .byWordWrapping
        configuration.titleAlignment = .center
        configuration.cornerStyle = .fixed
        configuration.background.cornerRadius = ShinRadius.controlContinuous
        self.configuration = configuration
        layer.cornerCurve = .continuous
        if rendering == .opaqueSurface {
            // The hairline outline on the button's own layer (a background-configuration stroke was clipped at
            // the corners); it is what separates a white button from a white page in D3 Light.
            layer.cornerRadius = ShinRadius.controlContinuous
            layer.borderWidth = 0.5
            layer.borderColor = (env.increaseContrast ? theme.border : theme.hairline).uiColor.cgColor
        }
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// #776: a disabled prominent button keeps a legible neutral surface and label in both App appearances; the
    /// 38% fade the base applies left a white label on a white page in Light (and a grey label on the black
    /// accent with system glass). The disabled surface also carries a 0.5pt hairline, like the secondary fallback.
    override func refreshEnabledAppearance() {
        alpha = 1
        guard var configuration else { return }
        if isEnabled {
            switch rendering {
            case .opaqueFilled:
                configuration.background.backgroundColor = componentTheme.accent.uiColor
                configuration.baseForegroundColor = componentTheme.onAccent.uiColor
            case .opaqueSurface:
                configuration.background.backgroundColor = componentTheme.raised.uiColor
                configuration.baseForegroundColor = componentTheme.text.uiColor
            case .systemProminentGlass:
                // #868/#870: the disabled state fills background.backgroundColor; a system glass background also
                // carries its own default fill and hairline, so put the pristine `.prominentGlass()` background
                // back rather than only clearing the fill (which left an opaque surface under the label on iOS 27).
                if #available(iOS 26, *) {
                    var background = UIButton.Configuration.prominentGlass().background
                    background.cornerRadius = ShinRadius.controlContinuous
                    configuration.background = background
                } else {
                    configuration.background.backgroundColor = nil
                }
                configuration.baseBackgroundColor = componentTheme.accent.uiColor
                configuration.baseForegroundColor = componentTheme.onAccent.uiColor
            case .systemGlass:
                // #870: same as prominent — restore the fresh `.glass()` background, don't just clear the fill.
                if #available(iOS 26, *) {
                    var background = UIButton.Configuration.glass().background
                    background.cornerRadius = ShinRadius.controlContinuous
                    configuration.background = background
                } else {
                    configuration.background.backgroundColor = nil
                }
                configuration.baseBackgroundColor = nil
                configuration.baseForegroundColor = componentTheme.text.uiColor
            }
            layer.borderWidth = rendering == .opaqueSurface ? 0.5 : 0
            layer.borderColor = rendering == .opaqueSurface ? componentTheme.hairline.uiColor.cgColor : UIColor.clear.cgColor
        } else {
            configuration.background.backgroundColor = componentTheme.disabledSurface.uiColor
            configuration.baseBackgroundColor = componentTheme.disabledSurface.uiColor
            configuration.baseForegroundColor = componentTheme.disabledLabel.uiColor
            layer.borderWidth = 0.5
            layer.borderColor = componentTheme.hairline.uiColor.cgColor
        }
        self.configuration = configuration
    }

    /// Label sizes stop growing here (R6): a full-width action bar keeps its one or two words on one line.
    public static let maximumContentSizeCategory: UIContentSizeCategory = .accessibilityMedium
    /// Glass buttons are at least this tall at every size.
    public static let minimumGlassHeight: CGFloat = 50
    static let verticalInset: CGFloat = 12

    /// Prominent = headline, secondary = body, following Dynamic Type up to `maximumContentSizeCategory`.
    override public func buttonFont() -> UIFont {
        let current = dynCategory ?? traitCollection.preferredContentSizeCategory
        let category = current > Self.maximumContentSizeCategory ? Self.maximumContentSizeCategory : current
        return ShinTypography.font(for: prominent ? .headline : .body, category: category)
    }

    override func minimumHeight(for font: UIFont) -> CGFloat {
        max(Self.minimumGlassHeight, ceil(font.lineHeight + 16))
    }
}
#endif
