#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

/// The Draw pen controls (#776): ink colour swatches over a stroke-width segment. D3 monochrome-clean — the
/// selected swatch gets an `app-text` ring like the system Markup halo, never a brand colour. Every choice is a
/// 44 pt touch target; the colour itself is a 28 pt dot with a hairline so Black reads on Dark and White on Light.
/// A stack itself, so the editor's bar gets its fitted height and the rows never overlap.
@MainActor
public final class ImageInkPickerView: UIStackView {
    public let colorButtons: [UIButton]
    public let widthControl: SheetSegmentedControl
    public private(set) var selectedInk: ImageEditInk = .red
    public private(set) var selectedWidth: ImageEditLineWidth = .medium
    public var onInkChange: ((ImageEditInk) -> Void)?
    public var onWidthChange: ((ImageEditLineWidth) -> Void)?

    /// The editor disables the whole picker for an unreadable image.
    public var isEnabled = true {
        didSet {
            for button in colorButtons { button.isEnabled = isEnabled }
            widthControl.isEnabled = isEnabled
            alpha = isEnabled ? 1 : 0.4
        }
    }

    private let componentTheme: ShinTheme
    private let colorsRow = UIStackView()
    private let dots: [UIView]
    private let rings: [UIView]

    public init(theme: ShinTheme) {
        componentTheme = theme
        var buttons: [UIButton] = []
        var dots: [UIView] = []
        var rings: [UIView] = []
        for ink in ImageEditInk.allCases {
            let (button, dot, ring) = Self.makeSwatch(theme: theme, ink: ink)
            buttons.append(button)
            dots.append(dot)
            rings.append(ring)
        }
        colorButtons = buttons
        self.dots = dots
        self.rings = rings
        widthControl = SheetSegmentedControl(
            theme: theme, items: ImageEditLineWidth.allCases.map(\.title))
        super.init(frame: .zero)
        axis = .vertical
        alignment = .fill
        spacing = CGFloat(ShinSpacing.sm)

        colorsRow.axis = .horizontal
        colorsRow.alignment = .center
        colorsRow.spacing = CGFloat(ShinSpacing.sm)
        for (index, button) in colorButtons.enumerated() {
            let ink = ImageEditInk.allCases[index]
            colorsRow.addArrangedSubview(button)
            button.addAction(UIAction { [weak self] _ in
                self?.select(ink: ink, notify: true)
            }, for: .touchUpInside)
        }
        // The swatches stay left-aligned; a spacer takes the rest of the row.
        colorsRow.addArrangedSubview(UIView())

        widthControl.accessibilityIdentifier = "image-editor.ink-width"
        widthControl.accessibilityLabel = L10n.Terminal.strokeWidth
        widthControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let index = widthControl.selectedSegmentIndex
            guard ImageEditLineWidth.allCases.indices.contains(index) else { return }
            select(width: ImageEditLineWidth.allCases[index], notify: true)
        }, for: .valueChanged)

        addArrangedSubview(colorsRow)
        addArrangedSubview(widthControl)
        applySelection()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    /// A transparent 44 pt target with a centred colour dot and, hidden until selected, a circular ring around it.
    private static func makeSwatch(
        theme: ShinTheme, ink: ImageEditInk
    ) -> (button: UIButton, dot: UIView, ring: UIView) {
        let button = UIButton(type: .custom)
        button.backgroundColor = .clear
        button.accessibilityIdentifier = "image-editor.ink.\(ink.rawValue)"
        button.accessibilityLabel = ink.title
        button.isAccessibilityElement = true
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: CGFloat(ShinHitSize.touch)),
            button.heightAnchor.constraint(equalToConstant: CGFloat(ShinHitSize.touch)),
        ])

        let dot = UIView()
        dot.isUserInteractionEnabled = false
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.backgroundColor = ink.color
        dot.layer.cornerCurve = .circular
        dot.layer.borderWidth = 0.5
        dot.layer.borderColor = theme.hairline.uiColor.cgColor
        button.addSubview(dot)

        let ring = UIView()
        ring.isUserInteractionEnabled = false
        ring.translatesAutoresizingMaskIntoConstraints = false
        ring.backgroundColor = .clear
        ring.layer.cornerCurve = .circular
        ring.layer.borderWidth = 2
        ring.layer.borderColor = theme.text.uiColor.cgColor
        ring.isHidden = true
        button.addSubview(ring)

        NSLayoutConstraint.activate([
            dot.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            dot.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 28),
            dot.heightAnchor.constraint(equalToConstant: 28),
            ring.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            ring.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            ring.widthAnchor.constraint(equalToConstant: 36),
            ring.heightAnchor.constraint(equalToConstant: 36),
        ])
        return (button, dot, ring)
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        // Perfect circles, never a continuous squircle that clips a 3 pt ring flat (round 1 review).
        for dot in dots { dot.layer.cornerRadius = min(CGFloat(ShinRadius.pill), dot.bounds.height / 2) }
        for ring in rings { ring.layer.cornerRadius = min(CGFloat(ShinRadius.pill), ring.bounds.height / 2) }
    }

    public func set(ink: ImageEditInk) {
        select(ink: ink, notify: false)
    }

    public func set(width: ImageEditLineWidth) {
        select(width: width, notify: false)
    }

    public func refreshFont(for category: UIContentSizeCategory) {
        widthControl.refreshFont(for: category)
    }

    private func select(ink: ImageEditInk, notify: Bool) {
        selectedInk = ink
        applySelection()
        if notify { onInkChange?(ink) }
    }

    private func select(width: ImageEditLineWidth, notify: Bool) {
        selectedWidth = width
        if let index = ImageEditLineWidth.allCases.firstIndex(of: width) {
            widthControl.selectedSegmentIndex = index
        }
        if notify { onWidthChange?(width) }
    }

    /// The selected swatch shows the 36 pt halo; the others keep only the dot's hairline.
    private func applySelection() {
        for (index, button) in colorButtons.enumerated() {
            let selected = ImageEditInk.allCases[index] == selectedInk
            rings[index].isHidden = !selected
            button.accessibilityTraits = selected ? [.button, .selected] : .button
        }
        if let index = ImageEditLineWidth.allCases.firstIndex(of: selectedWidth) {
            widthControl.selectedSegmentIndex = index
        }
    }
}
#endif
