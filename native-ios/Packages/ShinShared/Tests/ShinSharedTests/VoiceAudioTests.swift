import Foundation
import XCTest
@testable import ShinSharedShared

final class VoiceAudioTests: XCTestCase {
  func testWavHeaderFields() {
    let pcm = Data([1, 0, 2, 0])
    let wav = VoiceAudio.wav(pcm)
    XCTAssertEqual(wav.count, 44 + pcm.count)
    XCTAssertEqual(String(data: wav.prefix(4), encoding: .ascii), "RIFF")
    XCTAssertEqual(String(data: wav[8..<12], encoding: .ascii), "WAVE")
    XCTAssertEqual(String(data: wav[12..<16], encoding: .ascii), "fmt ")
    XCTAssertEqual(String(data: wav[36..<40], encoding: .ascii), "data")
    func u32(_ offset: Int) -> UInt32 {
      wav[offset..<offset + 4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian
    }
    func u16(_ offset: Int) -> UInt16 {
      wav[offset..<offset + 2].withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) }.littleEndian
    }
    XCTAssertEqual(u32(4), UInt32(36 + pcm.count))
    XCTAssertEqual(u32(24), 16_000)
    XCTAssertEqual(u32(28), 32_000)
    XCTAssertEqual(u16(22), 1)
    XCTAssertEqual(u16(34), 16)
    XCTAssertEqual(wav.suffix(4), pcm)
  }

  func testWavEmptyPcm() {
    let wav = VoiceAudio.wav(Data())
    XCTAssertEqual(wav.count, 44)
  }

  func testLevelScalingAndClamps() {
    XCTAssertEqual(VoiceAudio.level(rms: 0), 0, accuracy: 0.001)
    XCTAssertEqual(VoiceAudio.level(rms: 1), 1, accuracy: 0.001)
    XCTAssertEqual(VoiceAudio.level(rms: Float(pow(10.0, -29.0 / 20.0))), 0.5, accuracy: 0.01)
    XCTAssertEqual(VoiceAudio.level(rms: 0.5), VoiceAudio.level(rms: 0.5))
  }
}
