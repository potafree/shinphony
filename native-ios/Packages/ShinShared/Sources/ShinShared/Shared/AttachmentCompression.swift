import Foundation

public enum AttachmentCompression {
  public static let defaultMaxEdge = 2560.0
  public static let defaultQuality = 0.8

  public static func clampedQuality(_ quality: Double?) -> Double {
    min(max(quality ?? defaultQuality, 0.1), 1)
  }

  /// Long edge capped at `maxEdge`; never enlarged, and never zero.
  public static func targetSize(_ size: CGSize, maxEdge: Double) -> CGSize {
    let longest = max(size.width, size.height)
    guard longest.isFinite, longest > 0 else { return CGSize(width: 0, height: 0) }
    let scale = longest > maxEdge ? maxEdge / longest : 1
    return CGSize(
      width: max(1, (size.width * scale).rounded()),
      height: max(1, (size.height * scale).rounded())
    )
  }

  // MARK: - Video (VIDC, #593)

  /// The 1080p class: long edge ≤ 1920 and short edge ≤ 1080.
  public static let videoMaxLongEdge = 1920.0
  public static let videoMaxShortEdge = 1080.0
  /// HEVC average bit rate at a full 1920×1080 frame; smaller frames get a
  /// proportionally smaller budget. Presets keep the source's bit rate (a
  /// 12.8 Mbit/s screen recording stayed 12.8 Mbit/s), so the rate is set here.
  public static let videoHevcBitsPerSecondAt1080p = 3_000_000.0
  /// H.264 needs roughly half again as many bits for the same picture.
  public static let videoH264Factor = 1.5
  public static let videoMinBitsPerSecond = 500_000.0

  /// Scaled into the 1080p class (either orientation), never enlarged, with
  /// even dimensions because the encoders require them.
  /// 1206×2622 → 884×1920; 3840×2160 → 1920×1080; 1280×720 → 1280×720.
  public static func videoTargetSize(_ size: CGSize) -> CGSize {
    let width = abs(size.width)
    let height = abs(size.height)
    let longest = max(width, height)
    let shortest = min(width, height)
    guard longest.isFinite, shortest > 0 else { return CGSize(width: 0, height: 0) }
    let scale = min(1, videoMaxLongEdge / longest, videoMaxShortEdge / shortest)
    func even(_ value: Double) -> Double { max(2, (value * scale / 2).rounded() * 2) }
    return CGSize(width: even(width), height: even(height))
  }

  /// The average video bit rate for a target frame size.
  public static func videoBitsPerSecond(_ size: CGSize, hevc: Bool) -> Double {
    let pixels = abs(size.width * size.height)
    let fullFrame = videoMaxLongEdge * videoMaxShortEdge
    let base = videoHevcBitsPerSecondAt1080p * min(1, pixels / fullFrame)
    let rate = max(videoMinBitsPerSecond, base) * (hevc ? 1 : videoH264Factor)
    return rate.rounded()
  }

  /// False when the clip is already in the 1080p class and no richer than the
  /// rate it would get: re-encoding it would only cost quality and time.
  public static func videoNeedsTranscode(_ size: CGSize, sourceBitsPerSecond: Double) -> Bool {
    let target = videoTargetSize(size)
    guard target.width > 0 else { return false }
    let fits = target.width >= abs(size.width) - 1 && target.height >= abs(size.height) - 1
    if !fits { return true }
    guard sourceBitsPerSecond.isFinite, sourceBitsPerSecond > 0 else { return true }
    return sourceBitsPerSecond > videoBitsPerSecond(target, hevc: false) * 1.1
  }

  /// The export's own file and its per-export directory; never anything else.
  public static func removeScratch(_ output: URL) {
    let fileManager = FileManager.default
    try? fileManager.removeItem(at: output)
    let directory = output.deletingLastPathComponent()
    if directory.deletingLastPathComponent().lastPathComponent == "shinphony-compress",
      (try? fileManager.contentsOfDirectory(atPath: directory.path))?.isEmpty == true
    {
      try? fileManager.removeItem(at: directory)
    }
  }

  /// A fresh temporary file the app may read and upload. The system owns the
  /// directory; the picked original is never touched.
  public static func scratchFile(named name: String) throws -> URL {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("shinphony-compress", isDirectory: true)
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(
      at: directory,
      withIntermediateDirectories: true
    )
    return directory.appendingPathComponent(name)
  }

  /// Only a plain file name crosses back: no separators, no traversal, and a
  /// bounded length.
  public static func safeName(_ name: String, extension fileExtension: String) -> String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "attachment.\(fileExtension)" }
    let allowed = CharacterSet(
      charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 -_.@"
    )
    let cleaned = String(trimmed.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
    let bounded = String(cleaned.prefix(120))
    guard !bounded.isEmpty, bounded != ".", bounded != ".." else {
      return "attachment.\(fileExtension)"
    }
    return bounded
  }
}
