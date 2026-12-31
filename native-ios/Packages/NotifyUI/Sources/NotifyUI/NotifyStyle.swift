#if canImport(UIKit)
import ShinDesign
import UIKit

@MainActor
final class NotifyLabel: UILabel {
    let role: ShinTextRole
    private var lastCategory: UIContentSizeCategory?

    init(
        _ text: String, role: ShinTextRole, color: ShinColor, id: String? = nil,
        alignment: NSTextAlignment = .natural
    ) {
        self.role = role
        super.init(frame: .zero)
        self.text = text
        textColor = color.uiColor
        self.textAlignment = alignment
        numberOfLines = 0
        lineBreakMode = .byWordWrapping
        accessibilityIdentifier = id
        setContentCompressionResistancePriority(.required, for: .vertical)
        refreshFont()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshFont()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private var effectiveCategory: UIContentSizeCategory {
        let own = traitCollection.preferredContentSizeCategory
        if own != .large { return own }
        var ancestor = superview
        while let view = ancestor {
            let category = view.traitCollection.preferredContentSizeCategory
            if category != .large { return category }
            ancestor = view.superview
        }
        return own
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if lastCategory != effectiveCategory { refreshFont() }
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        if lastCategory != effectiveCategory { refreshFont() }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != effectiveCategory { refreshFont() }
    }

    func refreshFont() {
        let category = effectiveCategory
        lastCategory = category
        font = ShinTypography.font(for: role, category: category)
    }
}

enum GroupedCellPosition {
    case single, first, middle, last

    static func at(row: Int, count: Int) -> GroupedCellPosition {
        if count <= 1 { return .single }
        if row == 0 { return .first }
        if row == count - 1 { return .last }
        return .middle
    }
}


final class NotifyCenteredStackScrollView: UIScrollView {
    var maxWidth: CGFloat = CGFloat(ShinLayout.readableWidth)
    let stack = UIStackView()
    private var widthConstraint: NSLayoutConstraint?

    func install() {
        translatesAutoresizingMaskIntoConstraints = false
        alwaysBounceVertical = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .fill
        addSubview(stack)
        let width = stack.widthAnchor.constraint(equalToConstant: maxWidth)
        widthConstraint = width
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo: frameLayoutGuide.centerXAnchor),
            contentLayoutGuide.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor),
            width,
        ])
    }

    override func layoutSubviews() {
        let target = max(0, min(bounds.width - 2 * CGFloat(ShinSpacing.lg), maxWidth))
        if let widthConstraint, abs(widthConstraint.constant - target) > 0.5 {
            widthConstraint.constant = target
        }
        super.layoutSubviews()
    }
}

@MainActor
enum NotifyStyle {
    static var glassEnvironmentOverride: ShinGlassEnvironment?
    static var glassEnvironment: ShinGlassEnvironment { glassEnvironmentOverride ?? .current }
    static func configureGroupedTable(_ tableView: UITableView, theme: ShinTheme, id: String) {
        tableView.backgroundColor = theme.groupedListBackground.uiColor
        tableView.tintColor = theme.accent.uiColor
        tableView.separatorStyle = .none
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = ShinHitSize.touch
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.sectionFooterHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = 28
        tableView.estimatedSectionFooterHeight = 28
        tableView.keyboardDismissMode = .interactive
        tableView.accessibilityIdentifier = id
        tableView.translatesAutoresizingMaskIntoConstraints = false
    }

    static func pinGroupedTable(
        _ tableView: UITableView, in view: UIViewController, theme: ShinTheme,
        maxWidth: CGFloat = CGFloat(ShinLayout.readableWidth)
    ) {
        let container = view.view!
        let guide = container.safeAreaLayoutGuide
        let fillLeading = tableView.leadingAnchor.constraint(equalTo: container.leadingAnchor)
        let fillTrailing = tableView.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        fillLeading.priority = UILayoutPriority(999)
        fillTrailing.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: guide.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            tableView.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            tableView.widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth),
            fillLeading,
            fillTrailing,
        ])
    }

    static func configureCell(
        _ cell: UITableViewCell, theme: ShinTheme, id: String, position: GroupedCellPosition
    ) {
        _ = position
        // D3 grouped page: borderless cards; UIKit rounds the first and last rows of a section.
        cell.backgroundColor = .clear
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = theme.raised.uiColor
        cell.backgroundConfiguration = background
        cell.selectedBackgroundView = nil
        cell.accessibilityIdentifier = id
    }

    static func scrollStack(
        in view: UIViewController, theme: ShinTheme, scrollID: String, spacing: CGFloat = CGFloat(ShinSpacing.lg)
    ) -> (UIScrollView, UIStackView) {
        view.view.backgroundColor = theme.canvas.uiColor
        let scroll = NotifyCenteredStackScrollView()
        scroll.install()
        scroll.accessibilityIdentifier = scrollID
        scroll.stack.spacing = spacing
        view.view.addSubview(scroll)
        let stack = scroll.stack
        let guide = view.view.safeAreaLayoutGuide
        let content = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: guide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: CGFloat(ShinSpacing.xl)),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -CGFloat(ShinSpacing.xl)),
        ])
        return (scroll, stack)
    }

    static func symbolView(_ name: String, color: ShinColor, id: String? = nil, pointSize: CGFloat = 40) -> UIImageView {
        let image = UIImageView(image: UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)))
        image.translatesAutoresizingMaskIntoConstraints = false
        image.contentMode = .scaleAspectFit
        image.tintColor = color.uiColor
        image.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        image.setContentHuggingPriority(.required, for: .horizontal)
        image.setContentHuggingPriority(.required, for: .vertical)
        image.isAccessibilityElement = false
        image.accessibilityIdentifier = id
        return image
    }
}
#endif
