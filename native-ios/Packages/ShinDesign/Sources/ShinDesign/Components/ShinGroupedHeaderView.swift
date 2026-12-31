#if canImport(UIKit)
import UIKit

/// The section header of an `.insetGrouped` list or form (D1/D3): footnote role in `textSecondary`, sentence case,
/// following Dynamic Type at every size and wrapping instead of truncating. Register it with
/// `ShinGroupedHeaderView.reuseIdentifier` and return it from `viewForHeaderInSection`.
@MainActor
public final class ShinGroupedHeaderView: UITableViewHeaderFooterView {
    public static let reuseIdentifier = "shin.grouped-header"
    public let label = UILabel()

    override public init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        contentView.backgroundColor = .clear
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.translatesAutoresizingMaskIntoConstraints = false
        label.accessibilityTraits.insert(.header)
        contentView.addSubview(label)
        let margins = contentView.layoutMarginsGuide
        let bottom = label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm))
        bottom.priority = .required - 1
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            label.topAnchor.constraint(equalTo: contentView.topAnchor, constant: CGFloat(ShinSpacing.lg)),
            bottom,
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.applyFont()
        }
        applyFont()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Sets the text, colour and identifier; call from `viewForHeaderInSection`.
    /// `category`: the page's size category, for a header the table asks for before it is in the view tree.
    public func configure(text: String, theme: ShinTheme, id: String? = nil, category: UIContentSizeCategory? = nil) {
        explicitCategory = category
        label.text = text
        label.textColor = theme.textSecondary.uiColor
        label.accessibilityIdentifier = id
        applyFont()
    }

    override public func layoutSubviews() {
        applyFont()
        super.layoutSubviews()
    }

    private var explicitCategory: UIContentSizeCategory?

    private func applyFont() {
        let font = ShinTypography.font(for: .footnote, category: explicitCategory ?? traitCollection.preferredContentSizeCategory)
        if label.font != font { label.font = font }
    }
}
#endif
