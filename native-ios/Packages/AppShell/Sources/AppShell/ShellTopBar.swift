import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// The terminal page's self-drawn top bar (UI-3): frame colour, hairline, back control and title, laid out in the
/// header slots that stay clear of any fold.
@MainActor
public final class ShellTopBar: UIView {
    public static let rowHeight: CGFloat = 44

    public let backButton = UIButton(type: .system)
    public let titleLabel = UILabel()
    private let hairline = UIView()
    var foldsInBar: [ShellRect] = [] {
        didSet { setNeedsLayout() }
    }
    var showsBack = true {
        didSet {
            backButton.isHidden = !showsBack
            setNeedsLayout()
        }
    }

    init() {
        super.init(frame: .zero)
        accessibilityIdentifier = "terminal-page.top-bar"
        backButton.setImage(UIImage(systemName: "chevron.backward"), for: .normal)
        backButton.accessibilityLabel = L10n.Common.back
        backButton.accessibilityIdentifier = "terminal-page.back"
        titleLabel.accessibilityIdentifier = "terminal-page.title"
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.accessibilityTraits.insert(.header)
        addSubview(hairline)
        addSubview(backButton)
        addSubview(titleLabel)
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(theme: ShinTheme) {
        backgroundColor = theme.frame.uiColor
        hairline.backgroundColor = theme.hairline.uiColor
        backButton.tintColor = theme.text.uiColor
        titleLabel.textColor = theme.text.uiColor
        titleLabel.font = ShinTypography.font(for: .title)
    }

    override public func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: safeAreaInsets.top + Self.rowHeight)
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        let top = safeAreaInsets.top
        hairline.frame = CGRect(x: 0, y: bounds.height - 0.5, width: bounds.width, height: 0.5)
        let slots = ShellFold.headerSlots(width: bounds.width, top: top, height: Self.rowHeight, folds: foldsInBar)
            .filter { $0.width >= ShinHitSize.touch }
            .map(\.cgRect)
        var titleSlot = slots.max { $0.width < $1.width } ?? .zero
        let leadingPad = titleSlot.minX == 0 ? max(safeAreaInsets.left, CGFloat(ShinSpacing.lg)) : CGFloat(ShinSpacing.sm)
        let trailingPad = titleSlot.maxX >= bounds.width ? max(safeAreaInsets.right, CGFloat(ShinSpacing.lg)) : CGFloat(ShinSpacing.sm)
        titleSlot = CGRect(x: titleSlot.minX + leadingPad, y: top,
                           width: max(0, titleSlot.width - leadingPad - trailingPad), height: Self.rowHeight)
        if showsBack, let first = slots.first {
            let x = first.minX + max(safeAreaInsets.left, CGFloat(ShinSpacing.xs))
            backButton.frame = CGRect(x: x, y: top, width: ShinHitSize.touch, height: Self.rowHeight)
            if titleSlot.minX < backButton.frame.maxX, titleSlot.maxX > backButton.frame.minX {
                let shift = backButton.frame.maxX + CGFloat(ShinSpacing.xs) - titleSlot.minX
                titleSlot.origin.x += shift
                titleSlot.size.width -= shift
            }
        }
        titleLabel.frame = CGRect(x: titleSlot.minX, y: top, width: max(0, titleSlot.width), height: Self.rowHeight)
    }
}
#endif
