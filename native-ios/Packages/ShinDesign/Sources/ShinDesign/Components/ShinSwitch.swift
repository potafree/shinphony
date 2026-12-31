#if canImport(UIKit)
import UIKit

/// An on/off control in the theme accent (the text colour in App appearances, D3), never the platform green (R01).
/// The visible switch is about 31pt tall; the hit area is at least 44pt.
public final class ShinSwitch: UIControl {
    public let componentTheme: ShinTheme
    public let switchControl = UISwitch()
    private var onChange: ((Bool) -> Void)?
    public private(set) var switchOn: Bool

    public init(theme: ShinTheme, isOn: Bool, onChange: ((Bool) -> Void)? = nil) {
        componentTheme = theme
        switchOn = isOn
        self.onChange = onChange
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        switchControl.translatesAutoresizingMaskIntoConstraints = false
        switchControl.isOn = isOn
        switchControl.onTintColor = theme.switchOnTint.uiColor
        switchControl.backgroundColor = theme.textSecondary.withAlpha(0.24).uiColor
        switchControl.layer.masksToBounds = true
        switchControl.addTarget(self, action: #selector(handleValueChanged), for: .valueChanged)
        refreshThumb()
        addSubview(switchControl)
        NSLayoutConstraint.activate([
            switchControl.centerXAnchor.constraint(equalTo: centerXAnchor),
            switchControl.centerYAnchor.constraint(equalTo: centerYAnchor),
            switchControl.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            switchControl.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            widthAnchor.constraint(equalTo: switchControl.widthAnchor),
            widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
        isAccessibilityElement = false
        addAction(UIAction { [weak self] _ in
            guard let self, isEnabled else { return }
            let next = !switchControl.isOn
            switchControl.setOn(next, animated: true)
            handleValueChanged()
        }, for: .touchUpInside)
    }

    public override var accessibilityLabel: String? {
        didSet { switchControl.accessibilityLabel = accessibilityLabel }
    }

    public override var accessibilityValue: String? {
        didSet { switchControl.accessibilityValue = accessibilityValue }
    }

    override public var intrinsicContentSize: CGSize {
        switchControl.intrinsicContentSize
    }

    override public func sizeThatFits(_ size: CGSize) -> CGSize {
        let fitting = switchControl.sizeThatFits(size)
        return CGSize(width: max(fitting.width, CGFloat(ShinHitSize.touch)),
                      height: max(fitting.height, CGFloat(ShinHitSize.touch)))
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        switchControl.layer.cornerRadius = switchControl.bounds.height / 2
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func handleValueChanged() {
        switchOn = switchControl.isOn
        refreshThumb()
        onChange?(switchOn)
    }

    public func setOn(_ on: Bool) {
        switchOn = on
        switchControl.isOn = on
        refreshThumb()
    }

    /// App appearances (D3): the on track is the text colour, so the thumb takes the on-accent colour while on
    /// (a white thumb vanished on the Dark #ECECEC track); off keeps the system thumb.
    private func refreshThumb() {
        guard componentTheme.isAppAppearance else { return }
        switchControl.thumbTintColor = switchControl.isOn ? componentTheme.onAccent.uiColor : nil
    }

    public func setComponentEnabled(_ enabled: Bool) {
        isEnabled = enabled
        switchControl.isEnabled = enabled
        alpha = enabled ? 1 : 0.38
    }

    override public var isEnabled: Bool {
        didSet { alpha = isEnabled ? 1 : 0.38 }
    }

    public func tapForTesting() {
        setOn(!switchOn)
        handleValueChanged()
    }
}
#endif
