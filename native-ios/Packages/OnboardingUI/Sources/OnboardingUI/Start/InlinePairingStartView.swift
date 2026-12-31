import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// The regular-width (iPad) empty-Home right column: an inline live pairing start so the user can
/// copy the command and scan/paste without opening the sheet. Native OS segmented control,
/// one-line command card with its copy icon, then Scan code / Paste link (secondary; the hero
/// keeps the screen's one primary button).
@MainActor
public final class InlinePairingStartView: UIStackView {
    public let platformSegmented: UISegmentedControl
    private let platformScroll: PlatformSegmentedScrollView
    public let commandCard: PairingCommandCardView
    public let scanButton: ShinGlassButton
    public let pasteButton: ShinGlassButton
    private let onScan: () -> Void
    private let onPasteLink: () -> Void
    private var lastCategory: UIContentSizeCategory?

    public init(theme: ShinTheme, glassEnvironment: ShinGlassEnvironment? = nil,
                onScan: @escaping () -> Void, onPasteLink: @escaping () -> Void) {
        self.onScan = onScan
        self.onPasteLink = onPasteLink
        let platform = PairingPageSupport.platformSegmented(
            theme: theme, windows: false, identifier: "home.inline.step1.platform")
        platformScroll = platform
        platformSegmented = platform.control
        commandCard = PairingCommandCardView(
            theme: theme, command: PairingFlowModel.posixInstallCommand, identifierPrefix: "home.inline.step1")
        scanButton = ShinGlassButton(
            theme: theme, title: L10n.Onboarding.scanCode, prominent: false, environment: glassEnvironment,
            onTap: { onScan() })
        pasteButton = ShinGlassButton(
            theme: theme, title: L10n.Onboarding.pasteLink, prominent: false, environment: glassEnvironment,
            onTap: { onPasteLink() })
        super.init(frame: .zero)
        // Inside a card the opaque fallback uses the raised control surface (D3), so the
        // secondary buttons stay visible against the card's app-surface in both appearances.
        let env = glassEnvironment ?? .current
        if !env.usesGlass {
            for button in [scanButton, pasteButton] {
                var configuration = button.configuration
                configuration?.background.backgroundColor = theme.surfaceRaised.uiColor
                button.configuration = configuration
            }
        }
        accessibilityIdentifier = "home.inline"
        axis = .vertical
        alignment = .fill
        spacing = CGFloat(ShinSpacing.lg)

        let step1 = InlineCardView(theme: theme, identifier: "home.inline.step1")
        let title1 = StartLabel(L10n.Onboarding.inlineStep1, role: .title3, color: theme.text,
                                identifier: "home.inline.step1.title")
        title1.accessibilityTraits = .header
        let body1 = StartLabel(
            L10n.Onboarding.inlineStep1Body,
            role: .subheadline, color: theme.textSecondary, identifier: "home.inline.step1.body")
        step1.addArrangedSubview(title1)
        step1.addArrangedSubview(body1)
        step1.setCustomSpacing(CGFloat(ShinSpacing.md), after: body1)
        step1.addArrangedSubview(platformScroll)
        step1.addArrangedSubview(commandCard)

        let step2 = InlineCardView(theme: theme, identifier: "home.inline.step2")
        let title2 = StartLabel(L10n.Onboarding.inlineStep2, role: .title3, color: theme.text,
                                identifier: "home.inline.step2.title")
        title2.accessibilityTraits = .header
        let body2 = StartLabel(
            L10n.Onboarding.inlineStep2Body,
            role: .subheadline, color: theme.textSecondary, identifier: "home.inline.step2.body")
        scanButton.accessibilityIdentifier = "home.inline.scan"
        pasteButton.accessibilityIdentifier = "home.inline.paste"
        let actions = StartButtonRow([scanButton, pasteButton], regularAlignment: .fill, stackedAlignment: .fill)
        step2.addArrangedSubview(title2)
        step2.addArrangedSubview(body2)
        step2.setCustomSpacing(CGFloat(ShinSpacing.md), after: body2)
        step2.addArrangedSubview(actions)
        scanButton.widthAnchor.constraint(equalTo: pasteButton.widthAnchor).isActive = true

        addArrangedSubview(step1)
        addArrangedSubview(step2)
        platformSegmented.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            commandCard.setCommand(platformSegmented.selectedSegmentIndex == 1
                ? PairingFlowModel.windowsInstallCommand : PairingFlowModel.posixInstallCommand)
        }, for: .valueChanged)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let category = PairingPageSupport.effectiveCategory(for: self)
        if lastCategory != category {
            lastCategory = category
            PairingPageSupport.syncDynamicType(in: self, category: category)
        }
    }

    @objc private func platformChanged(_ sender: UISegmentedControl) {
        commandCard.setCommand(sender.selectedSegmentIndex == 1
            ? PairingFlowModel.windowsInstallCommand : PairingFlowModel.posixInstallCommand)
    }
}

/// A content-layer card as a stack view, so its height follows its arranged content.
@MainActor
final class InlineCardView: UIStackView {
    init(theme: ShinTheme, identifier: String) {
        super.init(frame: .zero)
        accessibilityIdentifier = identifier
        axis = .vertical
        alignment = .fill
        spacing = CGFloat(ShinSpacing.sm)
        isLayoutMarginsRelativeArrangement = true
        directionalLayoutMargins = NSDirectionalEdgeInsets(
            top: CGFloat(ShinSpacing.lg), leading: CGFloat(ShinSpacing.lg),
            bottom: CGFloat(ShinSpacing.lg), trailing: CGFloat(ShinSpacing.lg))
        backgroundColor = theme.raised.uiColor
        layer.cornerRadius = CGFloat(ShinRadius.cardContinuous)
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        layer.borderColor = theme.hairline.uiColor.cgColor
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }
}
#endif
