import Compression
import Foundation
import GhosttyVT

// Synchronous PNG decoding for Kitty `f=100` payloads, ported from
// packages/ghostty_vt/lib/src/png.dart. libghostty-vt ships no PNG decoder:
// it calls back into the host synchronously from inside the VT parser, so
// the decode must be synchronous and bounded. Supported: non-interlaced,
// bit depth 8, colour types 0 (grey), 2 (RGB) and 6 (RGBA). Everything
// else is rejected rather than guessed at.

public struct DecodedPng {
    public var width: Int
    public var height: Int
    public var rgba: [UInt8]
    public init(width: Int, height: Int, rgba: [UInt8]) {
        self.width = width
        self.height = height
        self.rgba = rgba
    }
}

private var pngDecoderOverride: (([UInt8]) -> DecodedPng?)?
private var pngDecodeInstalled = false
private var pngSizeLimitLogged = false

private let decodePngTrampoline: GhosttySysDecodePngFn = { _, allocator, data, length, out in
    guard let allocator, let data, let out, length > 0 else { return false }
    if length > Terminal.maxDecodedPngBytes {
        if !pngSizeLimitLogged {
            pngSizeLimitLogged = true
            print("ghostty_vt: refusing a \(length)-byte PNG (limit \(Terminal.maxDecodedPngBytes)): "
                + "the decode runs inside the VT parser")
        }
        return false
    }
    let bytes = Array(UnsafeBufferPointer(start: data, count: length))
    let decoder = pngDecoderOverride ?? PngDecoder.decode
    guard let decoded = decoder(bytes) else { return false }
    let size = decoded.rgba.count
    guard let pixels = ghostty_alloc(allocator, size) else { return false }
    _ = decoded.rgba.withUnsafeBufferPointer { src in
        UnsafeMutableBufferPointer(start: pixels, count: size).update(from: src)
    }
    out.pointee.width = UInt32(clamping: decoded.width)
    out.pointee.height = UInt32(clamping: decoded.height)
    out.pointee.data = pixels
    out.pointee.data_len = size
    return true
}

/// Installs the process-wide PNG decoder Kitty `f=100` payloads need.
/// Pass a decoder to replace the built-in one (tests count calls this way);
/// call with no argument to restore the built-in decoder.
public func installPngDecoder(_ decoder: (([UInt8]) -> DecodedPng?)? = nil) {
    pngDecoderOverride = decoder
    if pngDecodeInstalled { return }
    let result = ghostty_sys_set(
        GHOSTTY_SYS_OPT_DECODE_PNG,
        unsafeBitCast(decodePngTrampoline, to: UnsafeMutableRawPointer.self))
    if result == GHOSTTY_SUCCESS {
        pngDecodeInstalled = true
    }
}

public func uninstallPngDecoder() {
    guard pngDecodeInstalled else { return }
    _ = ghostty_sys_set(GHOSTTY_SYS_OPT_DECODE_PNG, nil)
    pngDecodeInstalled = false
    pngDecoderOverride = nil
}

public enum PngDecoder {
    /// Bounds peak work before native storage can enforce its own budget.
    public static let maxPixels = (16 << 20) / 4
    public static let maxDimension = 16384

    public static func decode(_ data: [UInt8]) -> DecodedPng? {
        guard data.count <= (2 << 20), data.count >= 8,
              data[0] == 0x89, data[1] == 0x50, data[2] == 0x4E, data[3] == 0x47 else { return nil }
        var offset = 8
        var width: Int?
        var height: Int?
        var bitDepth: UInt8?
        var colourType: UInt8?
        var interlace: UInt8?
        var idat: [UInt8] = []
        while offset + 8 <= data.count {
            let length = readUint32(data, offset)
            let start = offset + 8
            guard start + length + 4 <= data.count else { return nil }
            let chunk = Array(data[start ..< start + length])
            let type = String(bytes: data[offset + 4 ..< offset + 8], encoding: .ascii) ?? ""
            switch type {
            case "IHDR":
                guard length == 13, width == nil else { return nil }
                width = readUint32(chunk, 0)
                height = readUint32(chunk, 4)
                bitDepth = chunk[8]
                colourType = chunk[9]
                interlace = chunk[12]
                guard let width, let height, width > 0, height > 0,
                      width <= maxDimension, height <= maxDimension,
                      width * height <= maxPixels else { return nil }
            case "IDAT":
                idat += chunk
            case "IEND":
                break
            default:
                break
            }
            if type == "IEND" { break }
            offset = start + length + 4
        }
        guard let width, let height, bitDepth == 8, interlace == 0 else { return nil }
        let channels: Int
        switch colourType {
        case 0: channels = 1
        case 2: channels = 3
        case 6: channels = 4
        default: return nil
        }
        let stride = width * channels
        let expectedBytes = (stride + 1) * height
        guard let raw = inflateBounded(idat, limit: expectedBytes), raw.count == expectedBytes else { return nil }

        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        var previous = [UInt8](repeating: 0, count: stride)
        var current = [UInt8](repeating: 0, count: stride)
        var source = 0
        for y in 0 ..< height {
            let filter = raw[source]
            source += 1
            current.replaceSubrange(0 ..< stride, with: raw[source ..< source + stride])
            source += stride
            for x in 0 ..< stride {
                let left = x >= channels ? Int(current[x - channels]) : 0
                let up = Int(previous[x])
                let upLeft = x >= channels ? Int(previous[x - channels]) : 0
                let predictor: Int
                switch filter {
                case 0: predictor = 0
                case 1: predictor = left
                case 2: predictor = up
                case 3: predictor = (left + up) >> 1
                case 4: predictor = paeth(left, up, upLeft)
                default: return nil
                }
                current[x] = UInt8((Int(current[x]) + predictor) & 0xFF)
            }
            let rowBase = y * width * 4
            for x in 0 ..< width {
                let base = x * channels
                let out = rowBase + x * 4
                switch channels {
                case 4:
                    rgba[out] = current[base]
                    rgba[out + 1] = current[base + 1]
                    rgba[out + 2] = current[base + 2]
                    rgba[out + 3] = current[base + 3]
                case 3:
                    rgba[out] = current[base]
                    rgba[out + 1] = current[base + 1]
                    rgba[out + 2] = current[base + 2]
                    rgba[out + 3] = 255
                default:
                    let value = current[base]
                    rgba[out] = value
                    rgba[out + 1] = value
                    rgba[out + 2] = value
                    rgba[out + 3] = 255
                }
            }
            previous = current
            current = [UInt8](repeating: 0, count: stride)
        }
        return DecodedPng(width: width, height: height, rgba: rgba)
    }

    private static func readUint32(_ data: [UInt8], _ offset: Int) -> Int {
        (Int(data[offset]) << 24) | (Int(data[offset + 1]) << 16) | (Int(data[offset + 2]) << 8) | Int(data[offset + 3])
    }

    private static func paeth(_ left: Int, _ up: Int, _ upLeft: Int) -> Int {
        let estimate = left + up - upLeft
        let toLeft = abs(estimate - left)
        let toUp = abs(estimate - up)
        let toUpLeft = abs(estimate - upLeft)
        if toLeft <= toUp && toLeft <= toUpLeft { return left }
        if toUp <= toUpLeft { return up }
        return upLeft
    }

    /// Inflates zlib data with a hard output bound: more than `limit`
    /// bytes out (a decompression bomb) is a failure, never an allocation.
    /// Apple's COMPRESSION_ZLIB is raw DEFLATE (no zlib wrapper), so the
    /// 2-byte zlib header and 4-byte adler are stripped here; one-shot
    /// decode into a destination with slack, then require the produced
    /// size to be exactly the bound the PNG header promised.
    private static func inflateBounded(_ compressed: [UInt8], limit: Int) -> [UInt8]? {
        guard compressed.count > 6, limit > 0,
              (compressed[0] & 0x0F) == 8,
              ((Int(compressed[0]) << 8) | Int(compressed[1])) % 31 == 0 else { return nil }
        let compressed = Array(compressed[2 ..< compressed.count - 4])
        let slack = 4096
        var out = [UInt8](repeating: 0, count: limit + slack)
        var scratch = [UInt8](repeating: 0, count: compression_decode_scratch_buffer_size(COMPRESSION_ZLIB))
        let produced = compressed.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                scratch.withUnsafeMutableBufferPointer { scr in
                    compression_decode_buffer(
                        dst.baseAddress!, dst.count, src.baseAddress!, src.count, scr.baseAddress!, COMPRESSION_ZLIB)
                }
            }
        }
        guard produced == limit else { return nil }
        return Array(out.prefix(limit))
    }
}

/// Encodes an APC sequence that transmits and displays a PNG through the
/// Kitty graphics protocol, mirroring Dart `kittyPngApc`. Chunks are
/// limited to 4096 base64 characters, as the protocol requires.
public func kittyPngApc(_ png: [UInt8], imageId: Int = 1, columns: Int = 0, rows: Int = 0) -> String {
    let encoded = Data(png).base64EncodedString()
    let chunkSize = 4096
    var result = ""
    var offset = encoded.startIndex
    var first = true
    while offset < encoded.endIndex {
        let end = encoded.index(offset, offsetBy: chunkSize, limitedBy: encoded.endIndex) ?? encoded.endIndex
        var controls: [String] = []
        if first {
            controls += ["a=T", "f=100", "q=2", "i=\(imageId)"]
            if columns > 0 { controls.append("c=\(columns)") }
            if rows > 0 { controls.append("r=\(rows)") }
        }
        controls.append("m=\(end < encoded.endIndex ? 1 : 0)")
        result += "\u{1B}_G\(controls.joined(separator: ","));\(encoded[offset ..< end])\u{1B}\\"
        offset = end
        first = false
    }
    return result
}
