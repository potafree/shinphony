#if canImport(UIKit)
import UIKit

private extension UIControl {
    func shinHandleTap(_ action: @escaping () -> Void) {
        addAction(UIAction { _ in action() }, for: .touchUpInside)
    }
}

/// One capsule choice: visible pill 32pt tall, hit area at least 44pt (DESIGN.md Segments).
public final class ShinPillSegment: UIControl {
    var dynCategory: UIContentSizeCategory?
    public let componentTheme: ShinTheme
    public let pillView = UIView()
    public let titleLabel = UILabel()
    private let checkView = UIImageView()
    private var checkHeightConstraint: NSLayoutConstraint?
    private let segmentText: String
    private var onSelect: ((Bool) -> Void)?
    private var checkWidthConstraint: NSLayoutConstraint?
    public private(set) var segmentSelected: Bool

    public init(theme: ShinTheme, label: String, isSelected: Bool, onSelect: ((Bool) -> Void)? = nil) {
        componentTheme = theme
        segmentText = label
        segmentSelected = isSelected
        self.onSelect = onSelect
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityLabel = label
        translatesAutoresizingMaskIntoConstraints = false
        pillView.translatesAutoresizingMaskIntoConstraints = false
        // Decoration only: a finger must land on the control itself, or touchUpInside never fires (R7c).
        pillView.isUserInteractionEnabled = false
        pillView.layer.masksToBounds = true
        addSubview(pillView)
        checkView.translatesAutoresizingMaskIntoConstraints = false
        checkView.contentMode = .scaleAspectFit
        pillView.addSubview(checkView)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = label
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.textAlignment = .center
        pillView.addSubview(titleLabel)
        let width = checkView.widthAnchor.constraint(equalToConstant: 16)
        width.isActive = true
        checkWidthConstraint = width
        let height = checkView.heightAnchor.constraint(equalToConstant: 16)
        height.isActive = true
        checkHeightConstraint = height
        NSLayoutConstraint.activate([
            pillView.leadingAnchor.constraint(equalTo: leadingAnchor),
            pillView.trailingAnchor.constraint(equalTo: trailingAnchor),
            pillView.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            pillView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            pillView.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
            checkView.leadingAnchor.constraint(equalTo: pillView.leadingAnchor, constant: 12),
            checkView.centerYAnchor.constraint(equalTo: pillView.centerYAnchor),
            titleLabel.leadingAnchor.constraint(
                equalTo: checkView.trailingAnchor, constant: 4),
            titleLabel.trailingAnchor.constraint(equalTo: pillView.trailingAnchor, constant: -12),
            titleLabel.topAnchor.constraint(greaterThanOrEqualTo: pillView.topAnchor, constant: 6),
            titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: pillView.bottomAnchor, constant: -6),
            titleLabel.topAnchor.constraint(greaterThanOrEqualTo: pillView.topAnchor, constant: 6),
            titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: pillView.bottomAnchor, constant: -6),
            titleLabel.centerYAnchor.constraint(equalTo: pillView.centerYAnchor),
            widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
        isAccessibilityElement = true
        shinHandleTap { [weak self] in
            guard let self, isEnabled else { return }
            let next = !segmentSelected
            setSegmentSelected(next)
            ShinHaptics.selection()
            onSelect?(next)
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.dynCategory = self.traitCollection.preferredContentSizeCategory
            self.refreshAppearance()
        }
        applyState()
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func layoutSubviews() {
        super.layoutSubviews()
        pillView.layer.cornerRadius = min(CGFloat(ShinRadius.pill), pillView.bounds.height / 2)
    }

    public func setSegmentSelected(_ selected: Bool) {
        segmentSelected = selected
        applyState()
        refreshAppearance()
    }

    private func applyState() {
        if segmentSelected {
            pillView.backgroundColor = componentTheme.selectedSurface.uiColor
            pillView.layer.borderWidth = 0
            checkView.isHidden = false
            if let checkWidthConstraint, checkWidthConstraint.constant == 0 { checkWidthConstraint.constant = 16 }
        } else {
            pillView.backgroundColor = .clear
            pillView.layer.borderWidth = 0.5
            pillView.layer.borderColor = componentTheme.hairline.uiColor.cgColor
            checkView.isHidden = true
            checkWidthConstraint?.constant = 0
        }
    }

    public func refreshAppearance() {
        if let image = shinScaledSymbol(
            "checkmark", role: .secondary, basePointSize: 16,
            category: (dynCategory ?? traitCollection.preferredContentSizeCategory)) {
            checkView.image = image
            checkHeightConstraint?.constant = max(image.size.height, 16)
            if segmentSelected {
                checkWidthConstraint?.constant = max(image.size.width, 16)
            }
        }
        let color = segmentSelected ? componentTheme.text : componentTheme.textSecondary
        titleLabel.textColor = color.uiColor
        let weight: UIFont.Weight = segmentSelected ? .semibold : .regular
        let base = ShinTypography.font(for: .secondary, category: (dynCategory ?? traitCollection.preferredContentSizeCategory))
        titleLabel.font = UIFont.systemFont(ofSize: base.pointSize, weight: weight)
        checkView.tintColor = componentTheme.text.uiColor
    }

    override public var isEnabled: Bool {
        didSet { alpha = isEnabled ? 1 : 0.38 }
    }

    override public var accessibilityTraits: UIAccessibilityTraits {
        get {
            var traits = super.accessibilityTraits.union(.button)
            if segmentSelected { traits.insert(.selected) }
            if !isEnabled { traits.insert(.notEnabled) }
            return traits
        }
        set { super.accessibilityTraits = newValue }
    }

    public func tapForTesting() {
        sendActions(for: .touchUpInside)
    }
}

/// One tool choice of a `ShinToolSegmented` (DESIGN.md Toolbar).
public struct ShinToolSegment: Sendable {
    public var systemImage: String
    public var label: String
    public var showsBadge: Bool

    public init(systemImage: String, label: String, showsBadge: Bool = false) {
        self.systemImage = systemImage
        self.label = label
        self.showsBadge = showsBadge
    }
}

/// One quiet tool item: 36pt visible pill inside a 44pt target.
public final class ShinToolSegmentItem: UIControl {
    var dynCategory: UIContentSizeCategory?
    public let componentTheme: ShinTheme
    public let pillView = UIView()
    public let titleLabel = UILabel()
    public let imageView = UIImageView()
    private let segmentLabel: String
    private let segmentImageName: String
    public private(set) var itemSelected = false
    var onTapItem: (() -> Void)?

    public init(theme: ShinTheme, segment: ShinToolSegment, showLabels: Bool = true, showIcons: Bool = true) {
        componentTheme = theme
        segmentLabel = segment.label
        segmentImageName = segment.systemImage
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityLabel = segment.label
        translatesAutoresizingMaskIntoConstraints = false
        pillView.translatesAutoresizingMaskIntoConstraints = false
        // Decoration only: a finger must land on the control itself, or touchUpInside never fires (R7c).
        pillView.isUserInteractionEnabled = false
        pillView.layer.masksToBounds = true
        addSubview(pillView)
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.image = shinScaledSymbol(
            segment.systemImage, role: .secondary, basePointSize: 18, category: .large)
        imageView.contentMode = .scaleAspectFit
        pillView.addSubview(imageView)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = segment.label
        titleLabel.numberOfLines = 1
        pillView.addSubview(titleLabel)
        imageView.isHidden = !showIcons
        titleLabel.isHidden = !showLabels
        // A hidden view in a plain subview still reports its intrinsic width, so only the visible content is pinned
        // into the pill; the hidden one gets zero width (the Duo `[>_      ]` bug).
        if !showLabels { titleLabel.text = nil }
        let contentConstraints: [NSLayoutConstraint]
        switch (showIcons, showLabels) {
        case (true, true):
            contentConstraints = [
                imageView.leadingAnchor.constraint(equalTo: pillView.leadingAnchor, constant: 12),
                titleLabel.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 6),
                titleLabel.trailingAnchor.constraint(equalTo: pillView.trailingAnchor, constant: -12),
            ]
        case (true, false):
            contentConstraints = [
                imageView.leadingAnchor.constraint(equalTo: pillView.leadingAnchor, constant: 9),
                imageView.trailingAnchor.constraint(equalTo: pillView.trailingAnchor, constant: -9),
                titleLabel.leadingAnchor.constraint(equalTo: imageView.leadingAnchor),
                titleLabel.widthAnchor.constraint(equalToConstant: 0),
            ]
        case (false, _):
            contentConstraints = [
                imageView.leadingAnchor.constraint(equalTo: pillView.leadingAnchor),
                imageView.widthAnchor.constraint(equalToConstant: 0),
                titleLabel.leadingAnchor.constraint(equalTo: pillView.leadingAnchor, constant: 12),
                titleLabel.trailingAnchor.constraint(equalTo: pillView.trailingAnchor, constant: -12),
            ]
        }
        NSLayoutConstraint.activate(contentConstraints + [
            pillView.centerXAnchor.constraint(equalTo: centerXAnchor),
            pillView.centerYAnchor.constraint(equalTo: centerYAnchor),
            pillView.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            pillView.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            pillView.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
            pillView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            pillView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            imageView.centerYAnchor.constraint(equalTo: pillView.centerYAnchor),
            titleLabel.topAnchor.constraint(greaterThanOrEqualTo: pillView.topAnchor, constant: 6),
            titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: pillView.bottomAnchor, constant: -6),
            titleLabel.centerYAnchor.constraint(equalTo: pillView.centerYAnchor),
            widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
        shinHandleTap { [weak self] in
            guard let self, isEnabled else { return }
            onTapItem?()
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.dynCategory = self.traitCollection.preferredContentSizeCategory
            self.refreshAppearance()
        }
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func layoutSubviews() {
        super.layoutSubviews()
        pillView.layer.cornerRadius = min(CGFloat(ShinRadius.pill), pillView.bounds.height / 2)
    }

    public func setItemSelected(_ selected: Bool) {
        itemSelected = selected
        refreshAppearance()
    }

    public func refreshAppearance() {
        imageView.image = shinScaledSymbol(
            segmentImageName, role: .secondary, basePointSize: 18,
            category: (dynCategory ?? traitCollection.preferredContentSizeCategory))
        pillView.backgroundColor = itemSelected ? componentTheme.selectedSurface.uiColor : .clear
        let color = itemSelected ? componentTheme.text : componentTheme.textSecondary
        titleLabel.textColor = color.uiColor
        imageView.tintColor = color.uiColor
        let weight: UIFont.Weight = itemSelected ? .semibold : .regular
        let base = ShinTypography.font(for: .secondary, category: (dynCategory ?? traitCollection.preferredContentSizeCategory))
        titleLabel.font = UIFont.systemFont(ofSize: base.pointSize, weight: weight)
    }

    override public var isEnabled: Bool {
        didSet { alpha = isEnabled ? 1 : 0.38 }
    }

    override public var accessibilityTraits: UIAccessibilityTraits {
        get {
            var traits = super.accessibilityTraits.union(.button)
            if itemSelected { traits.insert(.selected) }
            if !isEnabled { traits.insert(.notEnabled) }
            return traits
        }
        set { super.accessibilityTraits = newValue }
    }

    public func tapForTesting() {
        sendActions(for: .touchUpInside)
    }
}

/// Quiet tool choice for workspace chrome: no container, no outlines (DESIGN.md Toolbar).
public final class ShinToolSegmented: UIView {
    public let componentTheme: ShinTheme
    public private(set) var segmentControls: [ShinToolSegmentItem] = []
    public private(set) var selectedIndex: Int
    public private(set) var showsLabels: Bool
    private let segments: [ShinToolSegment]
    private let stack = UIStackView()
    private var onSelect: ((Int) -> Void)?

    public init(
        theme: ShinTheme,
        segments: [ShinToolSegment],
        selectedIndex: Int,
        showLabels: Bool = true,
        onSelect: ((Int) -> Void)? = nil
    ) {
        componentTheme = theme
        self.segments = segments
        self.selectedIndex = selectedIndex
        self.showsLabels = showLabels
        self.onSelect = onSelect
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 0
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        rebuildItems()
    }

    public func setShowLabels(_ show: Bool) {
        guard show != showsLabels else { return }
        showsLabels = show
        rebuildItems()
    }

    private func rebuildItems() {
        stack.arrangedSubviews.forEach { v in stack.removeArrangedSubview(v); v.removeFromSuperview() }
        segmentControls = []
        for (index, segment) in segments.enumerated() {
            let item = ShinToolSegmentItem(theme: componentTheme, segment: segment, showLabels: showsLabels)
            item.setItemSelected(index == selectedIndex)
            item.onTapItem = { [weak self] in
                guard let self, index != self.selectedIndex else { return }
                ShinHaptics.selection()
                self.setSelectedIndex(index)
                self.onSelect?(index)
            }
            segmentControls.append(item)
            stack.addArrangedSubview(item)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    public func setSelectedIndex(_ index: Int) {
        selectedIndex = index
        for (itemIndex, item) in segmentControls.enumerated() {
            item.setItemSelected(itemIndex == index)
        }
    }
}
#endif
