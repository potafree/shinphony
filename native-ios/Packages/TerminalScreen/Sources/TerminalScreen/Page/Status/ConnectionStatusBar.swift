#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

/// The connection status line between the top bar and the canvas. It is part of the frame, takes its own height and
/// collapses when the session is connected, so it never covers the terminal (M54). Colours come from theme roles
/// only: a status dot with text, and a transparent Retry (R18).
@MainActor
public final class ConnectionStatusBar: UIView {
    static let dotDiameter: CGFloat = 6
    static let indicatorSide: CGFloat = 20
    public let componentTheme: ShinTheme
    /// Holds the status dot or, while a connect runs, the spinner, so the message keeps one fixed left edge.
    public let indicator = UIView()
    public let dot = UIView()
    public let spinner = UIActivityIndicatorView(style: .medium)
    public let messageLabel = UILabel()
    public let retryButton: ShinTextAction
    public let cancelButton: ShinTextAction
    public private(set) var banner: ConnectionBanner?
    public var onRetry: (() -> Void)?
    public var onCancel: (() -> Void)?
    private var category: UIContentSizeCategory?

    public init(theme: ShinTheme) {
        componentTheme = theme
        retryButton = ShinTextAction(theme: theme, title: L10n.Common.retry, confirm: true)
        cancelButton = ShinTextAction(theme: theme, title: L10n.Common.cancel, confirm: false)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        directionalLayoutMargins = .zero
        backgroundColor = theme.frame.uiColor
        accessibilityIdentifier = "terminal-connection-status"

        indicator.translatesAutoresizingMaskIntoConstraints = false
        indicator.isAccessibilityElement = false
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.layer.cornerRadius = Self.dotDiameter / 2
        dot.isAccessibilityElement = false
        dot.isUserInteractionEnabled = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.color = theme.textSecondary.uiColor
        spinner.hidesWhenStopped = true
        spinner.isUserInteractionEnabled = false
        spinner.accessibilityIdentifier = "terminal-connection-spinner"
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.numberOfLines = 0
        messageLabel.accessibilityIdentifier = "terminal-connection-message"
        retryButton.translatesAutoresizingMaskIntoConstraints = false
        retryButton.accessibilityIdentifier = "terminal-connection-retry"
        retryButton.onTap = { [weak self] in self?.onRetry?() }
        retryButton.setContentHuggingPriority(.required, for: .horizontal)
        retryButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.accessibilityIdentifier = "terminal-connection-cancel"
        cancelButton.onTap = { [weak self] in self?.onCancel?() }
        cancelButton.setContentHuggingPriority(.required, for: .horizontal)
        cancelButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        [indicator, messageLabel, retryButton, cancelButton].forEach(addSubview)
        [dot, spinner].forEach(indicator.addSubview)

        let minimum = heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch))
        minimum.priority = .required - 1
        NSLayoutConstraint.activate([
            minimum,
            indicator.widthAnchor.constraint(equalToConstant: Self.indicatorSide),
            indicator.heightAnchor.constraint(equalToConstant: Self.indicatorSide),
            indicator.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            indicator.centerYAnchor.constraint(equalTo: messageLabel.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: Self.dotDiameter),
            dot.heightAnchor.constraint(equalToConstant: Self.dotDiameter),
            dot.centerXAnchor.constraint(equalTo: indicator.centerXAnchor),
            dot.centerYAnchor.constraint(equalTo: indicator.centerYAnchor),
            spinner.centerXAnchor.constraint(equalTo: indicator.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: indicator.centerYAnchor),
            messageLabel.leadingAnchor.constraint(equalTo: indicator.trailingAnchor, constant: CGFloat(ShinSpacing.sm)),
            (messageLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: CGFloat(ShinSpacing.sm))).withPriority(.required - 1),
            (messageLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -CGFloat(ShinSpacing.sm))).withPriority(.required - 1),
            messageLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            retryButton.leadingAnchor.constraint(greaterThanOrEqualTo: messageLabel.trailingAnchor, constant: CGFloat(ShinSpacing.sm)),
            retryButton.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor, constant: -CGFloat(ShinSpacing.xs)),
            retryButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            (retryButton.topAnchor.constraint(greaterThanOrEqualTo: topAnchor)).withPriority(.required - 1),
            (retryButton.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor)).withPriority(.required - 1),
            cancelButton.leadingAnchor.constraint(greaterThanOrEqualTo: messageLabel.trailingAnchor, constant: CGFloat(ShinSpacing.sm)),
            cancelButton.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor, constant: -CGFloat(ShinSpacing.xs)),
            cancelButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            (cancelButton.topAnchor.constraint(greaterThanOrEqualTo: topAnchor)).withPriority(.required - 1),
            (cancelButton.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor)).withPriority(.required - 1)
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.category = self.traitCollection.preferredContentSizeCategory
            self.refreshAppearance()
        }
        apply(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public func setContentSizeCategory(_ category: UIContentSizeCategory) {
        guard category != self.category else { return }
        self.category = category
        refreshAppearance()
    }

    public func apply(_ banner: ConnectionBanner?) {
        self.banner = banner
        isHidden = banner == nil
        messageLabel.text = banner?.message
        if let title = banner?.retryTitle {
            retryButton.isHidden = false
            var configuration = retryButton.configuration ?? .plain()
            configuration.title = title
            retryButton.configuration = configuration
            retryButton.accessibilityLabel = title
        } else {
            retryButton.isHidden = true
        }
        // A connect under way has no retry title; it shows the spinner and Cancel instead of the dot and Retry.
        let connecting = banner != nil && banner?.retryTitle == nil
        cancelButton.isHidden = !connecting
        var cancelConfiguration = cancelButton.configuration ?? .plain()
        cancelConfiguration.title = L10n.Common.cancel
        cancelButton.configuration = cancelConfiguration
        cancelButton.accessibilityLabel = L10n.Common.cancel
        if connecting {
            spinner.isHidden = false
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
            spinner.isHidden = true
        }
        refreshAppearance()
    }

    private func refreshAppearance() {
        messageLabel.font = ShinTypography.font(for: .subheadline, category: (category ?? traitCollection.preferredContentSizeCategory))
        messageLabel.textColor = componentTheme.text.uiColor
        let tone: ShinColor
        switch banner?.tone {
        case .progress?: tone = componentTheme.info
        case .attention?: tone = componentTheme.warning
        case .failure?, nil: tone = componentTheme.danger
        }
        dot.backgroundColor = tone.uiColor
        dot.isHidden = banner != nil && banner?.retryTitle == nil
        spinner.color = componentTheme.textSecondary.uiColor
        retryButton.refreshAppearance()
        cancelButton.refreshAppearance()
    }
}
private extension NSLayoutConstraint {
    func withPriority(_ priority: UILayoutPriority) -> NSLayoutConstraint {
        self.priority = priority
        return self
    }
}
#endif
