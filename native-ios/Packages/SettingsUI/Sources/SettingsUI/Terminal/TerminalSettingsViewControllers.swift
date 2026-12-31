import Foundation
import ShinL10n
#if canImport(UIKit)
import CoreText
import ShinDesign
import ShinModels
import UIKit

/// Loads the bundled terminal fonts from a directory of `.ttf` files (NR-98 passes the
/// TerminalRenderer resource directory). A font that cannot be loaded draws in the system monospace face.
@MainActor
public final class TerminalFontProvider {
    private let fontDirectory: URL?
    private var postScriptNames: [TerminalBundledFont: String] = [:]

    public init(fontDirectory: URL?) {
        self.fontDirectory = fontDirectory
    }

    public func font(_ font: TerminalBundledFont, size: CGFloat) -> UIFont {
        if let name = postScriptName(font), let loaded = UIFont(name: name, size: size) { return loaded }
        return UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    private func postScriptName(_ font: TerminalBundledFont) -> String? {
        if let known = postScriptNames[font] { return known }
        guard let url = fontDirectory?.appendingPathComponent(font.resourceName + ".ttf"),
              let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let descriptor = descriptors.first,
              let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String
        else { return nil }
        if UIFont(name: name, size: 12) == nil {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        postScriptNames[font] = name
        return name
    }
}

/// A 44 pt minus/plus pair for the terminal font size.
@MainActor
public final class TerminalFontSizeStepper: UIControl {
    public let decrementButton = UIButton(type: .system)
    public let incrementButton = UIButton(type: .system)
    private let onStep: (Bool) -> Void

    public init(theme: ShinTheme, onStep: @escaping (Bool) -> Void) {
        self.onStep = onStep
        super.init(frame: .zero)
        let stack = UIStackView(arrangedSubviews: [decrementButton, incrementButton])
        stack.axis = .horizontal
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        for (button, symbol, label) in [(decrementButton, "minus", L10n.Settings.smaller), (incrementButton, "plus", L10n.Settings.larger)] {
            button.setImage(UIImage(systemName: symbol), for: .normal)
            button.tintColor = theme.accent.uiColor
            button.backgroundColor = theme.textSecondary.withAlpha(0.14).uiColor
            button.layer.cornerRadius = ShinRadius.control
            button.accessibilityLabel = label
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: ShinHitSize.touch),
                button.heightAnchor.constraint(equalToConstant: ShinHitSize.touch),
            ])
        }
        decrementButton.addTarget(self, action: #selector(decrement), for: .touchUpInside)
        incrementButton.addTarget(self, action: #selector(increment), for: .touchUpInside)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public func update(size: Double) {
        decrementButton.isEnabled = size > TerminalAppearance.fontSizeRange.lowerBound
        incrementButton.isEnabled = size < TerminalAppearance.fontSizeRange.upperBound
    }

    @objc public func increment() { onStep(true) }
    @objc public func decrement() { onStep(false) }
}

/// Three lines of sample terminal output in the chosen font, size and palette (#721), with the cursor.
@MainActor
public final class TerminalPreviewView: UIView {
    public private(set) var palette: ShinTerminalPalette
    private let dark: Bool
    private let label = UILabel()
    private let cursor = UIView()
    private let fonts: TerminalFontProvider
    public private(set) var textFont: UIFont
    public private(set) var cursorStyle: TerminalCursorStyle = .block
    public let lineCount = 3
    private var lineHeight: CGFloat = 0
    private var promptWidth: CGFloat = 0
    private var cellWidth: CGFloat = 0
    private static let inset: CGFloat = 12

    public init(theme: ShinTheme, fonts: TerminalFontProvider) {
        palette = theme.terminal
        dark = theme.isDark
        self.fonts = fonts
        textFont = fonts.font(TerminalAppearance.defaultFontFamily, size: TerminalAppearance.defaultFontSize)
        super.init(frame: .zero)
        backgroundColor = palette.background.uiColor
        layer.cornerRadius = ShinRadius.control
        clipsToBounds = true
        label.numberOfLines = lineCount
        label.lineBreakMode = .byClipping
        label.translatesAutoresizingMaskIntoConstraints = false
        cursor.backgroundColor = palette.cursor.uiColor
        addSubview(label)
        addSubview(cursor)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: Self.inset),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.inset),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Self.inset),
        ])
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public func update(_ appearance: TerminalAppearance) {
        palette = appearance.palette.terminalPalette(dark: dark)
        backgroundColor = palette.background.uiColor
        cursor.backgroundColor = palette.cursor.uiColor
        textFont = fonts.font(appearance.fontFamily, size: CGFloat(appearance.fontSize))
        cursorStyle = appearance.cursorStyle
        lineHeight = ceil(textFont.lineHeight)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        paragraph.lineBreakMode = .byClipping
        let base: [NSAttributedString.Key: Any] = [
            .font: textFont, .foregroundColor: palette.foreground.uiColor, .paragraphStyle: paragraph,
        ]
        func run(_ text: String, _ ansi: Int? = nil) -> NSAttributedString {
            var attributes = base
            if let ansi, palette.ansi.indices.contains(ansi) { attributes[.foregroundColor] = palette.ansi[ansi].uiColor }
            return NSAttributedString(string: text, attributes: attributes)
        }
        let prompt = NSMutableAttributedString()
        prompt.append(run("~/src", 4))
        prompt.append(run(" "))
        prompt.append(run("❯", 5))
        prompt.append(run(" "))
        let text = NSMutableAttributedString(attributedString: prompt)
        text.append(run("git status\n"))
        text.append(run("On branch main  "))
        text.append(run("✓ clean", 2))
        text.append(run("  "))
        text.append(run("λ", 3))
        text.append(run("\n"))
        text.append(prompt)
        label.attributedText = text
        promptWidth = ceil(prompt.size().width)
        cellWidth = ceil(NSAttributedString(string: "M", attributes: base).size().width)
        accessibilityLabel = L10n.Settings.previewSpoken(appearance.fontFamily.displayName, TerminalAppearanceSettingsModel.sizeText(appearance.fontSize), appearance.palette.displayName, appearance.cursorStyle.title)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let x = Self.inset + promptWidth
        let y = Self.inset + lineHeight * CGFloat(lineCount - 1)
        switch cursorStyle {
        case .block: cursor.frame = CGRect(x: x, y: y, width: cellWidth, height: lineHeight)
        case .bar: cursor.frame = CGRect(x: x, y: y, width: 2, height: lineHeight)
        case .underline: cursor.frame = CGRect(x: x, y: y + lineHeight - 2, width: cellWidth, height: 2)
        }
    }
}

/// Terminal settings: font (pushes the picker), colors (pushes the palette list, #721), size stepper and live preview; cursor style and blink; and the Key
/// Bar row when the app can open the key bar editor (`onCustomizeKeyBar`).
@MainActor
public final class TerminalSettingsViewController: SettingsListViewController {
    public enum Section: Int, CaseIterable {
        case text, cursor, keyBar, performance
    }

    /// The sections this page shows, in order: Text and Cursor always, Key Bar
    /// when the app can open the editor, Performance when the app wires the
    /// frame-rate model. The raw values of Text/Cursor/Key Bar are unchanged.
    var visibleSections: [Section] {
        var sections: [Section] = [.text, .cursor]
        if onCustomizeKeyBar != nil { sections.append(.keyBar) }
        if frameRateModel != nil { sections.append(.performance) }
        return sections
    }

    /// The section index of the Performance row, or nil when it is not shown.
    public var performanceSectionIndex: Int? { visibleSections.firstIndex(of: .performance) }

    /// The rows of the Text section, in order.
    public enum TextRow: Int, CaseIterable {
        case font, colors, size, preview
    }

    /// Opens the key bar editor from this page; the row shows only when it is set.
    public var onCustomizeKeyBar: ((UIViewController) -> Void)? {
        didSet { if isViewLoaded { tableView.reloadData() } }
    }

    private let model: TerminalAppearanceSettingsModel
    private let fonts: TerminalFontProvider
    private let frameRateModel: TerminalFrameRateSettingsModel?
    public let preview: TerminalPreviewView
    public private(set) lazy var stepper = TerminalFontSizeStepper(theme: theme) { [weak self] up in
        self?.model.stepFontSize(up: up)
    }
    public private(set) lazy var blinkSwitch = ShinSwitch(theme: theme, isOn: model.current.cursorBlink) { [weak self] on in
        self?.model.setCursorBlink(on)
    }
    private let sizeValueLabel = UILabel()

    public init(
        theme: ShinTheme, model: TerminalAppearanceSettingsModel, fonts: TerminalFontProvider,
        frameRateModel: TerminalFrameRateSettingsModel? = nil
    ) {
        self.model = model
        self.fonts = fonts
        self.frameRateModel = frameRateModel
        preview = TerminalPreviewView(theme: theme, fonts: fonts)
        super.init(theme: theme)
        model.observe { [weak self] _ in self?.refresh() }
    }

    public var sizeValueText: String { TerminalAppearanceSettingsModel.sizeText(model.current.fontSize) }

    public override func languageDidChange() {
        title = L10n.Settings.terminal
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.terminal
        refresh()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refresh()
    }

    private func refresh() {
        preview.update(model.current)
        stepper.update(size: model.current.fontSize)
        blinkSwitch.setOn(model.current.cursorBlink)
        sizeValueLabel.text = sizeValueText
        guard isViewLoaded else { return }
        tableView.reloadData()
    }

    public func selectCursorStyle(_ style: TerminalCursorStyle) {
        model.setCursorStyle(style)
    }

    public override func numberOfSections(in tableView: UITableView) -> Int {
        visibleSections.count
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard visibleSections.indices.contains(section) else { return 0 }
        switch visibleSections[section] {
        case .text: return TextRow.allCases.count
        case .cursor: return TerminalCursorStyle.allCases.count + 1
        case .keyBar: return 1
        case .performance: return 1
        }
    }

    public override func headerTitle(forSection section: Int) -> String? {
        guard visibleSections.indices.contains(section) else { return nil }
        switch visibleSections[section] {
        case .text: return L10n.Settings.text
        case .cursor: return L10n.Settings.cursor
        case .keyBar: return nil
        case .performance: return L10n.Settings.performance
        }
    }


    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard visibleSections.indices.contains(indexPath.section) else {
            return configuredCell(in: tableView, indexPath: indexPath)
        }
        switch (visibleSections[indexPath.section], indexPath.row) {
        case (.keyBar, _):
            let cell = configuredCell(in: tableView, indexPath: indexPath)
            cell.textLabel?.text = L10n.Settings.keyBar
            cell.detailTextLabel?.text = nil
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = L10n.Settings.keyBar
            cell.accessibilityIdentifier = "settings.terminal.keyBar"
            return cell
        case (.text, TextRow.font.rawValue):
            let cell = configuredCell(in: tableView, indexPath: indexPath)
            cell.textLabel?.text = L10n.Settings.font
            cell.detailTextLabel?.text = model.current.fontFamily.displayName
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = "\(L10n.Settings.font), \(model.current.fontFamily.displayName)"
            cell.accessibilityIdentifier = "settings.terminal.font"
            return cell
        case (.text, TextRow.colors.rawValue):
            let cell = configuredCell(in: tableView, indexPath: indexPath)
            cell.textLabel?.text = L10n.Settings.colors
            cell.detailTextLabel?.text = model.current.palette.displayName
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = "\(L10n.Settings.colors), \(model.current.palette.displayName)"
            cell.accessibilityIdentifier = "settings.terminal.colors"
            return cell
        case (.text, TextRow.size.rawValue):
            return sizeCell()
        case (.text, _):
            return previewCell()
        case (.cursor, let row) where row < TerminalCursorStyle.allCases.count:
            let style = TerminalCursorStyle.allCases[row]
            let selected = style == model.current.cursorStyle
            let cell = configuredCell(in: tableView, indexPath: indexPath)
            cell.textLabel?.text = style.title
            cell.detailTextLabel?.text = nil
            cell.accessoryType = selected ? .checkmark : .none
            cell.accessibilityLabel = selected ? L10n.Common.itemSelected(L10n.Settings.cursorStyle(style.title)) : L10n.Settings.cursorStyle(style.title)
            cell.accessibilityTraits = selected ? [.button, .selected] : [.button]
            return cell
        case (.cursor, _):
            return blinkCell()
        case (.performance, _):
            let cell = configuredCell(in: tableView, indexPath: indexPath)
            cell.textLabel?.text = L10n.Settings.frameRate
            let label = frameRateModel?.current.label ?? TerminalFrameRateSetting.auto.label
            cell.detailTextLabel?.text = label
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityLabel = "\(L10n.Settings.frameRate), \(label)"
            cell.accessibilityIdentifier = "settings.terminal.frameRate"
            return cell
        }
    }

    private func blinkCell() -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        applyGroupedCard(to: cell)
        cell.contentView.backgroundColor = .clear
        cell.layoutMargins = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        cell.contentView.layoutMargins = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        cell.selectionStyle = .none
        cell.accessoryView = nil
        blinkSwitch.removeFromSuperview()
        let title = UILabel()
        title.text = L10n.Settings.blink
        title.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        title.textColor = theme.text.uiColor
        title.numberOfLines = 0
        title.lineBreakMode = .byWordWrapping
        title.adjustsFontForContentSizeCategory = true
        title.accessibilityIdentifier = "settings.terminal.blink.title"
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        blinkSwitch.accessibilityLabel = L10n.Settings.blink
        blinkSwitch.accessibilityIdentifier = "settings.terminal.blink.switch"
        blinkSwitch.setContentHuggingPriority(.required, for: .horizontal)
        blinkSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)
        let accessible = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let row = UIStackView(arrangedSubviews: [title, blinkSwitch])
        row.axis = accessible ? .vertical : .horizontal
        row.alignment = accessible ? .leading : .center
        row.spacing = CGFloat(ShinSpacing.sm)
        row.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
        ])
        cell.accessibilityIdentifier = "settings.terminal.blink"
        cell.accessibilityLabel = L10n.Settings.blink
        cell.isAccessibilityElement = false
        return cell
    }

    private func sizeCell() -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.backgroundColor = theme.raised.uiColor
        cell.selectionStyle = .none
        let title = UILabel()
        title.text = L10n.Settings.size
        title.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        title.textColor = theme.text.uiColor
        title.adjustsFontForContentSizeCategory = true
        title.numberOfLines = 0
        sizeValueLabel.text = sizeValueText
        sizeValueLabel.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        sizeValueLabel.textColor = theme.textSecondary.uiColor
        sizeValueLabel.adjustsFontForContentSizeCategory = true
        sizeValueLabel.numberOfLines = 0
        let labels = UIStackView(arrangedSubviews: [title, sizeValueLabel])
        labels.spacing = 8
        let accessible = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        labels.axis = accessible ? .vertical : .horizontal
        let row = UIStackView(arrangedSubviews: [labels, UIView(), stepper])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
        ])
        cell.isAccessibilityElement = false
        stepper.decrementButton.accessibilityValue = sizeValueText
        stepper.incrementButton.accessibilityValue = sizeValueText
        return cell
    }

    private func previewCell() -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.backgroundColor = theme.raised.uiColor
        cell.selectionStyle = .none
        preview.removeFromSuperview()
        preview.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(preview)
        NSLayoutConstraint.activate([
            preview.topAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.topAnchor),
            preview.bottomAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.bottomAnchor),
            preview.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
        ])
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard visibleSections.indices.contains(indexPath.section) else { return }
        switch (visibleSections[indexPath.section], indexPath.row) {
        case (.text, TextRow.font.rawValue):
            navigationController?.pushViewController(
                TerminalFontPickerViewController(theme: theme, model: model, fonts: fonts), animated: true)
        case (.text, TextRow.colors.rawValue):
            navigationController?.pushViewController(
                TerminalPalettePickerViewController(theme: theme, model: model), animated: true)
        case (.cursor, let row) where row < TerminalCursorStyle.allCases.count:
            selectCursorStyle(TerminalCursorStyle.allCases[row])
        case (.keyBar, _):
            onCustomizeKeyBar?(self)
        case (.performance, _):
            guard let frameRateModel else { return }
            navigationController?.pushViewController(
                TerminalFrameRatePickerViewController(theme: theme, model: frameRateModel), animated: true)
        default:
            break
        }
    }

    public func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        !(indexPath.section == Section.text.rawValue && indexPath.row >= TextRow.size.rawValue)
    }
}

/// The bundled fonts, each row named in its own face with a sample line; the checkmark marks the current font.
@MainActor
public final class TerminalFontPickerViewController: SettingsListViewController {
    private let model: TerminalAppearanceSettingsModel
    private let fonts: TerminalFontProvider

    public init(theme: ShinTheme, model: TerminalAppearanceSettingsModel, fonts: TerminalFontProvider) {
        self.model = model
        self.fonts = fonts
        super.init(theme: theme)
    }

    public override func languageDidChange() {
        title = L10n.Settings.font
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.font
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        model.prepareFontChoices()
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        TerminalFontPickerModel.fonts.count
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let font = TerminalFontPickerModel.fonts[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "font")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "font")
        let traits = tableView.traitCollection
        let selected = font == model.current.fontFamily
        cell.backgroundColor = theme.raised.uiColor
        cell.textLabel?.text = font.displayName
        cell.textLabel?.font = UIFontMetrics(forTextStyle: .subheadline)
            .scaledFont(for: fonts.font(font, size: 16), compatibleWith: traits)
        cell.textLabel?.textColor = theme.text.uiColor
        cell.detailTextLabel?.text = TerminalFontPickerModel.sampleLine
        cell.detailTextLabel?.font = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: fonts.font(font, size: 13), compatibleWith: traits)
        cell.detailTextLabel?.textColor = theme.textSecondary.uiColor
        for label in [cell.textLabel, cell.detailTextLabel] {
            label?.numberOfLines = 0
            label?.lineBreakMode = .byWordWrapping
            label?.adjustsFontForContentSizeCategory = true
        }
        cell.accessoryType = selected ? .checkmark : .none
        cell.accessibilityLabel = selected ? L10n.Common.itemSelected(font.displayName) : font.displayName
        cell.accessibilityTraits = selected ? [.button, .selected] : [.button]
        return cell
    }

    public func selectRow(at row: Int) {
        model.setFont(TerminalFontPickerModel.fonts[row])
        tableView.reloadData()
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        selectRow(at: indexPath.row)
    }
}
#endif
