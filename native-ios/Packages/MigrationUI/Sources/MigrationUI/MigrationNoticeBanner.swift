import ShinL10n
#if canImport(UIKit)
import AppCore
import ShinDesign
import UIKit

/// One inline recovery notice: status icon, wrapped title and message, whole row tappable when it has an action.
@MainActor
public final class MigrationNoticeBanner: UIControl {
    public let componentTheme: ShinTheme
    public let item: MigrationRecoveryItem
    public let iconView = UIImageView()
    public let titleLabel = UILabel()
    public let messageLabel = UILabel()
    private let chevronView = UIImageView()
    private var onTap: (() -> Void)?
    private var dynCategory: UIContentSizeCategory?

    public init(theme: ShinTheme, item: MigrationRecoveryItem, onTap: (() -> Void)? = nil) {
        componentTheme = theme
        self.item = item
        self.onTap = onTap
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = theme.frame.uiColor
        layer.cornerRadius = ShinRadius.card
        layer.borderWidth = 0.5
        layer.borderColor = theme.hairline.uiColor.cgColor
        isAccessibilityElement = true
        accessibilityIdentifier = "migration.notice.\(item.kind.rawValue)"
        accessibilityLabel = "\(item.title), \(item.message)"
        if item.blocksCredentialUse { accessibilityValue = L10n.Migration.paused }
        accessibilityTraits = onTap == nil ? [.staticText] : [.button]
        heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.isAccessibilityElement = false
        iconView.image = UIImage(
            systemName: Self.symbolName(for: item.kind),
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular))
            ?? UIImage(systemName: "exclamationmark.triangle")
        iconView.tintColor = Self.iconColor(for: item.kind, theme: theme).uiColor
        addSubview(iconView)

        let stack = UIStackView(arrangedSubviews: [titleLabel, messageLabel])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 4
        stack.isAccessibilityElement = false
        addSubview(stack)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = item.title
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.isAccessibilityElement = false
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.text = item.message
        messageLabel.numberOfLines = 0
        messageLabel.lineBreakMode = .byWordWrapping
        messageLabel.isAccessibilityElement = false

        chevronView.translatesAutoresizingMaskIntoConstraints = false
        chevronView.image = UIImage(systemName: "chevron.right")
        chevronView.contentMode = .scaleAspectFit
        chevronView.tintColor = theme.textSecondary.uiColor
        chevronView.isAccessibilityElement = false

        var constraints = [
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            iconView.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),
            stack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
        ]
        if onTap != nil {
            addSubview(chevronView)
            constraints += [
                stack.trailingAnchor.constraint(equalTo: chevronView.leadingAnchor, constant: -8),
                chevronView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
                chevronView.centerYAnchor.constraint(equalTo: centerYAnchor),
                chevronView.widthAnchor.constraint(equalToConstant: 12),
                chevronView.heightAnchor.constraint(equalToConstant: 16),
            ]
        } else {
            constraints.append(stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14))
        }
        NSLayoutConstraint.activate(constraints)

        addAction(UIAction { [weak self] _ in
            self?.onTap?()
        }, for: .touchUpInside)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceIdiom.self]) { (self: Self, _: UITraitCollection) in
            self.dynCategory = self.traitCollection.preferredContentSizeCategory
            self.refreshAppearance()
        }
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// In a grouped list the row is the card: the banner drops its own fill, border and corners.
    public func useRowChrome() {
        backgroundColor = .clear
        layer.borderWidth = .zero
        layer.cornerRadius = .zero
    }

    public override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.72 : 1 }
    }

    public func refreshAppearance() {
        let category = dynCategory ?? traitCollection.preferredContentSizeCategory
        let idiom = traitCollection.userInterfaceIdiom
        let isPad = idiom == .pad || (idiom == .unspecified && UIDevice.current.userInterfaceIdiom == .pad)
        iconView.image = UIImage(
            systemName: Self.symbolName(for: item.kind, isPad: isPad),
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular))
            ?? UIImage(systemName: "exclamationmark.triangle")
        if item.message == item.kind.defaultMessage {
            let localized = item.kind.defaultMessage(deviceName: MigrationRecoveryScreen.deviceName(for: idiom))
            messageLabel.text = localized
            accessibilityLabel = "\(item.title), \(localized)"
        }
        titleLabel.font = ShinTypography.font(for: .headline, category: category)
        titleLabel.textColor = componentTheme.text.uiColor
        messageLabel.font = ShinTypography.font(for: .subheadline, category: category)
        messageLabel.textColor = componentTheme.textSecondary.uiColor
        iconView.tintColor = Self.iconColor(for: item.kind, theme: componentTheme).uiColor
    }

    private static func symbolName(for kind: MigrationRecoveryItem.Kind, isPad: Bool = false) -> String {
        switch kind {
        case .serverNeedsRepair: return "wrench.and.screwdriver"
        case .passwordNeedsReentry: return "key"
        case .privateKeyNeedsReimport: return "key"
        case .deviceKeyNeedsPairing: return isPad ? "ipad" : "iphone"
        case .knownHostsUnreadable: return "exclamationmark.shield"
        case .notificationsNeedSetup: return "bell"
        case .securityReset: return "lock"
        case .journalBlocksCredentials: return "exclamationmark.triangle"
        }
    }

    private static func iconColor(for kind: MigrationRecoveryItem.Kind, theme: ShinTheme) -> ShinColor {
        kind == .journalBlocksCredentials ? theme.error : theme.warning
    }
}
#endif
