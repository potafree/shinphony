import CoreVideo
import XCTest
@testable import ShinphonyRemoteScreen

/// PR-A2 (#939) L1-4 `test_cross_channel_epoch_race`: a Region HD keyframe
/// that arrives over UDP (15 ms) before the SSH copies of Region (0x8B) and
/// VideoFormat (0x82) (+200 ms) still decodes, with the inline metadata
/// applied before the decode; the late TCP copies change nothing. Real
/// VideoToolbox encode and decode.
final class ScreenUDPEpochRaceTests: XCTestCase {
  private final class Recorder: ScreenHostClientDelegate {
    private let lock = NSLock()
    private var _events: [String] = []
    private var _keyframeRequests = 0
    var events: [String] { lock.lock(); defer { lock.unlock() }; return _events }
    var frames: Int { events.filter { $0 == "frame" }.count }
    var regions: [String] { events.filter { $0.hasPrefix("region") } }
    var keyframeRequests: Int { lock.lock(); defer { lock.unlock() }; return _keyframeRequests }
    func screenHostClient(_ c: ScreenHostClientSession, output data: Data) {
      let n = ((try? ScreenHostReader().feed(data)) ?? []).filter { $0 == .keyframeRequest }.count
      lock.lock(); _keyframeRequests += n; lock.unlock()
    }
    func screenHostClient(_ c: ScreenHostClientSession, status: String, message: String?) {}
    func screenHostClient(_ c: ScreenHostClientSession, resizedTo width: Int, height: Int) {}
    func screenHostClient(_ c: ScreenHostClientSession, frameAtMicros: Int64) {
      lock.lock(); _events.append("frame"); lock.unlock()
    }
    func screenHostClient(_ c: ScreenHostClientSession, probe argb: UInt32, atMicros: Int64) {}
    func screenHostClient(_ c: ScreenHostClientSession, clipboard text: String) {}
    func screenHostClient(_ c: ScreenHostClientSession, regionX x: Int, y: Int, width: Int, height: Int) {
      lock.lock(); _events.append("region \(x),\(y),\(width),\(height)"); lock.unlock()
    }
  }

  private struct Encoded {
    var codec: ScreenHostCodec
    var sets: [Data]
    var frames: [(keyframe: Bool, data: Data)]
  }

  private func picture(_ width: Int, _ height: Int, shade: UInt8) -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
    guard let b = buffer else { return nil }
    CVPixelBufferLockBaseAddress(b, [])
    let base = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(b)
    for y in 0..<height {
      for x in 0..<width {
        let p = base + y * stride + x * 4
        p[0] = shade &+ UInt8(truncatingIfNeeded: x); p[1] = UInt8(truncatingIfNeeded: y); p[2] = shade; p[3] = 255
      }
    }
    CVPixelBufferUnlockBaseAddress(b, [])
    return b
  }

  private func encode(_ width: Int, _ height: Int, count: Int) throws -> Encoded {
    let lock = NSLock()
    var sets: [Data]?
    var frames: [(Bool, Data)] = []
    let encoder = try ScreenVideoEncoder(width: width, height: height, prefer: .h264) { out in
      lock.lock(); defer { lock.unlock() }
      if sets == nil, let s = out.parameterSets { sets = s }
      frames.append((out.keyframe, out.data))
    }
    encoder.setBitrate(4_000_000)
    for i in 0..<count {
      let pic = try XCTUnwrap(picture(width, height, shade: UInt8(40 + i * 30)))
      encoder.encode(pic, captureMicros: UInt64(i + 1) * 33_000)
      XCTAssertTrue(eventually { lock.lock(); defer { lock.unlock() }; return frames.count == i + 1 })
    }
    encoder.close()
    lock.lock(); defer { lock.unlock() }
    return Encoded(codec: encoder.codec, sets: try XCTUnwrap(sets), frames: frames.map { (keyframe: $0.0, data: $0.1) })
  }

  func testUDPRegionKeyframeOvertakingTCPMetadataDecodesWithInlineMeta() throws {
    let full = try encode(320, 192, count: 1)
    let region = try encode(160, 96, count: 2)
    XCTAssertTrue(full.frames[0].keyframe)
    XCTAssertTrue(region.frames[0].keyframe)
    XCTAssertFalse(region.frames[1].keyframe, "second region frame is a P-frame")

    let recorder = Recorder()
    let client = ScreenHostClientSession(token: "t", helloSent: true)
    client.pingInterval = 3600
    client.delegate = recorder
    client.start()
    client.input(ScreenHostMessage.welcome(version: 1, width: 320, height: 192, codec: full.codec).encoded())
    client.input(ScreenHostMessage.videoFormat(codec: full.codec, parameterSets: full.sets).encoded())
    client.input(ScreenHostMessage.videoFrame(captureMicros: 1, keyframe: true, frameSeq: 1,
                                              data: full.frames[0].data).encoded())
    XCTAssertTrue(eventually { recorder.frames == 1 }, "TCP keyframe #1 decodes")
    XCTAssertEqual(client.lastDecodedFrameSeq, 1)

    // t = 15 ms: the Region HD keyframe #2 over UDP, Region + VideoFormat inline.
    let meta = ScreenUDPInlineMeta(regionX: 80, regionY: 48, regionW: 160, regionH: 96, codec: region.codec.rawValue,
                                   parameterSets: region.sets.map { [UInt8]($0) })
    client.receiveUDPFrame(ScreenUDPCompletedFrame(
      frameSeq: 2, flags: ScreenUDPWire.flagKeyframe | ScreenUDPWire.flagInlineMeta, formatEpoch: 2, regionEpoch: 1,
      envelope: ScreenUDPEnvelope.build(meta: meta, sample: [UInt8](region.frames[0].data))))
    XCTAssertTrue(eventually { recorder.frames == 2 }, "UDP keyframe decodes before the TCP metadata arrives")
    let buffer = try XCTUnwrap(client.copyPixelBuffer())
    XCTAssertEqual(CVPixelBufferGetWidth(buffer), 160, "region picture, not stretched to the full desktop")
    XCTAssertEqual(CVPixelBufferGetHeight(buffer), 96)
    XCTAssertEqual(recorder.events.suffix(2), ["region 80,48,160,96", "frame"], "region applied before the frame")

    // t = 200 ms: the SSH copies arrive late; they are duplicates of epochs already applied.
    client.input(ScreenHostMessage.region(x: 80, y: 48, width: 160, height: 96).encoded())
    client.input(ScreenHostMessage.videoFormat(codec: region.codec, parameterSets: region.sets).encoded())
    // P-frame #3 over UDP still decodes: the late VideoFormat did not reset the decoder.
    client.receiveUDPFrame(ScreenUDPCompletedFrame(frameSeq: 3, flags: 0, formatEpoch: 2, regionEpoch: 1,
                                                   envelope: [UInt8](region.frames[1].data)))
    XCTAssertTrue(eventually { recorder.frames == 3 }, "late TCP duplicates are ignored")
    // A TCP copy of an already decoded frame number is discarded.
    client.input(ScreenHostMessage.videoFrame(captureMicros: 3, keyframe: false, frameSeq: 3,
                                              data: region.frames[1].data).encoded())
    client.pingTickForTesting()

    print("SCREEN_UDP_EPOCH_RACE frames=\(recorder.frames) regions=\(recorder.regions.count) "
          + "keyframeRequests=\(recorder.keyframeRequests) lastDecoded=\(client.lastDecodedFrameSeq)")
    XCTAssertEqual(recorder.frames, 3)
    XCTAssertEqual(recorder.regions, ["region 80,48,160,96"], "0 mis-scaled frames, no second region change")
    XCTAssertEqual(recorder.keyframeRequests, 0, "0 decode errors")
    XCTAssertEqual(client.lastDecodedFrameSeq, 3)
    client.close()
  }

  func testTCPOnlyStreamStillAppliesEveryFormatAndRegionLike131() throws {
    let full = try encode(320, 192, count: 1)
    let region = try encode(160, 96, count: 1)
    let recorder = Recorder()
    let client = ScreenHostClientSession(token: "t", helloSent: true)
    client.pingInterval = 3600
    client.delegate = recorder
    client.start()
    client.input(ScreenHostMessage.welcome(version: 1, width: 320, height: 192, codec: full.codec).encoded())
    client.input(ScreenHostMessage.videoFormat(codec: full.codec, parameterSets: full.sets).encoded())
    client.input(ScreenHostMessage.videoFrame(captureMicros: 1, keyframe: true, data: full.frames[0].data).encoded())
    client.input(ScreenHostMessage.region(x: 80, y: 48, width: 160, height: 96).encoded())
    client.input(ScreenHostMessage.videoFormat(codec: region.codec, parameterSets: region.sets).encoded())
    client.input(ScreenHostMessage.videoFrame(captureMicros: 2, keyframe: true, data: region.frames[0].data).encoded())
    XCTAssertTrue(eventually { recorder.frames == 2 })
    client.input(ScreenHostMessage.region(x: 0, y: 0, width: 0, height: 0).encoded())
    client.input(ScreenHostMessage.videoFormat(codec: full.codec, parameterSets: full.sets).encoded())
    client.input(ScreenHostMessage.videoFrame(captureMicros: 3, keyframe: true, data: full.frames[0].data).encoded())
    XCTAssertTrue(eventually { recorder.frames == 3 })
    XCTAssertEqual(recorder.regions, ["region 80,48,160,96", "region 0,0,0,0"])
    XCTAssertEqual(recorder.keyframeRequests, 0)
    client.close()
  }
}
