#if canImport(UIKit)
import ShinDesign
import UIKit

/// Action weights shared by the two helper reader panels.
@MainActor
enum HerdrPanelButtonStyle {
    case primary, secondary, destructive, disclosure

    func make(title: String, theme: ShinTheme, category: UIContentSizeCategory,
              action: @escaping () -> Void) -> UIButton {
        switch self {
        case .primary:
            let button = ShinPrimaryButton(theme: theme, title: title, onTap: action)
            button.setContentSizeCategory(category)
            return button
        case .secondary, .destructive:
            let button = ShinSecondaryButton(theme: theme, title: title, onTap: action)
            button.setContentSizeCategory(category)
            if self == .destructive, var config = button.configuration {
                config.baseForegroundColor = theme.danger.uiColor
                button.configuration = config
            }
            return button
        case .disclosure:
            let button = HerdrPanelDisclosureButton(title: title, theme: theme, category: category)
            button.addAction(UIAction { _ in action() }, for: .touchUpInside)
            return button
        }
    }
}

/// A full-width disclosure row with a trailing symbol independent of its title's width.
@MainActor
final class HerdrPanelDisclosureButton: UIButton {
    private let chevron = UIImageView()

    init(title: String, theme: ShinTheme, category: UIContentSizeCategory) {
        super.init(frame: .zero)
        backgroundColor = theme.raised.uiColor
        ShinGlass.applyContinuousCorners(to: self, radius: ShinRadius.controlContinuous)
        let label = UILabel()
        label.text = title
        label.textColor = theme.text.uiColor
        label.font = ShinTypography.font(for: .subheadline, category: category)
        label.numberOfLines = 0
        label.textAlignment = .natural
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        chevron.contentMode = .scaleAspectFit
        chevron.tintColor = theme.textSecondary.uiColor
        chevron.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        label.isUserInteractionEnabled = false
        chevron.isUserInteractionEnabled = false
        label.isAccessibilityElement = false
        chevron.isAccessibilityElement = false
        addSubview(label)
        addSubview(chevron)
        let inset = CGFloat(ShinSpacing.md)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            label.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: CGFloat(ShinSpacing.sm)),
            label.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevron.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: inset),
            chevron.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: 18),
            chevron.heightAnchor.constraint(equalToConstant: 18),
            heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch)
        ])
        accessibilityLabel = title
        isAccessibilityElement = true
        setExpanded(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setExpanded(_ expanded: Bool) {
        chevron.image = UIImage(systemName: expanded ? "chevron.down" : "chevron.right")
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.8 : 1 }
    }
}
#endif
