import Foundation

public enum VoiceAudio {
  public static func level(rms: Float) -> Double {
    let db = 20 * log10(max(rms, 1e-6))
    return Double(min(max((db + 52) / 46, 0), 1))
  }

  public static func wav(_ pcm: Data) -> Data {
    var data = Data()
    func u32(_ v: UInt32) { var le = v.littleEndian; data.append(Data(bytes: &le, count: 4)) }
    func u16(_ v: UInt16) { var le = v.littleEndian; data.append(Data(bytes: &le, count: 2)) }
    data.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + pcm.count))
    data.append("WAVE".data(using: .ascii)!)
    data.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(16_000); u32(32_000); u16(2); u16(16)
    data.append("data".data(using: .ascii)!); u32(UInt32(pcm.count))
    data.append(pcm)
    return data
  }
}
