#if canImport(UIKit)
import CoreGraphics
import ShinL10n
import UIKit

/// The pen ink choices (#776): red (the old single pen), black, white and amber. Colours are resolved as Light, so
/// the exported PNG is the same in both app appearances. Amber is the design token warning hue's system family.
public enum ImageEditInk: String, CaseIterable, Sendable {
    case red
    case black
    case white
    case amber

    public var title: String {
        switch self {
        case .red: return L10n.Terminal.inkRed
        case .black: return L10n.Terminal.inkBlack
        case .white: return L10n.Terminal.inkWhite
        case .amber: return L10n.Terminal.inkAmber
        }
    }

    public var color: UIColor {
        let base: UIColor
        switch self {
        case .red: base = .systemRed
        case .black: base = .black
        case .white: base = .white
        case .amber: base = .systemOrange
        }
        return base.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
    }
}

/// The pen stroke widths (#776), in display points. The editor scales a width into source pixels for the state.
public enum ImageEditLineWidth: String, CaseIterable, Sendable {
    case thin
    case medium
    case thick

    public var title: String {
        switch self {
        case .thin: return L10n.Terminal.strokeThin
        case .medium: return L10n.Terminal.strokeMedium
        case .thick: return L10n.Terminal.strokeThick
        }
    }

    public var points: CGFloat {
        switch self {
        case .thin: return 3
        case .medium: return 6
        case .thick: return 12
        }
    }
}

/// An arrow markup in source pixels: a line with a V head at `end`.
public struct ImageEditArrow: Equatable, Sendable {
    public var start: CGPoint
    public var end: CGPoint
    public var ink: ImageEditInk
    public var width: CGFloat

    public init(start: CGPoint, end: CGPoint, ink: ImageEditInk, width: CGFloat) {
        self.start = start
        self.end = end
        self.ink = ink
        self.width = width
    }
}

/// A rectangle outline markup in source pixels.
public struct ImageEditBox: Equatable, Sendable {
    public var rect: CGRect
    public var ink: ImageEditInk
    public var width: CGFloat

    public init(rect: CGRect, ink: ImageEditInk, width: CGFloat) {
        self.rect = rect
        self.ink = ink
        self.width = width
    }
}

/// The markup drawing shared by the export (source pixels) and the on-screen overlay (display points), so what the
/// user drags is what the PNG gets.
public enum ImageEditShapeDrawing {
    /// The opaque cover fill: real redaction, not translucent ink. The source pixels under it cannot be read back.
    public static let coverColor = UIColor.black

    /// Arrow and Box markup (no covers); the freehand PencilKit drawing goes between this and the covers.
    public static func draw(arrows: [ImageEditArrow], boxes: [ImageEditBox], in context: CGContext) {
        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for box in boxes {
            context.setStrokeColor(box.ink.color.cgColor)
            context.setLineWidth(box.width)
            // The outline sits inside the dragged rect.
            context.stroke(box.rect.insetBy(dx: box.width / 2, dy: box.width / 2))
        }
        for arrow in arrows {
            context.setStrokeColor(arrow.ink.color.cgColor)
            context.setLineWidth(arrow.width)
            let angle = atan2(arrow.end.y - arrow.start.y, arrow.end.x - arrow.start.x)
            let head = max(arrow.width * 4, 12)
            let spread = CGFloat.pi / 7
            context.move(to: arrow.start)
            context.addLine(to: arrow.end)
            for side in [angle - spread, angle + spread] {
                context.move(to: arrow.end)
                context.addLine(to: CGPoint(
                    x: arrow.end.x - head * cos(side), y: arrow.end.y - head * sin(side)))
            }
            context.strokePath()
        }
        context.restoreGState()
    }

    /// The opaque cover fills. Drawn last everywhere, so a cover hides the source, an arrow/box and any freehand
    /// drawing under it in the export.
    public static func draw(covers: [CGRect], in context: CGContext) {
        context.saveGState()
        for cover in covers {
            // `integral` covers whole pixels, so nothing of the source shows at the edges.
            context.setFillColor(coverColor.cgColor)
            context.fill(cover.integral)
        }
        context.restoreGState()
    }

    /// Arrows and boxes, then covers on top (the on-screen layer has no PencilKit drawing underneath).
    public static func draw(
        covers: [CGRect], arrows: [ImageEditArrow], boxes: [ImageEditBox], in context: CGContext
    ) {
        draw(arrows: arrows, boxes: boxes, in: context)
        draw(covers: covers, in: context)
    }
}
#endif
