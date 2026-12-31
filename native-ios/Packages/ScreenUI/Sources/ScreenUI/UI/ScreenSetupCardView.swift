#if canImport(UIKit)
import Foundation
import ShinDesign
import ShinL10n
import UIKit

/// What `ScreenSetupCardView` shows for one moment of the inline setup (a snapshot of the coordinator).
struct ScreenSetupCardContent: Equatable {
    var hostName: String
    var platform: ScreenHostPlatform
    var requirement: ScreenSetupRequirement
    var phase: ScreenOnboardingPhase
    var hook: ScreenOnboardingStepState
    var app: ScreenOnboardingStepState
    var permission: ScreenOnboardingStepState
    var showsPermissionStep: Bool

    var primaryTitle: String {
        switch requirement {
        case .switchedOff: L10n.Screen.setupPrimaryTurnOn
        case .needsPermissions: L10n.Screen.setupPrimaryPermissions(hostName)
        case .needsHookInstall, .needsHookUpdate, .needsAppInstall: L10n.Screen.setupPrimary
        }
    }

    var subtitle: String {
        switch requirement {
        case .switchedOff:
            return L10n.Screen.setupSubtitleOff
        case let .needsPermissions(target):
            switch target {
            case .macOS: return L10n.Screen.setupSubtitlePermissionsMac
            case .linux: return L10n.Screen.setupSubtitlePermissionsLinux
            case .windows, .unknown: break
            }
        case .needsHookInstall, .needsHookUpdate, .needsAppInstall:
            break
        }
        switch platform {
        case .windows: return L10n.Screen.setupSubtitleWindows
        case .macOS: return L10n.Screen.setupSubtitleMac
        case .linux: return L10n.Screen.setupSubtitleLinux
        case .unknown: return L10n.Screen.setupSubtitleUnknown
        }
    }
}

/// The inline guided setup card (DESIGN.md D1-D3): a centred `raised` surface, 16 pt continuous corners, one
/// inverted primary action, and, once it runs, a compact checklist. It re-renders from a snapshot on every change.
@MainActor
final class ScreenSetupCardView: UIView {
    var onPrimary: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onCheckAgain: (() -> Void)?

    private(set) var primaryTitle = ""
    private let stack = UIStackView()
    private let glassEnvironment: ShinGlassEnvironment?
    private var theme: ShinTheme

    init(theme: ShinTheme, glassEnvironment: ShinGlassEnvironment?) {
        self.theme = theme
        self.glassEnvironment = glassEnvironment
        super.init(frame: .zero)
        accessibilityIdentifier = "screen.setup"
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = ShinRadius.cardContinuous
        layer.cornerCurve = .continuous
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = CGFloat(ShinSpacing.sm)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: CGFloat(ShinSpacing.xl)),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -CGFloat(ShinSpacing.xl)),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -CGFloat(ShinSpacing.lg))
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(theme newTheme: ShinTheme, category: UIContentSizeCategory, content: ScreenSetupCardContent) {
        theme = newTheme
        backgroundColor = theme.raised.uiColor
        layer.borderWidth = theme.isDark ? 0 : 0.5
        layer.borderColor = theme.cardBorder.uiColor.cgColor
        primaryTitle = content.primaryTitle

        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let icon = UIImageView(
            image: UIImage(systemName: "display", withConfiguration: UIImage.SymbolConfiguration(pointSize: 28, weight: .regular))
        )
        icon.tintColor = theme.textSecondary.uiColor
        icon.contentMode = .scaleAspectFit
        icon.isAccessibilityElement = false
        icon.heightAnchor.constraint(equalToConstant: 32).isActive = true
        stack.addArrangedSubview(icon)
        stack.setCustomSpacing(CGFloat(ShinSpacing.md), after: icon)

        let title = makeLabel(
            L10n.Screen.setupTitle(content.hostName), style: .headline, color: theme.text, category: category
        )
        title.accessibilityIdentifier = "screen.setup.title"
        title.accessibilityTraits = .header
        stack.addArrangedSubview(title)

        let subtitle = makeLabel(content.subtitle, style: .subheadline, color: theme.textSecondary, category: category)
        subtitle.accessibilityIdentifier = "screen.setup.subtitle"
        stack.addArrangedSubview(subtitle)
        stack.setCustomSpacing(CGFloat(ShinSpacing.lg), after: subtitle)

        let showsChecklist = content.phase != .idle
        if showsChecklist {
            let list = UIStackView()
            list.axis = .vertical
            list.spacing = CGFloat(ShinSpacing.sm)
            list.addArrangedSubview(makeRow(
                id: "hook", name: L10n.Screen.setupRowHook, state: content.hook,
                text: statusText(.hook, content.hook, content), category: category
            ))
            list.addArrangedSubview(makeRow(
                id: "app", name: L10n.Screen.setupRowApp, state: content.app,
                text: statusText(.app, content.app, content), category: category
            ))
            if content.showsPermissionStep {
                list.addArrangedSubview(makeRow(
                    id: "permission", name: L10n.Screen.setupRowPermission(content.hostName), state: content.permission,
                    text: statusText(.permission, content.permission, content), category: category
                ))
            }
            stack.addArrangedSubview(list)
        }

        switch content.phase {
        case let .failed(message):
            stack.addArrangedSubview(makeMessage(message, color: theme.danger, category: category))
            stack.addArrangedSubview(makePrimary(content.primaryTitle, category: category))
        case .timedOut:
            stack.addArrangedSubview(makeMessage(L10n.Screen.setupTimedOut, color: theme.textSecondary, category: category))
            stack.addArrangedSubview(makeButton(
                L10n.Screen.checkAgain, id: "screen.setup.checkAgain", prominent: true, category: category
            ) { [weak self] in self?.onCheckAgain?() })
            stack.addArrangedSubview(makeOpenSettings(category: category))
        case .waitingForPermission:
            stack.addArrangedSubview(makeOpenSettings(category: category))
        case .idle:
            stack.addArrangedSubview(makePrimary(content.primaryTitle, category: category))
        case .running, .connected:
            break
        }
    }

    private func statusText(_ step: ScreenOnboardingStep, _ state: ScreenOnboardingStepState, _ content: ScreenSetupCardContent) -> String {
        switch (step, state) {
        case (_, .pending): L10n.Screen.setupStateWaiting
        case (.hook, .active): L10n.Screen.setupStateHookInstalling
        case (.hook, .done): L10n.Screen.setupStateHookReady
        case (.app, .active): L10n.Screen.setupStateAppInstalling
        case (.app, .done): L10n.Screen.setupStateAppRunning
        case (.permission, .active): L10n.Screen.setupStatePermissionWaiting(content.hostName)
        case (.permission, .done): L10n.Screen.setupStatePermissionGranted
        }
    }

    private func makeLabel(
        _ text: String, style: ShinTextRole, color: ShinColor, category: UIContentSizeCategory
    ) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = ShinTypography.font(for: style, category: category)
        label.textColor = color.uiColor
        label.textAlignment = .center
        label.numberOfLines = 0
        fitWidthKeepHeight(label)
        return label
    }

    /// Wrapping text yields to the card's width but never loses height (no clipped rows, no collapsed card).
    private func fitWidthKeepHeight(_ label: UILabel) {
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
    }

    private func makeMessage(_ text: String, color: ShinColor, category: UIContentSizeCategory) -> UILabel {
        let label = makeLabel(text, style: .subheadline, color: color, category: category)
        label.accessibilityIdentifier = "screen.setup.message"
        return label
    }

    private func makeRow(
        id: String, name: String, state: ScreenOnboardingStepState, text: String, category: UIContentSizeCategory
    ) -> UIView {
        let indicator = makeIndicator(state)
        let nameLabel = UILabel()
        nameLabel.text = name
        nameLabel.font = ShinTypography.font(for: .subheadline, category: category)
        nameLabel.textColor = theme.text.uiColor
        nameLabel.numberOfLines = 0
        fitWidthKeepHeight(nameLabel)
        let statusLabel = UILabel()
        statusLabel.text = text
        statusLabel.font = ShinTypography.font(for: .subheadline, category: category)
        statusLabel.textColor = theme.textSecondary.uiColor
        statusLabel.numberOfLines = 0
        fitWidthKeepHeight(statusLabel)

        let isAX = category.isAccessibilityCategory
        let texts = UIStackView(arrangedSubviews: [nameLabel, statusLabel])
        texts.axis = isAX ? .vertical : .horizontal
        texts.alignment = isAX ? .leading : .firstBaseline
        texts.spacing = CGFloat(ShinSpacing.sm)
        if !isAX {
            nameLabel.setContentHuggingPriority(.required, for: .horizontal)
            nameLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            statusLabel.textAlignment = .right
        }

        let row = UIStackView(arrangedSubviews: [indicator, texts])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = CGFloat(ShinSpacing.md)
        row.accessibilityIdentifier = "screen.setup.row.\(id)"
        row.isAccessibilityElement = true
        row.accessibilityLabel = "\(name), \(text)"
        row.accessibilityTraits = .staticText
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 24).isActive = true
        return row
    }

    private func makeIndicator(_ state: ScreenOnboardingStepState) -> UIView {
        let box = UIView()
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 20).isActive = true
        box.heightAnchor.constraint(equalToConstant: 20).isActive = true
        let inner: UIView
        switch state {
        case .pending:
            let dot = UIImageView(
                image: UIImage(systemName: "circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 6, weight: .regular))
            )
            dot.tintColor = theme.textTertiary.uiColor
            inner = dot
        case .active:
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.color = theme.textSecondary.uiColor
            spinner.startAnimating()
            inner = spinner
        case .done:
            let check = UIImageView(
                image: UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
            )
            check.tintColor = theme.text.uiColor
            inner = check
        }
        inner.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            inner.centerYAnchor.constraint(equalTo: box.centerYAnchor)
        ])
        return box
    }

    private func makePrimary(_ title: String, category: UIContentSizeCategory) -> UIView {
        makeButton(title, id: "screen.setup.primary", prominent: true, category: category) { [weak self] in
            self?.onPrimary?()
        }
    }

    private func makeOpenSettings(category: UIContentSizeCategory) -> UIView {
        let button = ShinTextAction(theme: theme, title: L10n.Screen.setupOpenSettingsAgain) { [weak self] in
            self?.onOpenSettings?()
        }
        button.accessibilityIdentifier = "screen.setup.openSettings"
        button.setContentSizeCategory(category)
        return button
    }

    private func makeButton(
        _ title: String, id: String, prominent: Bool, category: UIContentSizeCategory, action: @escaping () -> Void
    ) -> ShinGlassButton {
        let button = ShinGlassButton(
            theme: theme, title: title, prominent: prominent, environment: glassEnvironment, onTap: action
        )
        button.accessibilityIdentifier = id
        button.setContentSizeCategory(category)
        return button
    }
}
#endif
