import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// The notification permission prompt card: a centred symbol, title2, body and one
/// primary action above one quiet secondary. The app presents this in a form sheet;
/// the 640 pt readable width keeps it a card on iPad.
@MainActor
public final class NotificationPermissionPromptViewController: UIViewController {
    public let theme: ShinTheme
    private let onAllow: () -> Void
    private let onLater: () -> Void

    public init(
        theme: ShinTheme,
        onAllow: @escaping () -> Void = {},
        onLater: @escaping () -> Void = {}
    ) {
        self.theme = theme
        self.onAllow = onAllow
        self.onLater = onLater
        super.init(nibName: nil, bundle: nil)
        title = L10n.Notify.title
        navigationItem.title = L10n.Notify.title
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.canvas.uiColor
        let (_, stack) = NotifyStyle.scrollStack(
            in: self, theme: theme, scrollID: "notify-permission.scroll", spacing: CGFloat(ShinSpacing.lg))

        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = theme.raised.uiColor
        card.layer.cornerRadius = CGFloat(ShinRadius.cardContinuous)
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 0.5
        card.layer.borderColor = theme.cardBorder.uiColor.cgColor
        card.accessibilityIdentifier = "notify-permission.card"
        stack.addArrangedSubview(card)

        let content = UIStackView()
        content.translatesAutoresizingMaskIntoConstraints = false
        content.axis = .vertical
        content.alignment = .center
        content.spacing = CGFloat(ShinSpacing.md)
        card.addSubview(content)
        let pad = CGFloat(ShinSpacing.xl)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: card.topAnchor, constant: pad),
            content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -pad),
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: pad),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -pad),
        ])

        let symbol = NotifyStyle.symbolView("bell.badge", color: theme.textSecondary, id: "notify-permission.symbol", pointSize: 40)
        let title = NotifyLabel(
            L10n.Notify.stayClose, role: .title2, color: theme.text,
            id: "notify-permission.title", alignment: .center)
        let body = NotifyLabel(
            L10n.Notify.promptBody,
            role: .body, color: theme.textSecondary, id: "notify-permission.body", alignment: .center)
        content.addArrangedSubview(symbol)
        content.addArrangedSubview(title)
        content.addArrangedSubview(body)
        content.setCustomSpacing(CGFloat(ShinSpacing.lg), after: body)

        let allow = ShinGlassButton(theme: theme, title: L10n.Notify.allowNotifications, prominent: true, environment: NotifyStyle.glassEnvironment) { [weak self] in
            self?.onAllow()
        }
        allow.accessibilityIdentifier = "notify-permission.allow"
        allow.translatesAutoresizingMaskIntoConstraints = false
        content.addArrangedSubview(allow)
        allow.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        let later = ShinGlassButton(theme: theme, title: L10n.Notify.notNow, prominent: false, environment: NotifyStyle.glassEnvironment) { [weak self] in
            self?.onLater()
        }
        later.accessibilityIdentifier = "notify-permission.later"
        later.translatesAutoresizingMaskIntoConstraints = false
        content.addArrangedSubview(later)
        later.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
    }
}
#endif
