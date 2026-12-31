import CoreGraphics
import Foundation
import ImageIO

public enum TerminalRendererError: Error, Equatable {
    case fontUnavailable(String)
    case metalUnavailable(String)
    case imageEncoding(String)
}

/// Pixels read back from an offscreen render: BGRA, 8 bits each, row 0 on top.
public struct RenderedImage: Equatable {
    public let width: Int
    public let height: Int
    public var bgra: [UInt8]

    public init(width: Int, height: Int, bgra: [UInt8]) {
        precondition(bgra.count == width * height * 4, "BGRA buffer does not match \(width)x\(height)")
        self.width = width
        self.height = height
        self.bgra = bgra
    }

    public struct Pixel: Equatable {
        public var red: UInt8
        public var green: UInt8
        public var blue: UInt8
        public var alpha: UInt8

        public var rgb: UInt32 { (UInt32(red) << 16) | (UInt32(green) << 8) | UInt32(blue) }
    }

    public func pixel(x: Int, y: Int) -> Pixel {
        let offset = (y * width + x) * 4
        return Pixel(red: bgra[offset + 2], green: bgra[offset + 1], blue: bgra[offset], alpha: bgra[offset + 3])
    }

    public func pngData() throws -> Data {
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bgra) as CFData),
              let image = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                  bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: info),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw TerminalRendererError.imageEncoding("could not wrap \(width)x\(height) pixels") }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil)
        else { throw TerminalRendererError.imageEncoding("no PNG encoder") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw TerminalRendererError.imageEncoding("PNG encoding failed")
        }
        return output as Data
    }

    public func writePNG(to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try pngData().write(to: url)
    }
}
