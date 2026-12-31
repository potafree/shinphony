#if canImport(UIKit)
import Sessions
import ShinDesign
import UIKit

/// The selected helper's card (#913 §4.2): agent mark, name (headline) and status dot + word on one row, then
/// "address · on machine · path · turn N" (monoMeta) and the agent's status message. An opaque content-layer
/// surface (`raised`), never glass; at accessibility sizes the top row stacks vertically and every label wraps.
@MainActor
public final class HerdrHelperHeaderCardView: UIView {
    public let nameLabel = UILabel()
    public let statusDot = UIView()
    public let statusLabel = UILabel()
    public let metaLabel = UILabel()
    public let messageLabel = UILabel()

    private let theme: ShinTheme
    private let markSlot = UIView()
    private let topRow = UIStackView()
    private let nameRow = UIStackView()
    private let statusRow = UIStackView()
    private let column = UIStackView()
    private var mark: ShinAgentMark?
    private var category: UIContentSizeCategory = .large

    init(theme: ShinTheme) {
        self.theme = theme
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "helpers-header-card"
        backgroundColor = theme.raised.uiColor
        ShinGlass.applyContinuousCorners(to: self, radius: ShinRadius.cardContinuous)
        layer.borderWidth = theme.cardBorder == .transparent ? 0 : 0.5
        layer.borderColor = theme.cardBorder.uiColor.cgColor

        markSlot.translatesAutoresizingMaskIntoConstraints = false
        for label in [nameLabel, statusLabel, metaLabel, messageLabel] {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.numberOfLines = 0
            label.lineBreakMode = .byWordWrapping
            label.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        nameLabel.accessibilityIdentifier = "helpers-header-name"
        statusLabel.accessibilityIdentifier = "helpers-header-status"
        metaLabel.accessibilityIdentifier = "helpers-header-meta"
        messageLabel.accessibilityIdentifier = "helpers-header-message"
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusDot.layer.cornerRadius = HerdrHelpersBarButton.dotDiameter / 2
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        nameRow.axis = .horizontal
        nameRow.alignment = .center
        nameRow.spacing = CGFloat(ShinSpacing.sm)
        nameRow.addArrangedSubview(markSlot)
        nameRow.addArrangedSubview(nameLabel)
        statusRow.axis = .horizontal
        statusRow.alignment = .center
        statusRow.spacing = 6
        statusRow.addArrangedSubview(statusDot)
        statusRow.addArrangedSubview(statusLabel)
        statusRow.setContentHuggingPriority(.required, for: .horizontal)
        topRow.addArrangedSubview(nameRow)
        topRow.addArrangedSubview(statusRow)
        topRow.spacing = CGFloat(ShinSpacing.sm)
        column.axis = .vertical
        column.spacing = CGFloat(ShinSpacing.xs)
        column.translatesAutoresizingMaskIntoConstraints = false
        column.addArrangedSubview(topRow)
        column.addArrangedSubview(metaLabel)
        column.addArrangedSubview(messageLabel)
        column.setCustomSpacing(CGFloat(ShinSpacing.sm), after: metaLabel)
        addSubview(column)
        NSLayoutConstraint.activate([
            markSlot.widthAnchor.constraint(equalToConstant: 22),
            markSlot.heightAnchor.constraint(equalToConstant: 22),
            statusDot.widthAnchor.constraint(equalToConstant: HerdrHelpersBarButton.dotDiameter),
            statusDot.heightAnchor.constraint(equalToConstant: HerdrHelpersBarButton.dotDiameter),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(ShinSpacing.md)),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -CGFloat(ShinSpacing.md)),
            column.topAnchor.constraint(equalTo: topAnchor, constant: CGFloat(ShinSpacing.md)),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -CGFloat(ShinSpacing.md))
        ])
        applyCategory()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public var statusText: String { statusLabel.text ?? "" }
    public var messageText: String { messageLabel.isHidden ? "" : (messageLabel.text ?? "") }
    public var metaText: String { metaLabel.text ?? "" }
    /// `.vertical` at accessibility sizes (§4.4).
    public var titleStatusAxis: NSLayoutConstraint.Axis { topRow.axis }

    struct Content {
        var name: String
        var agent: String?
        var status: HerdrHelperPresentationStatus
        var meta: String
        var message: String?
    }

    func apply(_ content: Content) {
        nameLabel.text = content.name
        statusLabel.text = content.status.word
        statusDot.backgroundColor = content.status.color(theme)
        metaLabel.text = content.meta
        let displayMessage = content.message.map { text in
            HcMessageReader(text).body
        }
        messageLabel.text = displayMessage
        messageLabel.isHidden = (displayMessage ?? "").isEmpty
        mark?.removeFromSuperview()
        let mark = ShinAgentMark(theme: theme, agent: content.agent, size: 22, background: theme.surfaceRaised)
        mark.isAccessibilityElement = false
        markSlot.addSubview(mark)
        NSLayoutConstraint.activate([
            mark.centerXAnchor.constraint(equalTo: markSlot.centerXAnchor),
            mark.centerYAnchor.constraint(equalTo: markSlot.centerYAnchor)
        ])
        self.mark = mark
        isAccessibilityElement = true
        accessibilityLabel = content.name
        accessibilityValue = [content.status.word, content.meta, displayMessage].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    func setContentSizeCategory(_ category: UIContentSizeCategory) {
        guard category != self.category else { return }
        self.category = category
        applyCategory()
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        let before = topRow.axis
        applyAxis()
        if topRow.axis != before {
            superview?.setNeedsLayout()
            super.layoutSubviews()
        }
    }

    /// Name and status share one row only when both fit on one line; otherwise (and at accessibility sizes) the
    /// status goes under the name, so a hyphenated name never breaks mid-word.
    private func applyAxis() {
        let available = column.bounds.width
        func lineWidth(_ label: UILabel) -> CGFloat {
            ceil(((label.text ?? "") as NSString).size(withAttributes: [.font: label.font as Any]).width)
        }
        let needed = 22 + nameRow.spacing + lineWidth(nameLabel) + CGFloat(ShinSpacing.sm)
            + HerdrHelpersBarButton.dotDiameter + statusRow.spacing + lineWidth(statusLabel)
        let stacked = category.isAccessibilityCategory || (available > 0 && needed > available)
        topRow.axis = stacked ? .vertical : .horizontal
        topRow.alignment = stacked ? .leading : .center
        topRow.spacing = stacked ? CGFloat(ShinSpacing.xs) : CGFloat(ShinSpacing.sm)
    }

    private func applyCategory() {
        applyAxis()
        nameLabel.font = ShinTypography.font(for: .headline, category: category)
        nameLabel.textColor = theme.text.uiColor
        statusLabel.font = ShinTypography.font(for: .footnote, category: category)
        statusLabel.textColor = theme.textSecondary.uiColor
        metaLabel.font = ShinTypography.font(for: .monoMeta, category: category)
        metaLabel.textColor = theme.textSecondary.uiColor
        messageLabel.font = ShinTypography.font(for: .subheadline, category: category)
        messageLabel.textColor = theme.text.uiColor
    }
}
#endif
