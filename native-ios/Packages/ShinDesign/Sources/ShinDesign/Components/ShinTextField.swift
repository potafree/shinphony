#if canImport(UIKit)
import ShinL10n
import UIKit

/// A labelled input: the label sits above the field, never inside it as a
/// floating label; the error sits below with a danger icon (DESIGN.md Inputs, R26).
public final class ShinTextField: UIView {
    var dynCategory: UIContentSizeCategory?
    public let componentTheme: ShinTheme
    public let labelView = UILabel()
    public let textField = ShinTextFieldBox()
    public let errorLabel: UILabel?
    /// The keyboard memory bucket of the field (#906); nil keeps the shared system memory.
    public var inputContext: ShinTextInputContext? {
        get { textField.inputContext }
        set { textField.inputContext = newValue }
    }
    private let errorIconView: UIImageView?

    public init(
        theme: ShinTheme,
        label: String,
        text: String? = nil,
        placeholder: String? = nil,
        errorText: String? = nil,
        isEnabled: Bool = true,
        isSecureTextEntry: Bool = false,
        inputContext: ShinTextInputContext? = nil
    ) {
        componentTheme = theme
        errorLabel = errorText == nil ? nil : UILabel()
        errorIconView = errorText == nil ? nil : UIImageView(image: UIImage(systemName: "exclamationmark.circle"))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        labelView.translatesAutoresizingMaskIntoConstraints = false
        labelView.text = label
        labelView.numberOfLines = 0
        labelView.lineBreakMode = .byWordWrapping
        labelView.isAccessibilityElement = false
        addSubview(labelView)

        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.text = text
        textField.placeholder = placeholder
        textField.isSecureTextEntry = isSecureTextEntry
        textField.inputContext = inputContext
        textField.accessibilityLabel = label
        textField.layer.cornerRadius = ShinRadius.control
        textField.layer.masksToBounds = true
        let fill = theme.text.withAlpha(0.06).composited(over: theme.frame)
        textField.backgroundColor = fill.uiColor
        textField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        textField.leftViewMode = .always
        textField.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        textField.rightViewMode = .always
        addSubview(textField)

        var contentBottomAnchor = textField.bottomAnchor
        if let errorLabel, let errorIconView {
            errorLabel.translatesAutoresizingMaskIntoConstraints = false
            errorLabel.text = errorText
            errorLabel.numberOfLines = 0
            errorLabel.lineBreakMode = .byWordWrapping
            errorIconView.translatesAutoresizingMaskIntoConstraints = false
            errorIconView.contentMode = .scaleAspectFit
            errorIconView.tintColor = theme.error.uiColor
            errorIconView.widthAnchor.constraint(equalToConstant: 16).isActive = true
            errorIconView.heightAnchor.constraint(equalToConstant: 16).isActive = true
            addSubview(errorIconView)
            addSubview(errorLabel)
            NSLayoutConstraint.activate([
                errorIconView.leadingAnchor.constraint(equalTo: leadingAnchor),
                errorIconView.topAnchor.constraint(equalTo: errorLabel.topAnchor),
                errorLabel.leadingAnchor.constraint(equalTo: errorIconView.trailingAnchor, constant: 6),
                errorLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
                errorLabel.topAnchor.constraint(equalTo: textField.bottomAnchor, constant: 6),
            ])
            contentBottomAnchor = errorLabel.bottomAnchor
        }

        NSLayoutConstraint.activate([
            labelView.leadingAnchor.constraint(equalTo: leadingAnchor),
            labelView.trailingAnchor.constraint(equalTo: trailingAnchor),
            labelView.topAnchor.constraint(equalTo: topAnchor),
            textField.leadingAnchor.constraint(equalTo: leadingAnchor),
            textField.trailingAnchor.constraint(equalTo: trailingAnchor),
            textField.topAnchor.constraint(equalTo: labelView.bottomAnchor, constant: 6),
            textField.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            contentBottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        errorLabel?.font = ShinTypography.font(for: .caption, category: (dynCategory ?? traitCollection.preferredContentSizeCategory))
        errorLabel?.textColor = theme.error.uiColor
        applyFocusRing(focused: false)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.dynCategory = self.traitCollection.preferredContentSizeCategory
            self.refreshAppearance()
        }
        refreshAppearance()
        setComponentEnabled(isEnabled)
    }

    /// Replaces the field's label (and its VoiceOver label) and placeholder after an in-app language switch.
    public func setLabelText(_ label: String, placeholder: String? = nil) {
        labelView.text = label
        textField.accessibilityLabel = label
        if let placeholder { textField.placeholder = placeholder }
    }

    required init?(coder: NSCoder) { fatalError() }

    public func applyFocusRing(focused: Bool) {
        if focused {
            textField.layer.borderWidth = 2
            textField.layer.borderColor = componentTheme.accent.uiColor.cgColor
        } else {
            textField.layer.borderWidth = 0.5
            textField.layer.borderColor = componentTheme.hairline.uiColor.cgColor
        }
    }

    public func setComponentEnabled(_ enabled: Bool) {
        textField.isEnabled = enabled
        alpha = enabled ? 1 : 0.38
        refreshAppearance()
    }

    public func refreshAppearance() {
        let category = (dynCategory ?? traitCollection.preferredContentSizeCategory)
        labelView.font = ShinTypography.font(for: .caption, category: category)
        labelView.textColor = textField.isEnabled ? componentTheme.textSecondary.uiColor : componentTheme.disabledText.uiColor
        textField.font = ShinTypography.font(for: .body, category: category)
        textField.textColor = componentTheme.text.uiColor
        if let placeholder = textField.placeholder {
            textField.attributedPlaceholder = NSAttributedString(
                string: placeholder,
                attributes: [.foregroundColor: componentTheme.textSecondary.uiColor])
        }
        errorLabel?.font = ShinTypography.font(for: .caption, category: category)
    }

}

/// A text field whose disabled state always carries the notEnabled trait, and whose `inputContext` gives iOS a
/// keyboard-language memory per role (#906 §2.3).
public final class ShinTextFieldBox: UITextField {
    public var inputContext: ShinTextInputContext?

    override public var textInputContextIdentifier: String? { inputContext?.rawValue }

    override public var accessibilityTraits: UIAccessibilityTraits {
        get {
            var traits = super.accessibilityTraits
            if !isEnabled { traits.insert(.notEnabled) }
            return traits
        }
        set { super.accessibilityTraits = newValue }
    }
}
#endif
