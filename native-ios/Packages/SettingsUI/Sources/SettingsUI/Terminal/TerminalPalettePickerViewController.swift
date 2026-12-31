import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import ShinModels
import UIKit

/// Settings ▸ Terminal ▸ Colors (#721): one inset-grouped section, Automatic then every palette. Each row shows a
/// strip in the palette's own colours and the checkmark marks the current choice. A tap applies at once to every
/// open terminal (through the model's applier); the App chrome keeps following Light/Dark (D3).
@MainActor
public final class TerminalPalettePickerViewController: SettingsListViewController {
    private let model: TerminalAppearanceSettingsModel

    public init(theme: ShinTheme, model: TerminalAppearanceSettingsModel) {
        self.model = model
        super.init(theme: theme)
    }

    public override func languageDidChange() {
        title = L10n.Settings.colors
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.colors
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        TerminalPalettePickerModel.choices.count
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        L10n.Settings.colorsFooter
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let choice = TerminalPalettePickerModel.choices[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: TerminalPaletteCell.reuseIdentifier) as? TerminalPaletteCell
            ?? TerminalPaletteCell()
        let selected = choice == model.current.palette
        cell.configure(
            title: choice.displayName, palette: choice.terminalPalette(dark: theme.isDark), theme: theme,
            category: tableView.traitCollection.preferredContentSizeCategory)
        cell.accessoryType = selected ? .checkmark : .none
        cell.accessibilityLabel = selected ? L10n.Common.itemSelected(choice.displayName) : choice.displayName
        cell.accessibilityTraits = selected ? [.button, .selected] : [.button]
        cell.accessibilityIdentifier = "settings.terminal.colors.\(choice.rawValue)"
        return cell
    }

    public func selectRow(at row: Int) {
        guard TerminalPalettePickerModel.choices.indices.contains(row) else { return }
        model.setPalette(TerminalPalettePickerModel.choices[row])
        tableView.reloadData()
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        selectRow(at: indexPath.row)
    }
}

/// One Colors row: the palette's strip, then its name; at accessibility sizes the name goes under the strip.
@MainActor
final class TerminalPaletteCell: UITableViewCell {
    static let reuseIdentifier = "palette"
    let titleLabel = UILabel()
    let swatch = TerminalPaletteSwatchView()
    private let stack = UIStackView()

    init() {
        super.init(style: .default, reuseIdentifier: Self.reuseIdentifier)
        titleLabel.numberOfLines = 0
        titleLabel.adjustsFontForContentSizeCategory = true
        // The strip leads, like a row icon, so the checkmark never shifts it.
        stack.addArrangedSubview(swatch)
        stack.addArrangedSubview(titleLabel)
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        swatch.setContentHuggingPriority(.required, for: .horizontal)
        swatch.setContentCompressionResistancePriority(.required, for: .horizontal)
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(title: String, palette: ShinTerminalPalette, theme: ShinTheme, category: UIContentSizeCategory) {
        let accessibilityCategory = category.isAccessibilityCategory
        backgroundColor = theme.raised.uiColor
        titleLabel.font = ShinTypography.font(for: .body, category: category)
        titleLabel.text = title
        titleLabel.textColor = theme.text.uiColor
        swatch.update(palette: palette, outline: theme.border)
        stack.axis = accessibilityCategory ? .vertical : .horizontal
        stack.alignment = accessibilityCategory ? .leading : .center
    }
}

/// A small strip in a palette's own colours: its background with six ANSI dots (red, green, yellow, blue,
/// magenta, cyan). Decorative; the row's label names the palette.
@MainActor
public final class TerminalPaletteSwatchView: UIView {
    public private(set) var palette: ShinTerminalPalette = ShinTheme.shinphonyDark.terminal
    private var dots: [UIView] = []
    private static let dotSize: CGFloat = 10
    private static let gap: CGFloat = 4
    private static let inset: CGFloat = 6

    public var dotColors: [ShinColor] { Array(palette.ansi[1 ... 6]) }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = ShinRadius.control
        layer.borderWidth = 1 / max(1, UIScreen.main.scale)
        isAccessibilityElement = false
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = Self.gap
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        for _ in 0 ..< 6 {
            let dot = UIView()
            dot.layer.cornerRadius = Self.dotSize / 2
            dot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: Self.dotSize),
                dot.heightAnchor.constraint(equalToConstant: Self.dotSize),
            ])
            dots.append(dot)
            stack.addArrangedSubview(dot)
        }
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: Self.inset),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.inset),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset + 2),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -(Self.inset + 2)),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public func update(palette: ShinTerminalPalette, outline: ShinColor) {
        self.palette = palette
        backgroundColor = palette.background.uiColor
        layer.borderColor = outline.uiColor.cgColor
        for (dot, colour) in zip(dots, dotColors) { dot.backgroundColor = colour.uiColor }
    }
}
#endif
