#if canImport(UIKit)
import ShinDesign
import UIKit

/// The editor's tool switch keeps its own full-width row. With five tools (Crop…Box) the titles would be cut at
/// accessibility sizes, so the control grows to its natural width and this host scrolls it sideways instead of
/// clipping a segment (the same pattern as `ServerSegmentedScrollHost`).
@MainActor
final class ImageToolScrollHost: UIView {
    let control: SheetSegmentedControl
    private let scroll = UIScrollView()
    private var requiredWidth: NSLayoutConstraint!
    private var lastFitWidth: CGFloat = -1

    init(control: SheetSegmentedControl) {
        self.control = control
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = false
        scroll.isDirectionalLockEnabled = true
        addSubview(scroll)
        scroll.addSubview(control)
        requiredWidth = control.widthAnchor.constraint(greaterThanOrEqualToConstant: 0)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            control.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            control.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            control.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            control.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            control.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            control.widthAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor),
            // The host is a plain view in a stack, so it takes the control's height as its own.
            heightAnchor.constraint(equalTo: control.heightAnchor),
            requiredWidth,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        fit(in: bounds.width)
    }

    /// Sizes the segments for `width`: equal when every title fits, title-wide (and scrollable) when it does not.
    func fit(in width: CGFloat) {
        guard width > 0, width != lastFitWidth else { return }
        lastFitWidth = width
        control.fitTitles(in: width)
        let needed = control.naturalWidth() + 2
        if abs(requiredWidth.constant - needed) > 0.5 { requiredWidth.constant = needed }
    }
}
#endif
