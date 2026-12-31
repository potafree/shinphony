import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// D5: the empty-Home Welcome Hero — one multitone SF Symbol (≤ 120 pt), `title1` headline, one
/// `callout` sentence, one full-width primary "Pair a Computer", and two quiet links
/// ("Connect with SSH instead", "How it works"). No 5-bullet Getting started list.
@MainActor
public final class EmptyHomeHeroView: UIStackView {
    public let pairButton: ShinGlassButton
    public let connectSSHButton: ShinTextAction
    public let howItWorksButton: ShinTextAction
    private let bodyLabel: StartLabel
    private var lastIdiom: UIUserInterfaceIdiom?

    public init(theme: ShinTheme, glassEnvironment: ShinGlassEnvironment? = nil,
                onPairComputer: @escaping () -> Void, onConnectSSH: @escaping () -> Void,
                onOpenDocs: @escaping (URL) -> Void) {
        pairButton = ShinGlassButton(
            theme: theme, title: L10n.Onboarding.pairComputer, prominent: true,
            environment: glassEnvironment, onTap: onPairComputer)
        connectSSHButton = ShinTextAction(theme: theme, title: L10n.Onboarding.sshInstead, link: true, onTap: onConnectSSH)
        howItWorksButton = ShinTextAction(theme: theme, title: L10n.Onboarding.howItWorks, link: true) {
            onOpenDocs(shinphonyDocs("install-hook"))
        }
        bodyLabel = StartLabel(
            L10n.Onboarding.heroBody(OnboardingDeviceCopy.currentDeviceName),
            role: .callout, color: theme.textSecondary, identifier: "home.hero.body")
        super.init(frame: .zero)
        accessibilityIdentifier = "home.hero"
        axis = .vertical
        alignment = .fill
        spacing = CGFloat(ShinSpacing.md)
        pairButton.accessibilityIdentifier = "home.hero.pair"
        connectSSHButton.accessibilityIdentifier = "home.hero.ssh"
        connectSSHButton.accessibilityTraits.insert(.link)
        howItWorksButton.accessibilityIdentifier = "home.hero.howItWorks"
        howItWorksButton.accessibilityLabel = L10n.Onboarding.howItWorksOpensWebsite
        howItWorksButton.accessibilityTraits.insert(.link)

        let symbol = HeroSymbolView(theme: theme)
        symbol.accessibilityIdentifier = "home.hero.symbol"
        let symbolRow = UIView()
        symbolRow.translatesAutoresizingMaskIntoConstraints = false
        symbolRow.addSubview(symbol)
        NSLayoutConstraint.activate([
            symbol.topAnchor.constraint(equalTo: symbolRow.topAnchor),
            symbol.bottomAnchor.constraint(equalTo: symbolRow.bottomAnchor),
            symbol.centerXAnchor.constraint(equalTo: symbolRow.centerXAnchor)
        ])

        let title = StartLabel(L10n.Onboarding.heroTitle, role: .title1, color: theme.text,
                               identifier: "home.hero.title")
        title.accessibilityTraits = .header
        title.textAlignment = .center
        bodyLabel.textAlignment = .center

        let links = UIStackView(arrangedSubviews: [connectSSHButton, howItWorksButton])
        links.axis = .vertical
        links.alignment = .center
        links.spacing = CGFloat(ShinSpacing.xs)

        [symbolRow, title, bodyLabel, pairButton, links].forEach(addArrangedSubview)
        setCustomSpacing(CGFloat(ShinSpacing.lg), after: bodyLabel)
        setCustomSpacing(CGFloat(ShinSpacing.lg), after: symbolRow)
        setCustomSpacing(CGFloat(ShinSpacing.sm), after: pairButton)
        refreshCopy()
        registerForTraitChanges([UITraitUserInterfaceIdiom.self]) { (self: Self, _: UITraitCollection) in
            self.refreshCopy()
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        if lastIdiom != traitCollection.userInterfaceIdiom {
            refreshCopy()
        }
    }

    private func refreshCopy() {
        lastIdiom = traitCollection.userInterfaceIdiom
        let device = OnboardingDeviceCopy.deviceName(for: traitCollection)
        bodyLabel.text = L10n.Onboarding.heroBody(device)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }
}

/// The hero's multitone SF Symbol: 96 pt at Large, growing with `title1` Dynamic Type up to 120 pt.
@MainActor
final class HeroSymbolView: UIView {
    private let theme: ShinTheme
    private let imageView = UIImageView()
    private var sideConstraint: NSLayoutConstraint?
    private var currentSide: CGFloat = 96
    private var lastIdiom: UIUserInterfaceIdiom?

    init(theme: ShinTheme) {
        self.theme = theme
        super.init(frame: .zero)
        isAccessibilityElement = false
        translatesAutoresizingMaskIntoConstraints = false
        imageView.contentMode = .scaleAspectFit
        imageView.tintColor = theme.accent.uiColor
        imageView.isAccessibilityElement = false
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
        addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        let first = widthAnchor.constraint(equalToConstant: 96)
        first.isActive = true
        heightAnchor.constraint(equalTo: widthAnchor).isActive = true
        sideConstraint = first
        refresh()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceIdiom.self]) { (self: Self, _: UITraitCollection) in
            self.refresh()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if lastIdiom != traitCollection.userInterfaceIdiom {
            refresh()
        }
    }

    func refresh() {
        lastIdiom = traitCollection.userInterfaceIdiom
        let category = traitCollection.preferredContentSizeCategory
        let titleSize = ShinTypography.font(for: .title1, category: category).pointSize
        let baseSize = ShinTypography.spec(.title1).baseSize
        let side = min(120, max(96, 96 * titleSize / CGFloat(baseSize)))
        currentSide = side
        sideConstraint?.constant = side
        let config = UIImage.SymbolConfiguration(pointSize: side * 0.86, weight: .regular)
            .applying(UIImage.SymbolConfiguration(hierarchicalColor: theme.accent.uiColor))
        let symbolName = OnboardingDeviceCopy.heroSymbolName(for: traitCollection)
        imageView.image = UIImage(systemName: symbolName, withConfiguration: config)
    }
}
#endif
