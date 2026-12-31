import CoreGraphics
import Foundation
import ShinFiles
import ShinL10n

/// The part of the crop frame a touch grabs. `move` slides the whole frame.
public enum ImageCropHandle: Sendable, Equatable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, move
}

/// Crop frame geometry, ported from the Dart `screenshot_edit.dart`
/// (`cropHandleAt`, `resizeCropRect`). Frames are in view points; the crop
/// itself is kept in source pixels.
public enum ImageCropGeometry {
    /// Which handle sits at `point` on `frame`. `reach` is half the touch
    /// target: 22 pt gives the 44 pt target, and corners win over edges.
    public static func handle(at point: CGPoint, frame: CGRect, reach: CGFloat = 22) -> ImageCropHandle? {
        func nearX(_ x: CGFloat) -> Bool { abs(point.x - x) <= reach }
        func nearY(_ y: CGFloat) -> Bool { abs(point.y - y) <= reach }
        let spanX = point.x >= frame.minX - reach && point.x <= frame.maxX + reach
        let spanY = point.y >= frame.minY - reach && point.y <= frame.maxY + reach
        if nearX(frame.minX), nearY(frame.minY) { return .topLeft }
        if nearX(frame.maxX), nearY(frame.minY) { return .topRight }
        if nearX(frame.maxX), nearY(frame.maxY) { return .bottomRight }
        if nearX(frame.minX), nearY(frame.maxY) { return .bottomLeft }
        if nearY(frame.minY), spanX { return .top }
        if nearY(frame.maxY), spanX { return .bottom }
        if nearX(frame.minX), spanY { return .left }
        if nearX(frame.maxX), spanY { return .right }
        return frame.contains(point) ? .move : nil
    }

    /// One crop drag: resize the grabbed edge or corner, or slide the whole
    /// `rect`, always inside `bounds` and never thinner than `minSize`.
    public static func resize(
        _ rect: CGRect, handle: ImageCropHandle, delta: CGPoint, bounds: CGSize, minSize: CGFloat = 44
    ) -> CGRect {
        func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { min(max(value, low), high) }
        if handle == .move {
            let dx = clamp(delta.x, -rect.minX, bounds.width - rect.maxX)
            let dy = clamp(delta.y, -rect.minY, bounds.height - rect.maxY)
            return rect.offsetBy(dx: dx, dy: dy)
        }
        let minWidth = min(minSize, bounds.width)
        let minHeight = min(minSize, bounds.height)
        var left = rect.minX, top = rect.minY, right = rect.maxX, bottom = rect.maxY
        let movesLeft = [.left, .topLeft, .bottomLeft].contains(handle)
        let movesRight = [.right, .topRight, .bottomRight].contains(handle)
        let movesTop = [.top, .topLeft, .topRight].contains(handle)
        let movesBottom = [.bottom, .bottomLeft, .bottomRight].contains(handle)
        if movesLeft { left = clamp(left + delta.x, 0, max(0, right - minWidth)) }
        if movesRight { right = clamp(right + delta.x, min(bounds.width, left + minWidth), bounds.width) }
        if movesTop { top = clamp(top + delta.y, 0, max(0, bottom - minHeight)) }
        if movesBottom { bottom = clamp(bottom + delta.y, min(bounds.height, top + minHeight), bounds.height) }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// Where a source-pixel rect lands on an image shown at `display` points.
    public static func displayRect(_ rect: CGRect, source: CGSize, display: CGSize) -> CGRect {
        guard source.width > 0, source.height > 0 else { return .zero }
        let sx = display.width / source.width, sy = display.height / source.height
        return CGRect(x: rect.minX * sx, y: rect.minY * sy, width: rect.width * sx, height: rect.height * sy)
    }

    /// The inverse: a frame dragged on screen, as whole source pixels inside the photo.
    public static func sourceRect(_ rect: CGRect, source: CGSize, display: CGSize) -> CGRect {
        guard display.width > 0, display.height > 0 else { return .zero }
        let sx = source.width / display.width, sy = source.height / display.height
        let left = min(max((rect.minX * sx).rounded(), 0), source.width - 1)
        let top = min(max((rect.minY * sy).rounded(), 0), source.height - 1)
        let right = min(max((rect.maxX * sx).rounded(), left + 1), source.width)
        let bottom = min(max((rect.maxY * sy).rounded(), top + 1), source.height)
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

/// What "Edit an image" accepts and what it hands back.
public enum ImageEditRules {
    public static let maximumBytes = 16 * 1024 * 1024
    public static let maximumPixels = 8_000_000
    public static let maximumSide = 8192
    public static var rejectedNotice: String { L10n.Terminal.imageRejected }
    public static var unreadableMessage: String { L10n.Terminal.imageUnreadable }

    /// One still image the editor can open: not a video, not animated, at most 16 MB.
    public static func isEditable(_ input: AttachmentInput) -> Bool {
        if AttachmentMediaRules.isVideo(name: input.name, mimeType: input.mimeType) { return false }
        let mime = input.mimeType?.lowercased()
        let lower = input.name.lowercased()
        if mime == "image/gif" || lower.hasSuffix(".gif") { return false }
        let isImage = mime?.hasPrefix("image/") == true
            || [".jpg", ".jpeg", ".png", ".heic", ".heif", ".webp", ".bmp", ".tif", ".tiff"]
                .contains { lower.hasSuffix($0) }
        return isImage && input.byteCount <= maximumBytes
    }

    /// `IMG_0042.heic` becomes `IMG_0042-edited.png`: the export is always a PNG.
    public static func editedName(for name: String) -> String {
        let base = (name as NSString).deletingPathExtension
        return "\(base.isEmpty ? "image" : base)-edited.png"
    }
}
