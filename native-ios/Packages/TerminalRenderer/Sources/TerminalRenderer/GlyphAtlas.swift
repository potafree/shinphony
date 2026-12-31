import CoreGraphics
import CoreText
import Foundation
import Metal

struct AtlasLimits {
    var initialGray = 1024
    var initialColor = 512
    var maxDimension = 8192
}

/// Where a rasterized glyph sits in its atlas, in texels, and how its bitmap
/// is placed against the pen position: `bearingX` right of the origin,
/// `bearingY` above the baseline (to the bitmap's top edge).
struct AtlasEntry {
    var u: UInt16 = 0
    var v: UInt16 = 0
    var width: UInt16 = 0
    var height: UInt16 = 0
    var bearingX: Int16 = 0
    var bearingY: Int16 = 0
    var isColor = false

    var isEmpty: Bool { width == 0 || height == 0 }
}

struct ShelfPacker {
    let width: Int
    var height: Int
    private var x = 0
    private var y = 0
    private var shelfHeight = 0

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    mutating func place(width glyphWidth: Int, height glyphHeight: Int) -> (x: Int, y: Int)? {
        guard glyphWidth <= width else { return nil }
        var nextX = x
        var nextY = y
        var nextShelf = shelfHeight
        if nextX + glyphWidth > width {
            nextY += nextShelf
            nextX = 0
            nextShelf = 0
        }
        guard nextY + glyphHeight <= height else { return nil }
        x = nextX + glyphWidth
        y = nextY
        shelfHeight = max(nextShelf, glyphHeight)
        return (nextX, nextY)
    }
}

/// Draws single glyphs with CoreText into a reused scratch bitmap: 8-bit
/// coverage for outline glyphs, premultiplied BGRA for colour glyphs.
final class GlyphRasterizer {
    struct Bitmap {
        var width = 0
        var height = 0
        var bearingX = 0
        var bearingY = 0
        var isColor = false
        var bytesPerRow = 0
    }

    private var scratch = UnsafeMutableRawPointer.allocate(byteCount: 64 * 64 * 4, alignment: 16)
    private var scratchSize = 64 * 64 * 4
    private let gray = CGColorSpaceCreateDeviceGray()
    private let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

    deinit { scratch.deallocate() }

    func rasterize(_ styled: StyledFont, glyph: CGGlyph, boldStroke: CGFloat,
                   upload: (Bitmap, UnsafeRawPointer) -> Void) -> Bitmap {
        var glyph = glyph
        var bounds = CGRect.zero
        CTFontGetBoundingRectsForGlyphs(styled.font, .default, &glyph, &bounds, 1)
        guard !bounds.isNull, bounds.width > 0, bounds.height > 0 else { return Bitmap() }
        let isColor = CTFontGetSymbolicTraits(styled.font).contains(.traitColorGlyphs)
        let shear = CGAffineTransform(a: 1, b: 0, c: FontSet.syntheticItalicSkew, d: 1, tx: 0, ty: 0)
        let slant = styled.syntheticItalic && !isColor
        let embolden = styled.syntheticBold && !isColor
        if slant { bounds = bounds.applying(shear) }
        if embolden { bounds = bounds.insetBy(dx: -boldStroke / 2, dy: -boldStroke / 2) }
        let minX = Int(bounds.minX.rounded(.down)) - 1
        let minY = Int(bounds.minY.rounded(.down)) - 1
        let maxX = Int(bounds.maxX.rounded(.up)) + 1
        let maxY = Int(bounds.maxY.rounded(.up)) + 1
        var bitmap = Bitmap(
            width: maxX - minX, height: maxY - minY, bearingX: minX, bearingY: maxY, isColor: isColor,
            bytesPerRow: (maxX - minX) * (isColor ? 4 : 1))
        guard bitmap.width <= Int(UInt16.max), bitmap.height <= Int(UInt16.max) else { return Bitmap() }
        let byteCount = bitmap.bytesPerRow * bitmap.height
        if byteCount > scratchSize {
            scratch.deallocate()
            scratchSize = byteCount * 2
            scratch = UnsafeMutableRawPointer.allocate(byteCount: scratchSize, alignment: 16)
        }
        memset(scratch, 0, byteCount)
        let info = isColor
            ? CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            : CGImageAlphaInfo.none.rawValue
        guard let context = CGContext(
            data: scratch, width: bitmap.width, height: bitmap.height, bitsPerComponent: 8,
            bytesPerRow: bitmap.bytesPerRow, space: isColor ? rgb : gray, bitmapInfo: info)
        else { return Bitmap() }
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(false)
        context.setShouldSmoothFonts(false)
        context.setShouldSubpixelPositionFonts(false)
        context.setShouldSubpixelQuantizeFonts(false)
        context.setFillColor(gray: 1, alpha: 1)
        context.setStrokeColor(gray: 1, alpha: 1)
        context.translateBy(x: CGFloat(-minX), y: CGFloat(-minY))
        if slant { context.concatenate(shear) }
        if embolden {
            context.setTextDrawingMode(.fillStroke)
            context.setLineWidth(boldStroke)
        }
        var origin = CGPoint.zero
        CTFontDrawGlyphs(styled.font, &glyph, &origin, 1, context)
        upload(bitmap, UnsafeRawPointer(scratch))
        bitmap.bytesPerRow = 0
        return bitmap
    }
}

/// Two shared-storage textures: R8 coverage for outline glyphs and BGRA for
/// colour glyphs. Shelf packed; a full texture doubles in height (placed
/// glyphs keep their texels), and at `maxDimension` the atlas starts over
/// and bumps `generation` so the owner re-resolves its glyphs.
///
/// Texels a committed frame may still sample are never written: growth
/// copies into a new texture and starting over allocates new ones (frames
/// in flight keep the old textures alive). Growth copies on the CPU, so the
/// atlas never commits GPU work of its own, also not in the background
/// (RD-1, NI-P0-3 / NI-P1-3).
final class GlyphAtlas {
    private let device: MTLDevice
    private let limits: AtlasLimits
    private(set) var gray: MTLTexture
    private(set) var color: MTLTexture
    private var grayPacker: ShelfPacker
    private var colorPacker: ShelfPacker
    private(set) var generation = 0

    var allocatedBytes: Int {
        gray.width * gray.height + color.width * color.height * 4
    }

    init(device: MTLDevice, queue: MTLCommandQueue, limits: AtlasLimits) throws {
        _ = queue // growth no longer blits on the GPU
        self.device = device
        self.limits = limits
        gray = try GlyphAtlas.makeTexture(device, .r8Unorm, limits.initialGray, limits.initialGray)
        color = try GlyphAtlas.makeTexture(device, .bgra8Unorm, limits.initialColor, limits.initialColor)
        grayPacker = ShelfPacker(width: limits.initialGray, height: limits.initialGray)
        colorPacker = ShelfPacker(width: limits.initialColor, height: limits.initialColor)
    }

    private static func makeTexture(_ device: MTLDevice, _ format: MTLPixelFormat, _ width: Int, _ height: Int) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw TerminalRendererError.metalUnavailable("atlas texture \(width)x\(height)")
        }
        return texture
    }

    func insert(_ bitmap: GlyphRasterizer.Bitmap, pixels: UnsafeRawPointer) -> AtlasEntry {
        guard bitmap.width > 0, bitmap.height > 0,
              let spot = place(width: bitmap.width, height: bitmap.height, color: bitmap.isColor)
        else { return AtlasEntry() }
        let texture = bitmap.isColor ? color : gray
        texture.replace(
            region: MTLRegionMake2D(spot.x, spot.y, bitmap.width, bitmap.height), mipmapLevel: 0,
            withBytes: pixels, bytesPerRow: bitmap.bytesPerRow)
        return AtlasEntry(
            u: UInt16(spot.x), v: UInt16(spot.y), width: UInt16(bitmap.width), height: UInt16(bitmap.height),
            bearingX: Int16(clamping: bitmap.bearingX), bearingY: Int16(clamping: bitmap.bearingY),
            isColor: bitmap.isColor)
    }

    private func place(width: Int, height: Int, color isColor: Bool) -> (x: Int, y: Int)? {
        if let spot = isColor ? colorPacker.place(width: width, height: height)
            : grayPacker.place(width: width, height: height) { return spot }
        while grow(color: isColor) {
            if let spot = isColor ? colorPacker.place(width: width, height: height)
                : grayPacker.place(width: width, height: height) { return spot }
        }
        startOver()
        return isColor ? colorPacker.place(width: width, height: height)
            : grayPacker.place(width: width, height: height)
    }

    private func grow(color isColor: Bool) -> Bool {
        let old = isColor ? color : gray
        guard old.height < limits.maxDimension else { return false }
        let height = min(limits.maxDimension, old.height * 2)
        guard let bigger = try? GlyphAtlas.makeTexture(device, old.pixelFormat, old.width, height) else { return false }
        let bytesPerRow = old.width * (old.pixelFormat == .bgra8Unorm ? 4 : 1)
        var texels = [UInt8](repeating: 0, count: bytesPerRow * old.height)
        texels.withUnsafeMutableBytes { raw in
            let region = MTLRegionMake2D(0, 0, old.width, old.height)
            old.getBytes(raw.baseAddress!, bytesPerRow: bytesPerRow, from: region, mipmapLevel: 0)
            bigger.replace(region: region, mipmapLevel: 0, withBytes: raw.baseAddress!, bytesPerRow: bytesPerRow)
        }
        if isColor {
            color = bigger
            colorPacker.height = height
        } else {
            gray = bigger
            grayPacker.height = height
        }
        return true
    }

    private func startOver() {
        // New textures: the old ones may still be sampled by up to three
        // frames in flight, which retain them until they complete.
        if let fresh = try? GlyphAtlas.makeTexture(device, gray.pixelFormat, gray.width, gray.height) { gray = fresh }
        if let fresh = try? GlyphAtlas.makeTexture(device, color.pixelFormat, color.width, color.height) { color = fresh }
        grayPacker = ShelfPacker(width: gray.width, height: gray.height)
        colorPacker = ShelfPacker(width: color.width, height: color.height)
        generation += 1
    }
}
