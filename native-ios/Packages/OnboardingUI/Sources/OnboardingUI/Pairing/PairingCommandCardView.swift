import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// D5 / R2 review: the install command card — one-line monospaced command in a horizontal
/// scroll view, with a trailing 44 pt copy icon button inside the card (`doc.on.doc` →
/// `checkmark` + "Copied" for 1.5 s + success haptic). Used in pairing step 1 and the inline
/// regular-width start column.
@MainActor
public final class PairingCommandCardView: UIView {
    public let commandScroll: UIScrollView
    public let commandLabel: UILabel
    public let copyButton: ShinIconButton
    public let copiedLabel: UILabel
    public var onCopyHandler: (String) -> Void
    public var feedback: @MainActor () -> Void = {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.success)
    }
    public var copiedDuration: TimeInterval = 1.5
    private let theme: ShinTheme
    private var command: String
    private var copyResetTimer: Timer?

    public init(theme: ShinTheme, command: String, identifierPrefix: String,
                onCopy: ((String) -> Void)? = nil) {
        self.theme = theme
        self.command = command
        onCopyHandler = onCopy ?? { UIPasteboard.general.string = $0 }
        commandScroll = UIScrollView()
        commandLabel = StartLabel(command, role: .monoMeta, color: theme.text,
                                  identifier: "\(identifierPrefix).command")
        copyButton = ShinIconButton(theme: theme, systemImage: "doc.on.doc", label: L10n.Onboarding.copyCommand)
        copiedLabel = StartLabel(L10n.Common.copied, role: .caption, color: theme.textSecondary,
                                 identifier: "\(identifierPrefix).copied")
        super.init(frame: .zero)
        accessibilityIdentifier = "\(identifierPrefix).card"
        backgroundColor = theme.raised.uiColor
        layer.cornerRadius = CGFloat(ShinRadius.cardContinuous)
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        layer.borderColor = theme.hairline.uiColor.cgColor
        layer.masksToBounds = true

        commandScroll.translatesAutoresizingMaskIntoConstraints = false
        commandScroll.accessibilityIdentifier = "\(identifierPrefix).scroll"
        commandScroll.showsHorizontalScrollIndicator = true
        commandScroll.showsVerticalScrollIndicator = false
        commandScroll.alwaysBounceHorizontal = true
        commandScroll.isDirectionalLockEnabled = true
        commandScroll.setContentHuggingPriority(.defaultLow, for: .horizontal)
        commandScroll.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        commandLabel.translatesAutoresizingMaskIntoConstraints = false
        commandLabel.numberOfLines = 1
        commandLabel.lineBreakMode = .byClipping
        commandLabel.accessibilityLabel = L10n.Onboarding.installCommand
        commandLabel.setContentHuggingPriority(.required, for: .horizontal)
        commandLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        commandScroll.addSubview(commandLabel)
        NSLayoutConstraint.activate([
            commandLabel.topAnchor.constraint(equalTo: commandScroll.contentLayoutGuide.topAnchor),
            commandLabel.bottomAnchor.constraint(equalTo: commandScroll.contentLayoutGuide.bottomAnchor),
            commandLabel.leadingAnchor.constraint(equalTo: commandScroll.contentLayoutGuide.leadingAnchor),
            commandLabel.trailingAnchor.constraint(equalTo: commandScroll.contentLayoutGuide.trailingAnchor),
            commandScroll.heightAnchor.constraint(equalTo: commandLabel.heightAnchor)
        ])

        copiedLabel.numberOfLines = 1
        copiedLabel.isHidden = true
        copiedLabel.setContentHuggingPriority(.required, for: .horizontal)
        copiedLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        copyButton.accessibilityIdentifier = "\(identifierPrefix).copy"
        copyButton.onTap = { [weak self] in self?.copyCommand() }
        copyButton.setContentHuggingPriority(.required, for: .horizontal)
        copyButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [commandScroll, copiedLabel, copyButton])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = CGFloat(ShinSpacing.sm)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: CGFloat(ShinSpacing.xs)),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -CGFloat(ShinSpacing.xs)),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -CGFloat(ShinSpacing.xs)),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch) - 2 * CGFloat(ShinSpacing.xs))
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public func setCommand(_ text: String) {
        command = text
        commandLabel.text = text
        commandScroll.setContentOffset(.zero, animated: false)
    }

    private func copyCommand() {
        onCopyHandler(command)
        feedback()
        flashCopied()
    }

    private func flashCopied() {
        copiedLabel.isHidden = false
        setCopyIcon("checkmark", label: L10n.Common.copied)
        copyResetTimer?.invalidate()
        copyResetTimer = Timer.scheduledTimer(withTimeInterval: copiedDuration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.clearCopied() }
        }
    }

    private func clearCopied() {
        copiedLabel.isHidden = true
        setCopyIcon("doc.on.doc", label: L10n.Onboarding.copyCommand)
    }

    private func setCopyIcon(_ name: String, label: String) {
        var configuration = copyButton.configuration
        let symbol = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular))
        configuration?.image = symbol
        copyButton.configuration = configuration
        copyButton.accessibilityLabel = label
    }
}
#endif
