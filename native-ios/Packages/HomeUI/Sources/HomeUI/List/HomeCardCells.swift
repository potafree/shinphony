#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

/// D4 cards: Continue Working snapshot cards, Needs You cards, the dashboard's "Start a session" card, the
/// "N more" card of the Needs You strip and the "Show all" row under a capped grid. Frames are laid out by hand from
/// the same metrics as `height(for:width:category:hasImage:)`, so the grid's computed row heights always fit.
@MainActor
public final class HomeSessionCardCell: UICollectionViewCell {
    static let padding: CGFloat = 12
    static let markSize: CGFloat = 20
    static let startSymbolSize: CGFloat = 28

    public let thumbnailView = UIImageView()
    public let captureLabel = PaddedLabel()
    /// #810: the `pin.fill` badge on an opened Pinned session promoted into Continue Working.
    public let pinBadge = UIImageView(image: UIImage(systemName: "pin.fill"))
    /// The chevron direction the cell is showing: `chevron.up` on the Show less row, `chevron.right` otherwise
    /// (#829 round 2). Readable so a test can pin the symbol without comparing resolved symbol images.
    public private(set) var chevronSymbolName = "chevron.right"
    /// Astra on #670: a session card without a snapshot keeps the 16:10 area (uniform grid): surface-raised, the
    /// agent mark large and "No preview yet" — honest, never a fake terminal.
    public let placeholderView = UIView()
    let placeholderMark = UILabel()
    let placeholderIcon = UIImageView(image: UIImage(systemName: "terminal"))
    let placeholderLabel = UILabel()
    public let statusDot = UIView()
    let markLabel = UILabel()
    let markIcon = UIImageView(image: UIImage(systemName: "terminal"))
    let titleLabel = UILabel()
    let questionLabel = UILabel()
    let statusLabel = UILabel()
    let metaLabel = UILabel()
    let metaHostLabel = UILabel()
    let chevronView = UIImageView(image: UIImage(systemName: "chevron.right"))
    let startSymbol = UIImageView(image: UIImage(systemName: "plus"))
    /// R7 computer card: the neutral initial badge (D4 Computers) and the action word (Connect / Reconnect).
    let badgeLabel = UILabel()
    let actionLabel = UILabel()
    /// #740 computer card: what to check after a failed connect (or "Retrying…"), and the activity indicator that
    /// stands in for the status dot while a connect runs.
    let detailLabel = UILabel()
    public let spinner = UIActivityIndicatorView(style: .medium)
    private var item: HomeListItem?
    private var hasImage = false
    /// The Dynamic Type category the fonts were set for. The grid sizes cards from the list's traits; a cell that is
    /// configured before it joins the list would otherwise set Large fonts into AX3-tall frames (R7 render).
    private var configuredCategory: UIContentSizeCategory?

    public override func prepareForReuse() {
        super.prepareForReuse()
        spinner.stopAnimating()
    }

    override public init(frame: CGRect) {
        super.init(frame: frame)
        contentView.clipsToBounds = true
        contentView.layer.cornerCurve = .continuous
        contentView.layer.cornerRadius = ShinRadius.cardContinuous
        layer.cornerCurve = .continuous
        layer.cornerRadius = ShinRadius.cardContinuous
        thumbnailView.contentMode = .scaleAspectFill
        thumbnailView.clipsToBounds = true
        thumbnailView.accessibilityIdentifier = "home.card.thumbnail"
        // The capture chip stays small on the thumbnail at every text size; its time is in the spoken label too.
        thumbnailView.contentMode = .scaleToFill
        captureLabel.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        captureLabel.insets = UIEdgeInsets(top: 2, left: 6, bottom: 2, right: 6)
        captureLabel.layer.cornerCurve = .continuous
        captureLabel.clipsToBounds = true
        captureLabel.accessibilityIdentifier = "home.card.captured"
        markLabel.textAlignment = .center
        markLabel.layer.cornerCurve = .continuous
        markLabel.clipsToBounds = true
        markIcon.contentMode = .scaleAspectFit
        startSymbol.contentMode = .center
        startSymbol.layer.cornerCurve = .continuous
        startSymbol.layer.cornerRadius = Self.startSymbolSize / 2
        badgeLabel.textAlignment = .center
        badgeLabel.layer.cornerCurve = .continuous
        badgeLabel.layer.cornerRadius = ShinRadius.control
        badgeLabel.clipsToBounds = true
        badgeLabel.isAccessibilityElement = false
        actionLabel.numberOfLines = 0
        chevronView.contentMode = .scaleAspectFit
        for label in [titleLabel, questionLabel, statusLabel, metaLabel, metaHostLabel] {
            label.lineBreakMode = .byTruncatingTail
        }
        statusDot.isHidden = true
        detailLabel.numberOfLines = 0
        detailLabel.lineBreakMode = .byWordWrapping
        spinner.hidesWhenStopped = true
        spinner.isAccessibilityElement = false
        placeholderView.accessibilityIdentifier = "home.card.no-preview"
        placeholderMark.textAlignment = .center
        placeholderMark.layer.cornerRadius = ShinRadius.control
        placeholderMark.layer.cornerCurve = .continuous
        placeholderMark.clipsToBounds = true
        placeholderIcon.contentMode = .scaleAspectFit
        placeholderLabel.textAlignment = .center
        placeholderLabel.numberOfLines = 0
        placeholderLabel.lineBreakMode = .byWordWrapping
        placeholderLabel.text = L10n.Home.noPreview
        for view in [placeholderMark, placeholderIcon, placeholderLabel] { placeholderView.addSubview(view) }
        // A small pin icon in the card footer, never over the terminal image.
        pinBadge.contentMode = .scaleAspectFit
        pinBadge.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .regular)
        pinBadge.isAccessibilityElement = false
        pinBadge.accessibilityIdentifier = "home.card.pin"
        contentView.addSubview(placeholderView)
        for view in [thumbnailView, captureLabel, pinBadge, markLabel, markIcon, startSymbol, badgeLabel, titleLabel, questionLabel,
                     statusLabel, detailLabel, metaLabel, metaHostLabel, actionLabel, chevronView, spinner] {
            contentView.addSubview(view)
        }
        contentView.addSubview(statusDot)
        isAccessibilityElement = true
        accessibilityTraits = [.button]
        accessibilityIdentifier = "home.card"
    }

    required init?(coder: NSCoder) { fatalError() }

    override public var isHighlighted: Bool {
        didSet { contentView.alpha = isHighlighted ? 0.6 : 1 }
    }

    // MARK: - Configuration

    public func configure(item: HomeListItem, theme: ShinTheme, image: UIImage?, category: UIContentSizeCategory? = nil) {
        self.item = item
        let category = category ?? traitCollection.preferredContentSizeCategory
        configuredCategory = category
        let chrome = item.kind != .showAll && item.kind != .showLess
        backgroundColor = chrome ? theme.raised.uiColor : .clear
        layer.borderWidth = chrome ? 0.5 : 0
        layer.borderColor = theme.cardBorder.uiColor.cgColor
        accessibilityLabel = item.card?.spokenLabel ?? [item.title, item.subtitle].filter { !$0.isEmpty }.joined(separator: ", ")
        hasImage = item.kind == .sessionCard && image != nil && item.card?.hasSnapshot == true
        thumbnailView.image = hasImage ? image : nil
        thumbnailView.isHidden = !hasImage
        thumbnailView.backgroundColor = theme.surfaceRaised.uiColor
        if let image, hasImage { thumbnailView.layer.contentsRect = Self.snapshotContentsRect(image: image.size, view: thumbnailSize) }
        captureLabel.isHidden = !hasImage
        captureLabel.text = hasImage ? item.card?.snapshotLabel : nil
        // A dark scrim so the chip reads over dark terminal content in Light mode too.
        captureLabel.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        captureLabel.textColor = .white
        thumbnailView.alpha = item.card?.isDimmed == true ? 0.78 : 1
        let showsPlaceholder = item.kind == .sessionCard && !hasImage
        placeholderView.isHidden = !showsPlaceholder
        placeholderView.backgroundColor = theme.surfaceRaised.uiColor
        placeholderMark.isHidden = item.card?.monogram == nil
        placeholderMark.text = item.card?.monogram
        placeholderMark.font = UIFont.monospacedSystemFont(ofSize: 18, weight: .semibold)
        placeholderMark.textColor = theme.textSecondary.uiColor
        placeholderMark.backgroundColor = theme.raised.uiColor
        placeholderIcon.isHidden = item.card?.monogram != nil
        placeholderIcon.tintColor = theme.textSecondary.uiColor
        placeholderLabel.font = ShinTypography.font(for: .footnote, category: category)
        placeholderLabel.textColor = theme.textSecondary.uiColor
        for view in [markLabel, markIcon, questionLabel, statusLabel, metaLabel, metaHostLabel, chevronView, startSymbol, statusDot, badgeLabel,
                     actionLabel, detailLabel, pinBadge] as [UIView] {
            view.isHidden = true
        }
        statusLabel.adjustsFontSizeToFitWidth = false
        spinner.stopAnimating()
        titleLabel.text = item.card?.title ?? item.title
        titleLabel.textColor = theme.text.uiColor
        titleLabel.font = Self.titleFont(item.kind, category: category)
        let wrapsCardText = item.kind == .computerCard || category.isAccessibilityCategory
        titleLabel.numberOfLines = wrapsCardText ? 0 : 2
        titleLabel.lineBreakMode = wrapsCardText ? .byWordWrapping : .byTruncatingTail
        chevronView.tintColor = theme.textSecondary.uiColor
        // The collapse row reads as collapsing (up), every other chevron as forward (right); reset on every
        // configure so a reused cell never keeps the previous row's direction (#829 round 2).
        chevronSymbolName = item.kind == .showLess ? "chevron.up" : "chevron.right"
        chevronView.image = UIImage(systemName: chevronSymbolName)
        switch item.kind {
        case .sessionCard, .needsYouCard:
            guard let card = item.card else { break }
            if let monogram = card.monogram {
                markLabel.isHidden = false
                markLabel.text = monogram
                markLabel.font = UIFont.monospacedSystemFont(ofSize: 10, weight: .semibold)
                markLabel.backgroundColor = theme.surfaceRaised.uiColor
                markLabel.textColor = theme.textSecondary.uiColor
            } else {
                markIcon.isHidden = false
                markIcon.tintColor = theme.textSecondary.uiColor
            }
            pinBadge.isHidden = !card.isPinned
            pinBadge.tintColor = theme.textTertiary.uiColor
            if let question = card.question, !question.isEmpty {
                questionLabel.isHidden = false
                questionLabel.text = question
                questionLabel.numberOfLines = category.isAccessibilityCategory ? 0 : 2
                questionLabel.lineBreakMode = category.isAccessibilityCategory ? .byWordWrapping : .byTruncatingTail
                questionLabel.font = ShinTypography.font(for: .subheadline, category: category)
                questionLabel.textColor = theme.textSecondary.uiColor
            }
            let status = Self.statusLine(card)
            if !status.isEmpty {
                statusLabel.isHidden = false
                statusLabel.text = status
                statusLabel.numberOfLines = category.isAccessibilityCategory ? 0 : 2
                statusLabel.lineBreakMode = category.isAccessibilityCategory ? .byWordWrapping : .byTruncatingTail
                statusLabel.font = ShinTypography.font(for: .subheadline, category: category)
                statusLabel.textColor = theme.textSecondary.uiColor
                statusDot.isHidden = card.statusWord.isEmpty || card.isConnecting
                statusDot.backgroundColor = card.tone.color(in: theme).uiColor
            }
            if card.isConnecting {
                spinner.color = theme.textSecondary.uiColor
                spinner.startAnimating()
            }
            if item.kind == .sessionCard, !card.metaLine.isEmpty {
                let mono = ShinTypography.font(for: .monoMeta, category: category)
                metaLabel.isHidden = false
                metaLabel.font = mono
                metaLabel.textColor = theme.textTertiary.uiColor
                if category.isAccessibilityCategory {
                    metaLabel.text = card.metaLine
                    metaLabel.numberOfLines = 0
                    metaLabel.lineBreakMode = .byWordWrapping
                    metaHostLabel.isHidden = true
                    metaHostLabel.text = nil
                } else {
                    let parts = card.metaParts
                    metaLabel.text = parts.leading
                    metaLabel.numberOfLines = 1
                    metaLabel.lineBreakMode = parts.trailing == nil ? .byTruncatingMiddle : .byTruncatingTail
                    if let trailing = parts.trailing {
                        metaHostLabel.isHidden = false
                        metaHostLabel.text = trailing
                        metaHostLabel.numberOfLines = 1
                        metaHostLabel.lineBreakMode = .byTruncatingTail
                        metaHostLabel.font = mono
                        metaHostLabel.textColor = theme.textTertiary.uiColor
                    } else {
                        metaHostLabel.isHidden = true
                        metaHostLabel.text = nil
                    }
                }
            }
        case .startSessionCard:
            startSymbol.isHidden = false
            startSymbol.backgroundColor = theme.surfaceRaised.uiColor
            startSymbol.tintColor = theme.text.uiColor
            startSymbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            statusLabel.isHidden = item.subtitle.isEmpty
            statusLabel.text = item.subtitle
            statusLabel.numberOfLines = 2
            statusLabel.font = ShinTypography.font(for: .subheadline, category: category)
            statusLabel.textColor = theme.textSecondary.uiColor
        case .computerCard:
            guard let computer = item.computer else { break }
            badgeLabel.isHidden = false
            badgeLabel.text = computer.initial
            badgeLabel.font = ShinTypography.font(for: .subheadline, category: .large)
            badgeLabel.textColor = theme.textSecondary.uiColor
            badgeLabel.backgroundColor = theme.surfaceRaised.uiColor
            if !computer.statusWord.isEmpty {
                statusLabel.isHidden = false
                statusLabel.text = computer.statusWord
                statusLabel.numberOfLines = computer.isPlainConnecting ? 1 : 0
                statusLabel.lineBreakMode = .byWordWrapping
                statusLabel.adjustsFontSizeToFitWidth = computer.isPlainConnecting
                statusLabel.minimumScaleFactor = computer.isPlainConnecting ? 0.6 : 0
                statusLabel.font = ShinTypography.font(for: .subheadline, category: category)
                statusLabel.textColor = theme.textSecondary.uiColor
                statusDot.isHidden = computer.isConnecting
                statusDot.backgroundColor = computer.tone.color(in: theme).uiColor
                if computer.isConnecting {
                    spinner.color = theme.textSecondary.uiColor
                    spinner.startAnimating()
                }
            }
            if !computer.detail.isEmpty {
                detailLabel.isHidden = false
                detailLabel.text = computer.detail
                detailLabel.font = ShinTypography.font(for: .subheadline, category: category)
                detailLabel.textColor = theme.textSecondary.uiColor
            }
            actionLabel.isHidden = item.subtitle.isEmpty
            actionLabel.text = item.subtitle
            actionLabel.font = Self.actionFont(category: category)
            actionLabel.textColor = theme.text.uiColor
            accessibilityLabel = HomeComputerHeaderData.spoken(
                [computer.name, computer.statusWord, computer.detail, item.subtitle]
                    .filter { !$0.isEmpty }.joined(separator: ", "))
        case .needsYouMore, .showAll, .showLess:
            chevronView.isHidden = false
        default:
            break
        }
        setNeedsLayout()
    }

    // MARK: - Metrics

    static func titleFont(_ kind: HomeListItemKind, category: UIContentSizeCategory) -> UIFont {
        switch kind {
        case .showAll, .showLess: return ShinTypography.font(for: .subheadline, category: category)
        default: return ShinTypography.font(for: .headline, category: category)
        }
    }

    static func actionFont(category: UIContentSizeCategory) -> UIFont {
        let base = ShinTypography.font(for: .subheadline, category: category)
        return UIFont(descriptor: base.fontDescriptor.withSymbolicTraits(.traitBold) ?? base.fontDescriptor, size: base.pointSize)
    }

    static func statusLine(_ card: HomeCardData) -> String {
        [card.statusWord, card.timeText].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func textHeight(_ text: String?, font: UIFont, width: CGFloat, maxLines: Int) -> CGFloat {
        guard let text, !text.isEmpty, width > 0 else { return 0 }
        // Measured through a real label so the frame matches `UILabel.sizeThatFits` (the accessibility audit measures
        // the same way; a `boundingRect` can leave a multi-line frame 2pt short).
        wrapSizer.font = font
        wrapSizer.text = text
        wrapSizer.numberOfLines = maxLines > 0 ? maxLines : 0
        let measured = wrapSizer.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        wrapSizer.numberOfLines = 0
        return ceil(measured)
    }

    private static let wrapSizer: UILabel = {
        let label = UILabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        return label
    }()

    /// The height a wrapping label needs. A label may break a long host name at a hyphen where `boundingRect` does
    /// not, and then needs one more line than was measured (#740: the last line was cut).
    static func wrappedHeight(_ text: String, font: UIFont, width: CGFloat) -> CGFloat {
        guard !text.isEmpty, width > 0 else { return 0 }
        wrapSizer.font = font
        wrapSizer.text = text
        return ceil(wrapSizer.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }

    static func thumbnailHeight(width: CGFloat) -> CGFloat { (width * 10 / 16).rounded() }

    private var thumbnailSize: CGSize {
        CGSize(width: max(1, bounds.width), height: Self.thumbnailHeight(width: max(1, bounds.width)))
    }

    /// #810: a snapshot already in the card's landscape shape (e.g. 720×450) is shown whole; only a legacy tall
    /// portrait capture keeps the bottom crop that puts the latest prompt line in view.
    static func snapshotContentsRect(image: CGSize, view: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0, view.width > 0, view.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let imageAspect = image.width / image.height
        let viewAspect = view.width / view.height
        guard viewAspect > 0, abs(imageAspect - viewAspect) / viewAspect > 0.12 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        return latestOutputRect(image: image, view: view)
    }

    /// Aspect-fill anchored to the bottom-left of the snapshot: the latest output and the prompt line stay in view.
    static func latestOutputRect(image: CGSize, view: CGSize) -> CGRect {
        QuickSwitcherRailLayout.crop(image: image, viewport: view)
    }

    /// Fits `text` inside `maxWidth` using a single trailing `…` so `metaHostLabel` sits flush beside it with no gap.
    private static func fitLeading(_ text: String, font: UIFont, maxWidth: CGFloat) -> (text: String, width: CGFloat) {
        let natural = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        if natural <= maxWidth { return (text, natural) }
        let ellipsis = "\u{2026}"
        let ellipsisWidth = ceil((ellipsis as NSString).size(withAttributes: [.font: font]).width)
        guard maxWidth > ellipsisWidth else { return (ellipsis, min(maxWidth, ellipsisWidth)) }
        let chars = Array(text)
        var lo = 0
        var hi = chars.count
        var bestText = ellipsis
        var bestWidth = ellipsisWidth
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            let candidate = String(chars[0..<mid]) + ellipsis
            let width = ceil((candidate as NSString).size(withAttributes: [.font: font]).width)
            if width <= maxWidth {
                bestText = candidate
                bestWidth = width
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        return (bestText, bestWidth)
    }
    static func height(for item: HomeListItem, width: CGFloat, category: UIContentSizeCategory, hasImage: Bool) -> CGFloat {
        frames(for: item, width: width, category: category, hasImage: hasImage).height
    }

    struct Frames {
        var thumbnail: CGRect = .zero
        var pin: CGRect = .zero
        var mark: CGRect = .zero
        var title: CGRect = .zero
        var question: CGRect = .zero
        var status: CGRect = .zero
        var dot: CGRect = .zero
        var meta: CGRect = .zero
        var metaHost: CGRect = .zero
        var metaLeadingText: String?
        var chevron: CGRect = .zero
        var start: CGRect = .zero
        var badge: CGRect = .zero
        var action: CGRect = .zero
        var detail: CGRect = .zero
        var height: CGFloat = 0
    }

    static func frames(for item: HomeListItem, width: CGFloat, category: UIContentSizeCategory, hasImage: Bool) -> Frames {
        var out = Frames()
        let pad = padding
        let subheadline = ShinTypography.font(for: .subheadline, category: category)
        let titleFont = titleFont(item.kind, category: category)
        switch item.kind {
        case .showAll, .showLess, .needsYouMore:
            let chevron: CGFloat = 14
            let textWidth = width - pad * 2 - chevron - 8
            let titleHeight = textHeight(item.title, font: titleFont, width: textWidth, maxLines: 2)
            let height = max(CGFloat(ShinHitSize.touch), titleHeight + pad * 2)
            out.title = CGRect(x: pad, y: (height - titleHeight) / 2, width: textWidth, height: titleHeight)
            out.chevron = CGRect(x: width - pad - chevron, y: (height - chevron) / 2, width: chevron, height: chevron)
            out.height = height
            return out
        case .startSessionCard:
            out.start = CGRect(x: pad, y: pad, width: startSymbolSize, height: startSymbolSize)
            var y = pad + startSymbolSize + 8
            let textWidth = width - pad * 2
            let titleHeight = textHeight(item.title, font: titleFont, width: textWidth, maxLines: 2)
            out.title = CGRect(x: pad, y: y, width: textWidth, height: titleHeight)
            y += titleHeight + 2
            let subtitle = textHeight(item.subtitle, font: subheadline, width: textWidth, maxLines: 2)
            out.status = CGRect(x: pad, y: y, width: textWidth, height: subtitle)
            y += subtitle + pad
            out.height = max(CGFloat(ShinHitSize.touch), y)
            return out
        case .computerCard:
            // Badge, then the name wrapped whole (AX3: never truncated), status dot + word, the action word.
            out.badge = CGRect(x: pad, y: pad, width: startSymbolSize, height: startSymbolSize)
            var y = pad + startSymbolSize + 8
            let textWidth = width - pad * 2
            let titleHeight = textHeight(item.title, font: titleFont, width: textWidth, maxLines: 0)
            out.title = CGRect(x: pad, y: y, width: textWidth, height: titleHeight)
            y += titleHeight
            if let status = item.computer?.statusWord, !status.isEmpty {
                y += 2
                let dot: CGFloat = 8
                let statusX = pad + dot + 6
                let height = item.computer?.isPlainConnecting == true
                    ? ceil(subheadline.lineHeight)
                    : wrappedHeight(status, font: subheadline, width: width - statusX - pad)
                out.dot = CGRect(x: pad, y: y + (subheadline.lineHeight - dot) / 2, width: dot, height: dot)
                out.status = CGRect(x: statusX, y: y, width: width - statusX - pad, height: height)
                y += height
                if let detail = item.computer?.detail, !detail.isEmpty {
                    y += 2
                    let detailHeight = wrappedHeight(detail, font: subheadline, width: width - statusX - pad)
                    out.detail = CGRect(x: statusX, y: y, width: width - statusX - pad, height: detailHeight)
                    y += detailHeight
                }
            }
            if !item.subtitle.isEmpty {
                y += 8
                let height = textHeight(item.subtitle, font: actionFont(category: category), width: textWidth, maxLines: 0)
                out.action = CGRect(x: pad, y: y, width: textWidth, height: height)
                y += height
            }
            out.height = max(CGFloat(ShinHitSize.touch), ceil(y + pad))
            return out
        default:
            break
        }
        let card = item.card
        var y = pad
        if item.kind == .sessionCard {
            let thumb = thumbnailHeight(width: width)
            out.thumbnail = CGRect(x: 0, y: 0, width: width, height: thumb)
            y = thumb + 10
        }
        let markScale = min(1.5, max(1, titleFont.pointSize / 17))
        let mark = markSize * markScale
        // A pinned card keeps its small `pin.fill` in the title row, leaving the terminal image unobstructed.
        let pinSide: CGFloat = card?.isPinned == true ? 12 : 0
        let pinGap: CGFloat = pinSide > 0 ? 4 : 0
        let titleX = pad + mark + 8 + pinSide + pinGap
        let titleWidth = width - titleX - pad
        let axWrap = category.isAccessibilityCategory
        let titleText = card?.title ?? item.title
        let titleHeight = axWrap
            ? wrappedHeight(titleText, font: titleFont, width: titleWidth)
            : textHeight(titleText, font: titleFont, width: titleWidth, maxLines: 2)
        out.mark = CGRect(x: pad, y: y + max(0, (titleFont.lineHeight - mark) / 2), width: mark, height: mark)
        if pinSide > 0 {
            out.pin = CGRect(x: pad + mark + 8, y: y + max(0, (titleFont.lineHeight - pinSide) / 2),
                             width: pinSide, height: pinSide)
        }
        out.title = CGRect(x: titleX, y: y, width: titleWidth, height: titleHeight)
        y += max(titleHeight, mark)
        let textWidth = width - pad * 2
        if let question = card?.question, !question.isEmpty {
            y += 4
            let height = axWrap
                ? wrappedHeight(question, font: subheadline, width: textWidth)
                : textHeight(question, font: subheadline, width: textWidth, maxLines: 2)
            out.question = CGRect(x: pad, y: y, width: textWidth, height: height)
            y += height
        }
        if let card {
            let status = statusLine(card)
            if !status.isEmpty {
                y += 4
                let dot: CGFloat = card.statusWord.isEmpty ? 0 : 8
                let statusX = pad + (dot > 0 ? dot + 6 : 0)
                let statusWidth = width - statusX - pad
                let height = axWrap
                    ? wrappedHeight(status, font: subheadline, width: statusWidth)
                    : textHeight(status, font: subheadline, width: statusWidth, maxLines: 2)
                out.dot = CGRect(x: pad, y: y + (subheadline.lineHeight - dot) / 2, width: dot, height: dot)
                out.status = CGRect(x: statusX, y: y, width: statusWidth, height: height)
                y += height
            }
            if item.kind == .sessionCard, !card.metaLine.isEmpty {
                y += 2
                let mono = ShinTypography.font(for: .monoMeta, category: category)
                if axWrap {
                    let height = wrappedHeight(card.metaLine, font: mono, width: textWidth)
                    out.meta = CGRect(x: pad, y: y, width: textWidth, height: height)
                    out.metaHost = .zero
                    y += height
                } else {
                    let height = ceil(mono.lineHeight)
                    let parts = card.metaParts
                    if let trailing = parts.trailing {
                        let dirNatural = ceil((parts.leading as NSString).size(withAttributes: [.font: mono]).width)
                        let hostNatural = ceil((trailing as NSString).size(withAttributes: [.font: mono]).width)
                        if dirNatural + hostNatural <= textWidth {
                            out.meta = CGRect(x: pad, y: y, width: dirNatural, height: height)
                            out.metaHost = CGRect(x: pad + dirNatural, y: y, width: hostNatural, height: height)
                            out.metaLeadingText = parts.leading
                        } else {
                            let minDir = min(dirNatural, max(32, textWidth * 0.28))
                            let hostWidth = min(hostNatural, max(0, textWidth - minDir))
                            let dirBudget = max(0, textWidth - hostWidth)
                            let fitted = fitLeading(parts.leading, font: mono, maxWidth: dirBudget)
                            out.meta = CGRect(x: pad, y: y, width: fitted.width, height: height)
                            out.metaHost = CGRect(x: pad + fitted.width, y: y, width: hostWidth, height: height)
                            out.metaLeadingText = fitted.text
                        }
                    } else {
                        out.meta = CGRect(x: pad, y: y, width: textWidth, height: height)
                        out.metaHost = .zero
                        out.metaLeadingText = parts.leading
                    }
                    y += height
                }
            }
        }
        out.height = max(CGFloat(ShinHitSize.touch), ceil(y + pad))
        return out
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        guard let item else { return }
        let frames = Self.frames(for: item, width: bounds.width, category: configuredCategory ?? traitCollection.preferredContentSizeCategory,
                                 hasImage: hasImage)
        thumbnailView.frame = frames.thumbnail
        placeholderView.frame = frames.thumbnail
        if let image = thumbnailView.image, hasImage {
            thumbnailView.layer.contentsRect = Self.snapshotContentsRect(image: image.size, view: frames.thumbnail.size)
        }
        pinBadge.frame = frames.pin
        let placeholderWidth = max(1, frames.thumbnail.width - 16)
        let placeholderFont = placeholderLabel.font ?? UIFont.preferredFont(forTextStyle: .footnote)
        let footnoteHeight = max(ceil(placeholderFont.lineHeight),
                                 Self.wrappedHeight(placeholderLabel.text ?? "", font: placeholderFont, width: placeholderWidth))
        let markSide: CGFloat = 44
        let blockHeight = markSide + 6 + footnoteHeight
        let top = max(0, (frames.thumbnail.height - blockHeight) / 2)
        placeholderMark.frame = CGRect(x: (frames.thumbnail.width - markSide) / 2, y: top, width: markSide, height: markSide)
        placeholderIcon.frame = placeholderMark.frame.insetBy(dx: 6, dy: 6)
        placeholderLabel.frame = CGRect(x: 8, y: top + markSide + 6, width: placeholderWidth, height: footnoteHeight)
        markLabel.frame = frames.mark
        markLabel.layer.cornerRadius = frames.mark.height * 0.25
        markIcon.frame = frames.mark.insetBy(dx: 2, dy: 2)
        titleLabel.frame = frames.title
        questionLabel.frame = frames.question
        statusLabel.frame = frames.status
        statusDot.frame = frames.dot
        statusDot.layer.cornerRadius = frames.dot.width / 2
        if let leadingText = frames.metaLeadingText, metaLabel.text != leadingText {
            metaLabel.text = leadingText
        }
        metaLabel.frame = frames.meta
        metaHostLabel.frame = frames.metaHost
        chevronView.frame = frames.chevron
        startSymbol.frame = frames.start
        badgeLabel.frame = frames.badge
        actionLabel.frame = frames.action
        detailLabel.frame = frames.detail
        // The indicator takes the dot's place, at the first status line's height.
        let side = max(frames.dot.height, 14)
        spinner.bounds = CGRect(x: 0, y: 0, width: 20, height: 20)
        spinner.center = CGPoint(x: frames.dot.midX, y: frames.dot.midY)
        spinner.transform = CGAffineTransform(scaleX: side / 20, y: side / 20)
        if hasImage {
            let size = captureLabel.intrinsicContentSize
            // Top-right inside the thumbnail, clear of the latest output at the bottom.
            captureLabel.frame = CGRect(x: frames.thumbnail.maxX - size.width - 8, y: frames.thumbnail.minY + 8, width: size.width, height: size.height)
            captureLabel.layer.cornerRadius = size.height / 2
        }
    }

    /// #810: update an already-shown thumbnail in place from the 1 Hz live refresher. No layout is invalidated: the
    /// card keeps its 16:10 frame, only the image and the honest capture time change.
    public func updateLiveThumbnail(image: UIImage, capturedAt: Date, now: Date) {
        hasImage = true
        thumbnailView.image = image
        thumbnailView.isHidden = false
        thumbnailView.alpha = item?.card?.isDimmed == true ? 0.78 : 1
        placeholderView.isHidden = true
        captureLabel.isHidden = false
        captureLabel.text = homeSnapshotLabel(capturedAt, now: now)
        thumbnailView.layer.contentsRect = Self.snapshotContentsRect(image: image.size, view: thumbnailSize)
        setNeedsLayout()
    }
}

/// A label with insets, for the capture-time chip on a snapshot.
public final class PaddedLabel: UILabel {
    var insets = UIEdgeInsets(top: 2, left: 8, bottom: 2, right: 8)

    override public func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }

    override public var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + insets.left + insets.right, height: size.height + insets.top + insets.bottom)
    }
}

/// The bordered, continuous-corner surface behind one computer's group (D4: every grouped surface draws a 0.5pt
/// card border). A layout decoration item, so its colours come from the theme Home last applied.
@MainActor
public final class HomeGroupBackgroundView: UICollectionReusableView {
    static let elementKind = "home.group-background"
    static var theme: ShinTheme = .appDark

    override public init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerCurve = .continuous
        layer.cornerRadius = ShinRadius.cardContinuous
        layer.borderWidth = 0.5
        isUserInteractionEnabled = false
        apply(theme: Self.theme)
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(theme: ShinTheme) {
        backgroundColor = theme.raised.uiColor
        layer.borderColor = theme.cardBorder.uiColor.cgColor
    }

    override public func apply(_ layoutAttributes: UICollectionViewLayoutAttributes) {
        super.apply(layoutAttributes)
        apply(theme: Self.theme)
    }
}

/// A section title above a card grid or a computer group ("Needs You", "Continue Working", "Computers").
@MainActor
final class HomeSectionHeaderView: UICollectionReusableView {
    static let elementKind = UICollectionView.elementKindSectionHeader
    let label = UILabel()
    private var topConstraint: NSLayoutConstraint!
    private var leadingConstraint: NSLayoutConstraint!
    private var trailingConstraint: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.numberOfLines = 0
        label.adjustsFontSizeToFitWidth = false
        addSubview(label)
        topConstraint = label.topAnchor.constraint(equalTo: topAnchor, constant: 12)
        // Priority 999 satisfies self-sizing `.list` supplementary headers while avoiding sub-point conflicts
        // against `.absolute(headerHeight)` on `.grid`/`.strip` sections (#883).
        topConstraint.priority = UILayoutPriority(999)
        leadingConstraint = label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4)
        trailingConstraint = label.trailingAnchor.constraint(equalTo: trailingAnchor)
        NSLayoutConstraint.activate([
            topConstraint,
            leadingConstraint,
            trailingConstraint,
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
        accessibilityTraits = [.header]
    }

    required init?(coder: NSCoder) { fatalError() }

    static func font(category: UIContentSizeCategory) -> UIFont {
        ShinTypography.font(for: .title3, category: category)
    }

    /// The title wraps at accessibility sizes rather than truncating. Compact-height split sidebars tighten the top
    /// lead-in from 12pt to 4pt (`+ 12` instead of `+ 20`, yielding 36pt at standard Dynamic Type; #882).
    static func height(title: String, width: CGFloat, category: UIContentSizeCategory, compact: Bool = false) -> CGFloat {
        HomeSessionCardCell.textHeight(title, font: font(category: category), width: max(1, width - 4), maxLines: 0) + (compact ? 12 : 20)
    }

    func configure(
        title: String, theme: ShinTheme, category: UIContentSizeCategory,
        leadingInset: CGFloat = 4, trailingInset: CGFloat = 0, compact: Bool = false
    ) {
        label.text = title
        label.font = Self.font(category: category)
        label.textColor = theme.text.uiColor
        label.accessibilityTraits = [.header]
        topConstraint.constant = compact ? 4 : 12
        leadingConstraint.constant = leadingInset
        trailingConstraint.constant = -trailingInset
    }
}
#endif
