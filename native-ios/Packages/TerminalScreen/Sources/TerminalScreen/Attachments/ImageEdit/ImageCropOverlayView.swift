#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

/// The crop frame over the image: dims what is cut away and, while cropping,
/// draws the frame with corner handles. Touches reach 22 pt past the image so
/// a handle on the photo's edge is still a 44 pt target.
@MainActor
public final class ImageCropOverlayView: UIView {
    /// The crop frame in this view's coordinates.
    public var cropFrame: CGRect = .zero { didSet { setNeedsDisplay() } }
    /// Crop tool: the frame and its handles are drawn and can be dragged.
    public var showsHandles = true { didSet { setNeedsDisplay() } }

    public init() {
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        clipsToBounds = false
        isAccessibilityElement = true
        accessibilityIdentifier = "image-editor.crop-frame"
        accessibilityLabel = L10n.Terminal.cropFrame
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override public func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -22, dy: -22).contains(point)
    }

    override public func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), !cropFrame.isEmpty else { return }
        // Outside the crop: dimmed (even-odd fill of the bounds minus the frame).
        context.saveGState()
        context.addRect(bounds)
        context.addRect(cropFrame)
        context.setFillColor(UIColor.black.withAlphaComponent(showsHandles ? 0.55 : 0.4).cgColor)
        context.fillPath(using: .evenOdd)
        context.restoreGState()
        guard showsHandles else { return }

        context.setStrokeColor(UIColor.white.cgColor)
        context.setLineWidth(1)
        context.stroke(cropFrame.insetBy(dx: 0.5, dy: 0.5))
        // Thirds, like the system photo crop.
        context.setStrokeColor(UIColor.white.withAlphaComponent(0.35).cgColor)
        context.setLineWidth(0.5)
        for index in 1 ... 2 {
            let x = cropFrame.minX + cropFrame.width * CGFloat(index) / 3
            let y = cropFrame.minY + cropFrame.height * CGFloat(index) / 3
            context.move(to: CGPoint(x: x, y: cropFrame.minY)); context.addLine(to: CGPoint(x: x, y: cropFrame.maxY))
            context.move(to: CGPoint(x: cropFrame.minX, y: y)); context.addLine(to: CGPoint(x: cropFrame.maxX, y: y))
        }
        context.strokePath()
        // Corner handles.
        let length = min(20, cropFrame.width / 3, cropFrame.height / 3)
        context.setStrokeColor(UIColor.white.cgColor)
        context.setLineWidth(3)
        context.setLineCap(.square)
        let inset = cropFrame.insetBy(dx: 1.5, dy: 1.5)
        for (corner, dx, dy) in [
            (CGPoint(x: inset.minX, y: inset.minY), 1.0, 1.0), (CGPoint(x: inset.maxX, y: inset.minY), -1.0, 1.0),
            (CGPoint(x: inset.maxX, y: inset.maxY), -1.0, -1.0), (CGPoint(x: inset.minX, y: inset.maxY), 1.0, -1.0)
        ] {
            context.move(to: CGPoint(x: corner.x + CGFloat(dx) * length, y: corner.y))
            context.addLine(to: corner)
            context.addLine(to: CGPoint(x: corner.x, y: corner.y + CGFloat(dy) * length))
        }
        context.strokePath()
    }
}
#endif
