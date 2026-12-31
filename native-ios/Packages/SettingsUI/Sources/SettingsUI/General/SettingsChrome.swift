import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// R5a: 28×28 continuous-rounded settings badge. Monochrome by default (surfaceRaised fill,
/// text-colour glyph); status/destructive callers pass the matching status role as `glyphColor`.
enum SettingsIconBadge {
    static let size: CGFloat = 28

    @MainActor
    static func image(
        symbol: String,
        theme: ShinTheme,
        glyphColor: ShinColor? = nil,
        scale: CGFloat? = nil
    ) -> UIImage {
        let side = size
        let radius = side / 4
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale ?? min(UIScreen.main.scale, 3)
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.image { context in
            let cg = context.cgContext
            let shape = CALayer()
            shape.frame = CGRect(x: 0, y: 0, width: side, height: side)
            shape.backgroundColor = theme.surfaceRaised.uiColor.cgColor
            shape.cornerRadius = radius
            shape.cornerCurve = .continuous
            shape.render(in: cg)
            let configuration = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
            guard let glyph = UIImage(systemName: symbol, withConfiguration: configuration)?
                .withTintColor((glyphColor ?? theme.text).uiColor, renderingMode: .alwaysOriginal) else { return }
            let size = glyph.size
            let origin = CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2)
            glyph.draw(in: CGRect(origin: origin, size: size))
        }
    }
}

/// R5a: top-level Settings categories on regular width.
enum SettingsCategory: String, CaseIterable, Sendable {
    case general
    case notifications
    case security
    case support

    var title: String {
        switch self {
        case .general: L10n.Settings.categoryGeneral
        case .notifications: L10n.Settings.categoryNotifications
        case .security: L10n.Settings.categorySecurity
        case .support: L10n.Settings.categorySupport
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .notifications: "bell"
        case .security: "lock.shield"
        case .support: "questionmark.circle"
        }
    }
}

/// R5a: one sidebar category row: 44pt target, continuous selection fill (no outline), semibold when selected.
final class SettingsSidebarRow: UIControl {
    let category: SettingsCategory
    private let titleLabel = UILabel()
    private let iconView = UIImageView()
    private var rowTheme: ShinTheme
    private var selectedState = false

    func apply(theme: ShinTheme) {
        rowTheme = theme
        iconView.image = SettingsIconBadge.image(symbol: category.symbol, theme: theme)
        refresh()
    }

    init(theme: ShinTheme, category: SettingsCategory) {
        rowTheme = theme
        self.category = category
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityIdentifier = "settings.sidebar.\(category.rawValue)"
        accessibilityLabel = category.title
        accessibilityTraits = .button
        layer.cornerCurve = .continuous
        layer.cornerRadius = CGFloat(ShinRadius.controlContinuous)
        heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = SettingsIconBadge.image(symbol: category.symbol, theme: theme)
        iconView.contentMode = .center
        iconView.isAccessibilityElement = false
        addSubview(iconView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = category.title
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.textColor = theme.text.uiColor
        titleLabel.isAccessibilityElement = false
        addSubview(titleLabel)
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: SettingsIconBadge.size),
            iconView.heightAnchor.constraint(equalToConstant: SettingsIconBadge.size),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            titleLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8),
            titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func setSelected(_ selected: Bool) {
        selectedState = selected
        refresh()
    }

    /// The category name in the current UI language (#906).
    func applyLanguage() {
        titleLabel.text = self.category.title
        accessibilityLabel = self.category.title
        refresh()
    }

    func refresh() {
        let category = traitCollection.preferredContentSizeCategory
        let font = ShinTypography.font(for: .body, category: category)
        titleLabel.font = selectedState
            ? UIFont.systemFont(ofSize: font.pointSize, weight: .semibold)
            : font
        titleLabel.textColor = rowTheme.text.uiColor
        backgroundColor = selectedState ? rowTheme.surfaceRaised.uiColor : .clear
        accessibilityTraits = selectedState ? [.button, .selected] : [.button]
        accessibilityValue = selectedState ? L10n.Common.selected : nil
    }
}

/// R5a: regular-width categories column (app-sidebar fill + hairline edge).
final class SettingsSidebarView: UIView {
    private var sidebarTheme: ShinTheme
    private let edge = UIView()
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let headingLabel = UILabel()
    private var categories: [SettingsCategory] = []
    private var rows: [SettingsCategory: SettingsSidebarRow] = [:]
    private(set) var selected: SettingsCategory = .general
    var onSelect: ((SettingsCategory) -> Void)?

    init(theme: ShinTheme) {
        sidebarTheme = theme
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = theme.sidebar.uiColor
        accessibilityIdentifier = "settings.sidebar"
        // One hairline on the edge that meets the page; a border on all four sides framed the column (F2b).
        edge.translatesAutoresizingMaskIntoConstraints = false
        edge.backgroundColor = theme.hairline.uiColor
        edge.accessibilityIdentifier = "settings.sidebar.edge"
        edge.isAccessibilityElement = false
        addSubview(edge)
        NSLayoutConstraint.activate([
            edge.trailingAnchor.constraint(equalTo: trailingAnchor),
            edge.topAnchor.constraint(equalTo: topAnchor),
            edge.bottomAnchor.constraint(equalTo: bottomAnchor),
            edge.widthAnchor.constraint(equalToConstant: 0.5),
        ])

        headingLabel.translatesAutoresizingMaskIntoConstraints = false
        headingLabel.text = L10n.Settings.categories
        headingLabel.font = ShinTypography.font(for: .footnote)
        headingLabel.textColor = theme.textSecondary.uiColor
        headingLabel.numberOfLines = 0
        addSubview(headingLabel)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        addSubview(scrollView)

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 4
        scrollView.addSubview(stack)

        NSLayoutConstraint.activate([
            headingLabel.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 16),
            headingLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            headingLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            scrollView.topAnchor.constraint(equalTo: headingLabel.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -10),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -20),
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.rows.values.forEach { $0.refresh() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func apply(theme: ShinTheme) {
        sidebarTheme = theme
        backgroundColor = theme.sidebar.uiColor
        edge.backgroundColor = theme.hairline.uiColor
        headingLabel.textColor = theme.textSecondary.uiColor
        rows.values.forEach { $0.apply(theme: theme) }
    }

    func configure(categories: [SettingsCategory], selected: SettingsCategory, onSelect: @escaping (SettingsCategory) -> Void) {
        self.onSelect = onSelect
        if categories != self.categories {
            self.categories = categories
            stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            rows = [:]
            for category in categories {
                let row = SettingsSidebarRow(theme: sidebarTheme, category: category)
                row.addAction(UIAction { [weak self] _ in
                    self?.onSelect?(category)
                }, for: .touchUpInside)
                rows[category] = row
                stack.addArrangedSubview(row)
            }
        }
        setSelected(selected)
    }

    /// The heading and every row in the current UI language (#906).
    func applyLanguage() {
        headingLabel.text = L10n.Settings.categories
        rows.values.forEach { $0.applyLanguage() }
    }

    func setSelected(_ category: SettingsCategory) {
        selected = category
        for (key, row) in rows {
            row.setSelected(key == category)
        }
    }
}
#endif
