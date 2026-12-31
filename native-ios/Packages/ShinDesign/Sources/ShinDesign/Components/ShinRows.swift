#if canImport(UIKit)
import UIKit

/// Shared row behaviour: a 44pt button row with selected/disabled traits and 0.38 disabled alpha.
@MainActor
public class ShinRowControl: UIControl {
    var dynCategory: UIContentSizeCategory?
    public let componentTheme: ShinTheme
    public var rowSelected = false {
        didSet { accessibilityValue = nil }
    }

    public init(theme: ShinTheme) {
        componentTheme = theme
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshRoleFonts()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The labels made by `configureLabel`, with their roles: a row is built before it is in a view tree, so its
    /// first fonts are for the process-wide size; they follow the row's own size category once it has one.
    private var roleLabels: [(label: UILabel, role: ShinTextRole)] = []

    override public func didMoveToWindow() {
        super.didMoveToWindow()
        refreshRoleFonts()
    }

    override public func didMoveToSuperview() {
        super.didMoveToSuperview()
        refreshRoleFonts()
    }

    override public func layoutSubviews() {
        refreshRoleFonts()
        super.layoutSubviews()
    }

    /// The size category of the page that owns the row, for a row whose own traits are not the page's yet (a
    /// row built into a table cell before the cell is on screen). Nil follows the row's traits.
    public func setContentSizeCategory(_ category: UIContentSizeCategory?) {
        dynCategory = category
        refreshRoleFonts()
    }

    private func refreshRoleFonts() {
        let category = dynCategory ?? traitCollection.preferredContentSizeCategory
        for (label, role) in roleLabels {
            let font = ShinTypography.font(for: role, category: category)
            if label.font != font {
                label.font = font
                invalidateIntrinsicContentSize()
            }
        }
    }

    override public var isEnabled: Bool {
        didSet { alpha = isEnabled ? 1 : 0.38 }
    }

    override public var accessibilityTraits: UIAccessibilityTraits {
        get {
            var traits = super.accessibilityTraits.union(.button)
            if rowSelected { traits.insert(.selected) }
            if !isEnabled { traits.insert(.notEnabled) }
            return traits
        }
        set { super.accessibilityTraits = newValue }
    }

    public func tapForTesting() {
        sendActions(for: .touchUpInside)
    }

    func makeLabel(_ text: String, role: ShinTextRole, color: ShinColor, lines: Int = 0) -> UILabel {
        let label = UILabel()
        configureLabel(label, text: text, role: role, color: color, lines: lines)
        addSubview(label)
        return label
    }

    func configureLabel(_ label: UILabel, text: String, role: ShinTextRole, color: ShinColor, lines: Int) {
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = text
        label.font = ShinTypography.font(for: role, category: (dynCategory ?? traitCollection.preferredContentSizeCategory))
        roleLabels.removeAll { $0.label === label }
        roleLabels.append((label, role))
        label.textColor = color.uiColor
        label.numberOfLines = lines
        label.lineBreakMode = lines == 1 ? .byTruncatingMiddle : .byWordWrapping
        if lines != 1 { label.setContentCompressionResistancePriority(.required, for: .vertical) }
        label.isAccessibilityElement = false
    }

    func chevronView() -> UIImageView {
        let view = UIImageView(image: UIImage(systemName: "chevron.right"))
        view.translatesAutoresizingMaskIntoConstraints = false
        view.contentMode = .scaleAspectFit
        view.tintColor = componentTheme.textSecondary.uiColor
        view.widthAnchor.constraint(equalToConstant: 18).isActive = true
        view.heightAnchor.constraint(equalToConstant: 18).isActive = true
        view.isAccessibilityElement = false
        view.isUserInteractionEnabled = false
        addSubview(view)
        return view
    }
}

/// A session row: agent mark, title and state, mono-meta path (DESIGN.md List Rows).
public final class ShinSessionRow: ShinRowControl {
    private var onTap: (() -> Void)?
    public let statusDotView = UIView()

    public init(
        theme: ShinTheme, title: String, subtitle: String, statusText: String,
        isSelected: Bool = false, unread: Bool = false, agentMonogram: String? = nil,
        onTap: (() -> Void)? = nil
    ) {
        self.onTap = onTap
        super.init(theme: theme)
        rowSelected = isSelected
        accessibilityLabel = "\(title), \(subtitle), \(statusText)"

        var leadingAnchor = leadingAnchor
        if let agentMonogram {
            let mark = UILabel()
            mark.translatesAutoresizingMaskIntoConstraints = false
            mark.text = agentMonogram
            mark.textAlignment = .center
            mark.font = UIFont.monospacedSystemFont(ofSize: 10, weight: .semibold)
            mark.textColor = theme.textSecondary.uiColor
            mark.backgroundColor = theme.raised.uiColor
            mark.layer.cornerRadius = ShinRadius.control
            mark.layer.masksToBounds = true
            mark.widthAnchor.constraint(equalToConstant: 20).isActive = true
            mark.heightAnchor.constraint(equalToConstant: 20).isActive = true
            mark.isAccessibilityElement = false
            addSubview(mark)
            NSLayoutConstraint.activate([
                mark.leadingAnchor.constraint(equalTo: leadingAnchor),
                mark.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            leadingAnchor = mark.trailingAnchor
            _ = leadingAnchor
        }

        let titleLabel = makeLabel(title, role: .title, color: theme.text)
        if unread || isSelected {
            titleLabel.font = UIFont.systemFont(ofSize: titleLabel.font.pointSize, weight: .semibold)
        }
        let subtitleLabel = makeLabel(subtitle, role: .monoMeta, color: theme.textSecondary)
        let dot = statusDotView
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.backgroundColor = (unread ? theme.accent : theme.textSecondary).uiColor
        dot.widthAnchor.constraint(equalToConstant: 6).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 6).isActive = true
        dot.isAccessibilityElement = false
        addSubview(dot)
        let statusLabel = makeLabel(statusText, role: .caption, color: theme.textSecondary)
        statusLabel.textAlignment = .right
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusLabel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.42).isActive = true

        let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.isAccessibilityElement = false
        addSubview(textStack)
        NSLayoutConstraint.activate([
            textStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: agentMonogram == nil ? 0 : 12),
            textStack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            textStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            dot.leadingAnchor.constraint(greaterThanOrEqualTo: textStack.trailingAnchor, constant: 12),
            dot.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 6),
            statusLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            statusLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6),
        ])
        addAction(UIAction { [weak self] _ in
            guard let self, isEnabled else { return }
            onTap?()
        }, for: .touchUpInside)
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        statusDotView.layer.cornerRadius = statusDotView.bounds.width / 2
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// A computer row: identity dot, heavier title, meta (DESIGN.md Layout - Computers tree).
public final class ShinComputerRow: ShinRowControl {
    public let identityDotView = UIView()
    public init(
        theme: ShinTheme, title: String, subtitle: String,
        identityColor: ShinColor? = nil, onTap: (() -> Void)? = nil
    ) {
        super.init(theme: theme)
        accessibilityLabel = "\(title), \(subtitle)"
        var leading = leadingAnchor
        if let identityColor {
            let dot = identityDotView
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.backgroundColor = identityColor.uiColor
            dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 8).isActive = true
            dot.isAccessibilityElement = false
            addSubview(dot)
            NSLayoutConstraint.activate([
                dot.leadingAnchor.constraint(equalTo: leadingAnchor),
                dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            leading = dot.trailingAnchor
        }
        let titleLabel = makeLabel(title, role: .title, color: theme.text)
        let subtitleLabel = makeLabel(subtitle, role: .secondary, color: theme.textSecondary)
        let stack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        stack.axis = .vertical
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.isAccessibilityElement = false
        addSubview(stack)
        let chevron = chevronView()
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leading, constant: identityColor == nil ? 0 : 12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            chevron.leadingAnchor.constraint(greaterThanOrEqualTo: stack.trailingAnchor, constant: 12),
            chevron.trailingAnchor.constraint(equalTo: trailingAnchor),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        addAction(UIAction { [weak self] _ in
            guard let self, isEnabled else { return }
            onTap?()
        }, for: .touchUpInside)
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        identityDotView.layer.cornerRadius = identityDotView.bounds.width / 2
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// A project / space row: quieter title with a count and a disclosure chevron.
public final class ShinSpaceRow: ShinRowControl {
    private let chevron: UIImageView
    public private(set) var isExpanded: Bool

    public init(
        theme: ShinTheme, title: String, subtitle: String = "", isExpanded: Bool = false,
        onTap: (() -> Void)? = nil
    ) {
        self.isExpanded = isExpanded
        chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
        super.init(theme: theme)
        accessibilityLabel = subtitle.isEmpty ? title : "\(title), \(subtitle)"
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.contentMode = .scaleAspectFit
        chevron.tintColor = theme.textSecondary.uiColor
        chevron.widthAnchor.constraint(equalToConstant: 18).isActive = true
        chevron.heightAnchor.constraint(equalToConstant: 18).isActive = true
        chevron.isAccessibilityElement = false
        chevron.isUserInteractionEnabled = false
        addSubview(chevron)
        let titleLabel = makeLabel(title, role: .secondary, color: theme.text)
        var constraints: [NSLayoutConstraint] = [
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6),
            chevron.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 12),
            chevron.trailingAnchor.constraint(equalTo: trailingAnchor),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
        ]
        if !subtitle.isEmpty {
            let subtitleLabel = makeLabel(subtitle, role: .caption, color: theme.textSecondary)
            let stack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
            stack.axis = .vertical
            stack.spacing = 2
            stack.translatesAutoresizingMaskIntoConstraints = false
            stack.isAccessibilityElement = false
            addSubview(stack)
            constraints.removeAll { $0.firstAnchor == titleLabel.centerYAnchor }
            constraints += [
                stack.leadingAnchor.constraint(equalTo: leadingAnchor),
                stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
                stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            ]
            chevron.leadingAnchor.constraint(greaterThanOrEqualTo: stack.trailingAnchor, constant: 12).isActive = true
        }
        NSLayoutConstraint.activate(constraints)
        applyExpansion()
        addAction(UIAction { [weak self] _ in
            guard let self, isEnabled else { return }
            onTap?()
        }, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func applyExpansion() {
        chevron.transform = isExpanded ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
    }
}

/// A 44pt disclosure header row; the caller owns the rows below it (DESIGN.md List Rows).
public final class ShinDisclosureRow: ShinRowControl {
    private let chevron: UIImageView
    private var onToggle: ((Bool) -> Void)?
    public private(set) var isRowExpanded: Bool

    public init(theme: ShinTheme, title: String, isExpanded: Bool = false, onToggle: ((Bool) -> Void)? = nil) {
        self.isRowExpanded = isExpanded
        self.onToggle = onToggle
        chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
        super.init(theme: theme)
        accessibilityLabel = title
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.contentMode = .scaleAspectFit
        chevron.tintColor = componentTheme.textSecondary.uiColor
        chevron.widthAnchor.constraint(equalToConstant: 18).isActive = true
        chevron.heightAnchor.constraint(equalToConstant: 18).isActive = true
        chevron.isAccessibilityElement = false
        chevron.isUserInteractionEnabled = false
        addSubview(chevron)
        let titleLabel = makeLabel(title, role: .body, color: componentTheme.text)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6),
            chevron.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 12),
            chevron.trailingAnchor.constraint(equalTo: trailingAnchor),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        applyExpansion()
        addAction(UIAction { [weak self] _ in
            guard let self, isEnabled else { return }
            setRowExpanded(!isRowExpanded)
        }, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError() }

    public func setRowExpanded(_ expanded: Bool) {
        isRowExpanded = expanded
        applyExpansion()
        onToggle?(expanded)
    }

    private func applyExpansion() {
        chevron.transform = isRowExpanded ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
    }
}

/// "Title · current value ›" settings row; the value never takes more than 45% of the row.
public final class ShinValueRow: ShinRowControl {
    private let valueRowTitleLabel: UILabel
    private let valueRowValueLabel: UILabel?

    public override func systemLayoutSizeFitting(
        _ targetSize: CGSize,
        withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
        verticalFittingPriority: UILayoutPriority
    ) -> CGSize {
        if targetSize.width > 0 {
            valueRowTitleLabel.preferredMaxLayoutWidth = max(40, targetSize.width * 0.55 - 12)
            valueRowTitleLabel.invalidateIntrinsicContentSize()
            if let valueRowValueLabel {
                valueRowValueLabel.preferredMaxLayoutWidth = max(40, targetSize.width * 0.45)
                valueRowValueLabel.invalidateIntrinsicContentSize()
            }
        }
        return super.systemLayoutSizeFitting(
            targetSize, withHorizontalFittingPriority: horizontalFittingPriority,
            verticalFittingPriority: verticalFittingPriority)
    }

    public init(theme: ShinTheme, title: String, value: String? = nil, onTap: (() -> Void)? = nil) {
        let titleLabel = UILabel()
        let valueLabel: UILabel? = value == nil ? nil : UILabel()
        valueRowTitleLabel = titleLabel
        valueRowValueLabel = valueLabel
        super.init(theme: theme)
        accessibilityLabel = value == nil ? title : "\(title), \(value!)"
        configureLabel(titleLabel, text: title, role: .body, color: theme.text, lines: 0)
        addSubview(titleLabel)
        var trailing = trailingAnchor
        var constraints: [NSLayoutConstraint] = [
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8),
            titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8),
        ]
        if let value, let valueLabel {
            configureLabel(valueLabel, text: value, role: .secondary, color: theme.textSecondary, lines: 0)
            addSubview(valueLabel)
            valueLabel.textAlignment = .right
            constraints.append(valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: onTap == nil ? 0 : -22))
            constraints.append(titleLabel.trailingAnchor.constraint(equalTo: valueLabel.leadingAnchor, constant: -12))
            constraints.append(valueLabel.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.45))
            constraints.append(valueLabel.centerYAnchor.constraint(equalTo: centerYAnchor))
            constraints.append(valueLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8))
            constraints.append(valueLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8))
            trailing = valueLabel.leadingAnchor
            _ = trailing
        }
        if onTap != nil {
            let chevron = chevronView()
            constraints.append(chevron.trailingAnchor.constraint(equalTo: trailingAnchor))
            constraints.append(chevron.centerYAnchor.constraint(equalTo: centerYAnchor))
        }
        NSLayoutConstraint.activate(constraints)
        addAction(UIAction { [weak self] _ in
            guard let self, isEnabled else { return }
            onTap?()
        }, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// A multi-select row: neutral trailing check, no checkbox, no fill (DESIGN.md List Rows).
public final class ShinCheckRow: ShinRowControl {
    private let checkView: UIImageView
    private var onToggle: ((Bool) -> Void)?
    public private(set) var isChecked: Bool

    public init(
        theme: ShinTheme, title: String, subtitle: String? = nil, isChecked: Bool,
        onToggle: ((Bool) -> Void)? = nil
    ) {
        self.isChecked = isChecked
        self.onToggle = onToggle
        checkView = UIImageView(image: UIImage(systemName: "checkmark"))
        super.init(theme: theme)
        accessibilityLabel = subtitle == nil ? title : "\(title), \(subtitle!)"
        rowSelected = isChecked
        checkView.translatesAutoresizingMaskIntoConstraints = false
        checkView.contentMode = .scaleAspectFit
        checkView.tintColor = theme.text.uiColor
        checkView.widthAnchor.constraint(equalToConstant: 20).isActive = true
        checkView.heightAnchor.constraint(equalToConstant: 20).isActive = true
        checkView.isAccessibilityElement = false
        checkView.isUserInteractionEnabled = false
        addSubview(checkView)
        let titleLabel = makeLabel(title, role: .body, color: theme.text)
        var stackConstraints: [NSLayoutConstraint] = [
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6),
        ]
        if let subtitle {
            let subtitleLabel = makeLabel(subtitle, role: .secondary, color: theme.textSecondary)
            let stack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
            stack.axis = .vertical
            stack.spacing = 2
            stack.translatesAutoresizingMaskIntoConstraints = false
            stack.isAccessibilityElement = false
            addSubview(stack)
            stackConstraints = [
                stack.leadingAnchor.constraint(equalTo: leadingAnchor),
                stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
                stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            ]
            checkView.leadingAnchor.constraint(greaterThanOrEqualTo: stack.trailingAnchor, constant: 12).isActive = true
        } else {
            checkView.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 12).isActive = true
        }
        NSLayoutConstraint.activate(stackConstraints + [
            checkView.trailingAnchor.constraint(equalTo: trailingAnchor),
            checkView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        applyChecked()
        addAction(UIAction { [weak self] _ in
            guard let self, isEnabled else { return }
            setChecked(!isChecked)
        }, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError() }

    public func setChecked(_ checked: Bool) {
        isChecked = checked
        rowSelected = checked
        applyChecked()
        onToggle?(checked)
    }

    private func applyChecked() {
        checkView.isHidden = !isChecked
    }
}

/// A settings row with a switch; the whole row toggles and reads as one control.
public final class ShinSwitchRow: ShinRowControl {
    public let toggle: ShinSwitch
    private var onToggle: ((Bool) -> Void)?
    public private(set) var isRowOn: Bool

    public init(theme: ShinTheme, title: String, subtitle: String? = nil, isOn: Bool, onToggle: ((Bool) -> Void)? = nil) {
        isRowOn = isOn
        self.onToggle = onToggle
        toggle = ShinSwitch(theme: theme, isOn: isOn)
        super.init(theme: theme)
        rowSelected = isOn
        accessibilityLabel = subtitle == nil ? title : "\(title), \(subtitle!)"
        toggle.isUserInteractionEnabled = false
        toggle.translatesAutoresizingMaskIntoConstraints = false
        addSubview(toggle)
        let titleLabel = makeLabel(title, role: .body, color: theme.text)
        var constraints: [NSLayoutConstraint] = [
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6),
            toggle.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 12),
            toggle.trailingAnchor.constraint(equalTo: trailingAnchor),
            toggle.centerYAnchor.constraint(equalTo: centerYAnchor),
        ]
        if let subtitle {
            let subtitleLabel = makeLabel(subtitle, role: .secondary, color: theme.textSecondary)
            let stack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
            stack.axis = .vertical
            stack.spacing = 2
            stack.translatesAutoresizingMaskIntoConstraints = false
            stack.isAccessibilityElement = false
            addSubview(stack)
            constraints = [
                stack.leadingAnchor.constraint(equalTo: leadingAnchor),
                stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
                stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
                toggle.leadingAnchor.constraint(greaterThanOrEqualTo: stack.trailingAnchor, constant: 12),
                toggle.trailingAnchor.constraint(equalTo: trailingAnchor),
                toggle.centerYAnchor.constraint(equalTo: centerYAnchor),
            ]
        }
        NSLayoutConstraint.activate(constraints)
        toggle.setOn(isOn)
        addAction(UIAction { [weak self] _ in
            guard let self, isEnabled else { return }
            setRowOn(!isRowOn)
        }, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError() }

    public func setRowOn(_ on: Bool) {
        isRowOn = on
        rowSelected = on
        toggle.setOn(on)
        onToggle?(on)
    }

    public func setComponentEnabled(_ enabled: Bool) {
        isEnabled = enabled
        toggle.setComponentEnabled(enabled)
    }
}

/// Section label: 11/600 uppercase, tertiary text, header trait (DESIGN.md Typography).
public final class ShinSectionLabel: UIView {
    var dynCategory: UIContentSizeCategory?
    public let componentTheme: ShinTheme
    public let titleLabel = UILabel()

    public init(theme: ShinTheme, title: String) {
        componentTheme = theme
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityLabel = title.uppercased()
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        let upper = title.uppercased()
        let attributed = NSMutableAttributedString(string: upper, attributes: [
            .font: ShinTypography.font(for: .sectionLabel),
            .foregroundColor: theme.textTertiary.uiColor,
            .kern: 0.6,
        ])
        titleLabel.attributedText = attributed
        titleLabel.isAccessibilityElement = false
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        addSubview(titleLabel)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.dynCategory = self.traitCollection.preferredContentSizeCategory
            self.refreshSectionLabel()
        }
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6),
            heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override public var accessibilityTraits: UIAccessibilityTraits {
        get { super.accessibilityTraits.union(.header) }
        set { super.accessibilityTraits = newValue }
    }

    public func refreshSectionLabel() {
        let upper = accessibilityLabel ?? ""
        titleLabel.attributedText = NSMutableAttributedString(string: upper, attributes: [
            .font: ShinTypography.font(for: .sectionLabel, category: (dynCategory ?? traitCollection.preferredContentSizeCategory)),
            .foregroundColor: componentTheme.textTertiary.uiColor,
            .kern: 0.6,
        ])
    }
}
#endif
