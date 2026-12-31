#if canImport(UIKit)
import AppCore
import ShinDesign
import UIKit

/// The full-page recovery screen shown when the U1 server profile list as a whole is unreadable. It never
/// falls through to an empty Home that would look like data loss.
@MainActor
public final class MigrationUnreadableViewController: UIViewController {
    public private(set) var theme: ShinTheme
    public let diagnostic: MigrationDiagnosticRecord
    public var onSendDiagnostics: ((MigrationDiagnosticRecord) -> Void)?
    public var onAddComputer: (() -> Void)?

    /// R2a (#670): the recovery symbol is 56pt.
    public let iconPointSize: CGFloat = 56
    public let scrollView = UIScrollView()
    public let iconView = UIImageView()
    public let titleLabel = UILabel()
    public let messageLabel = UILabel()
    /// One primary (prominent glass) and one secondary action; rebuilt when the theme changes.
    public private(set) var addButton: ShinButtonBase
    public private(set) var sendButton: ShinButtonBase
    private let stack = UIStackView()
    private var dynCategory: UIContentSizeCategory?
    /// nil = the running OS (system glass on iOS 26). Host renders pass the opaque fallback, since glass is not drawn
    /// by layer rendering (glass itself is pending B).
    private let glassEnvironment: ShinGlassEnvironment?

    public init(
        theme: ShinTheme,
        diagnostic: MigrationDiagnosticRecord,
        onSendDiagnostics: ((MigrationDiagnosticRecord) -> Void)? = nil,
        onAddComputer: (() -> Void)? = nil,
        glassEnvironment: ShinGlassEnvironment? = nil
    ) {
        self.theme = theme
        self.diagnostic = diagnostic
        self.onSendDiagnostics = onSendDiagnostics
        self.onAddComputer = onAddComputer
        self.glassEnvironment = glassEnvironment
        addButton = ShinGlassButton(theme: theme, title: MigrationRecoveryScreen.addComputerTitle, prominent: true,
                                    environment: glassEnvironment)
        sendButton = ShinGlassButton(theme: theme, title: MigrationRecoveryScreen.sendDiagnosticsTitle, prominent: false,
                                     environment: glassEnvironment)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.accessibilityIdentifier = "migration.unreadable.page"

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.accessibilityIdentifier = "migration.unreadable.scroll"
        scrollView.alwaysBounceVertical = true
        view.addSubview(scrollView)

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 12
        stack.isAccessibilityElement = false
        scrollView.addSubview(stack)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.isAccessibilityElement = false
        iconView.accessibilityIdentifier = "migration.unreadable.icon"
        iconView.image = UIImage(
            systemName: "externaldrive.badge.exclamationmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: iconPointSize, weight: .regular))?
            .withAlignmentRectInsets(.zero)
        // A centred square well, so the symbol's own alignment insets cannot shift it off the axis.
        let iconWell = UIView()
        iconWell.translatesAutoresizingMaskIntoConstraints = false
        iconWell.isAccessibilityElement = false
        iconWell.addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: iconPointSize + 8),
            iconView.heightAnchor.constraint(equalToConstant: iconPointSize + 8),
            iconView.centerXAnchor.constraint(equalTo: iconWell.centerXAnchor),
            iconView.topAnchor.constraint(equalTo: iconWell.topAnchor),
            iconView.bottomAnchor.constraint(equalTo: iconWell.bottomAnchor),
        ])

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.accessibilityIdentifier = "migration.unreadable.title"
        titleLabel.text = MigrationRecoveryScreen.unreadableTitle
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.textAlignment = .center
        titleLabel.isAccessibilityElement = true
        titleLabel.accessibilityTraits = [.header]

        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.accessibilityIdentifier = "migration.unreadable.message"
        messageLabel.text = MigrationRecoveryScreen.unreadableMessage + " " + MigrationRecoveryScreen.unreadableDetail
        messageLabel.numberOfLines = 0
        messageLabel.lineBreakMode = .byWordWrapping
        messageLabel.textAlignment = .center
        messageLabel.isAccessibilityElement = true

        for subview in [iconWell, titleLabel, messageLabel] {
            stack.addArrangedSubview(subview)
        }
        stack.setCustomSpacing(16, after: iconWell)
        stack.setCustomSpacing(28, after: messageLabel)
        installButtons()

        let readable = stack.widthAnchor.constraint(lessThanOrEqualToConstant: 480)
        let fill = stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -48)
        fill.priority = .defaultHigh
        let centreY = stack.centerYAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerYAnchor)
        centreY.priority = .defaultLow
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 24),
            stack.topAnchor.constraint(greaterThanOrEqualTo: scrollView.contentLayoutGuide.topAnchor, constant: 32),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -32),
            scrollView.contentLayoutGuide.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            scrollView.contentLayoutGuide.heightAnchor.constraint(greaterThanOrEqualTo: scrollView.frameLayoutGuide.heightAnchor),
            readable, fill, centreY,
        ])

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceIdiom.self]) { (self: Self, _: UITraitCollection) in
            self.dynCategory = self.traitCollection.preferredContentSizeCategory
            self.refreshAppearance()
        }
        refreshAppearance()
    }

    private func installButtons() {
        for button in [addButton, sendButton] {
            button.removeFromSuperview()
            button.translatesAutoresizingMaskIntoConstraints = false
        }
        addButton.accessibilityIdentifier = "migration.unreadable.add-computer"
        addButton.onTap = { [weak self] in self?.onAddComputer?() }
        sendButton.accessibilityIdentifier = "migration.unreadable.send-diagnostics"
        sendButton.onTap = { [weak self] in
            guard let self else { return }
            self.onSendDiagnostics?(self.diagnostic)
        }
        stack.addArrangedSubview(addButton)
        stack.addArrangedSubview(sendButton)
        stack.setCustomSpacing(12, after: addButton)
    }

    /// Follows the app appearance live (Settings › Appearance or the system switching).
    public func apply(theme: ShinTheme) {
        self.theme = theme
        addButton = ShinGlassButton(theme: theme, title: MigrationRecoveryScreen.addComputerTitle, prominent: true,
                                    environment: glassEnvironment)
        sendButton = ShinGlassButton(theme: theme, title: MigrationRecoveryScreen.sendDiagnosticsTitle, prominent: false,
                                     environment: glassEnvironment)
        guard isViewLoaded else { return }
        stack.arrangedSubviews.filter { $0 is ShinButtonBase }.forEach { $0.removeFromSuperview() }
        installButtons()
        refreshAppearance()
    }

    public func refreshAppearance() {
        let category = dynCategory ?? traitCollection.preferredContentSizeCategory
        let device = MigrationRecoveryScreen.deviceName(for: traitCollection.userInterfaceIdiom)
        view.backgroundColor = theme.canvas.uiColor
        iconView.tintColor = theme.textSecondary.uiColor
        titleLabel.font = ShinTypography.font(for: .title2, category: category)
        titleLabel.textColor = theme.text.uiColor
        messageLabel.text = MigrationRecoveryScreen.unreadableMessage + " "
            + MigrationRecoveryScreen.unreadableDetail(deviceName: device)
        messageLabel.font = ShinTypography.font(for: .body, category: category)
        messageLabel.textColor = theme.textSecondary.uiColor
    }
}
#endif
