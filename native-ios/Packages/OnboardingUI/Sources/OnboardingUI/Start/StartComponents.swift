import Foundation
#if canImport(UIKit)
import ShinDesign
import UIKit

/// A wrapping label whose font follows the trait collection's content size category (no caps), so
/// host renders and the device agree at every Dynamic Type size.
@MainActor
final class StartLabel: UILabel {
    let role: ShinTextRole
    private var lastCategory: UIContentSizeCategory?

    init(_ text: String, role: ShinTextRole, color: ShinColor, identifier: String? = nil) {
        self.role = role
        super.init(frame: .zero)
        self.text = text
        textColor = color.uiColor
        numberOfLines = 0
        lineBreakMode = .byWordWrapping
        accessibilityIdentifier = identifier
        setContentCompressionResistancePriority(.required, for: .vertical)
        refreshFont()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshFont()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Labels built in a controller's `init` can be attached before a trait override reaches them
    /// (host renders and Catalyst); fall back to the nearest ancestor with a non-Large category.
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
        font = ShinTypography.font(for: role, category: category)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshFont()
    }
}

/// Views side by side; stacked full width at accessibility sizes so words never break (buttons,
/// a header with its trailing actions, a step marker and its text).
@MainActor
final class StartButtonRow: UIStackView {
    private let regularAlignment: UIStackView.Alignment
    private let stackedAlignment: UIStackView.Alignment

    /// Buttons fill the width when stacked; a header or a step keeps its views at the leading edge.
    init(_ buttons: [UIView], regularAlignment: UIStackView.Alignment = .leading,
         stackedAlignment: UIStackView.Alignment = .fill, spacing: CGFloat = CGFloat(ShinSpacing.sm)) {
        self.regularAlignment = regularAlignment
        self.stackedAlignment = stackedAlignment
        super.init(frame: .zero)
        self.spacing = spacing
        buttons.forEach(addArrangedSubview)
        refreshAxis()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshAxis()
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    func refreshAxis() {
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        axis = large ? .vertical : .horizontal
        alignment = large ? stackedAlignment : regularAlignment
        distribution = .fill
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshAxis()
    }
}

/// A content-layer surface (D2): app surface fill, continuous 16 pt corners, 16 pt padding.
@MainActor
final class StartCard: UIView {
    let stack = UIStackView()

    init(theme: ShinTheme, identifier: String) {
        super.init(frame: .zero)
        backgroundColor = theme.raised.uiColor
        layer.cornerRadius = CGFloat(ShinRadius.cardContinuous)
        layer.cornerCurve = .continuous
        accessibilityIdentifier = identifier
        stack.axis = .vertical
        stack.spacing = CGFloat(ShinSpacing.sm)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let pad = CGFloat(ShinSpacing.lg)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: pad),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pad),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}

/// A symbol that scales with Dynamic Type (with body text by default, 20 pt at Large).
@MainActor
final class StartSymbolView: UIImageView {
    private let name: String
    private let side: CGFloat
    private let role: ShinTextRole
    private let maxSide: CGFloat
    private var sideConstraint: NSLayoutConstraint?

    /// `role` is the text the symbol sits with: it grows by the same ratio, up to `maxSide`.
    init(_ name: String, color: ShinColor, side: CGFloat = 20, role: ShinTextRole = .body, maxSide: CGFloat = 32) {
        self.name = name
        self.side = side
        self.role = role
        self.maxSide = maxSide
        super.init(frame: .zero)
        tintColor = color.uiColor
        contentMode = .scaleAspectFit
        isAccessibilityElement = false
        translatesAutoresizingMaskIntoConstraints = false
        sideConstraint = widthAnchor.constraint(equalToConstant: side)
        sideConstraint?.isActive = true
        heightAnchor.constraint(equalTo: widthAnchor).isActive = true
        setContentHuggingPriority(.required, for: .horizontal)
        refresh()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refresh()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// The side at the current size: grows with its text role, capped at `maxSide` (32 pt by default,
    /// so a step marker's digit never clips; the hero symbol follows the title up to 120 pt).
    static func scaledSide(_ base: CGFloat, category: UIContentSizeCategory, role: ShinTextRole = .body,
                           maxSide: CGFloat = 32) -> CGFloat {
        let scale = ShinTypography.scaledSize(role, category: ShinContentSizeCategory(category))
            / ShinTypography.spec(role).baseSize
        return min(max(base, base * CGFloat(scale)), maxSide)
    }

    /// The size category arrives with the window (or a host's trait override), after `init`.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        refresh()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let s = Self.scaledSide(side, category: traitCollection.preferredContentSizeCategory, role: role, maxSide: maxSide)
        if sideConstraint?.constant != s { refresh() }
    }

    func refresh() {
        let s = Self.scaledSide(side, category: traitCollection.preferredContentSizeCategory, role: role, maxSide: maxSide)
        sideConstraint?.constant = s
        image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: s * 0.8))
    }
}
#endif
