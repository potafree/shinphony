#if canImport(UIKit)
import Inventory
import ShinDesign
import ShinL10n
import UIKit

@MainActor
public final class HomeListCell: UICollectionViewListCell {
    /// The computer header's neutral initial badge and its identity dot.
    static let badgeSide: CGFloat = 28
    static let identityDotSide: CGFloat = 8
    /// Computer and group headers share one floor so they line up: the computer header (D1 headline 17 +
    /// subheadline 15) is 55pt at Large, above the old 52 (touch + 8). R2 replaces this list.
    static let headerMinHeight: CGFloat = ShinHitSize.touch + 12

    private let gutterDot = UIView()
    private let markLabel = UILabel()
    private let markIcon = UIImageView(image: UIImage(systemName: "terminal"))
    private let titleLabel = UILabel()
    private let timeLabel = UILabel()
    private let line2Label = UILabel()
    /// #740: stands where the status dot goes while the computer connects (the card has the same one).
    public let statusSpinner = UIActivityIndicatorView(style: .medium)
    /// The status line's height for one line of text, and its frame in the cell.
    public private(set) var statusLineHeight: CGFloat = 0
    public var statusLineFrame: CGRect { line2Label.convert(line2Label.bounds, to: self) }
    /// The status line as drawn (for a connecting row: `Connecting…` with the word joiner).
    public var statusLineText: String? { line2Label.attributedText?.string ?? line2Label.text }
    private let messageLabel = UILabel()
    private let chevronView = UIImageView(image: UIImage(systemName: "chevron.right"))
    /// A computer header's fold control over its chevron, so a tap on the rest of the header can connect.
    let foldButton = UIButton(type: .custom)
    var onFold: (() -> Void)?
    /// D4: a computer header's 44pt `+` (new session on that computer).
    let addButton = UIButton(type: .system)
    var onAdd: (() -> Void)?
    /// D4: the neutral 28×28 badge with the computer's initial; its identity colour is only the small dot.
    private let badgeView = UIView()
    private let badgeLabel = UILabel()
    private let identityDot = UIView()
    /// The title label (computer name, row title).
    var titleText: UILabel? { titleLabel }
    private let ringView = UIView()
    private var markLeading: NSLayoutConstraint!
    private var markIconLeading: NSLayoutConstraint!
    private var ringLeading: NSLayoutConstraint!
    private var textLeading: NSLayoutConstraint!
    private var textTrailing: NSLayoutConstraint!
    private var dotLeading: NSLayoutConstraint!
    private var markWidth: NSLayoutConstraint!
    private var markHeight: NSLayoutConstraint!
    private var markIconWidth: NSLayoutConstraint!
    private var markIconHeight: NSLayoutConstraint!
    private var dotWidth: NSLayoutConstraint!
    private var dotHeight: NSLayoutConstraint!
    private var ringWidth: NSLayoutConstraint!
    private var ringHeight: NSLayoutConstraint!
    private var minHeight: NSLayoutConstraint!

    override public init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    public override func prepareForReuse() {
        super.prepareForReuse()
        statusSpinner.stopAnimating()
    }

    private func setup() {
        contentView.backgroundColor = .clear
        for view in [gutterDot, markLabel, markIcon, ringView, titleLabel, timeLabel, line2Label, messageLabel, chevronView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view)
        }
        statusSpinner.hidesWhenStopped = true
        statusSpinner.isAccessibilityElement = false
        addSubview(statusSpinner)
        markLabel.textAlignment = .center
        markLabel.font = UIFont.monospacedSystemFont(ofSize: 10, weight: .semibold)
        markLabel.layer.cornerRadius = ShinRadius.control
        markLabel.layer.masksToBounds = true
        markIcon.contentMode = .scaleAspectFit
        ringView.layer.borderWidth = 1
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        line2Label.numberOfLines = 0
        line2Label.lineBreakMode = .byWordWrapping
        messageLabel.numberOfLines = 0
        messageLabel.lineBreakMode = .byWordWrapping
        timeLabel.numberOfLines = 1
        timeLabel.textAlignment = .right
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleLabel.tag = 101
        timeLabel.tag = 102
        markLabel.tag = 103
        gutterDot.tag = 104
        line2Label.tag = 105
        chevronView.contentMode = .scaleAspectFit
        let titleRow = UIStackView(arrangedSubviews: [titleLabel, timeLabel])
        titleRow.axis = .horizontal
        titleRow.spacing = 8
        titleRow.translatesAutoresizingMaskIntoConstraints = false
        let textStack = UIStackView(arrangedSubviews: [titleRow, line2Label, messageLabel])
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(textStack)
        markIcon.accessibilityIdentifier = "home.mark.terminal"
        markWidth = markLabel.widthAnchor.constraint(equalToConstant: 20)
        markHeight = markLabel.heightAnchor.constraint(equalToConstant: 20)
        markIconWidth = markIcon.widthAnchor.constraint(equalToConstant: 16)
        markIconHeight = markIcon.heightAnchor.constraint(equalToConstant: 16)
        dotWidth = gutterDot.widthAnchor.constraint(equalToConstant: 6)
        dotHeight = gutterDot.heightAnchor.constraint(equalToConstant: 6)
        ringWidth = ringView.widthAnchor.constraint(equalToConstant: 6)
        ringHeight = ringView.heightAnchor.constraint(equalToConstant: 6)
        minHeight = contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch)
        NSLayoutConstraint.activate([
            gutterDot.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            markLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            markIcon.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            ringView.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            textStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            textStack.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 6),
            textStack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -6),
            chevronView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            chevronView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 18),
            chevronView.heightAnchor.constraint(equalToConstant: 18),
            markWidth, markHeight, markIconWidth, markIconHeight,
            dotWidth, dotHeight, ringWidth, ringHeight, minHeight
        ])
        dotLeading = gutterDot.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16)
        markLeading = markLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 28)
        markIconLeading = markIcon.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 30)
        ringLeading = ringView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 49)
        textLeading = textStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 56)
        textTrailing = textStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16)
        NSLayoutConstraint.activate([dotLeading, markLeading, markIconLeading, ringLeading, textLeading, textTrailing])
        foldButton.translatesAutoresizingMaskIntoConstraints = false
        foldButton.accessibilityIdentifier = "home.computer.fold"
        foldButton.isHidden = true
        foldButton.addAction(UIAction { [weak self] _ in self?.onFold?() }, for: .touchUpInside)
        contentView.addSubview(foldButton)
        NSLayoutConstraint.activate([
            foldButton.centerXAnchor.constraint(equalTo: chevronView.centerXAnchor),
            foldButton.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            foldButton.widthAnchor.constraint(equalToConstant: ShinHitSize.touch),
            foldButton.heightAnchor.constraint(equalToConstant: ShinHitSize.touch)
        ])
        badgeView.translatesAutoresizingMaskIntoConstraints = false
        badgeView.isHidden = true
        badgeView.isAccessibilityElement = false
        badgeView.layer.cornerCurve = .continuous
        badgeView.layer.cornerRadius = Self.badgeSide * 0.3
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.textAlignment = .center
        badgeView.addSubview(badgeLabel)
        identityDot.translatesAutoresizingMaskIntoConstraints = false
        identityDot.layer.cornerRadius = Self.identityDotSide / 2
        identityDot.layer.borderWidth = 1.5
        badgeView.addSubview(identityDot)
        contentView.addSubview(badgeView)
        addButton.translatesAutoresizingMaskIntoConstraints = false
        addButton.accessibilityIdentifier = "home.computer.add"
        addButton.isHidden = true
        addButton.addAction(UIAction { [weak self] _ in self?.onAdd?() }, for: .touchUpInside)
        contentView.addSubview(addButton)
        NSLayoutConstraint.activate([
            badgeView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            badgeView.centerYAnchor.constraint(equalTo: textStack.centerYAnchor),
            badgeView.widthAnchor.constraint(equalToConstant: Self.badgeSide),
            badgeView.heightAnchor.constraint(equalToConstant: Self.badgeSide),
            badgeLabel.centerXAnchor.constraint(equalTo: badgeView.centerXAnchor),
            badgeLabel.centerYAnchor.constraint(equalTo: badgeView.centerYAnchor),
            identityDot.widthAnchor.constraint(equalToConstant: Self.identityDotSide),
            identityDot.heightAnchor.constraint(equalToConstant: Self.identityDotSide),
            identityDot.trailingAnchor.constraint(equalTo: badgeView.trailingAnchor, constant: 2),
            identityDot.bottomAnchor.constraint(equalTo: badgeView.bottomAnchor, constant: 2),
            addButton.trailingAnchor.constraint(equalTo: foldButton.leadingAnchor),
            addButton.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            addButton.widthAnchor.constraint(equalToConstant: ShinHitSize.touch),
            addButton.heightAnchor.constraint(equalToConstant: ShinHitSize.touch),
        ])
        badgeView.clipsToBounds = false
        accessibilityIdentifier = "home.list.cell"
        backgroundConfiguration = UIBackgroundConfiguration.clear()
    }

    /// The status line: a dot in the tone's colour, then the word (D4; never the accent).
    override public func layoutSubviews() {
        super.layoutSubviews()
        guard statusSpinner.isAnimating else { return }
        // The status label is placed by the content view's own layout pass.
        contentView.layoutIfNeeded()
        // On the (clear) dot: the first glyph of the status line, at the first line's height.
        let line = statusLineFrame
        let side = max(10, statusLineHeight * 0.5)
        statusSpinner.bounds = CGRect(x: 0, y: 0, width: 20, height: 20)
        statusSpinner.transform = CGAffineTransform(scaleX: side / 20, y: side / 20)
        statusSpinner.center = CGPoint(x: line.minX + side / 2, y: line.minY + min(statusLineHeight, line.height) / 2)
    }

    static func statusText(_ word: String, tone: HomeStatusTone, theme: ShinTheme, font: UIFont,
                           hidesDot: Bool = false) -> NSAttributedString {
        let dot = hidesDot ? UIColor.clear : tone.color(in: theme).uiColor
        let text = NSMutableAttributedString(
            string: "\u{25CF} ", attributes: [.font: font.withSize(font.pointSize * 0.7), .foregroundColor: dot,
                                          .baselineOffset: font.pointSize * 0.08])
        text.append(NSAttributedString(string: word, attributes: [.font: font, .foregroundColor: theme.textSecondary.uiColor]))
        return text
    }

    public func configure(item: HomeListItem, theme: ShinTheme) {
        let category = traitCollection.preferredContentSizeCategory
        // D4: rows sit on their computer's bordered group surface (HomeGroupBackgroundView); the cell is clear.
        var background = UIBackgroundConfiguration.clear()
        background.backgroundColor = .clear
        backgroundConfiguration = background
        contentView.backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityTraits = [.button]
        gutterDot.isHidden = true
        markLabel.isHidden = true
        markIcon.isHidden = true
        markIcon.image = UIImage(systemName: "terminal")
        ringView.isHidden = true
        chevronView.isHidden = true
        foldButton.isHidden = true
        addButton.isHidden = true
        badgeView.isHidden = true
        line2Label.attributedText = nil
        accessibilityCustomActions = nil
        messageLabel.text = nil
        timeLabel.text = nil
        line2Label.text = nil
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        line2Label.numberOfLines = 0
        line2Label.adjustsFontSizeToFitWidth = false
        statusSpinner.stopAnimating()
        messageLabel.numberOfLines = 0
        // Grows with Dynamic Type from 1 at Large (D1 moved the title role from 15 to 17pt; 6 * 17/15 gave a 6.8pt dot
        // that pixel-rounding left non-circular).
        let scale = min(1.5, max(1, ShinTypography.font(for: .title, category: category).pointSize
            / CGFloat(ShinTypography.spec(.title).baseSize)))
        let markSize = 20 * scale
        let dotSize = 6 * scale
        let indent = CGFloat(item.depth) * CGFloat(ShinSpacing.md)
        let pad = CGFloat(ShinSpacing.lg)
        let markX = pad + indent + 12
        dotLeading.constant = pad + indent
        markLeading.constant = markX
        markIconLeading.constant = markX + 2
        ringLeading.constant = markX + markSize + 1
        // Room for the in-a-tab ring between the mark and the title.
        textLeading.constant = markX + markSize + CGFloat(ShinSpacing.sm) + dotSize
        textTrailing.constant = -16
        markWidth.constant = markSize
        markHeight.constant = markSize
        markIconWidth.constant = markSize - 4
        markIconHeight.constant = markSize - 4
        dotWidth.constant = dotSize
        dotHeight.constant = dotSize
        ringWidth.constant = dotSize
        ringHeight.constant = dotSize
        markLabel.font = UIFont.monospacedSystemFont(ofSize: 10 * scale, weight: .semibold)
        gutterDot.layer.cornerRadius = dotSize / 2
        ringView.layer.cornerRadius = dotSize / 2
        markLabel.layer.cornerRadius = min(CGFloat(ShinRadius.control), markSize / 2)
        minHeight.constant = ShinHitSize.touch
        gutterDot.backgroundColor = theme.accent.uiColor
        ringView.layer.borderColor = theme.textSecondary.uiColor.cgColor
        markLabel.backgroundColor = theme.raised.uiColor
        markLabel.textColor = theme.textSecondary.uiColor
        markIcon.tintColor = theme.textSecondary.uiColor
        chevronView.tintColor = theme.textSecondary.uiColor

        func titleFont(semibold: Bool) -> UIFont {
            let base = ShinTypography.font(for: .title, category: category)
            return semibold ? UIFont.systemFont(ofSize: base.pointSize, weight: .semibold) : base
        }

        /// A Needs You, Working or helper row resolved through the tree carries tree data, not an inventory entry.
        let treeBacked = item.agent == nil && item.tree != nil
            && (item.kind == .needsYouRow || item.kind == .recentRow || item.kind == .helperRow)
        switch treeBacked ? .treeRow : item.kind {
        case .needsYouCard, .sessionCard, .startSessionCard, .computerCard, .showAll, .showLess:
            // Card kinds are drawn by HomeSessionCardCell.
            accessibilityLabel = item.card?.spokenLabel ?? item.title
            titleLabel.text = item.title
            titleLabel.font = ShinTypography.font(for: .body, category: category)
            titleLabel.textColor = theme.text.uiColor
        case .reconnect:
            accessibilityLabel = item.title
            titleLabel.text = item.title
            titleLabel.font = ShinTypography.font(for: .body, category: category)
            titleLabel.textColor = theme.text.uiColor
            markIcon.isHidden = false
            markIcon.image = UIImage(systemName: "arrow.clockwise")
            markIcon.tintColor = theme.textSecondary.uiColor
        case .needsYouRow, .recentRow, .agentRow, .helperRow:
            guard let data = item.agent else { break }
            accessibilityLabel = data.spokenLabel
            gutterDot.isHidden = !data.showsUnreadDot
            if let monogram = data.monogram {
                markLabel.isHidden = false
                markLabel.text = monogram
            } else {
                markIcon.isHidden = false
            }
            titleLabel.text = data.title
            titleLabel.font = titleFont(semibold: data.titleSemibold)
            titleLabel.textColor = theme.text.uiColor
            timeLabel.text = data.timeText.isEmpty ? nil : data.timeText
            timeLabel.font = ShinTypography.font(for: .monoMeta, category: category)
            timeLabel.textColor = theme.textSecondary.uiColor
            line2Label.text = data.secondLine
            line2Label.font = ShinTypography.font(for: .secondary, category: category)
            line2Label.textColor = theme.textSecondary.uiColor
            messageLabel.text = data.messageLine
            messageLabel.font = ShinTypography.font(for: .secondary, category: category)
            messageLabel.textColor = theme.textSecondary.uiColor
            if data.inTab {
                ringView.isHidden = false
            }
        case .treeRow:
            guard let data = item.tree else { break }
            accessibilityLabel = data.spokenLabel
            gutterDot.isHidden = !data.unread
            if let monogram = data.monogram {
                markLabel.isHidden = false
                markLabel.text = monogram
            } else {
                markIcon.isHidden = false
            }
            titleLabel.text = data.title
            titleLabel.font = titleFont(semibold: data.isCurrent || data.unread)
            titleLabel.textColor = theme.text.uiColor
            timeLabel.text = data.timeText.isEmpty ? nil : data.timeText
            timeLabel.font = ShinTypography.font(for: .monoMeta, category: category)
            timeLabel.textColor = theme.textSecondary.uiColor
            line2Label.numberOfLines = 0
            line2Label.lineBreakMode = .byWordWrapping
            messageLabel.numberOfLines = 0
            messageLabel.lineBreakMode = .byWordWrapping
            let secondaryFont = ShinTypography.font(for: .secondary, category: category)
            line2Label.font = secondaryFont
            line2Label.textColor = theme.textSecondary.uiColor
            line2Label.attributedText = Self.statusText(data.statusLine, tone: data.tone, theme: theme,
                                                        font: secondaryFont, hidesDot: data.isConnecting)
            if data.isConnecting {
                // The activity indicator stands where the status dot goes (same as a connecting computer header).
                statusLineHeight = secondaryFont.lineHeight
                statusSpinner.color = theme.textSecondary.uiColor
                statusSpinner.startAnimating()
                setNeedsLayout()
            }
            messageLabel.text = data.message
            messageLabel.font = secondaryFont
            messageLabel.textColor = theme.textSecondary.uiColor
            if data.inTab {
                ringView.isHidden = false
            }
        case .computerHeader:
            minHeight.constant = Self.headerMinHeight
            isAccessibilityElement = false
            accessibilityLabel = HomeComputerHeaderData.spoken(
                item.subtitle.isEmpty ? item.title : "\(item.title), \(item.subtitle)")
            titleLabel.text = item.title
            titleLabel.font = ShinTypography.font(for: .headline, category: category)
            titleLabel.textColor = theme.text.uiColor
            let statusFont = ShinTypography.font(for: .subheadline, category: category)
            statusLineHeight = statusFont.lineHeight
            if let computer = item.computer, !item.subtitle.isEmpty {
                // #740: while it connects the dot is drawn clear and the activity indicator stands on it.
                line2Label.attributedText = Self.statusText(
                    item.subtitle, tone: computer.tone, theme: theme, font: statusFont, hidesDot: computer.isConnecting)
                if computer.isConnecting {
                    statusSpinner.color = theme.textSecondary.uiColor
                    statusSpinner.startAnimating()
                }
                if computer.isPlainConnecting {
                    line2Label.numberOfLines = 1
                    line2Label.adjustsFontSizeToFitWidth = true
                    line2Label.minimumScaleFactor = 0.6
                }
                setNeedsLayout()
            } else {
                line2Label.text = item.subtitle.isEmpty ? nil : item.subtitle
                line2Label.font = statusFont
                line2Label.textColor = theme.textSecondary.uiColor
            }
            badgeView.isHidden = false
            badgeView.backgroundColor = theme.surfaceRaised.uiColor
            badgeLabel.text = item.computer?.initial ?? String(item.title.prefix(1)).uppercased()
            badgeLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
            badgeLabel.textColor = theme.textSecondary.uiColor
            identityDot.backgroundColor = ShinTheme.automaticIdentityColor(seed: item.computer?.serverId ?? item.id).uiColor
            identityDot.layer.borderColor = theme.raised.uiColor.cgColor
            textLeading.constant = 16 + 28 + 12
            let canAdd = item.computer?.canAddSession ?? false
            // The fold control is 44pt centred on the chevron (16 + 9 from the edge); the + sits just before it.
            textTrailing.constant = canAdd ? -(16 + 9 + ShinHitSize.touch / 2 + ShinHitSize.touch + 4) : -40
            addButton.isHidden = !canAdd
            addButton.setImage(UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(textStyle: .body, scale: .medium)), for: .normal)
            addButton.tintColor = theme.text.uiColor
            addButton.accessibilityLabel = L10n.Home.newSessionOn(item.title)
            chevronView.isHidden = false
            chevronView.transform = item.isExpanded ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
            foldButton.isHidden = false
            foldButton.accessibilityLabel = item.isExpanded ? L10n.Home.collapse : L10n.Home.expand
            accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: item.isExpanded ? L10n.Home.collapse : L10n.Home.expand) { [weak self] _ in
                    self?.onFold?()
                    return true
                }
            ]
        case .groupHeader, .otherTerminals, .historyHeader:
            minHeight.constant = Self.headerMinHeight
            if item.kind == .historyHeader { textLeading.constant = pad }
            textTrailing.constant = -40
            accessibilityLabel = item.subtitle.isEmpty ? item.title : "\(item.title), \(item.subtitle)"
            titleLabel.text = item.title
            titleLabel.font = ShinTypography.font(for: .secondary, category: category)
            titleLabel.textColor = theme.text.uiColor
            line2Label.text = item.subtitle.isEmpty ? nil : item.subtitle
            line2Label.font = ShinTypography.font(for: .caption, category: category)
            line2Label.textColor = theme.textSecondary.uiColor
            chevronView.isHidden = false
            chevronView.transform = item.isExpanded ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
        case .helperSummary:
            accessibilityLabel = item.title
            titleLabel.text = item.title
            titleLabel.font = ShinTypography.font(for: .secondary, category: category)
            titleLabel.textColor = theme.textSecondary.uiColor
        case .needsYouMore:
            textTrailing.constant = -40
            accessibilityLabel = item.title
            titleLabel.text = item.title
            titleLabel.font = ShinTypography.font(for: .secondary, category: category)
            titleLabel.textColor = theme.text.uiColor
            chevronView.isHidden = false
        case .hostNote:
            accessibilityLabel = item.note?.spokenLabel ?? item.title
            titleLabel.text = item.title
            titleLabel.font = ShinTypography.font(for: .title, category: category)
            titleLabel.textColor = theme.text.uiColor
            line2Label.text = item.subtitle.isEmpty ? nil : item.subtitle
            line2Label.font = ShinTypography.font(for: .secondary, category: category)
            line2Label.textColor = theme.textSecondary.uiColor
        case .emptyHome:
            accessibilityLabel = L10n.Home.addComputer
            titleLabel.text = L10n.Home.addComputer
            titleLabel.font = ShinTypography.font(for: .title, category: category)
            titleLabel.textColor = theme.accent.uiColor
            line2Label.text = item.subtitle.isEmpty ? nil : item.subtitle
            line2Label.font = ShinTypography.font(for: .secondary, category: category)
            line2Label.textColor = theme.textSecondary.uiColor
        case .listNote:
            // The session-list line (NR-99c): plain secondary text, not a button.
            accessibilityTraits = [.staticText]
            accessibilityLabel = HomeComputerHeaderData.spoken(item.title)
            titleLabel.text = item.title
            titleLabel.numberOfLines = 0
            titleLabel.lineBreakMode = .byWordWrapping
            titleLabel.font = ShinTypography.font(for: .secondary, category: category)
            titleLabel.textColor = theme.textSecondary.uiColor
        }
    }
}
#endif
