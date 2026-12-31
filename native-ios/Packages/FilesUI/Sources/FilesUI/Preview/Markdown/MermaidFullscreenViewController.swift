#if canImport(UIKit)
import ShinDesign
import ShinL10n
import ShinMarkdown
import UIKit

/// A full-screen Mermaid viewer: pinch to zoom from 0.5x to 4x, double-tap to toggle 1x and 2.2x, Copy and Done.
final class MermaidFullscreenViewController: UIViewController, UIScrollViewDelegate {
    static let doubleTapScale: CGFloat = 2.2
    static let maxBackingScale: CGFloat = 8
    static let maxBackingPixels: CGFloat = 16_000_000

    let source: String
    let theme: ShinTheme
    let scrollView = UIScrollView()
    let diagramView: MermaidDiagramView
    let titleLabel = UILabel()
    let copyButton: ShinIconButton
    let doneButton: ShinTextAction
    var copyText: (String) -> Void = { UIPasteboard.general.string = $0 }
    private let divider = UIView()
    private var dividerHeight: NSLayoutConstraint?
    private var laidOutSize = CGSize.zero

    init(source: String, diagram: MermaidDiagram, theme: ShinTheme) {
        self.source = source
        self.theme = theme
        diagramView = MermaidDiagramView(theme: theme)
        copyButton = ShinIconButton(theme: theme, systemImage: "doc.on.doc", label: L10n.Common.copy)
        doneButton = ShinTextAction(theme: theme, title: L10n.Common.done, confirm: true)
        super.init(nibName: nil, bundle: nil)
        diagramView.diagram = diagram
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.raised.uiColor
        view.accessibilityIdentifier = "preview.markdown.mermaid.fullscreen"
        titleLabel.text = "Mermaid"
        titleLabel.textColor = theme.text.uiColor
        titleLabel.font = ShinTypography.font(for: .headline, category: traitCollection.preferredContentSizeCategory)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.accessibilityTraits = .header
        copyButton.onTap = { [weak self] in
            guard let self else { return }
            self.copyText(self.source)
        }
        copyButton.accessibilityIdentifier = "preview.markdown.mermaid.fullscreen.copy"
        doneButton.onTap = { [weak self] in self?.dismiss(animated: true) }
        doneButton.accessibilityIdentifier = "preview.markdown.mermaid.fullscreen.done"
        for button in [copyButton, doneButton] as [UIView] {
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bar = UIStackView(arrangedSubviews: [titleLabel, UIView(), copyButton, doneButton])
        bar.axis = .horizontal
        bar.alignment = .center
        bar.spacing = CGFloat(ShinSpacing.xs)
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        divider.backgroundColor = theme.hairline.uiColor
        divider.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(divider)

        scrollView.delegate = self
        scrollView.minimumZoomScale = 0.5
        scrollView.maximumZoomScale = 4.0
        scrollView.bouncesZoom = true
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.accessibilityIdentifier = "preview.markdown.mermaid.fullscreen.scroll"
        view.addSubview(scrollView)
        diagramView.frame = CGRect(origin: .zero, size: diagramView.naturalSize)
        scrollView.addSubview(diagramView)
        scrollView.contentSize = diagramView.naturalSize
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        diagramView.addGestureRecognizer(doubleTap)

        let height = divider.heightAnchor.constraint(equalToConstant: 0.5)
        dividerHeight = height
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: guide.topAnchor, constant: ShinSpacing.xs),
            bar.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: ShinSpacing.lg),
            bar.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -ShinSpacing.sm),
            divider.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: ShinSpacing.xs),
            divider.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            height,
            scrollView.topAnchor.constraint(equalTo: divider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        dividerHeight?.constant = 1 / max(1, traitCollection.displayScale)
        titleLabel.font = ShinTypography.font(for: .headline, category: traitCollection.preferredContentSizeCategory)
        copyButton.applyContentSizeCategory(traitCollection.preferredContentSizeCategory)
        doneButton.applyContentSizeCategory(traitCollection.preferredContentSizeCategory)
        guard scrollView.bounds.size != laidOutSize, scrollView.bounds.width > 0 else { return }
        laidOutSize = scrollView.bounds.size
        scrollView.setZoomScale(fitScale, animated: false)
        centerDiagram()
    }

    /// The zoom that shows the whole diagram, never above 1x and never below the minimum.
    var fitScale: CGFloat {
        let natural = diagramView.naturalSize
        guard natural.width > 0, natural.height > 0, scrollView.bounds.width > 0 else { return 1 }
        let inset = CGFloat(2 * ShinSpacing.lg)
        let fit = min((scrollView.bounds.width - inset) / natural.width, (scrollView.bounds.height - inset) / natural.height)
        return min(1, max(scrollView.minimumZoomScale, fit))
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { diagramView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerDiagram()
        if !scrollView.isZooming { updateBackingScale() }
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        updateBackingScale()
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        toggleZoom(at: gesture.location(in: diagramView))
    }

    /// Double-tap: zoom to 2.2x around `point` (diagram coordinates), or back to 1x when already zoomed in.
    func toggleZoom(at point: CGPoint) {
        if scrollView.zoomScale > 1.01 {
            scrollView.setZoomScale(1, animated: false)
        } else {
            let scale = Self.doubleTapScale
            let size = CGSize(width: scrollView.bounds.width / scale, height: scrollView.bounds.height / scale)
            let target = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
            scrollView.zoom(to: target, animated: false)
            scrollView.setZoomScale(scale, animated: false)
        }
        centerDiagram()
        updateBackingScale()
    }

    private func centerDiagram() {
        let content = diagramView.frame.size
        let x = max(0, (scrollView.bounds.width - content.width) / 2)
        let y = max(0, (scrollView.bounds.height - content.height) / 2)
        scrollView.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    private func updateBackingScale() {
        let screen = max(1, traitCollection.displayScale)
        let natural = diagramView.naturalSize
        let area = max(1, natural.width * natural.height)
        let budget = (Self.maxBackingPixels / area).squareRoot()
        let scale = max(1, min(Self.maxBackingScale, budget, screen * max(1, scrollView.zoomScale)))
        guard abs(diagramView.contentScaleFactor - scale) > 0.01 else { return }
        diagramView.contentScaleFactor = scale
        diagramView.setNeedsDisplay()
    }
}
#endif
