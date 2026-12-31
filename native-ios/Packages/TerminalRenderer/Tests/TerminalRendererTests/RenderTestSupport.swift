import CoreGraphics
import CoreText
import Foundation
import TerminalCore
import TerminalRenderer
import XCTest

enum Support {
    static let repoRoot: URL = {
        var url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0 ..< 5 { url = url.deletingLastPathComponent() }
        return url
    }()

    static let fontURL = repoRoot.appendingPathComponent("assets/fonts/JetBrainsMonoNerdFont-Regular.ttf")

    static func fixture(_ name: String) throws -> [UInt8] {
        [UInt8](try Data(contentsOf: repoRoot.appendingPathComponent("fixtures/ghostty_vt/\(name)")))
    }

    /// What a PTY's `onlcr` does to program output: a bare LF becomes CR LF,
    /// an existing CR LF stays as it is.
    static func onlcr(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + bytes.count / 16)
        var previous: UInt8 = 0
        for byte in bytes {
            if byte == 0x0A && previous != 0x0D { out.append(0x0D) }
            out.append(byte)
            previous = byte
        }
        return out
    }

    static let phonePixelSize: CGFloat = 13 * 3

    static func fonts(pixelSize: CGFloat = phonePixelSize) throws -> FontSet {
        try FontSet(fontURL: fontURL, pixelSize: pixelSize)
    }

    static func fontsFitting(cols: Int, width: Int) throws -> FontSet {
        var size = phonePixelSize
        while size > 4 {
            let candidate = try fonts(pixelSize: size)
            if candidate.metrics.cellWidth * cols <= width { return candidate }
            size -= 0.5
        }
        throw TerminalRendererError.fontUnavailable("no size fits \(cols) columns in \(width) px")
    }

    static let renderDirectory: URL = {
        if let custom = ProcessInfo.processInfo.environment["SP03_RENDER_DIR"] {
            return URL(fileURLWithPath: custom)
        }
        let shared = URL(fileURLWithPath: "/Volumes/work/tmp")
        let base = FileManager.default.fileExists(atPath: shared.path)
            ? shared : URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("sp03-renders")
    }()

    static func percentile(_ sorted: [Double], _ fraction: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        return sorted[min(sorted.count - 1, Int((Double(sorted.count) * fraction).rounded(.down)))]
    }

    static func blend(_ tint: UInt32, over base: UInt32) -> UInt32 {
        let alpha = Double(tint >> 24) / 255
        func channel(_ shift: UInt32) -> UInt32 {
            let top = Double((tint >> shift) & 0xFF)
            let bottom = Double((base >> shift) & 0xFF)
            return UInt32((top * alpha + bottom * (1 - alpha)).rounded())
        }
        return (channel(16) << 16) | (channel(8) << 8) | channel(0)
    }

    static func mix(_ first: UInt32, _ second: UInt32) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            (((first >> shift) & 0xFF) + ((second >> shift) & 0xFF)) / 2
        }
        return (channel(16) << 16) | (channel(8) << 8) | channel(0)
    }

    static func distance(_ pixel: RenderedImage.Pixel, _ rgb: UInt32) -> Int {
        max(abs(Int(pixel.red) - Int((rgb >> 16) & 0xFF)),
            abs(Int(pixel.green) - Int((rgb >> 8) & 0xFF)),
            abs(Int(pixel.blue) - Int(rgb & 0xFF)))
    }
}

/// A terminal with a renderer sized to its grid.
final class Stage {
    let terminal: Terminal
    let renderer: TerminalRenderer
    let fonts: FontSet
    let theme: TerminalTheme
    let width: Int
    let height: Int

    var metrics: CellMetrics { fonts.metrics }

    init(cols: Int, rows: Int, fonts: FontSet? = nil, theme: TerminalTheme = .shinphonyDark,
         width: Int? = nil, height: Int? = nil, scrollback: Int = 1000, renderer shared: TerminalRenderer? = nil) throws {
        let resolved = try fonts ?? Support.fonts()
        self.fonts = resolved
        self.theme = theme
        terminal = try Terminal(cols: cols, rows: rows, scrollbackLines: scrollback)
        try theme.apply(to: terminal)
        renderer = try shared ?? TerminalRenderer(fonts: resolved, theme: theme)
        self.width = width ?? cols * resolved.metrics.cellWidth
        self.height = height ?? rows * resolved.metrics.cellHeight
    }

    func feed(_ text: String) { terminal.writeString(text) }
    func feed(_ bytes: [UInt8]) { terminal.write(bytes) }

    @discardableResult
    func frame() throws -> FrameStats {
        renderer.apply(try FrameSnapshot.capture(terminal))
    }

    func image() throws -> RenderedImage {
        try renderer.renderOffscreen(width: width, height: height)
    }

    func draw(_ text: String) throws -> RenderedImage {
        feed(text)
        try frame()
        return try image()
    }

    func allRows() throws -> [[CellData]] {
        _ = try terminal.renderState.update(terminal)
        return terminal.renderState.readRows()
    }

    func fullSnapshot() throws -> FrameSnapshot {
        let rows = try allRows()
        let state = terminal.renderState
        return FrameSnapshot(
            cols: terminal.cols, rows: terminal.rows, dirty: .full,
            dirtyRows: rows.enumerated().map { DirtyRow(viewportRow: $0.offset, cells: $0.element) },
            cursor: state.cursorX >= 0
                ? CursorState(x: state.cursorX, y: state.cursorY, style: state.cursorStyle, visible: state.cursorVisible)
                : nil,
            defaultForeground: state.defaultForeground, defaultBackground: state.defaultBackground)
    }

    func pixels(_ image: RenderedImage, col: Int, row: Int, span: Int = 1) -> [RenderedImage.Pixel] {
        var out: [RenderedImage.Pixel] = []
        for y in row * metrics.cellHeight ..< (row + 1) * metrics.cellHeight {
            for x in col * metrics.cellWidth ..< (col + span) * metrics.cellWidth {
                out.append(image.pixel(x: x, y: y))
            }
        }
        return out
    }

    func inkCoverage(_ image: RenderedImage, col: Int, row: Int, span: Int = 1, background: UInt32? = nil) -> Int {
        let base = background ?? theme.background
        return pixels(image, col: col, row: row, span: span).reduce(0) { $0 + Support.distance($1, base) }
    }

    func contains(_ image: RenderedImage, col: Int, row: Int, span: Int = 1, colour: UInt32, tolerance: Int = 1) -> Bool {
        pixels(image, col: col, row: row, span: span).contains { Support.distance($0, colour) <= tolerance }
    }

    func isUniform(_ image: RenderedImage, col: Int, row: Int, span: Int = 1, colour: UInt32, tolerance: Int = 1) -> Bool {
        pixels(image, col: col, row: row, span: span).allSatisfy { Support.distance($0, colour) <= tolerance }
    }

    /// Mean x of the inked pixels in the given band of cell rows (0...1 of the cell height).
    func inkCentroidX(_ image: RenderedImage, col: Int, row: Int, band: ClosedRange<Double>) -> Double? {
        var weight = 0.0
        var sum = 0.0
        let top = row * metrics.cellHeight
        let from = top + Int(Double(metrics.cellHeight) * band.lowerBound)
        let to = top + Int(Double(metrics.cellHeight) * band.upperBound)
        for y in from ..< to {
            for x in max(0, (col - 1) * metrics.cellWidth) ..< min(image.width, (col + 2) * metrics.cellWidth) {
                let ink = Double(Support.distance(image.pixel(x: x, y: y), theme.background))
                weight += ink
                sum += ink * Double(x)
            }
        }
        return weight > 0 ? sum / weight : nil
    }
}

/// Draws the grid straight through CoreText and CoreGraphics, one cell at a
/// time, with no atlas, no cache and no GPU. Only for comparison in tests.
struct ReferenceRenderer {
    let fonts: FontSet
    let theme: TerminalTheme

    func render(rows: [[CellData]], cursor: CursorState?, width: Int, height: Int,
                defaultBackground: UInt32) -> RenderedImage {
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        buffer.withUnsafeMutableBytes { raw in
            let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            let context = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)!
            context.setShouldAntialias(true)
            context.setAllowsFontSmoothing(false)
            context.setShouldSmoothFonts(false)
            context.setShouldSubpixelPositionFonts(false)
            context.setShouldSubpixelQuantizeFonts(false)
            fill(context, CGRect(x: 0, y: 0, width: width, height: height), defaultBackground)
            let metrics = fonts.metrics
            for (rowIndex, row) in rows.enumerated() {
                let top = height - rowIndex * metrics.cellHeight
                for (col, cell) in row.enumerated() {
                    let colours = ReferenceRenderer.colours(cell)
                    if colours.background != defaultBackground {
                        fill(context, cellRect(col, top, metrics), colours.background)
                    }
                }
                for (col, cell) in row.enumerated() {
                    drawCell(context, cell, col: col, top: top, foreground: ReferenceRenderer.colours(cell).foreground)
                }
            }
            if let cursor, cursor.visible, cursor.y < rows.count, cursor.x < rows[cursor.y].count {
                let top = height - cursor.y * metrics.cellHeight
                let cell = rows[cursor.y][cursor.x]
                var rect = cellRect(cursor.x, top, metrics)
                if cell.hasText && cell.cellWidth == 2 { rect.size.width *= 2 }
                switch cursor.style {
                case .block:
                    fill(context, rect, theme.cursor)
                    drawCell(context, cell, col: cursor.x, top: top, foreground: theme.background, decorations: false)
                case .bar:
                    let bar = max(1, Int((Double(metrics.cellWidth) / 8).rounded()))
                    fill(context, CGRect(x: rect.minX, y: rect.minY, width: CGFloat(bar), height: rect.height), theme.cursor)
                case .underline:
                    let line = max(2, metrics.underlineThickness)
                    fill(context, CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: CGFloat(line)), theme.cursor)
                case .blockHollow:
                    let line = CGFloat(max(1, metrics.underlineThickness))
                    fill(context, CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: line), theme.cursor)
                    fill(context, CGRect(x: rect.minX, y: rect.maxY - line, width: rect.width, height: line), theme.cursor)
                    fill(context, CGRect(x: rect.minX, y: rect.minY, width: line, height: rect.height), theme.cursor)
                    fill(context, CGRect(x: rect.maxX - line, y: rect.minY, width: line, height: rect.height), theme.cursor)
                }
            }
        }
        return RenderedImage(width: width, height: height, bgra: buffer)
    }

    static func colours(_ cell: CellData) -> (foreground: UInt32, background: UInt32) {
        var foreground = cell.foreground
        var background = cell.background
        if cell.reverse { swap(&foreground, &background) }
        if cell.faint { foreground = 0xFF00_0000 | Support.mix(foreground, background) }
        return (foreground, background)
    }

    private func cellRect(_ col: Int, _ top: Int, _ metrics: CellMetrics) -> CGRect {
        CGRect(x: col * metrics.cellWidth, y: top - metrics.cellHeight,
               width: metrics.cellWidth, height: metrics.cellHeight)
    }

    private func fill(_ context: CGContext, _ rect: CGRect, _ argb: UInt32) {
        context.setFillColor(colour(argb))
        context.fill(rect)
    }

    private func colour(_ argb: UInt32) -> CGColor {
        CGColor(
            srgbRed: CGFloat((argb >> 16) & 0xFF) / 255, green: CGFloat((argb >> 8) & 0xFF) / 255,
            blue: CGFloat(argb & 0xFF) / 255, alpha: 1)
    }

    private func drawCell(_ context: CGContext, _ cell: CellData, col: Int, top: Int, foreground: UInt32,
                          decorations: Bool = true) {
        let metrics = fonts.metrics
        let x = col * metrics.cellWidth
        if cell.hasText && !cell.invisible {
            var style: GlyphStyle = []
            if cell.bold { style.insert(.bold) }
            if cell.italic { style.insert(.italic) }
            let styled = fonts.styled(style)
            var attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): styled.font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour(foreground),
            ]
            if styled.syntheticBold {
                attributes[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] =
                    -Double(fonts.syntheticBoldStrokeWidth / fonts.pixelSize * 100)
            }
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(string: cell.graphemes, attributes: attributes))
            let runs = CTLineGetGlyphRuns(line) as! [CTRun]
            let hasColourGlyphs = runs.contains { run in
                let runAttributes = CTRunGetAttributes(run) as NSDictionary
                guard let font = runAttributes[kCTFontAttributeName as String] else { return false }
                return CTFontGetSymbolicTraits(font as! CTFont).contains(.traitColorGlyphs)
            }
            context.saveGState()
            context.translateBy(x: CGFloat(x), y: CGFloat(top - metrics.baseline))
            if styled.syntheticItalic && !hasColourGlyphs {
                context.concatenate(CGAffineTransform(a: 1, b: 0, c: FontSet.syntheticItalicSkew, d: 1, tx: 0, ty: 0))
            }
            context.textPosition = .zero
            CTLineDraw(line, context)
            context.restoreGState()
        }
        guard decorations, !cell.invisible else { return }
        if cell.underline {
            fill(context, CGRect(x: x, y: top - metrics.underlineY - metrics.underlineThickness,
                                 width: metrics.cellWidth, height: metrics.underlineThickness), foreground)
        }
        if cell.strike {
            fill(context, CGRect(x: x, y: top - metrics.strikeY - metrics.underlineThickness,
                                 width: metrics.cellWidth, height: metrics.underlineThickness), foreground)
        }
    }
}

struct SceneDifference {
    var inkPixels = 0
    var mismatchedPixels = 0
    var inkedCells = 0
    var cellsOverLimit = 0
    var worstCellRatio = 0.0

    var ratio: Double { inkPixels == 0 ? 1 : Double(mismatchedPixels) / Double(inkPixels) }

    /// Cell by cell: a foreground pixel is one that differs from the cell's
    /// background in either image; it mismatches when the two images differ
    /// by more than `tolerance` on any channel.
    static func compare(_ rendered: RenderedImage, _ reference: RenderedImage, rows: [[CellData]],
                        metrics: CellMetrics, inkThreshold: Int = 24, tolerance: Int = 16,
                        cellLimit: Double = 0.01) -> SceneDifference {
        var result = SceneDifference()
        rendered.bgra.withUnsafeBufferPointer { ours in
            reference.bgra.withUnsafeBufferPointer { theirs in
                for (rowIndex, row) in rows.enumerated() {
                    for (col, cell) in row.enumerated() {
                        let background = ReferenceRenderer.colours(cell).background
                        let blue = Int(background & 0xFF)
                        let green = Int((background >> 8) & 0xFF)
                        let red = Int((background >> 16) & 0xFF)
                        var ink = 0
                        var mismatched = 0
                        let fromY = rowIndex * metrics.cellHeight
                        let fromX = col * metrics.cellWidth
                        guard fromY + metrics.cellHeight <= rendered.height,
                              fromX + metrics.cellWidth <= rendered.width else { continue }
                        for y in fromY ..< fromY + metrics.cellHeight {
                            var offset = (y * rendered.width + fromX) * 4
                            for _ in 0 ..< metrics.cellWidth {
                                let ourInk = max(abs(Int(ours[offset]) - blue), abs(Int(ours[offset + 1]) - green),
                                                 abs(Int(ours[offset + 2]) - red))
                                let theirInk = max(abs(Int(theirs[offset]) - blue), abs(Int(theirs[offset + 1]) - green),
                                                   abs(Int(theirs[offset + 2]) - red))
                                if ourInk > inkThreshold || theirInk > inkThreshold {
                                    ink += 1
                                    let delta = max(abs(Int(ours[offset]) - Int(theirs[offset])),
                                                    abs(Int(ours[offset + 1]) - Int(theirs[offset + 1])),
                                                    abs(Int(ours[offset + 2]) - Int(theirs[offset + 2])))
                                    if delta > tolerance { mismatched += 1 }
                                }
                                offset += 4
                            }
                        }
                        if ink == 0 { continue }
                        result.inkPixels += ink
                        result.mismatchedPixels += mismatched
                        result.inkedCells += 1
                        let cellRatio = Double(mismatched) / Double(ink)
                        if cellRatio > cellLimit { result.cellsOverLimit += 1 }
                        result.worstCellRatio = max(result.worstCellRatio, cellRatio)
                    }
                }
            }
        }
        return result
    }
}
