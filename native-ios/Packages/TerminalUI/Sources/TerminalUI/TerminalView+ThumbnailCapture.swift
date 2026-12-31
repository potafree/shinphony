#if os(iOS)
import CoreGraphics
import Metal
import QuartzCore
import TerminalCore
import TerminalRenderer
import UIKit
import os

/// Offscreen, race-free session thumbnails for the Home cards (TF-234,
/// section 3.3). The capture is serialized on the view's own `RenderLoop`
/// queue, so it reuses the renderer's live glyph atlas and row cache and
/// never touches the terminal off the main thread.
extension TerminalView {
    // MARK: Geometry

    /// The 16:10 window of a `rows`-high grid that shows the active content,
    /// in normalized UV coordinates (origin top-left), or nil for a blank
    /// screen. Anchoring the window's bottom to the last content row (or the
    /// cursor) keeps a half-filled screen's text in view instead of cropping
    /// to a black rectangle at the bottom (TF-234, item 3C).
    public static func activeContentUVRect(rows: Int, cols: Int, cellWidth: Int, cellHeight: Int,
                                           lastContentRow: Int?, cursorRow: Int?) -> CGRect? {
        guard rows > 0, cols > 0, cellWidth > 0, cellHeight > 0 else { return nil }
        // No text means no preview: a lone cursor on an empty screen would
        // otherwise produce a black thumbnail (TF-234, item 3C).
        guard let lastContentRow else { return nil }
        let anchorRow = max(lastContentRow, cursorRow ?? 0)
        let fullW = Double(cols * cellWidth)
        let fullH = Double(rows * cellHeight)
        guard fullW > 0, fullH > 0 else { return nil }
        let cropH = min(fullH, (fullW * 10.0 / 16.0).rounded())
        // The window's bottom sits just past the anchored row's baseline.
        let bottomPx = min(fullH, (Double(anchorRow) + 1.5) * Double(cellHeight))
        let cropY = max(0, bottomPx - cropH)
        return CGRect(x: 0, y: cropY / fullH, width: 1, height: cropH / fullH)
    }

    /// The bottom-most viewport row that has text, or nil when the grid is
    /// blank. Reads the terminal on the main thread; never consumes the
    /// render state's dirty rows.
    func lastContentRowInViewport() -> Int? {
        var last: Int?
        for row in 0 ..< terminal.rows {
            if let text = try? terminal.visibleRowText(row), !text.trimmingCharacters(in: .whitespaces).isEmpty {
                last = row
            }
        }
        return last
    }

    /// The cursor's viewport row when it is visible, else nil.
    func cursorViewportRow() -> Int? {
        guard terminal.mode(DecMode.cursorVisible) else { return nil }
        let row = terminal.cursorScreenRow - terminal.scrollbar().offset
        return row >= 0 && row < terminal.rows ? row : nil
    }

    // MARK: Capture

    /// Renders the active-content window on the render queue and hands back
    /// the image and, by default, a 0.85 JPEG. Reads the terminal on the
    /// main thread; `completion` runs on a `.utility` queue, so a bounded
    /// synchronous caller can wait without pumping a run loop. A blank
    /// screen, an unhosted view or a zero-sized view calls back `(nil, nil)`.
    func renderThumbnail(targetSize: CGSize, jpegQuality: CGFloat, encodeJPEG: Bool,
                         completion: @escaping (UIImage?, Data?) -> Void) {
        guard bounds.width >= 1, bounds.height >= 1, let loop = renderLoop else {
            DispatchQueue.global(qos: .utility).async { completion(nil, nil) }
            return
        }
        let rows = terminal.rows
        let cols = terminal.cols
        let cellWidth = controller.cellPixelWidth
        let cellHeight = controller.cellPixelHeight
        guard let uv = TerminalView.activeContentUVRect(
            rows: rows, cols: cols, cellWidth: cellWidth, cellHeight: cellHeight,
            lastContentRow: lastContentRowInViewport(), cursorRow: cursorViewportRow())
        else {
            DispatchQueue.global(qos: .utility).async { completion(nil, nil) }
            return
        }
        // Read the terminal here, forward the same snapshot to the visible
        // loop, so no dirty rows are dropped (TF-234, item 3C).
        let snapshot = try? controller.captureFrame(full: false)
        if let snapshot { loop.submit(snapshot) }
        loop.perform { renderer in
            if let snapshot { _ = renderer.apply(snapshot) }
            let grid = renderer.gridPixelSize
            let width = grid.width > 0 ? grid.width : cols * cellWidth
            let height = grid.height > 0 ? grid.height : rows * cellHeight
            guard let rendered = try? renderer.renderOffscreen(width: width, height: height) else {
                DispatchQueue.global(qos: .utility).async { completion(nil, nil) }
                return
            }
            DispatchQueue.global(qos: .utility).async {
                let image = TerminalView.makeThumbnail(from: rendered, uv: uv, targetSize: targetSize)
                let jpeg = encodeJPEG ? image?.jpegData(compressionQuality: jpegQuality) : nil
                completion(image, jpeg)
            }
        }
    }

    /// Renders the active-content window to `targetSize` (720 x 450 by
    /// default) and hands back the image and, by default, a 0.85 JPEG on the
    /// main actor.
    public func captureThumbnail(targetSize: CGSize = CGSize(width: 720, height: 450),
                                 jpegQuality: CGFloat = 0.85,
                                 encodeJPEG: Bool = true,
                                 completion: @escaping @MainActor (UIImage?, Data?) -> Void) {
        renderThumbnail(targetSize: targetSize, jpegQuality: jpegQuality, encodeJPEG: encodeJPEG) { image, jpeg in
            Task { @MainActor in completion(image, jpeg) }
        }
    }

    /// A bounded-time synchronous wrapper for background and tab-close
    /// capture. Call from the main thread: it waits on a semaphore and never
    /// re-enters the main run loop (a re-entrant pump could fire UIKit
    /// callbacks and timers during `sceneDidEnterBackground`).
    @MainActor
    public func captureThumbnailSync(targetSize: CGSize = CGSize(width: 720, height: 450),
                                     jpegQuality: CGFloat = 0.85,
                                     timeout: TimeInterval = 0.15) -> (image: UIImage, jpeg: Data)? {
        let semaphore = DispatchSemaphore(value: 0)
        let result = OSAllocatedUnfairLock(initialState: Optional<(image: UIImage, jpeg: Data)>.none)
        renderThumbnail(targetSize: targetSize, jpegQuality: jpegQuality, encodeJPEG: true) { image, jpeg in
            if let image, let jpeg { result.withLock { $0 = (image, jpeg) } }
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + timeout) == .success else { return nil }
        return result.withLock { $0 }
    }

    // MARK: Encoding

    /// Crops `image` to the normalized `uv` window and scales it to
    /// `targetSize` (device pixels, 1 pt = 1 px).
    static func makeThumbnail(from image: RenderedImage, uv: CGRect, targetSize: CGSize) -> UIImage? {
        let pixelRect = CGRect(x: uv.minX * CGFloat(image.width), y: uv.minY * CGFloat(image.height),
                               width: uv.width * CGFloat(image.width),
                               height: uv.height * CGFloat(image.height)).integral
        guard pixelRect.width >= 1, pixelRect.height >= 1 else { return nil }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(image.bgra) as CFData),
              let full = CGImage(width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                 bytesPerRow: image.width * 4, space: space,
                                 bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil,
                                 shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        let cropRect = CGRect(x: pixelRect.minX, y: pixelRect.minY,
                              width: min(pixelRect.width, CGFloat(image.width) - pixelRect.minX),
                              height: min(pixelRect.height, CGFloat(image.height) - pixelRect.minY))
        guard cropRect.width >= 1, cropRect.height >= 1, let cropped = full.cropping(to: cropRect) else { return nil }
        let width = Int(targetSize.width.rounded())
        let height = Int(targetSize.height.rounded())
        guard width > 0, height > 0 else { return nil }
        let contextInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: contextInfo) else { return nil }
        context.interpolationQuality = .high
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let output = context.makeImage() else { return nil }
        return UIImage(cgImage: output, scale: 1, orientation: .up)
    }
}
#endif
