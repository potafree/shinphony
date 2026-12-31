import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

@MainActor
final class ServerLabel: UILabel {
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

    required init(coder: NSCoder) { fatalError("not used") }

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

/// Native `UISegmentedControl` in the theme roles: surfaceRaised selection, cardBorder outline,
/// 44 pt minimum and a Dynamic Type subheadline title font that refreshes on trait changes.
@MainActor
final class ServerSegmentedControl: UISegmentedControl {
    private let componentTheme: ShinTheme
    private var lastCategory: UIContentSizeCategory?
    private var minHeightConstraint: NSLayoutConstraint?

    init(theme: ShinTheme, items: [String], selectedIndex: Int, id: String) {
        componentTheme = theme
        super.init(items: items)
        self.selectedSegmentIndex = selectedIndex
        selectedSegmentTintColor = theme.surfaceRaised.uiColor
        backgroundColor = theme.raised.uiColor
        layer.cornerRadius = CGFloat(ShinRadius.controlContinuous)
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        layer.borderColor = theme.cardBorder.uiColor.cgColor
        layer.masksToBounds = true
        accessibilityIdentifier = id
        translatesAutoresizingMaskIntoConstraints = false
        let minHeight = heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch))
        minHeight.isActive = true
        minHeightConstraint = minHeight
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        refreshFont()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshFont()
        }
    }

    required init(coder: NSCoder) { fatalError("not used") }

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

    private(set) var currentFont: UIFont = ShinTypography.font(for: .subheadline)

    var requiredWidth: CGFloat {
        var total: CGFloat = 0
        for index in 0..<numberOfSegments {
            let title = titleForSegment(at: index) ?? ""
            total += ceil((title as NSString).size(withAttributes: [.font: currentFont]).width) + 36
        }
        return ceil(max(total + 4, 0))
    }

    func refreshFont() {
        let category = effectiveCategory
        lastCategory = category
        let font = ShinTypography.font(for: .subheadline, category: category)
        currentFont = font
        setTitleTextAttributes([.font: font, .foregroundColor: componentTheme.textSecondary.uiColor], for: .normal)
        setTitleTextAttributes([.font: font, .foregroundColor: componentTheme.text.uiColor], for: .selected)
        apportionsSegmentWidthsByContent = category.isAccessibilityCategory
        minHeightConstraint?.constant = max(CGFloat(ShinHitSize.touch), ceil(font.lineHeight + 14))
        invalidateIntrinsicContentSize()
    }
}

/// The size category a hosted page really draws at: a page hosted without a window keeps `.large` in its
/// subviews while an ancestor carries the override, so walk up like `ServerLabel`/`ServerSegmentedControl`.
@MainActor
func serverEffectiveContentSizeCategory(for view: UIView) -> UIContentSizeCategory {
    let own = view.traitCollection.preferredContentSizeCategory
    if own != .large { return own }
    var ancestor = view.superview
    while let current = ancestor {
        let category = current.traitCollection.preferredContentSizeCategory
        if category != .large { return category }
        ancestor = current.superview
    }
    return own
}

/// A full-width, multiline choice row used instead of a segment title at accessibility sizes (#776 P2).
@MainActor
final class ServerSegmentOptionButton: UIControl {
    let index: Int
    private let componentTheme: ShinTheme
    private let optionLabel: ServerLabel
    private let checkView = UIImageView()
    var onTap: (() -> Void)?

    init(theme: ShinTheme, title: String, index: Int, id: String) {
        self.componentTheme = theme
        self.index = index
        optionLabel = ServerLabel(title, role: .body, color: theme.textSecondary, id: "\(id).option.\(index).label")
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "\(id).option.\(index)"
        accessibilityLabel = title
        isAccessibilityElement = true
        accessibilityTraits = .button
        layer.cornerRadius = CGFloat(ShinRadius.controlContinuous)
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        layer.borderColor = theme.cardBorder.uiColor.cgColor
        checkView.image = UIImage(systemName: "checkmark")
        checkView.tintColor = theme.text.uiColor
        checkView.isHidden = true
        checkView.setContentHuggingPriority(.required, for: .horizontal)
        checkView.setContentCompressionResistancePriority(.required, for: .horizontal)
        optionLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [optionLabel, checkView])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = CGFloat(ShinSpacing.sm)
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(ShinSpacing.md)),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -CGFloat(ShinSpacing.md)),
            row.topAnchor.constraint(equalTo: topAnchor, constant: CGFloat(ShinSpacing.sm)),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
            heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
        addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .touchUpInside)
        setChosen(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func setChosen(_ chosen: Bool) {
        backgroundColor = chosen ? componentTheme.surfaceRaised.uiColor : .clear
        optionLabel.textColor = (chosen ? componentTheme.text : componentTheme.textSecondary).uiColor
        checkView.isHidden = !chosen
        accessibilityValue = chosen ? L10n.Common.selected : nil
        accessibilityTraits = chosen ? [.button, .selected] : .button
    }
}

/// Horizontal scroll host for a native segmented control: fills the column normally and scrolls
/// sideways when the Dynamic Type titles need more width, so no title is ever truncated. At
/// accessibility sizes it swaps to a vertical stack of full-width multiline rows (#776 P2): the
/// scroll still kept "Th…" for `The jump host`.
@MainActor
final class ServerSegmentedScrollHost: UIView {
    let control: ServerSegmentedControl
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private var options: [ServerSegmentOptionButton] = []
    private var requiredWidthConstraint: NSLayoutConstraint!
    private var horizontalConstraints: [NSLayoutConstraint] = []
    private var stackedConstraints: [NSLayoutConstraint] = []
    private var isStacked: Bool?

    init(theme: ShinTheme, items: [String], selectedIndex: Int, id: String, label: String) {
        control = ServerSegmentedControl(theme: theme, items: items, selectedIndex: selectedIndex, id: id)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        control.accessibilityLabel = label
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.accessibilityIdentifier = "\(id).scroll"
        scroll.addSubview(control)
        let width = control.widthAnchor.constraint(greaterThanOrEqualToConstant: control.requiredWidth)
        requiredWidthConstraint = width
        NSLayoutConstraint.activate([
            control.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            control.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            control.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            control.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            control.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            control.widthAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor),
            width,
        ])
        stack.axis = .vertical
        stack.spacing = CGFloat(ShinSpacing.sm)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.accessibilityIdentifier = "\(id).stack"
        for (index, title) in items.enumerated() {
            let option = ServerSegmentOptionButton(theme: theme, title: title, index: index, id: id)
            option.onTap = { [weak self] in self?.choose(index) }
            options.append(option)
            stack.addArrangedSubview(option)
        }
        addSubview(scroll)
        addSubview(stack)
        horizontalConstraints = [
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ]
        stackedConstraints = [
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ]
        control.addAction(UIAction { [weak self] _ in self?.refreshChoices() }, for: .valueChanged)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.updateLayout()
        }
        updateLayout()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateLayout()
    }

    /// The chosen row follows `control.selectedSegmentIndex` when the cell reuses the host.
    func syncSelection() { refreshChoices() }

    private func choose(_ index: Int) {
        guard control.selectedSegmentIndex != index else { return }
        control.selectedSegmentIndex = index
        control.sendActions(for: .valueChanged)
        refreshChoices()
    }

    private func refreshChoices() {
        for option in options { option.setChosen(option.index == control.selectedSegmentIndex) }
    }

    private func updateLayout() {
        let stacked = serverEffectiveContentSizeCategory(for: self).isAccessibilityCategory
        if isStacked != stacked {
            isStacked = stacked
            if stacked {
                NSLayoutConstraint.deactivate(horizontalConstraints)
                NSLayoutConstraint.activate(stackedConstraints)
            } else {
                NSLayoutConstraint.deactivate(stackedConstraints)
                NSLayoutConstraint.activate(horizontalConstraints)
            }
            scroll.isHidden = stacked
            stack.isHidden = !stacked
        }
        updateRequiredWidth()
        refreshChoices()
    }

    private func updateRequiredWidth() {
        let needed = control.requiredWidth
        if abs(requiredWidthConstraint.constant - needed) > 0.5 {
            requiredWidthConstraint.constant = needed
        }
    }
}

/// The destructive text row in a grouped section (danger colour, quiet surface).
public final class ShinDestructiveTextButton: UIButton {
    private let uiTheme: ShinTheme
    public var onTap: (() -> Void)?

    public init(theme: ShinTheme, title: String, onTap: (() -> Void)? = nil) {
        uiTheme = theme
        self.onTap = onTap
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.baseForegroundColor = theme.danger.uiColor
        configuration.background.backgroundColor = .clear
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        self.configuration = configuration
        titleLabel?.numberOfLines = 0
        titleLabel?.textAlignment = .center
        accessibilityLabel = title
        isAccessibilityElement = true
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        addAction(UIAction { [weak self] _ in self?.handleTap() }, for: .touchUpInside)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshFont()
        }
        refreshFont()
    }

    required init?(coder: NSCoder) { fatalError() }

    public func tapForTesting() { handleTap() }

    @objc private func handleTap() {
        guard isEnabled else { return }
        onTap?()
    }

    override public var isEnabled: Bool {
        didSet { alpha = isEnabled ? 1 : 0.38 }
    }

    private func refreshFont() {
        let font = ShinTypography.font(
            for: .body, category: traitCollection.preferredContentSizeCategory)
        titleLabel?.font = font
        if var configuration {
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = font
                out.foregroundColor = self.uiTheme.danger.uiColor
                return out
            }
            self.configuration = configuration
        }
        invalidateIntrinsicContentSize()
    }
}

/// The one destructive filled action on a confirmation card.
public final class ShinDangerButton: UIButton {
    private let uiTheme: ShinTheme
    public var onTap: (() -> Void)?

    public init(theme: ShinTheme, title: String, systemImage: String? = nil, onTap: (() -> Void)? = nil) {
        uiTheme = theme
        self.onTap = onTap
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.filled()
        configuration.title = title
        if let systemImage { configuration.image = UIImage(systemName: systemImage) }
        configuration.imagePadding = 8
        configuration.baseForegroundColor = theme.canvas.uiColor
        configuration.background.backgroundColor = theme.danger.uiColor
        configuration.background.cornerRadius = ShinRadius.controlContinuous
        configuration.cornerStyle = .fixed
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        configuration.titleAlignment = .center
        self.configuration = configuration
        titleLabel?.numberOfLines = 0
        titleLabel?.textAlignment = .center
        contentHorizontalAlignment = .center
        accessibilityLabel = title
        isAccessibilityElement = true
        layer.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        addAction(UIAction { [weak self] _ in self?.handleTap() }, for: .touchUpInside)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshFont()
        }
        refreshFont()
    }

    required init?(coder: NSCoder) { fatalError() }

    public func tapForTesting() { handleTap() }

    /// Centres the title (and image) like `ShinButtonBase`: the wrapping title label otherwise sits at the leading
    /// inset, beside a centred Cancel (#755).
    override public func layoutSubviews() {
        super.layoutSubviews()
        guard let label = titleLabel, configuration?.title != nil else { return }
        let imageWidth = imageView.flatMap { $0.isHidden ? nil : $0.bounds.width } ?? 0
        let padding = imageWidth > 0 ? (configuration?.imagePadding ?? 0) : 0
        let startX = (bounds.width - (imageWidth + padding + label.bounds.width)) / 2
        if imageWidth > 0 { imageView?.frame.origin.x = startX }
        label.frame.origin.x = startX + imageWidth + padding
    }

    @objc private func handleTap() {
        guard isEnabled else { return }
        onTap?()
    }

    override public var isEnabled: Bool {
        didSet { alpha = isEnabled ? 1 : 0.38 }
    }

    private func refreshFont() {
        let font = ShinTypography.font(
            for: .body, category: traitCollection.preferredContentSizeCategory)
        titleLabel?.font = font
        if var configuration {
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = font
                out.foregroundColor = self.uiTheme.canvas.uiColor
                return out
            }
            self.configuration = configuration
        }
        invalidateIntrinsicContentSize()
    }
}

/// A full-width row that names a setting, shows its current value and opens a menu of choices (#755: the editor's
/// Colour and Stored key). Title and value sit side by side, and stack at accessibility sizes, so nothing clips.
final class ServerMenuRowButton: UIButton {
    private let theme: ShinTheme
    private let nameLabel: ServerLabel
    private let valueLabel: ServerLabel
    private let swatchView = UIImageView()
    private let chevron = UIImageView()
    private let row = UIStackView()
    private let valueGroup = UIStackView()

    init(theme: ShinTheme, title: String, id: String) {
        self.theme = theme
        nameLabel = ServerLabel(title, role: .body, color: theme.text)
        valueLabel = ServerLabel("", role: .body, color: theme.textSecondary)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = id
        accessibilityLabel = title
        isAccessibilityElement = true
        showsMenuAsPrimaryAction = true

        swatchView.image = UIImage(systemName: "circle.fill")
        swatchView.isHidden = true
        swatchView.setContentHuggingPriority(.required, for: .horizontal)
        chevron.image = UIImage(systemName: "chevron.up.chevron.down")
        chevron.tintColor = theme.textSecondary.uiColor
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        nameLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        valueGroup.axis = .horizontal
        valueGroup.alignment = .center
        valueGroup.spacing = CGFloat(ShinSpacing.sm)
        [swatchView, valueLabel, chevron].forEach(valueGroup.addArrangedSubview)
        [nameLabel, valueGroup].forEach(row.addArrangedSubview)
        row.translatesAutoresizingMaskIntoConstraints = false
        row.isUserInteractionEnabled = false
        addSubview(row)
        let vertical = CGFloat(ShinSpacing.md)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor, constant: vertical),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vertical),
            heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshLayout()
        }
        refreshLayout()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// `swatch`: a colour dot before the value (the Colour row).
    func setValue(_ text: String, swatch: UIColor? = nil) {
        valueLabel.text = text
        accessibilityValue = text
        swatchView.isHidden = swatch == nil
        swatchView.tintColor = swatch
    }

    override func layoutSubviews() {
        refreshLayout()
        super.layoutSubviews()
    }

    private func refreshLayout() {
        let category = traitCollection.preferredContentSizeCategory
        let stacked = category.isAccessibilityCategory
        let axis: NSLayoutConstraint.Axis = stacked ? .vertical : .horizontal
        if row.axis != axis || row.spacing == 0 {
            row.axis = axis
            row.alignment = stacked ? .leading : .center
            row.spacing = stacked ? CGFloat(ShinSpacing.xs) : CGFloat(ShinSpacing.md)
        }
        let symbol = UIImage.SymbolConfiguration(font: ShinTypography.font(for: .footnote, category: category))
        if chevron.preferredSymbolConfiguration != symbol {
            chevron.preferredSymbolConfiguration = symbol
            swatchView.preferredSymbolConfiguration = symbol
        }
    }
}

/// A grouped cell that can drop the line under it: the leading inset follows the cell's width, so UIKit lays out a
/// zero-width separator (an inset wider than the cell draws a line that leaves the screen).
final class ServerGroupedCell: UITableViewCell {
    var hidesSeparator = false {
        didSet { if hidesSeparator != oldValue { setNeedsLayout() } }
    }

    override func layoutSubviews() {
        if hidesSeparator, separatorInset.left != bounds.width {
            separatorInset = UIEdgeInsets(top: 0, left: bounds.width, bottom: 0, right: 0)
        }
        super.layoutSubviews()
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



/// Vertical scroll view whose content stack is centered at the readable width (max 640 pt) and
/// fills the available width minus 32 pt when narrower. Width is a required constraint updated
/// on layout, so a stack's horizontal size never collapses to its minimum under Catalyst.
final class ServerCenteredStackScrollView: UIScrollView {
    var maxWidth: CGFloat = CGFloat(ShinLayout.readableWidth)
    let stack = UIStackView()
    private var widthConstraint: NSLayoutConstraint?

    /// `topPadding`/`bottomPadding`: the room above and below the stack. They were a second, conflicting pair of
    /// constraints before, so the content sat at the very top (#755: visible once a sheet shows no bar).
    func install(topPadding: CGFloat = 0, bottomPadding: CGFloat = 0) {
        translatesAutoresizingMaskIntoConstraints = false
        alwaysBounceVertical = true
        keyboardDismissMode = .onDrag
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .fill
        addSubview(stack)
        let width = stack.widthAnchor.constraint(equalToConstant: maxWidth)
        widthConstraint = width
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor, constant: topPadding),
            stack.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor, constant: -bottomPadding),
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

/// Horizontal (default) or vertical (accessibility sizes) button bar with equal-width, equal-height
/// actions. Re-decides its axis on layout and trait changes so host renders and devices agree.
final class ServerAdaptiveButtonBar: UIStackView {
    private let barSpacing: CGFloat
    private var lastCategory: UIContentSizeCategory?

    init(buttons: [UIView], spacing: CGFloat = CGFloat(ShinSpacing.md)) {
        barSpacing = spacing
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        buttons.forEach(addArrangedSubview)
        if let first = buttons.first {
            for other in buttons.dropFirst() {
                other.heightAnchor.constraint(equalTo: first.heightAnchor).isActive = true
            }
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshAxis()
        }
        refreshAxis()
    }

    required init(coder: NSCoder) { fatalError("not used") }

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
        refreshAxis()
        super.layoutSubviews()
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        refreshAxis()
    }

    private func refreshAxis() {
        let category = effectiveCategory
        if lastCategory == category { return }
        lastCategory = category
        let ax = category.isAccessibilityCategory
        axis = ax ? .vertical : .horizontal
        alignment = .fill
        distribution = .fillEqually
        spacing = barSpacing
    }
}

@MainActor
enum ServerDesign {
    static var glassEnvironmentOverride: ShinGlassEnvironment?
    static var glassEnvironment: ShinGlassEnvironment { glassEnvironmentOverride ?? .current }
    static func label(
        _ text: String, role: ShinTextRole, color: ShinColor, id: String? = nil,
        alignment: NSTextAlignment = .natural
    ) -> ServerLabel {
        ServerLabel(text, role: role, color: color, id: id, alignment: alignment)
    }

    /// `separators`: list pages draw the system hairline between rows (#755). Forms whose rows are labelled,
    /// bordered fields pass `false`: a line between two bordered fields is noise.
    static func configureGroupedTable(_ tableView: UITableView, theme: ShinTheme, id: String, separators: Bool = true) {
        tableView.backgroundColor = theme.groupedListBackground.uiColor
        tableView.tintColor = theme.accent.uiColor
        tableView.separatorStyle = separators ? .singleLine : .none
        tableView.separatorColor = theme.hairline.uiColor
        tableView.separatorInset = UIEdgeInsets(top: 0, left: CGFloat(ShinSpacing.lg), bottom: 0, right: 0)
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
        top: NSLayoutYAxisAnchor? = nil, bottom: NSLayoutYAxisAnchor? = nil,
        maxWidth: CGFloat = CGFloat(ShinLayout.readableWidth)
    ) {
        let container = view.view!
        let guide = container.safeAreaLayoutGuide
        let topAnchor = top ?? guide.topAnchor
        let bottomAnchor = bottom ?? guide.bottomAnchor
        let fillLeading = tableView.leadingAnchor.constraint(equalTo: container.leadingAnchor)
        let fillTrailing = tableView.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        fillLeading.priority = UILayoutPriority(999)
        fillTrailing.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: topAnchor),
            tableView.bottomAnchor.constraint(equalTo: bottomAnchor),
            tableView.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            tableView.widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth),
            fillLeading,
            fillTrailing,
        ])
    }

    static func configureCellBackground(
        _ cell: UITableViewCell, theme: ShinTheme, id: String,
        position: GroupedCellPosition = .single, selection: UITableViewCell.SelectionStyle = .none
    ) {
        _ = position
        (cell as? ServerGroupedCell)?.hidesSeparator = false
        cell.separatorInset = UIEdgeInsets(top: 0, left: CGFloat(ShinSpacing.lg), bottom: 0, right: 0)
        cell.backgroundColor = .clear
        cell.selectedBackgroundView = nil
        cell.accessibilityIdentifier = id
        cell.selectionStyle = selection
        // D3 grouped page: borderless cards; UIKit rounds the first and last rows of a section.
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = theme.raised.uiColor
        cell.backgroundConfiguration = background
    }

    static func configureCell(
        _ cell: UITableViewCell, theme: ShinTheme, id: String,
        position: GroupedCellPosition = .single, selection: UITableViewCell.SelectionStyle = .none
    ) {
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
        configureCellBackground(cell, theme: theme, id: id, position: position, selection: selection)
    }

    static func configCell(
        _ cell: UITableViewCell, theme: ShinTheme, id: String,
        position: GroupedCellPosition = .single, selection: UITableViewCell.SelectionStyle = .none,
        category: UIContentSizeCategory
    ) {
        configureCell(cell, theme: theme, id: id, position: position, selection: selection)
        cell.backgroundColor = .clear
        cell.contentView.backgroundColor = .clear
        cell.textLabel?.backgroundColor = .clear
        cell.detailTextLabel?.backgroundColor = .clear
    }

    static func groupedHeaderFooterLabel(
        in view: UITableViewHeaderFooterView, theme: ShinTheme, id: String,
        role: ShinTextRole = .footnote, color: ShinColor? = nil
    ) -> UILabel {
        view.contentView.subviews.forEach { $0.removeFromSuperview() }
        view.contentView.backgroundColor = .clear
        let label = ServerLabel("", role: role, color: color ?? theme.textSecondary, id: id)
        label.translatesAutoresizingMaskIntoConstraints = false
        view.contentView.addSubview(label)
        let inset = CGFloat(ShinSpacing.lg)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.contentView.leadingAnchor, constant: inset),
            label.trailingAnchor.constraint(equalTo: view.contentView.trailingAnchor, constant: -inset),
            label.topAnchor.constraint(equalTo: view.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            label.bottomAnchor.constraint(equalTo: view.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
        ])
        return label
    }

    static func applyFieldStyle(_ field: ShinTextField, theme: ShinTheme) {
        field.textField.backgroundColor = theme.groupedFieldBackground.uiColor
        field.textField.layer.cornerRadius = CGFloat(ShinRadius.controlContinuous)
        field.textField.layer.cornerCurve = .continuous
        field.textField.layer.borderWidth = 0.5
        field.textField.layer.borderColor = (theme.raised == theme.canvas ? theme.hairline : theme.cardBorder).uiColor.cgColor
    }

    static func primaryButton(
        theme: ShinTheme, title: String, id: String, systemImage: String? = nil,
        onTap: @escaping () -> Void
    ) -> ShinGlassButton {
        let button = ShinGlassButton(theme: theme, title: title, systemImage: systemImage, prominent: true, environment: glassEnvironment, onTap: onTap)
        button.accessibilityIdentifier = id
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    static func secondaryButton(
        theme: ShinTheme, title: String, id: String, systemImage: String? = nil,
        onTap: @escaping () -> Void
    ) -> ShinGlassButton {
        let button = ShinGlassButton(theme: theme, title: title, systemImage: systemImage, prominent: false, environment: glassEnvironment, onTap: onTap)
        button.accessibilityIdentifier = id
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    /// Adds the show/hide eye to a secure field (#755): its own 44 pt control at the field's trailing edge, and
    /// the text stops before it.
    @discardableResult
    static func addSecretToggle(to field: ShinTextField, theme: ShinTheme, id: String, showLabel: String, hideLabel: String) -> UIButton {
        let toggle = UIButton(type: .custom)
        toggle.accessibilityIdentifier = id
        toggle.accessibilityLabel = showLabel
        toggle.isAccessibilityElement = true
        toggle.setImage(UIImage(systemName: "eye"), for: .normal)
        toggle.tintColor = theme.textSecondary.uiColor
        toggle.translatesAutoresizingMaskIntoConstraints = false
        toggle.addAction(UIAction { [weak field, weak toggle] _ in
            guard let field, let toggle else { return }
            let visible = field.textField.isSecureTextEntry
            field.textField.isSecureTextEntry = !visible
            toggle.setImage(UIImage(systemName: visible ? "eye.slash" : "eye"), for: .normal)
            toggle.accessibilityLabel = visible ? hideLabel : showLabel
        }, for: .touchUpInside)
        field.textField.rightView = UIView(frame: CGRect(x: 0, y: 0, width: ShinHitSize.touch, height: 1))
        field.textField.rightViewMode = .always
        field.addSubview(toggle)
        NSLayoutConstraint.activate([
            toggle.trailingAnchor.constraint(equalTo: field.trailingAnchor),
            toggle.centerYAnchor.constraint(equalTo: field.textField.centerYAnchor),
            toggle.widthAnchor.constraint(equalToConstant: ShinHitSize.touch),
            toggle.heightAnchor.constraint(equalToConstant: ShinHitSize.touch),
        ])
        return toggle
    }

    /// A row that holds a bordered control (button, field) shows no line under it. The table registers
    /// `ServerGroupedCell` for such rows.
    static func hideSeparator(of cell: UITableViewCell) {
        (cell as? ServerGroupedCell)?.hidesSeparator = true
    }

    /// The card of a grouped page that is not a table (D3): raised, borderless, rounded like a grouped section.
    static func groupedCardView(theme: ShinTheme, id: String? = nil) -> UIView {
        let view = cardView(theme: theme, id: id)
        view.layer.borderWidth = 0
        return view
    }

    static func cardView(theme: ShinTheme, id: String? = nil) -> UIView {
        let view = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.backgroundColor = theme.raised.uiColor
        view.layer.cornerRadius = CGFloat(ShinRadius.cardContinuous)
        view.layer.cornerCurve = .continuous
        view.layer.borderWidth = 0.5
        view.layer.borderColor = theme.cardBorder.uiColor.cgColor
        view.accessibilityIdentifier = id
        return view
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

    /// Pins a view to the readable width: fills the safe area minus 32 pt when narrower, caps at
    /// `maxWidth` and centres on wide screens. The two equalities let Auto Layout pick the min.
    static func constrainReadableWidth(
        _ view: UIView, to guide: UILayoutGuide, maxWidth: CGFloat = CGFloat(ShinLayout.readableWidth)
    ) {
        let preferredFill = view.widthAnchor.constraint(equalTo: guide.widthAnchor, constant: -2 * CGFloat(ShinSpacing.lg))
        preferredFill.priority = UILayoutPriority(999)
        let preferredMax = view.widthAnchor.constraint(equalToConstant: maxWidth)
        preferredMax.priority = UILayoutPriority(998)
        NSLayoutConstraint.activate([
            view.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            view.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            view.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            view.widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth),
            preferredFill,
            preferredMax,
        ])
    }

    /// Installs a scrolling vertical stack on the page canvas, centred up to `maxWidth` (640 pt).
    static func scrollStack(
        in view: UIViewController, theme: ShinTheme, scrollID: String,
        stackID: String? = nil, spacing: CGFloat = CGFloat(ShinSpacing.lg),
        topPadding: CGFloat = CGFloat(ShinSpacing.xl), maxWidth: CGFloat = CGFloat(ShinLayout.readableWidth),
        grouped: Bool = false
    ) -> (UIScrollView, UIStackView) {
        view.view.backgroundColor = (grouped ? theme.groupedListBackground : theme.canvas).uiColor
        let scroll = ServerCenteredStackScrollView()
        scroll.maxWidth = maxWidth
        scroll.install(topPadding: topPadding, bottomPadding: CGFloat(ShinSpacing.xl))
        scroll.accessibilityIdentifier = scrollID
        scroll.stack.spacing = spacing
        scroll.stack.accessibilityIdentifier = stackID
        view.view.addSubview(scroll)
        let stack = scroll.stack
        let guide = view.view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: guide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
        ])
        return (scroll, stack)
    }

    static func buttonRow(_ buttons: [UIView], stackedAtAccessibility: Bool = true) -> UIStackView {
        let row = UIStackView(arrangedSubviews: buttons)
        row.axis = .horizontal
        row.spacing = CGFloat(ShinSpacing.md)
        row.distribution = .fillEqually
        row.translatesAutoresizingMaskIntoConstraints = false
        row.accessibilityIdentifier = "server.button-row"
        if stackedAtAccessibility {
            row.axis = UITraitCollection.current.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
        }
        return row
    }
}
#endif
