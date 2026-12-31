#if canImport(UIKit)
import Sessions
import ShinDesign
import ShinL10n
import UIKit

/// The counts behind the parent-mode helpers pill (#913 §1.4).
public struct HerdrHelpersBadge: Equatable, Sendable {
    public enum Tone: Sendable, Equatable {
        /// A helper is blocked: warning dot.
        case needsYou
        /// A helper is working: success dot.
        case working
        /// A finished turn nobody has read yet: accent dot.
        case unread
        /// Everything seen: no dot, secondary count.
        case quiet
    }

    public var count: Int
    public var blocked: Int
    public var working: Int
    public var unreadDone: Int

    public init(count: Int, blocked: Int = 0, working: Int = 0, unreadDone: Int = 0) {
        self.count = count
        self.blocked = blocked
        self.working = working
        self.unreadDone = unreadDone
    }

    public init(subtree: HerdrHelperSubtree) {
        let ranks = subtree.visible.map(\.rank)
        self.init(count: ranks.count, blocked: ranks.filter { $0 == .blocked }.count,
                  working: ranks.filter { $0 == .working }.count, unreadDone: ranks.filter { $0 == .unreadDone }.count)
    }

    public var tone: Tone {
        if blocked > 0 { return .needsYou }
        if working > 0 { return .working }
        if unreadDone > 0 { return .unread }
        return .quiet
    }

    /// "4 helpers, 2 working, 1 needs you".
    public var accessibilityValue: String {
        var parts = [count == 1 ? L10n.Terminal.helperOne : L10n.Terminal.helpers(count)]
        if working > 0 { parts.append(L10n.Terminal.helpersWorking(working)) }
        if blocked > 0 { parts.append(L10n.Terminal.helpersNeedYou(blocked)) }
        return parts.joined(separator: ", ")
    }
}

/// What the top bar's helpers slot shows for an hc terminal (#913 §1.4). A page that is not an hc terminal has no
/// mode at all: no pill, no menu entry, no shortcut.
public enum HerdrHelpersBarMode: Equatable, Sendable {
    /// No helper known: the pill is hidden (0 pt); ⋯ still offers Helpers.
    case none
    /// Only older finished helpers (OD-1): the pill is hidden; ⋯ names them.
    case finished(count: Int)
    /// Live or recent helpers: `[● 👥 N]`.
    case helpers(HerdrHelpersBadge)
    /// This page is itself a helper: `[↩ Parent]`, one tap back to the parent.
    case parentBreadcrumb(parentTitle: String, parentAddress: String, blockedSiblings: Int)

    /// The parent-mode state for a subtree.
    public static func parent(subtree: HerdrHelperSubtree) -> HerdrHelpersBarMode {
        if subtree.badgeVisible { return .helpers(HerdrHelpersBadge(subtree: subtree)) }
        if subtree.olderFinishedCount > 0 { return .finished(count: subtree.olderFinishedCount) }
        return .none
    }

    public var showsPill: Bool {
        switch self {
        case .none, .finished: return false
        case .helpers, .parentBreadcrumb: return true
        }
    }

    /// The ⋯ entry that opens the viewer.
    public var menuTitle: String {
        switch self {
        case .none: return L10n.Terminal.helpersTitle
        case .finished(let count): return L10n.Terminal.helpersFinished(count)
        case .helpers(let badge): return L10n.Terminal.helpersMenu(badge.count)
        case .parentBreadcrumb: return L10n.Terminal.siblingHelpers
        }
    }
}

/// The top bar's helpers slot (#913 §1.4): a 36 pt function-layer glass capsule inside a 44 pt hit target. Parent
/// mode shows a status dot, `person.2` and the count; in a child helper the same slot is the `[↩ Parent]` breadcrumb.
@MainActor
public final class HerdrHelpersBarButton: UIControl {
    public static let capsuleHeight: CGFloat = 36
    public static let dotDiameter: CGFloat = 6
    /// Content inset inside the capsule: the parent pill stays about 50 pt so a 393 pt title keeps ≥ 160 pt.
    static let horizontalInset: CGFloat = 6
    /// The breadcrumb's widest size below / from 490 pt panes.
    public static let narrowBreadcrumbMaxWidth: CGFloat = 88
    public static let wideBreadcrumbMaxWidth: CGFloat = 140

    public let glassView: UIVisualEffectView
    public let dotView = UIView()
    public let iconView = UIImageView()
    public let label = UILabel()
    public private(set) var mode: HerdrHelpersBarMode = .none
    public var onLongPress: (() -> Void)?
    public var contextMenuBuilder: (() -> UIMenu?)? {
        didSet {
            longPressRecognizer?.isEnabled = contextMenuBuilder == nil
            isContextMenuInteractionEnabled = contextMenuBuilder != nil
        }
    }
    private var longPressRecognizer: UILongPressGestureRecognizer?

    private let theme: ShinTheme
    private let row = UIStackView()
    private var maxWidth: NSLayoutConstraint?
    private var wide = false

    public init(theme: ShinTheme, glassEnvironment: ShinGlassEnvironment? = nil) {
        self.theme = theme
        glassView = ShinGlass.makeGlassView(
            theme: theme, radius: ShinRadius.controlContinuous, shape: .capsule, interactive: true,
            environment: glassEnvironment)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "terminal-helpers-pill"
        isAccessibilityElement = true
        showsLargeContentViewer = true
        isHidden = true

        glassView.isUserInteractionEnabled = false
        addSubview(glassView)
        dotView.translatesAutoresizingMaskIntoConstraints = false
        dotView.layer.cornerRadius = Self.dotDiameter / 2
        dotView.isUserInteractionEnabled = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(UILayoutPriority(700), for: .horizontal)
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 2
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        row.addArrangedSubview(dotView)
        row.addArrangedSubview(iconView)
        row.addArrangedSubview(label)
        row.setCustomSpacing(3, after: dotView)
        glassView.contentView.addSubview(row)

        let maxWidth = widthAnchor.constraint(lessThanOrEqualToConstant: Self.narrowBreadcrumbMaxWidth)
        maxWidth.isActive = false
        self.maxWidth = maxWidth
        // 999, not required: a hidden pill must collapse to 0 pt in the top bar's stack (#913 §1.1).
        let minWidth = widthAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch))
        minWidth.priority = .required - 1
        let rowLeading = row.leadingAnchor.constraint(greaterThanOrEqualTo: glassView.contentView.leadingAnchor,
                                                      constant: Self.horizontalInset)
        let rowTrailing = row.trailingAnchor.constraint(lessThanOrEqualTo: glassView.contentView.trailingAnchor,
                                                        constant: -Self.horizontalInset)
        rowLeading.priority = .required - 1
        rowTrailing.priority = .required - 1
        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
            minWidth, rowLeading, rowTrailing,
            glassView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassView.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassView.centerYAnchor.constraint(equalTo: centerYAnchor),
            glassView.heightAnchor.constraint(equalToConstant: Self.capsuleHeight),
            dotView.widthAnchor.constraint(equalToConstant: Self.dotDiameter),
            dotView.heightAnchor.constraint(equalToConstant: Self.dotDiameter),
            row.centerXAnchor.constraint(equalTo: glassView.contentView.centerXAnchor),
            row.centerYAnchor.constraint(equalTo: glassView.contentView.centerYAnchor)
        ])
        let hug = row.leadingAnchor.constraint(equalTo: glassView.contentView.leadingAnchor,
                                               constant: Self.horizontalInset)
        hug.priority = .defaultHigh
        hug.isActive = true
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)

        let press = UILongPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
        addGestureRecognizer(press)
        longPressRecognizer = press
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public func setMode(_ mode: HerdrHelpersBarMode) {
        guard mode != self.mode else { return }
        self.mode = mode
        refresh()
    }

    /// Re-reads the localized labels after an in-app language switch.
    public func applyLanguage() {
        refresh()
    }

    /// Panes from 490 pt give the breadcrumb 140 pt instead of 88 pt.
    public func setWide(_ wide: Bool) {
        guard wide != self.wide else { return }
        self.wide = wide
        refresh()
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        if ShinGlass.isOpaqueFallback(glassView), glassView.bounds.height > 0 {
            glassView.layer.cornerRadius = glassView.bounds.height / 2
        }
    }

    override public var accessibilityTraits: UIAccessibilityTraits {
        get { [.button] }
        set { super.accessibilityTraits = newValue }
    }

    override public var isHighlighted: Bool {
        didSet { glassView.alpha = isHighlighted ? 0.7 : 1 }
    }

    @objc private func longPressed(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        onLongPress?()
    }

    override public func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                       configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let menu = contextMenuBuilder?() else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }

    private func refresh() {
        isHidden = !mode.showsPill
        let caption = ShinTypography.font(for: .caption, category: .large)
        switch mode {
        case .none, .finished:
            accessibilityLabel = L10n.Terminal.helpersTitle
            accessibilityValue = nil
            accessibilityHint = nil
        case .helpers(let badge):
            let tone = badge.tone
            dotView.isHidden = tone == .quiet
            dotView.backgroundColor = {
                switch tone {
                case .needsYou: return theme.warning.uiColor
                case .working: return theme.success.uiColor
                case .unread: return theme.accent.uiColor
                case .quiet: return .clear
                }
            }()
            let quiet = tone == .quiet
            let foreground = (quiet ? theme.textSecondary : theme.text).uiColor
            iconView.image = UIImage(systemName: "person.2",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium))
            iconView.tintColor = foreground
            label.text = "\(badge.count)"
            label.font = UIFont.monospacedDigitSystemFont(ofSize: caption.pointSize, weight: quiet ? .regular : .semibold)
            label.textColor = foreground
            label.lineBreakMode = .byClipping
            maxWidth?.isActive = false
            accessibilityLabel = L10n.Terminal.helpersTitle
            accessibilityValue = badge.accessibilityValue
            accessibilityHint = L10n.Terminal.helpersHint
            largeContentTitle = L10n.Terminal.helpersLarge(badge.count)
        case let .parentBreadcrumb(parentTitle, _, blockedSiblings):
            dotView.isHidden = blockedSiblings == 0
            dotView.backgroundColor = theme.warning.uiColor
            iconView.image = UIImage(systemName: "arrow.uturn.backward",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
            iconView.tintColor = theme.text.uiColor
            label.text = parentTitle
            label.font = ShinTypography.font(for: .caption, category: .large).withWeight(.semibold)
            label.textColor = theme.text.uiColor
            label.lineBreakMode = .byTruncatingTail
            maxWidth?.constant = wide ? Self.wideBreadcrumbMaxWidth : Self.narrowBreadcrumbMaxWidth
            maxWidth?.isActive = true
            accessibilityLabel = L10n.Terminal.returnToParent(parentTitle)
            accessibilityValue = blockedSiblings > 0
                ? (blockedSiblings == 1 ? L10n.Terminal.siblingOneNeedsYou : L10n.Terminal.siblingsNeedYou(blockedSiblings))
                : nil
            accessibilityHint = L10n.Terminal.siblingHint
            largeContentTitle = parentTitle
        }
        largeContentImage = iconView.image
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }
}

extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        let descriptor = fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}
#endif
