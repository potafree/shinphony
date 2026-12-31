import CoreMedia
import CoreVideo
import VideoToolbox
import XCTest
@testable import ShinphonyRemoteScreen

/// L1-B (iter-20261221-131): streams whose parameter sets carry no VUI colour
/// description (Windows Media Foundation, Linux VA-API/OpenH264) decode as
/// BT.709, not the BT.601 VideoToolbox assumes for untagged video.
final class ScreenVideoCodecTests: XCTestCase {
  /// Parameter sets and one keyframe from an encoder given no colour
  /// properties, so its SPS has no colour description, like the other hosts.
  private func untaggedKeyframe(_ codec: ScreenHostCodec, width: Int, height: Int,
                                bgra: (UInt8, UInt8, UInt8)) throws -> ([Data], Data, ScreenHostCodec) {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
    let picture = try XCTUnwrap(buffer)
    CVPixelBufferLockBaseAddress(picture, [])
    let base = CVPixelBufferGetBaseAddress(picture)!.assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(picture)
    for y in 0..<height {
      for x in 0..<width {
        let p = base + y * stride + x * 4
        p[0] = bgra.0; p[1] = bgra.1; p[2] = bgra.2; p[3] = 255
      }
    }
    CVPixelBufferUnlockBaseAddress(picture, [])
    let lock = NSLock()
    var result: ([Data], Data)?
    let encoder = try ScreenVideoEncoder(width: width, height: height, prefer: codec) { out in
      lock.lock(); defer { lock.unlock() }
      if result == nil, out.keyframe, let sets = out.parameterSets { result = (sets, out.data) }
    }
    encoder.setBitrate(8_000_000)
    encoder.encode(picture, captureMicros: 1)
    XCTAssertTrue(eventually { lock.lock(); defer { lock.unlock() }; return result != nil })
    encoder.close()
    lock.lock(); defer { lock.unlock() }
    let got = try XCTUnwrap(result)
    return (got.0, got.1, encoder.codec)
  }

  private func attachment(_ buffer: CVPixelBuffer, _ key: CFString) -> String? {
    CVBufferCopyAttachment(buffer, key, nil) as? String
  }

  func testDecoderInjectsBT709LimitedColorExtensionsWhenVUIStripped() throws {
    for wanted in [ScreenHostCodec.h264, .hevc] {
      // Mid-saturation colour: BT.601 vs BT.709 matrices differ by > 10/255 on it.
      let (sets, frame, codec) = try untaggedKeyframe(wanted, width: 320, height: 192, bgra: (40, 160, 200))
      if codec != wanted { continue }  // no HEVC encoder on this machine

      let decoder = ScreenVideoDecoder()
      try decoder.configure(codec: codec, parameterSets: sets)
      let format = try XCTUnwrap(decoder.formatDescription)
      XCTAssertEqual(CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries)
                     as? String, kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String, "\(codec) primaries")
      XCTAssertEqual(CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction)
                     as? String, kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String, "\(codec) transfer")
      XCTAssertEqual(CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix)
                     as? String, kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2 as String, "\(codec) matrix")

      let image = try XCTUnwrap(decoder.decode(frame), "\(codec) keyframe decodes")
      XCTAssertEqual(attachment(image, kCVImageBufferColorPrimariesKey),
                     kCVImageBufferColorPrimaries_ITU_R_709_2 as String, "\(codec) output primaries")
      XCTAssertEqual(attachment(image, kCVImageBufferTransferFunctionKey),
                     kCVImageBufferTransferFunction_ITU_R_709_2 as String, "\(codec) output transfer")
      XCTAssertEqual(attachment(image, kCVImageBufferYCbCrMatrixKey),
                     kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String, "\(codec) output matrix")

      // The colour survives the round trip when both ends assume BT.709.
      let argb = try XCTUnwrap(ScreenHostClientSession.pixel(image, x: 160, y: 96))
      let r = Int(argb >> 16 & 0xFF), g = Int(argb >> 8 & 0xFF), b = Int(argb & 0xFF)
      let delta = max(abs(r - 200), abs(g - 160), abs(b - 40))
      print("SCREEN_BT709 codec=\(codec) decoded=(\(r),\(g),\(b)) want=(200,160,40) delta=\(delta)")
      XCTAssertLessThanOrEqual(delta, 2, "\(codec) colour delta against BT.709 reference")
      decoder.invalidate()
    }
  }

  func testDecoderFormatIsClearedOnInvalidate() throws {
    let decoder = ScreenVideoDecoder()
    let (sets, _, codec) = try untaggedKeyframe(.h264, width: 160, height: 96, bgra: (10, 20, 30))
    try decoder.configure(codec: codec, parameterSets: sets)
    XCTAssertNotNil(decoder.formatDescription)
    decoder.invalidate()
    XCTAssertNil(decoder.formatDescription)
  }
}
