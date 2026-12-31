import ShinL10n
#if canImport(UIKit)
import UIKit

/// 6pt status dot + caption text; the colour never carries the meaning alone (DESIGN.md Status).
public final class ShinStatusLine: UIView {
    var dynCategory: UIContentSizeCategory?
    public let componentTheme: ShinTheme
    public let dotView = UIView()
    public let textLabel = UILabel()

    public init(theme: ShinTheme, text: String, color: ShinColor? = nil) {
        componentTheme = theme
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = [.staticText]
        accessibilityLabel = text
        dotView.translatesAutoresizingMaskIntoConstraints = false
        dotView.backgroundColor = (color ?? theme.textSecondary).uiColor
        dotView.widthAnchor.constraint(equalToConstant: 6).isActive = true
        dotView.heightAnchor.constraint(equalToConstant: 6).isActive = true
        dotView.isAccessibilityElement = false
        addSubview(dotView)
        textLabel.translatesAutoresizingMaskIntoConstraints = false
        textLabel.text = text
        textLabel.font = ShinTypography.font(for: .caption)
        textLabel.textColor = theme.textSecondary.uiColor
        textLabel.isAccessibilityElement = false
        addSubview(textLabel)
        NSLayoutConstraint.activate([
            dotView.leadingAnchor.constraint(equalTo: leadingAnchor),
            dotView.centerYAnchor.constraint(equalTo: centerYAnchor),
            textLabel.leadingAnchor.constraint(equalTo: dotView.trailingAnchor, constant: 6),
            textLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            textLabel.topAnchor.constraint(equalTo: topAnchor),
            textLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.dynCategory = self.traitCollection.preferredContentSizeCategory
            self.refreshAppearance()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func layoutSubviews() {
        super.layoutSubviews()
        dotView.layer.cornerRadius = dotView.bounds.width / 2
    }

    public func refreshAppearance() {
        textLabel.font = ShinTypography.font(for: .caption, category: (dynCategory ?? traitCollection.preferredContentSizeCategory))
    }
}

/// Small label pill on the accent-subtle surface, e.g. a source badge (DESIGN.md §7).
public final class ShinSourceBadge: UIView {
    var dynCategory: UIContentSizeCategory?
    public let componentTheme: ShinTheme
    public let textLabel = UILabel()

    public init(theme: ShinTheme, text: String) {
        componentTheme = theme
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = [.staticText]
        accessibilityLabel = text
        backgroundColor = theme.accentSubtle.uiColor
        textLabel.translatesAutoresizingMaskIntoConstraints = false
        textLabel.text = text
        textLabel.font = UIFont.systemFont(
            ofSize: ShinTypography.font(for: .caption).pointSize, weight: .semibold)
        textLabel.textColor = theme.text.uiColor
        textLabel.isAccessibilityElement = false
        addSubview(textLabel)
        NSLayoutConstraint.activate([
            textLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            textLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            textLabel.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            textLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.dynCategory = self.traitCollection.preferredContentSizeCategory
            self.refreshAppearance()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        layer.masksToBounds = true
    }

    /// Replaces the badge text and its VoiceOver label (an in-app language switch).
    public func setText(_ text: String) {
        textLabel.text = text
        accessibilityLabel = text
    }

    public func refreshAppearance() {
        textLabel.font = UIFont.systemFont(
            ofSize: ShinTypography.font(for: .caption, category: (dynCategory ?? traitCollection.preferredContentSizeCategory)).pointSize,
            weight: .semibold)
    }
}

/// The one defined mark for an agent: a rounded monogram tile, a terminal glyph otherwise.
public final class ShinAgentMark: UIView {
    public let componentTheme: ShinTheme
    public let markSize: CGFloat

    public init(
        theme: ShinTheme, agent: String?, size: CGFloat = 20,
        background: ShinColor? = nil
    ) {
        componentTheme = theme
        markSize = size
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = [.staticText]
        layer.cornerRadius = min(CGFloat(ShinRadius.control), size / 2)
        layer.masksToBounds = true
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true

        if let info = ShinAgentMarkInfo.known(agent) {
            accessibilityLabel = info.name
            backgroundColor = (background ?? theme.raised).uiColor
            let label = UILabel()
            label.translatesAutoresizingMaskIntoConstraints = false
            label.text = info.monogram
            label.font = UIFont.monospacedSystemFont(ofSize: 10, weight: .semibold)
            label.textColor = theme.textSecondary.uiColor
            label.textAlignment = .center
            label.isAccessibilityElement = false
            addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: centerXAnchor),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        } else {
            accessibilityLabel = L10n.Design.terminal
            let imageView = UIImageView(image: UIImage(systemName: "terminal"))
            imageView.translatesAutoresizingMaskIntoConstraints = false
            imageView.contentMode = .scaleAspectFit
            imageView.tintColor = theme.textSecondary.uiColor
            imageView.widthAnchor.constraint(equalToConstant: max(size - 4, 1)).isActive = true
            imageView.heightAnchor.constraint(equalToConstant: max(size - 4, 1)).isActive = true
            imageView.isAccessibilityElement = false
            addSubview(imageView)
            NSLayoutConstraint.activate([
                imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
                imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Error line: 16pt danger icon + message (DESIGN.md Inputs).
public final class ShinErrorMessage: UIView {
    var dynCategory: UIContentSizeCategory?
    public let componentTheme: ShinTheme
    public let messageLabel = UILabel()

    public init(theme: ShinTheme, message: String) {
        componentTheme = theme
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = [.staticText]
        accessibilityLabel = message
        let icon = UIImageView(image: UIImage(systemName: "exclamationmark.circle"))
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.contentMode = .scaleAspectFit
        icon.tintColor = theme.error.uiColor
        icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 20).isActive = true
        icon.isAccessibilityElement = false
        addSubview(icon)
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.text = message
        messageLabel.numberOfLines = 0
        messageLabel.font = ShinTypography.font(for: .body)
        messageLabel.textColor = theme.error.uiColor
        messageLabel.isAccessibilityElement = false
        addSubview(messageLabel)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor),
            icon.topAnchor.constraint(equalTo: messageLabel.topAnchor),
            messageLabel.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            messageLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            messageLabel.topAnchor.constraint(equalTo: topAnchor),
            messageLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.dynCategory = self.traitCollection.preferredContentSizeCategory
            self.refreshAppearance()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    public func refreshAppearance() {
        messageLabel.font = ShinTypography.font(for: .body, category: (dynCategory ?? traitCollection.preferredContentSizeCategory))
    }
}

/// Single-line label that shortens paths in the middle (DESIGN.md Typography).
public final class ShinMiddleEllipsisLabel: UILabel {
    var dynCategory: UIContentSizeCategory?
    public let componentTheme: ShinTheme
    public let fullText: String

    public init(theme: ShinTheme, text: String) {
        componentTheme = theme
        fullText = text
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        numberOfLines = 1
        lineBreakMode = .byClipping
        self.text = text
        accessibilityLabel = text
        font = ShinTypography.font(for: .body)
        textColor = theme.text.uiColor
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.dynCategory = self.traitCollection.preferredContentSizeCategory
            self.refreshAppearance()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, let font else { return }
        let shown = ShinMiddleEllipsis.shown(fullText) { candidate in
            (candidate as NSString).size(withAttributes: [.font: font]).width <= bounds.width
        }
        if text != shown { text = shown }
    }

    public func refreshAppearance() {
        font = ShinTypography.font(for: .body, category: (dynCategory ?? traitCollection.preferredContentSizeCategory))
        setNeedsLayout()
    }
}
#endif
