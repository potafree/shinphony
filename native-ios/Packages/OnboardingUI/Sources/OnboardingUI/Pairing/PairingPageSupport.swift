import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// Shared page chrome: a scrolling vertical stack on the themed canvas, labels and buttons from the
/// ShinDesign component layer (DESIGN.md §7 / D1 / D2), Dynamic Type roles only (no fixed sizes).
@MainActor
enum PairingPageSupport {
    /// Tests/render seam for the glass path; nil uses the running environment.
    static var glassEnvironment: ShinGlassEnvironment?

    static func scrollStack(in view: UIView, theme: ShinTheme) -> UIStackView {
        view.backgroundColor = theme.canvas.uiColor
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.keyboardDismissMode = .onDrag
        scroll.alwaysBounceVertical = true
        view.addSubview(scroll)
        ShinKeyboardAvoider.attach(to: scroll) // R7d: the focused field stays above the keyboard (short Duo screens)
        let stack = DynamicTypeStackView()
        stack.axis = .vertical
        stack.spacing = CGFloat(ShinSpacing.md)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        let guide = view.safeAreaLayoutGuide
        let pad = CGFloat(ShinSpacing.lg)
        let fill = stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -2 * pad)
        fill.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: guide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            scroll.contentLayoutGuide.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: pad),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -pad),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.leadingAnchor, constant: pad),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: scroll.frameLayoutGuide.trailingAnchor, constant: -pad),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(ShinLayout.readableWidth)),
            fill,
        ])
        return stack
    }

    static func effectiveCategory(for view: UIView) -> UIContentSizeCategory {
        let own = view.traitCollection.preferredContentSizeCategory
        if own != .large { return own }
        var ancestor = view.superview
        while let candidate = ancestor {
            let category = candidate.traitCollection.preferredContentSizeCategory
            if category != .large { return category }
            ancestor = candidate.superview
        }
        return own
    }

    /// Applies the effective Dynamic Type category to OnboardingUI's labels and ShinDesign buttons (controls
    /// built before the controller trait override reaches them). A button only learns the category: it keeps its
    /// own role (headline for the primary, 600 weight for links) and its size cap (R6), which a body font set
    /// from here used to overwrite (F3, A8④).
    static func syncDynamicType(in root: UIView, category: UIContentSizeCategory) {
        var views: [UIView] = [root]
        while let view = views.popLast() {
            if let label = view as? StartLabel {
                label.refreshFont()
            }
            if let button = view as? ShinButtonBase {
                button.applyContentSizeCategory(category)
            }
            views.append(contentsOf: view.subviews)
        }
    }

    static func label(_ text: String, theme: ShinTheme, role: ShinTextRole = .body,
                      color: ShinColor? = nil, identifier: String? = nil) -> UILabel {
        StartLabel(text, role: role, color: color ?? theme.text, identifier: identifier)
    }

    static func stepTitle(number: String, text: String, theme: ShinTheme, identifier: String) -> UILabel {
        label(L10n.Onboarding.step(number, text), theme: theme, role: .title3, identifier: identifier)
    }

    static func errorLabel(theme: ShinTheme, identifier: String) -> UILabel {
        let label = label("", theme: theme, role: .subheadline, color: theme.error, identifier: identifier)
        label.isHidden = true
        return label
    }

    static func primaryButton(theme: ShinTheme, title: String, identifier: String, onTap: @escaping () -> Void) -> ShinGlassButton {
        let button = ShinGlassButton(theme: theme, title: title, prominent: true, environment: glassEnvironment, onTap: onTap)
        button.accessibilityIdentifier = identifier
        return button
    }

    static func secondaryButton(theme: ShinTheme, title: String, identifier: String, onTap: @escaping () -> Void) -> ShinGlassButton {
        let button = ShinGlassButton(theme: theme, title: title, prominent: false, environment: glassEnvironment, onTap: onTap)
        button.accessibilityIdentifier = identifier
        return button
    }

    /// DESIGN.md shared component: the OS choice is a native `UISegmentedControl` tinted from theme roles,
    /// with a `UIFontMetrics`-scaled subheadline title font that refreshes on Dynamic Type changes.
    static func platformSegmented(theme: ShinTheme, windows: Bool, identifier: String) -> PlatformSegmentedScrollView {
        PlatformSegmentedScrollView(theme: theme, windows: windows, identifier: identifier)
    }

}

/// The page stack syncs Dynamic Type to its labels and buttons on layout, covering controls
/// constructed in a controller's `init` before a trait override reaches them.
@MainActor
final class DynamicTypeStackView: UIStackView {
    private var lastCategory: UIContentSizeCategory?

    override func layoutSubviews() {
        super.layoutSubviews()
        let category = PairingPageSupport.effectiveCategory(for: self)
        if lastCategory != category {
            lastCategory = category
            PairingPageSupport.syncDynamicType(in: self, category: category)
        }
    }
}

/// Native segmented control for the OS choice: theme-tinted, 44 pt minimum, and its segment
/// titles use the Dynamic Type subheadline font, refreshed on trait changes. At accessibility
/// sizes it grows to its content width and scrolls horizontally so titles are never truncated.
@MainActor
final class PlatformSegmentedControl: UISegmentedControl {
    private let theme: ShinTheme
    private var lastCategory: UIContentSizeCategory?
    private var minHeightConstraint: NSLayoutConstraint?

    init(theme: ShinTheme, windows: Bool, identifier: String) {
        self.theme = theme
        super.init(items: ["macOS / Linux", "Windows"])
        selectedSegmentIndex = windows ? 1 : 0
        selectedSegmentTintColor = theme.surfaceRaised.uiColor
        backgroundColor = theme.raised.uiColor
        layer.cornerRadius = CGFloat(ShinRadius.controlContinuous)
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        layer.borderColor = theme.hairline.uiColor.cgColor
        layer.masksToBounds = true
        accessibilityIdentifier = identifier
        accessibilityLabel = L10n.Onboarding.computerOS
        translatesAutoresizingMaskIntoConstraints = false
        let minHeight = heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch))
        minHeight.isActive = true
        minHeightConstraint = minHeight
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        refreshFont()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshFont()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// The control may be constructed before it is attached to a controller with trait overrides
    /// (pair-sheet pages build their controls in `init`); fall back to the nearest ancestor with a
    /// non-Large category when the control's own trait collection is still stale.
    private var effectiveCategory: UIContentSizeCategory {
        let own = traitCollection.preferredContentSizeCategory
        if own != .large { return own }
        var ancestor = superview
        while let view = ancestor {
            let category = view.traitCollection.preferredContentSizeCategory
            if category != .large { return category }
            ancestor = view.superview
        }
        return own
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if lastCategory != effectiveCategory { refreshFont() }
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        if lastCategory != effectiveCategory { refreshFont() }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != effectiveCategory {
            refreshFont()
        }
    }

    func refreshFont() {
        let category = effectiveCategory
        lastCategory = category
        let font = ShinTypography.font(for: .subheadline, category: category)
        setTitleTextAttributes([.font: font, .foregroundColor: theme.textSecondary.uiColor], for: .normal)
        setTitleTextAttributes([.font: font, .foregroundColor: theme.text.uiColor], for: .selected)
        apportionsSegmentWidthsByContent = category.isAccessibilityCategory
        minHeightConstraint?.constant = max(CGFloat(ShinHitSize.touch), ceil(font.lineHeight + 14))
        invalidateIntrinsicContentSize()
    }
}

/// Horizontal scroll wrapper for the OS segmented control: it fills the column at regular sizes
/// and scrolls sideways when the Dynamic Type titles are wider than the column.
@MainActor
final class PlatformSegmentedScrollView: UIScrollView {
    let control: PlatformSegmentedControl

    init(theme: ShinTheme, windows: Bool, identifier: String) {
        control = PlatformSegmentedControl(theme: theme, windows: windows, identifier: identifier)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "\(identifier).scroll"
        showsHorizontalScrollIndicator = true
        showsVerticalScrollIndicator = false
        alwaysBounceHorizontal = true
        isDirectionalLockEnabled = true
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(control)
        NSLayoutConstraint.activate([
            control.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor),
            control.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor),
            control.leadingAnchor.constraint(equalTo: contentLayoutGuide.leadingAnchor),
            control.trailingAnchor.constraint(equalTo: contentLayoutGuide.trailingAnchor),
            control.widthAnchor.constraint(greaterThanOrEqualTo: frameLayoutGuide.widthAnchor),
            heightAnchor.constraint(equalTo: control.heightAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}
#endif

