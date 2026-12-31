import CoreGraphics
import Foundation
import TerminalCore
@testable import TerminalRenderer
import XCTest

enum Kitty {
    static let red: UInt32 = 0xFFFF_0000
    static let green: UInt32 = 0xFF00_FF00
    static let blue: UInt32 = 0xFF00_00FF
    static let yellow: UInt32 = 0xFFFF_FF00

    static func rgba(width: Int, height: Int, _ colour: (Int, Int) -> UInt32) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(width * height * 4)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let argb = colour(x, y)
                out += [UInt8((argb >> 16) & 0xFF), UInt8((argb >> 8) & 0xFF), UInt8(argb & 0xFF), UInt8(argb >> 24)]
            }
        }
        return out
    }

    static func quadrant(width: Int, height: Int) -> [UInt8] {
        rgba(width: width, height: height) { x, y in
            let left = x < width / 2
            let top = y < height / 2
            return left && top ? red : !left && !top ? blue : green
        }
    }

    static func gradient(width: Int, height: Int, seed: Int = 0) -> [UInt8] {
        rgba(width: width, height: height) { x, y in
            0xFF00_0000 | UInt32(((x * 255) / max(1, width - 1) + seed) & 0xFF) << 16
                | UInt32(((y * 255) / max(1, height - 1)) & 0xFF) << 8 | UInt32((x ^ y ^ seed) & 0xFF)
        }
    }

    static func noise(width: Int, height: Int, seed: Int) -> [UInt8] {
        rgba(width: width, height: height) { x, y in
            var value = (x &* 73_856_093) ^ (y &* 19_349_663) ^ (seed &* 83_492_791)
            value = (value ^ (value >> 13)) &* 1_274_126_177
            return 0xFF00_0000 | UInt32(truncatingIfNeeded: value & 0xFF_FFFF)
        }
    }

    static func png(_ rgba: [UInt8], width: Int, height: Int) -> [UInt8] {
        var inflated: [UInt8] = []
        inflated.reserveCapacity(height * (width * 4 + 1))
        for y in 0 ..< height {
            inflated.append(0)
            inflated += rgba[y * width * 4 ..< (y + 1) * width * 4]
        }
        return Png.build(width: width, height: height, inflated: inflated)
    }

    /// A raw RGBA (`f=32`) transmit-and-display, chunked as the protocol requires.
    static func apc(_ rgba: [UInt8], width: Int, height: Int, imageId: Int, columns: Int = 0, rows: Int = 0,
                    keys: [(String, String)] = [], action: String = "T") -> String {
        var first = ["a=\(action)", "f=32", "s=\(width)", "v=\(height)", "i=\(imageId)", "q=2"]
        if columns > 0 { first.append("c=\(columns)") }
        if rows > 0 { first.append("r=\(rows)") }
        first += keys.map { "\($0.0)=\($0.1)" }
        return chunked(Data(rgba).base64EncodedString(), first: first)
    }

    static func chunked(_ encoded: String, first: [String]) -> String {
        let bytes = Array(encoded.utf8)
        var out = ""
        var offset = 0
        repeat {
            let end = min(bytes.count, offset + 4096)
            var controls = offset == 0 ? first : []
            controls.append("m=\(end < bytes.count ? 1 : 0)")
            out += "\u{1B}_G\(controls.joined(separator: ","));\(String(decoding: bytes[offset ..< end], as: UTF8.self))\u{1B}\\"
            offset = end
        } while offset < bytes.count
        return out
    }

    static func isRed(_ pixel: RenderedImage.Pixel) -> Bool { pixel.red > 150 && pixel.green < 90 && pixel.blue < 90 }
    static func isGreen(_ pixel: RenderedImage.Pixel) -> Bool { pixel.green > 150 && pixel.red < 90 && pixel.blue < 90 }
    static func isBlue(_ pixel: RenderedImage.Pixel) -> Bool { pixel.blue > 150 && pixel.red < 90 && pixel.green < 90 }

    static func placement(imageId: UInt32 = 1, generation: UInt64 = 1, layer: Int32 = 2, z: Int32 = 0,
                          col: Int32 = 0, row: Int32 = 0, columns: UInt32 = 1, rows: UInt32 = 1,
                          offsetX: UInt32 = 0, offsetY: UInt32 = 0, pixelWidth: UInt32 = 10, pixelHeight: UInt32 = 20,
                          source: (UInt32, UInt32, UInt32, UInt32) = (0, 0, 10, 20)) -> PlacedImage {
        PlacedImage(imageId: imageId, imageGeneration: generation, placementId: 0, layer: layer, z: z,
                    col: col, row: row, columns: columns, rows: rows, offsetX: offsetX, offsetY: offsetY,
                    pixelWidth: pixelWidth, pixelHeight: pixelHeight,
                    sourceX: source.0, sourceY: source.1, sourceWidth: source.2, sourceHeight: source.3)
    }
}

/// A terminal whose cells are the renderer's cells, a renderer, and the
/// image feed between them.
final class ImageStage {
    let terminal: Terminal
    let renderer: TerminalRenderer
    let feed = KittyImageFeed()
    let fonts: FontSet
    let theme: TerminalTheme
    var replies: [String] = []

    var metrics: CellMetrics { fonts.metrics }
    var width: Int { terminal.cols * metrics.cellWidth }
    var height: Int { terminal.rows * metrics.cellHeight }
    var background: UInt32 { theme.background & 0xFF_FFFF }

    init(cols: Int = 30, rows: Int = 12, theme: TerminalTheme = .shinphonyDark, scrollback: Int = 200,
         imageBudget: Int? = nil, storage: Int = 64 << 20) throws {
        let fonts = try Support.fonts(pixelSize: 16)
        self.fonts = fonts
        self.theme = theme
        terminal = try Terminal(cols: cols, rows: rows, cellWidth: fonts.metrics.cellWidth,
                                cellHeight: fonts.metrics.cellHeight, kittyImageStorageBytes: storage,
                                scrollbackLines: scrollback)
        try theme.apply(to: terminal)
        if let imageBudget {
            renderer = try TerminalRenderer(device: nil, fonts: fonts, theme: theme, atlasLimits: AtlasLimits(),
                                            imageBudget: imageBudget)
        } else {
            renderer = try TerminalRenderer(fonts: fonts, theme: theme)
        }
        renderer.imageFeed = feed
        terminal.setWritePty { [weak self] bytes in self?.replies.append(String(decoding: bytes, as: UTF8.self)) }
    }

    deinit { terminal.close() }

    func feed(_ text: String) { terminal.writeString(text) }

    @discardableResult
    func frame(placement: FramePlacement? = nil) throws -> FrameStats {
        var snapshot = try FrameSnapshot.capture(terminal, images: feed)
        snapshot.placement = placement
        return renderer.apply(snapshot)
    }

    func image() throws -> RenderedImage { try renderer.renderOffscreen(width: width, height: height) }

    func draw(placement: FramePlacement? = nil) throws -> RenderedImage {
        try frame(placement: placement)
        return try image()
    }

    func rect(_ drawn: DrawnImage) -> CGRect {
        CGRect(x: Double(drawn.quad.x), y: Double(drawn.quad.y), width: Double(drawn.quad.width),
               height: Double(drawn.quad.height))
    }

    func pixel(_ image: RenderedImage, in rect: CGRect, _ fx: Double, _ fy: Double) -> RenderedImage.Pixel {
        let x = Int((rect.minX + rect.width * CGFloat(fx)).rounded(.down))
        let y = Int((rect.minY + rect.height * CGFloat(fy)).rounded(.down))
        return image.pixel(x: min(max(x, 0), image.width - 1), y: min(max(y, 0), image.height - 1))
    }

    /// Share of pixels in `rect` (clipped to the image) that differ from the background.
    func inkFraction(_ image: RenderedImage, _ rect: CGRect) -> Double {
        let clipped = rect.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else { return 0 }
        var ink = 0
        var total = 0
        for y in Int(clipped.minY) ..< Int(clipped.maxY) {
            for x in Int(clipped.minX) ..< Int(clipped.maxX) {
                total += 1
                if Support.distance(image.pixel(x: x, y: y), background) > 24 { ink += 1 }
            }
        }
        return Double(ink) / Double(max(total, 1))
    }

    func write(_ image: RenderedImage, _ name: String) {
        try? image.writePNG(to: Support.renderDirectory.appendingPathComponent("nr21/\(name).png"))
    }
}
