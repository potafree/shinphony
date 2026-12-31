import AVFoundation
import Foundation
import ShinL10n
import ShinShared

/// Failure to prepare/export a smaller video (the caller uploads the original).
public struct AttachmentExportError: Error, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
}

/// Port of ios/Runner/VideoTranscoder.swift (VIDC, #593): re-encodes a picked video into the 1080p class at an explicit bit rate
/// (VIDC, #593). `AVAssetExportSession` presets scale the picture but keep the
/// source's bit rate, so an iPhone screen recording came back about as large as
/// it went in and the app uploaded the original.
///
/// HEVC first, H.264 when the HEVC encoder is unavailable. Audio is re-encoded
/// as AAC (at most stereo). The track's orientation is kept; metadata
/// (location included) is not copied. Nothing here touches the source file.
public final class VideoTranscoder {
  public enum Outcome {
    /// The file at the output URL is ready.
    case completed
    /// Already in the 1080p class at a modest rate: nothing to do.
    case unnecessary
    case cancelled
    case failed(Error?)
  }

  public struct Failure: Error { public let reason: String; public init(reason: String) { self.reason = reason } }

  private let source: URL
  private let output: URL
  private let lock = NSLock()
  private var cancelled = false
  private var reader: AVAssetReader?

  private let allowHevc: Bool

  /// [allowHevc] false forces the H.264 path (tests).
  public init(source: URL, output: URL, allowHevc: Bool = true) {
    self.source = source
    self.output = output
    self.allowHevc = allowHevc
  }

  /// Safe from any thread; the running `run()` stops within a few frames.
  public func cancel() {
    lock.lock()
    cancelled = true
    let reader = self.reader
    lock.unlock()
    // The writer is cancelled by `run()` on its own thread once the pumps
    // stop; cancelling it here could leave a pump waiting for a callback
    // that never comes.
    reader?.cancelReading()
  }

  private var isCancelled: Bool {
    lock.lock()
    defer { lock.unlock() }
    return cancelled
  }

  /// Blocks the calling (background) thread until the file is written.
  public func run() -> Outcome {
    let asset = AVURLAsset(url: source)
    guard let videoTrack = asset.tracks(withMediaType: .video).first else {
      return .failed(Failure(reason: "no video track"))
    }
    let natural = videoTrack.naturalSize
    let sourceRate = Double(videoTrack.estimatedDataRate)
    guard AttachmentCompression.videoNeedsTranscode(natural, sourceBitsPerSecond: sourceRate)
    else { return .unnecessary }
    let target = AttachmentCompression.videoTargetSize(natural)
    guard target.width > 0 else { return .failed(Failure(reason: "empty frame")) }

    for hevc in allowHevc ? [true, false] : [false] {
      if isCancelled { return .cancelled }
      try? FileManager.default.removeItem(at: output)
      let outcome = attempt(asset: asset, videoTrack: videoTrack, target: target, hevc: hevc)
      switch outcome {
      case .failed where hevc && !isCancelled:
        continue  // no HEVC encoder here: try H.264
      default:
        return outcome
      }
    }
    return .failed(nil)
  }

  private func attempt(
    asset: AVAsset,
    videoTrack: AVAssetTrack,
    target: CGSize,
    hevc: Bool
  ) -> Outcome {
    let reader: AVAssetReader
    let writer: AVAssetWriter
    do {
      reader = try AVAssetReader(asset: asset)
      writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
    } catch {
      return .failed(error)
    }
    writer.shouldOptimizeForNetworkUse = true

    let videoOut = AVAssetReaderTrackOutput(
      track: videoTrack,
      outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
      ]
    )
    videoOut.alwaysCopiesSampleData = false
    let bitRate = videoBitRate(target: target, hevc: hevc)
    var compression: [String: Any] = [
      AVVideoAverageBitRateKey: bitRate,
      AVVideoMaxKeyFrameIntervalDurationKey: 2,
      AVVideoAllowFrameReorderingKey: true,
    ]
    if !hevc { compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
    let videoSettings: [String: Any] = [
      AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
      AVVideoWidthKey: Int(target.width),
      AVVideoHeightKey: Int(target.height),
      AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill,
      AVVideoCompressionPropertiesKey: compression,
      // SDR BT.709 out: an HDR (HLG / Dolby Vision) camera clip read as 8-bit
      // is converted rather than tagged wrong and played back washed out.
      AVVideoColorPropertiesKey: [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
      ],
    ]
    guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
      return .failed(Failure(reason: hevc ? "no HEVC encoder" : "no H.264 encoder"))
    }
    let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    videoIn.expectsMediaDataInRealTime = false
    videoIn.transform = videoTrack.preferredTransform
    guard reader.canAdd(videoOut), writer.canAdd(videoIn) else {
      return .failed(Failure(reason: "video track not supported"))
    }
    reader.add(videoOut)
    writer.add(videoIn)

    var pairs: [(AVAssetReaderTrackOutput, AVAssetWriterInput)] = [(videoOut, videoIn)]
    if let audioTrack = asset.tracks(withMediaType: .audio).first {
      let channels = audioChannels(audioTrack)
      let sampleRate = audioSampleRate(audioTrack)
      let audioOut = AVAssetReaderTrackOutput(
        track: audioTrack,
        outputSettings: [
          AVFormatIDKey: kAudioFormatLinearPCM,
          AVNumberOfChannelsKey: channels,
          AVSampleRateKey: sampleRate,
        ]
      )
      let audioIn = AVAssetWriterInput(
        mediaType: .audio,
        outputSettings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC,
          AVNumberOfChannelsKey: channels,
          AVSampleRateKey: sampleRate,
          AVEncoderBitRateKey: channels > 1 ? 128_000 : 64_000,
        ]
      )
      audioIn.expectsMediaDataInRealTime = false
      // A clip whose audio cannot be read is still worth sending smaller;
      // skipping it beats uploading the full-size original.
      if reader.canAdd(audioOut), writer.canAdd(audioIn) {
        reader.add(audioOut)
        writer.add(audioIn)
        pairs.append((audioOut, audioIn))
      }
    }

    lock.lock()
    if cancelled {
      lock.unlock()
      return .cancelled
    }
    self.reader = reader
    lock.unlock()
    defer {
      lock.lock()
      self.reader = nil
      lock.unlock()
    }

    guard reader.startReading() else { return .failed(reader.error) }
    guard writer.startWriting() else {
      reader.cancelReading()
      return .failed(writer.error)
    }
    writer.startSession(atSourceTime: .zero)

    let group = DispatchGroup()
    let queue = DispatchQueue(label: "shinphony.video.transcode", qos: .utility)
    for (out, input) in pairs {
      group.enter()
      let finishedBox = FinishedBox()
      input.requestMediaDataWhenReady(on: queue) {
        while input.isReadyForMoreMediaData && !finishedBox.value {
          if reader.status != .reading {
            finishedBox.value = true
          } else if let buffer = out.copyNextSampleBuffer() {
            if !input.append(buffer) { finishedBox.value = true }
          } else {
            finishedBox.value = true
          }
          if finishedBox.value {
            input.markAsFinished()
            group.leave()
          }
        }
      }
    }
    // A cancelled writer input may never call back again, so the wait also
    // watches the cancel flag rather than trusting every pump to finish.
    while group.wait(timeout: .now() + .milliseconds(100)) == .timedOut {
      if isCancelled { break }
    }

    if isCancelled || reader.status == .cancelled {
      writer.cancelWriting()
      waitForWriterSettled(writer)
      return .cancelled
    }
    if reader.status == .failed || writer.status == .failed {
      let error = writer.error ?? reader.error
      writer.cancelWriting()
      waitForWriterSettled(writer)
      return .failed(error)
    }
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    if isCancelled { return .cancelled }
    return writer.status == .completed ? .completed : .failed(writer.error)
  }

  // Computed from ShinShared's public constants: calling
  // AttachmentCompression.videoBitsPerSecond cross-module crashes the
  // release frontend (ModularizationError) in this toolchain.
  private func videoBitRate(target: CGSize, hevc: Bool) -> Double {
    let pixels = abs(target.width * target.height)
    let fullFrame = AttachmentCompression.videoMaxLongEdge * AttachmentCompression.videoMaxShortEdge
    let base = AttachmentCompression.videoHevcBitsPerSecondAt1080p * min(1.0, pixels / fullFrame)
    let rate = max(AttachmentCompression.videoMinBitsPerSecond, base) * (hevc ? 1.0 : AttachmentCompression.videoH264Factor)
    return rate.rounded()
  }

  /// cancelWriting() tears the writer down asynchronously; wait (bounded)
  /// for it to settle so the caller can remove the scratch file at once
  /// instead of racing the writer's last flush.
  private func waitForWriterSettled(_ writer: AVAssetWriter) {
    let deadline = Date().addingTimeInterval(0.5)
    while writer.status == .writing && Date() < deadline {
      Thread.sleep(forTimeInterval: 0.005)
    }
  }

  private func audioChannels(_ track: AVAssetTrack) -> Int {
    let descriptions = track.formatDescriptions as? [CMAudioFormatDescription] ?? []
    let channels = descriptions.first
      .flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame }
      .map(Int.init) ?? 2
    return min(max(channels, 1), 2)
  }

  private func audioSampleRate(_ track: AVAssetTrack) -> Double {
    let descriptions = track.formatDescriptions as? [CMAudioFormatDescription] ?? []
    let rate = descriptions.first
      .flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mSampleRate } ?? 44_100
    return [44_100.0, 48_000.0].contains(rate) ? rate : 44_100
  }
}

/// The export registry behind `AttachmentCompressionNative` (port of the
/// Flutter plugin's token bookkeeping): a cancel token that arrives before
/// its export starts is remembered, so that export never starts; a running
/// export is cancelled in place. Scratch files are removed on every path
/// except a completed export the caller accepted.
public final class VideoAttachmentExporter: @unchecked Sendable {
    private let lock = NSLock()
    private var exports: [String: VideoTranscoder] = [:]
    private var cancelledTokens: Set<String> = []

    public init() {}

    public func exportVideo(path: String, name: String, cancelToken: String?) async throws -> (path: String, bytes: Int)? {
        guard !path.isEmpty else { throw AttachmentExportError("A video path is required") }
        let output: URL
        do {
            output = try AttachmentCompression.scratchFile(
                named: AttachmentCompression.safeName(name, extension: "mp4"))
        } catch {
            throw AttachmentExportError(L10n.Logic.videoNotPrepared)
        }
        let transcoder = VideoTranscoder(source: URL(fileURLWithPath: path), output: output)
        let token = cancelToken
        if let token, !register(transcoder, token: token) {
            removeScratchSettled(output)
            return nil
        }
        // The blocking run() stays off the cooperative pool; only a small
        // Sendable code crosses back.
        let code = await Task.detached(priority: .utility) { () -> Int in
            switch transcoder.run() {
            case .completed: return 0
            case .unnecessary: return 1
            case .cancelled: return 2
            case .failed: return 3
            }
        }.value
        if let token { unregister(token) }
        switch code {
        case 0:
            let bytes = ((try? FileManager.default.attributesOfItem(atPath: output.path)[.size] as? NSNumber)?.intValue) ?? 0
            if bytes <= 0 {
                AttachmentCompression.removeScratch(output)
                return nil
            }
            return (output.path, bytes)
        case 1, 2:
            removeScratchSettled(output)
            return nil
        default:
            removeScratchSettled(output)
            throw AttachmentExportError(L10n.Logic.videoNotExported)
        }
    }

    public func cancelVideoExport(_ token: String) async {
        let transcoder = lock.withLock { () -> VideoTranscoder? in
            let current = exports[token]
            if current == nil { cancelledTokens.insert(token) }
            return current
        }
        transcoder?.cancel()
    }

    /// AVAssetWriter leaves a `.sb-` temp beside the output while it tears
    /// down after a cancel; remove the scratch with a bounded retry (and
    /// sweep that temp in our own scratch directory) so no file is left.
    private func removeScratchSettled(_ output: URL) {
        let directory = output.deletingLastPathComponent()
        for _ in 0..<20 {
            AttachmentCompression.removeScratch(output)
            if let contents = try? FileManager.default.contentsOfDirectory(atPath: directory.path) {
                for name in contents where name.hasPrefix(output.lastPathComponent + ".sb-") {
                    try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
                }
            }
            AttachmentCompression.removeScratch(output)
            if !FileManager.default.fileExists(atPath: directory.path) { return }
            Thread.sleep(forTimeInterval: 0.025)
        }
        AttachmentCompression.removeScratch(output)
    }

    /// False when the token was cancelled before the export started.
    private func register(_ transcoder: VideoTranscoder, token: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelledTokens.remove(token) != nil { return false }
        exports[token] = transcoder
        return true
    }

    private func unregister(_ token: String) {
        lock.lock()
        exports[token] = nil
        lock.unlock()
    }
}

private final class FinishedBox: @unchecked Sendable {
  private let lock = NSLock()
  private var stored = false
  var value: Bool {
    get { lock.withLock { stored } }
    set { lock.withLock { stored = newValue } }
  }
}
