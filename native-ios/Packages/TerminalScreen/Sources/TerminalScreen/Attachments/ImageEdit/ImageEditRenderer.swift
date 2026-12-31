#if canImport(UIKit)
import ImageIO
import PencilKit
import UIKit

public enum ImageEditError: Error, Equatable {
    case unreadable
    case tooLarge
    case tooManyPixels
    case invalidCrop
    case exportFailed
}

/// A decoded still image, upright, one point per source pixel.
public struct ImageEditSource {
    public let image: UIImage
    public var pixelSize: CGSize { image.size }
}

/// One editor state: the exported region and every markup in source pixels.
/// Crop, freehand Draw, Cover, Arrow and Box share this one undo history.
public struct ImageEditState: Equatable {
    public var crop: CGRect
    public var drawing: PKDrawing
    /// Opaque redaction rectangles (#773).
    public var covers: [CGRect]
    public var arrows: [ImageEditArrow]
    public var boxes: [ImageEditBox]

    public init(
        crop: CGRect, drawing: PKDrawing = PKDrawing(),
        covers: [CGRect] = [], arrows: [ImageEditArrow] = [], boxes: [ImageEditBox] = []
    ) {
        self.crop = crop
        self.drawing = drawing
        self.covers = covers
        self.arrows = arrows
        self.boxes = boxes
    }

    /// A copy with some fields replaced, so an edit keeps every other markup step.
    public func with(
        crop: CGRect? = nil, drawing: PKDrawing? = nil,
        covers: [CGRect]? = nil, arrows: [ImageEditArrow]? = nil, boxes: [ImageEditBox]? = nil
    ) -> ImageEditState {
        ImageEditState(
            crop: crop ?? self.crop, drawing: drawing ?? self.drawing,
            covers: covers ?? self.covers, arrows: arrows ?? self.arrows, boxes: boxes ?? self.boxes)
    }
}

/// Decodes the picked image within the editor's limits and flattens crop and
/// markup into a PNG. Ported from the Dart `decodeScreenshot` / `ScreenshotEdit.export`.
public enum ImageEditRenderer {
    /// The markup colour: system red as Light resolves it, so a Dark editor exports the same pixels.
    public static let markupColor = UIColor.systemRed.resolvedColor(
        with: UITraitCollection(userInterfaceStyle: .light))

    public static func decode(_ data: Data) throws -> ImageEditSource {
        guard !data.isEmpty else { throw ImageEditError.unreadable }
        guard data.count <= ImageEditRules.maximumBytes else { throw ImageEditError.tooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0
        else { throw ImageEditError.unreadable }
        // Checked from the header, before any pixel is decoded.
        guard width * height <= ImageEditRules.maximumPixels,
              width <= ImageEditRules.maximumSide, height <= ImageEditRules.maximumSide
        else { throw ImageEditError.tooManyPixels }
        guard let decoded = UIImage(data: data), let cgImage = decoded.cgImage else {
            throw ImageEditError.unreadable
        }
        // Upright at one point per pixel: crop and markup coordinates are then plain source pixels.
        let oriented = UIImage(cgImage: cgImage, scale: 1, orientation: decoded.imageOrientation)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let upright = UIGraphicsImageRenderer(size: oriented.size, format: format).image { _ in
            oriented.draw(in: CGRect(origin: .zero, size: oriented.size))
        }
        return ImageEditSource(image: upright)
    }

    /// The PNG of `state`: the crop region with the freehand drawing, Arrow/Box markup and opaque Cover
    /// redaction flattened into it, all in source pixels.
    public static func export(_ source: ImageEditSource, state: ImageEditState) throws -> Data {
        try export(
            source, crop: state.crop, drawing: state.drawing,
            covers: state.covers, arrows: state.arrows, boxes: state.boxes)
    }

    /// The PNG of `crop` (source pixels) with `drawing`, covers, arrows and boxes (source pixels) flattened into it.
    public static func export(
        _ source: ImageEditSource, crop: CGRect, drawing: PKDrawing,
        covers: [CGRect] = [], arrows: [ImageEditArrow] = [], boxes: [ImageEditBox] = []
    ) throws -> Data {
        let bounds = CGRect(origin: .zero, size: source.pixelSize)
        guard !crop.isNull, !crop.isInfinite, crop.width >= 1, crop.height >= 1,
              crop.minX.isFinite, crop.minY.isFinite, bounds.contains(crop)
        else { throw ImageEditError.invalidCrop }
        let size = CGSize(width: crop.width.rounded(.up), height: crop.height.rounded(.up))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        var markup: UIImage?
        if !drawing.strokes.isEmpty {
            // PencilKit adapts ink colours to the appearance: always export as drawn in Light.
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                markup = drawing.image(from: CGRect(origin: crop.origin, size: size), scale: 1)
            }
        }
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            source.image.draw(at: CGPoint(x: -crop.minX, y: -crop.minY))
            // All markup is dragged in source pixels; the export is shifted to the crop origin. Arrows and boxes
            // go under the freehand drawing, and the opaque covers go last so they always hide the pixels below.
            let cg = context.cgContext
            cg.saveGState()
            cg.translateBy(x: -crop.minX, y: -crop.minY)
            ImageEditShapeDrawing.draw(arrows: arrows, boxes: boxes, in: cg)
            cg.restoreGState()
            markup?.draw(in: CGRect(origin: .zero, size: size))
            cg.saveGState()
            cg.translateBy(x: -crop.minX, y: -crop.minY)
            ImageEditShapeDrawing.draw(covers: covers, in: cg)
            cg.restoreGState()
        }
        guard !data.isEmpty else { throw ImageEditError.exportFailed }
        return data
    }

    /// A pen stroke through `points` (any coordinate space), `width` wide.
    public static func stroke(through points: [CGPoint], width: CGFloat) -> PKStroke {
        var path: [CGPoint] = []
        for (index, point) in points.enumerated() {
            guard index > 0 else { path.append(point); continue }
            let previous = points[index - 1]
            let steps = max(2, Int(hypot(point.x - previous.x, point.y - previous.y) / max(width, 1)))
            for step in 1 ... steps {
                let t = CGFloat(step) / CGFloat(steps)
                path.append(CGPoint(x: previous.x + (point.x - previous.x) * t,
                                    y: previous.y + (point.y - previous.y) * t))
            }
        }
        let controls = path.enumerated().map { index, location in
            PKStrokePoint(
                location: location, timeOffset: TimeInterval(index) * 0.01,
                size: CGSize(width: width, height: width), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(
            ink: PKInk(.pen, color: markupColor),
            path: PKStrokePath(controlPoints: controls, creationDate: Date()))
    }
}
#endif
