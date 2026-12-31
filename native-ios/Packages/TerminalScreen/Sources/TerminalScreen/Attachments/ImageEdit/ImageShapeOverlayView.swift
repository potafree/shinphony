#if canImport(UIKit)
import UIKit

/// A shape being dragged, in this view's (display) coordinates.
public enum ImageEditShapePreview: Equatable {
    case cover(CGRect)
    case arrow(start: CGPoint, end: CGPoint, ink: ImageEditInk, width: CGFloat)
    case box(CGRect, ink: ImageEditInk, width: CGFloat)
}

/// The markup layer of the image editor for Cover / Arrow / Box: committed shapes and the one being dragged, in
/// display points over the image. Drawing goes through `ImageEditShapeDrawing`, so the cover is drawn opaque here
/// exactly as it is exported. Crop keeps its own overlay; this one never takes crops.
@MainActor
public final class ImageShapeOverlayView: UIView {
    public var covers: [CGRect] = [] { didSet { setNeedsDisplay() } }
    public var arrows: [ImageEditArrow] = [] { didSet { setNeedsDisplay() } }
    public var boxes: [ImageEditBox] = [] { didSet { setNeedsDisplay() } }
    /// The shape under the finger, drawn live on top of the committed ones.
    public var preview: ImageEditShapePreview? { didSet { setNeedsDisplay() } }

    public init() {
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        clipsToBounds = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityIdentifier = "image-editor.shapes"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override public func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        var covers = covers
        var arrows = arrows
        var boxes = boxes
        switch preview {
        case let .cover(rect):
            covers.append(rect)
        case let .arrow(start, end, ink, width):
            arrows.append(ImageEditArrow(start: start, end: end, ink: ink, width: width))
        case let .box(rect, ink, width):
            boxes.append(ImageEditBox(rect: rect, ink: ink, width: width))
        case nil:
            break
        }
        ImageEditShapeDrawing.draw(covers: covers, arrows: arrows, boxes: boxes, in: context)
    }
}
#endif
