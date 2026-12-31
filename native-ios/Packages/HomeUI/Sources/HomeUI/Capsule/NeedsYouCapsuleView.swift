#if canImport(UIKit)
import ShinDesign
import UIKit

/// The pill itself: one button showing the agent mark, the headline (agent
/// word + session title) and the one-line message. Colours come only from
/// theme tokens; the accessibility label is the announcement's `spoken`.
@MainActor
public final class NeedsYouCapsuleView: UIControl {
    public static let markDiameter: CGFloat = 22

    public var theme: ShinTheme

    /// The shared glass capsule (R3a, D2 function layer); rebuilt when the theme changes.
    public private(set) var surface: ShinCapsuleSurface
    public let markView = UIView()
    public let markLabel = UILabel()
    public let headlineLabel = UILabel()
    public let messageLabel = UILabel()
    /// F3b (A4): the 6 pt warning dot before the headline (DESIGN: status colour lives in a dot beside its words).
    public let statusDot = UIView()
    /// The pressed state: a faint wash over the glass while a finger is down.
    public let highlightView = UIView()
    public static let statusDotDiameter: CGFloat = 6

    public override var isHighlighted: Bool {
        didSet { highlightView.isHidden = !isHighlighted }
    }

    private let chevronView = UIImageView(image: UIImage(systemName: "chevron.right"))
    private var markWidthConstraint: NSLayoutConstraint!
    private var markHeightConstraint: NSLayoutConstraint!
    private var dotLineHeight: NSLayoutConstraint!

    public init(theme: ShinTheme) {
        self.theme = theme
        surface = ShinCapsuleSurface(theme: theme)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        installSurface()
        accessibilityIdentifier = "needsYou.capsule"

        markView.translatesAutoresizingMaskIntoConstraints = false
        markView.accessibilityIdentifier = "needsYou.mark"
        markLabel.translatesAutoresizingMaskIntoConstraints = false
        markLabel.textAlignment = .center
        markLabel.adjustsFontSizeToFitWidth = true
        markLabel.minimumScaleFactor = 0.7
        markView.addSubview(markLabel)

        headlineLabel.translatesAutoresizingMaskIntoConstraints = false
        headlineLabel.numberOfLines = 1
        headlineLabel.lineBreakMode = .byTruncatingTail
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.numberOfLines = 1
        messageLabel.lineBreakMode = .byTruncatingTail

        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusDot.accessibilityIdentifier = "needsYou.statusDot"
        statusDot.isAccessibilityElement = false
        statusDot.layer.cornerRadius = Self.statusDotDiameter / 2
        // The dot sits on the headline's first line (the headline wraps at accessibility sizes).
        let dotBox = UIView()
        dotBox.translatesAutoresizingMaskIntoConstraints = false
        dotBox.addSubview(statusDot)
        dotLineHeight = dotBox.heightAnchor.constraint(equalToConstant: Self.statusDotDiameter)
        let headlineRow = UIStackView(arrangedSubviews: [dotBox, headlineLabel])
        headlineRow.axis = .horizontal
        headlineRow.alignment = .top
        headlineRow.spacing = 6
        NSLayoutConstraint.activate([
            dotLineHeight,
            dotBox.widthAnchor.constraint(equalToConstant: Self.statusDotDiameter),
            statusDot.centerXAnchor.constraint(equalTo: dotBox.centerXAnchor),
            statusDot.centerYAnchor.constraint(equalTo: dotBox.centerYAnchor),
        ])
        highlightView.isHidden = true
        highlightView.isUserInteractionEnabled = false
        highlightView.accessibilityIdentifier = "needsYou.highlight"
        addSubview(highlightView)
        let textStack = UIStackView(arrangedSubviews: [headlineRow, messageLabel])
        textStack.axis = .vertical
        textStack.spacing = 1
        textStack.translatesAutoresizingMaskIntoConstraints = false

        chevronView.translatesAutoresizingMaskIntoConstraints = false
        chevronView.contentMode = .scaleAspectFit
        chevronView.accessibilityIdentifier = "needsYou.chevron"
        chevronView.setContentHuggingPriority(.required, for: .horizontal)
        chevronView.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [markView, textStack, chevronView])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.isUserInteractionEnabled = false
        addSubview(stack)

        markWidthConstraint = markView.widthAnchor.constraint(equalToConstant: Self.markDiameter)
        markHeightConstraint = markView.heightAnchor.constraint(equalToConstant: Self.markDiameter)
        NSLayoutConstraint.activate([
            markWidthConstraint, markHeightConstraint,
            statusDot.widthAnchor.constraint(equalToConstant: Self.statusDotDiameter),
            statusDot.heightAnchor.constraint(equalToConstant: Self.statusDotDiameter),
            markLabel.centerXAnchor.constraint(equalTo: markView.centerXAnchor),
            markLabel.centerYAnchor.constraint(equalTo: markView.centerYAnchor),
            markLabel.leadingAnchor.constraint(greaterThanOrEqualTo: markView.leadingAnchor, constant: 1),
            markLabel.trailingAnchor.constraint(lessThanOrEqualTo: markView.trailingAnchor, constant: -1),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: ShinCapsuleSurface.contentInsets.top),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -ShinCapsuleSurface.contentInsets.bottom),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ShinCapsuleSurface.contentInsets.leading),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -ShinCapsuleSurface.contentInsets.trailing),
            heightAnchor.constraint(greaterThanOrEqualToConstant: ShinCapsuleSurface.minimumHeight),
        ])
        // The capsule is no taller than its content needs (its holder may be taller, or follow it: F3b).
        let hug = heightAnchor.constraint(equalToConstant: ShinCapsuleSurface.minimumHeight)
        hug.priority = .defaultLow
        hug.isActive = true
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.applyTheme(self.theme)
        }
        applyTheme(theme)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func installSurface() {
        surface.translatesAutoresizingMaskIntoConstraints = true
        surface.isUserInteractionEnabled = false
        surface.frame = bounds
        insertSubview(surface, at: 0)
    }

    private func layoutHighlight() {
        highlightView.frame = bounds
        highlightView.layer.cornerRadius = bounds.height / 2
        highlightView.layer.cornerCurve = .continuous
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        markView.layer.cornerRadius = max(markWidthConstraint.constant, markView.bounds.width) / 2
        surface.frame = bounds
        layoutHighlight()
    }

    public func applyTheme(_ newTheme: ShinTheme) {
        if newTheme != theme || surface.superview == nil {
            surface.removeFromSuperview()
            surface = ShinCapsuleSurface(theme: newTheme)
            installSurface()
        }
        theme = newTheme
        backgroundColor = .clear

        markView.backgroundColor = .clear
        markView.layer.cornerRadius = max(markWidthConstraint.constant, markView.bounds.width) / 2

        markView.layer.borderWidth = 0.5
        markView.layer.borderColor = newTheme.border.uiColor.cgColor
        let category = traitCollection.preferredContentSizeCategory
        let wraps = category.isAccessibilityCategory
        markLabel.font = ShinTypography.font(for: .caption, category: category)
        markLabel.textColor = newTheme.text.uiColor
        updateMarkSize(category: category)

        headlineLabel.font = ShinTypography.font(for: .headline, category: category)
        headlineLabel.textColor = newTheme.text.uiColor
        dotLineHeight.constant = ceil(headlineLabel.font.lineHeight)
        headlineLabel.numberOfLines = wraps ? 0 : 1
        headlineLabel.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        messageLabel.font = ShinTypography.font(for: .subheadline, category: category)
        messageLabel.textColor = newTheme.textSecondary.uiColor
        messageLabel.numberOfLines = wraps ? 0 : 1
        messageLabel.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        chevronView.tintColor = newTheme.textSecondary.uiColor
        statusDot.backgroundColor = newTheme.warning.uiColor
        highlightView.backgroundColor = newTheme.text.withAlpha(0.08).uiColor
    }

    private func updateMarkSize(category: UIContentSizeCategory) {
        let text = markLabel.text ?? ""
        guard !text.isEmpty else { return }
        let markFont = ShinTypography.font(for: .caption, category: category)
        let markTextWidth = ceil((text as NSString).size(withAttributes: [.font: markFont]).width)
        let markSize = max(Self.markDiameter, ceil(markFont.lineHeight + 4), markTextWidth + 8)
        markWidthConstraint.constant = markSize
        markHeightConstraint.constant = markSize
    }

    public func apply(_ presentation: NeedsYouCapsulePresentation) {
        markLabel.text = presentation.markText
        updateMarkSize(category: traitCollection.preferredContentSizeCategory)
        headlineLabel.text = presentation.headlineText
        messageLabel.text = presentation.messageText
        messageLabel.isHidden = presentation.messageText == nil
        isAccessibilityElement = true
        accessibilityTraits = [.button]
        accessibilityLabel = presentation.accessibilityLabel
        accessibilityHint = presentation.accessibilityHint
    }
}
#endif
