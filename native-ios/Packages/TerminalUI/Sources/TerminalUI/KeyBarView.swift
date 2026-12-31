#if os(iOS)
import TerminalCore
import UIKit

/// The key bar, used as the terminal's `inputAccessoryView`: it rides on
/// the keyboard (animation, interactive dismissal) by system behaviour.
/// Solid frame colour (ui_direction UI-3: the terminal's bars are
/// self-drawn, no blur). Keys fire on touch-up; ctrl/alt latch and show a
/// filled selected state (DESIGN: selection is a fill, not an outline).
final class KeyBarView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }

    static let height: CGFloat = 48
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private var buttons: [(KeyBarKey, UIButton)] = []
    private let onKey: (KeyBarKey) -> Void

    init(keys: [KeyBarKey], onKey: @escaping (KeyBarKey) -> Void) {
        self.onKey = onKey
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: Self.height), inputViewStyle: .default)
        allowsSelfSizing = true
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = UIColor(red: 0x1F / 255, green: 0x23 / 255, blue: 0x2B / 255, alpha: 1)
        accessibilityIdentifier = "terminal-key-bar"

        scroll.showsHorizontalScrollIndicator = true
        scroll.alwaysBounceHorizontal = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        stack.axis = .horizontal
        stack.spacing = CGFloat(KeyBarLayout.spacing)
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            scroll.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: CGFloat(KeyBarLayout.edgePadding)),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -CGFloat(KeyBarLayout.edgePadding)),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])
        setKeys(keys)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: Self.height)
    }

    func setKeys(_ keys: [KeyBarKey]) {
        guard keys != buttons.map(\.0) else { return }
        buttons.forEach { $0.1.removeFromSuperview() }
        buttons = keys.map { key in
            var config = UIButton.Configuration.plain()
            config.title = key.title
            config.baseForegroundColor = UIColor(white: 0.92, alpha: 1)
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = UIFont.monospacedSystemFont(ofSize: 15, weight: .medium)
                return attributes
            }
            let button = UIButton(configuration: config)
            button.accessibilityLabel = key.accessibilityLabel
            button.accessibilityIdentifier = "terminal-key-\(key.title)"
            button.translatesAutoresizingMaskIntoConstraints = false
            // Fixed width from KeyBarLayout (SP-16 item 3): the stack
            // must not compress buttons to fit the frame, or the last
            // key is cut off instead of scrolling into reach.
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: CGFloat(KeyBarLayout.buttonWidth(for: key))),
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
            ])
            button.addAction(UIAction { [weak self] _ in self?.onKey(key) }, for: .touchUpInside)
            stack.addArrangedSubview(button)
            return (key, button)
        }
    }

    func setLatched(_ mods: KeyMods) {
        for (key, button) in buttons {
            let latched: Bool
            switch key {
            case .ctrl: latched = mods.contains(.control)
            case .alt: latched = mods.contains(.alt)
            default: continue
            }
            var config = button.configuration ?? .plain()
            config.background.backgroundColor = latched ? UIColor(white: 1, alpha: 0.14) : .clear
            config.background.cornerRadius = 8
            button.configuration = config
            button.isSelected = latched
            button.accessibilityTraits = latched ? [.button, .selected] : [.button]
        }
    }
}
#endif
