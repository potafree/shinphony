#if canImport(UIKit)
import ShinDesign
import UIKit

/// The native segmented control of the terminal sheets (photo size, voice
/// style) in the theme roles: a raised selection on a quiet track, 44 pt
/// minimum, and a Dynamic Type subheadline title capped at accessibilityMedium.
/// `fitTitles(in:)` widens the segments to their titles when they would be
/// truncated, so a scroll view around the control can scroll instead.
@MainActor
public final class SheetSegmentedControl: UISegmentedControl {
    public let componentTheme: ShinTheme
    private var titleFont = UIFont.preferredFont(forTextStyle: .subheadline)

    public init(theme: ShinTheme, items: [String] = []) {
        componentTheme = theme
        super.init(frame: .zero)
        for (index, item) in items.enumerated() {
            insertSegment(withTitle: item, at: index, animated: false)
        }
        translatesAutoresizingMaskIntoConstraints = false
        // Dark: the raised surface is almost the track colour, so the selection is a lighter pill instead.
        selectedSegmentTintColor = theme.isDark ? theme.text.withAlpha(0.22).uiColor : theme.surfaceRaised.uiColor
        backgroundColor = theme.text.withAlpha(0.08).uiColor
        heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)).isActive = true
        refreshFont(for: traitCollection.preferredContentSizeCategory)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Applies the title font for `category` (the owner passes its own category: the control may not have
    /// received a trait override yet).
    public func refreshFont(for category: UIContentSizeCategory) {
        let capped: UIContentSizeCategory = category > .accessibilityMedium ? .accessibilityMedium : category
        titleFont = ShinTypography.font(for: .subheadline, category: capped)
        setTitleTextAttributes(
            [.font: titleFont, .foregroundColor: componentTheme.textSecondary.uiColor], for: .normal)
        setTitleTextAttributes(
            [.font: titleFont, .foregroundColor: componentTheme.text.uiColor], for: .selected)
        setTitleTextAttributes(
            [.font: titleFont, .foregroundColor: componentTheme.textTertiary.uiColor], for: .disabled)
    }

    /// The width every title needs untruncated.
    public func naturalWidth() -> CGFloat {
        (0 ..< numberOfSegments).reduce(0) { $0 + titleWidth(at: $1) }
    }

    /// Equal segments when the titles fit in `width`; otherwise each segment is as wide as its title.
    public func fitTitles(in width: CGFloat) {
        guard numberOfSegments > 0, width > 0 else { return }
        let widest = (0 ..< numberOfSegments).map(titleWidth(at:)).max() ?? 0
        let fitsEqually = widest * CGFloat(numberOfSegments) <= width
        for index in 0 ..< numberOfSegments {
            setWidth(fitsEqually ? 0 : titleWidth(at: index), forSegmentAt: index)
        }
    }

    private func titleWidth(at index: Int) -> CGFloat {
        let title = (titleForSegment(at: index) ?? "") as NSString
        return ceil(title.size(withAttributes: [.font: titleFont]).width) + 28
    }
}
#endif
