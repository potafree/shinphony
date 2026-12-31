import Foundation
import ImageIO
import ShinL10n
import UniformTypeIdentifiers
import ShinShared
import ShinVideoTranscoder

/// What a picker pick becomes before upload: Smaller (re-encode) or Original.
public enum AttachmentQuality: Sendable {
    case smaller
    case original
}

/// The remembered Upload size choice, per device (default: Smaller).
public struct AttachmentQualityStore {
    public static let preferenceKey = "shinphony.attachmentQuality.v1"
    private let readValue: () -> String?
    private let writeValue: (String) -> Void

    public init(defaults: UserDefaults = .standard) {
        self.init(
            read: { defaults.string(forKey: Self.preferenceKey) },
            write: { defaults.set($0, forKey: Self.preferenceKey) })
    }

    public init(read: @escaping () -> String?, write: @escaping (String) -> Void) {
        readValue = read
        writeValue = write
    }

    public func load() -> AttachmentQuality {
        switch readValue() {
        case "original": return .original
        default: return .smaller
        }
    }

    public func save(_ quality: AttachmentQuality) {
        writeValue(quality == .smaller ? "smaller" : "original")
    }
}

/// One picked attachment: a file, or bytes already in memory (the screenshot
/// editor hands over PNG bytes).
public struct AttachmentInput: Sendable {
    public var url: URL?
    public var data: Data?
    public var name: String
    public var mimeType: String?
    /// Declared size when the real one is not known yet (large-video prompt).
    public var declaredBytes: Int?

    public init(fileURL: URL, name: String, mimeType: String?, declaredBytes: Int? = nil) {
        self.url = fileURL
        self.name = name
        self.mimeType = mimeType
        self.declaredBytes = declaredBytes
    }

    public init(data: Data, name: String, mimeType: String?, declaredBytes: Int? = nil) {
        self.data = data
        self.name = name
        self.mimeType = mimeType
        self.declaredBytes = declaredBytes
    }

    public var byteCount: Int {
        if let declaredBytes { return declaredBytes }
        if let data { return data.count }
        if let url {
            return ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue) ?? 0
        }
        return 0
    }
}

/// One attachment after the Smaller decision.
public struct PreparedAttachment: Sendable {
    public var url: URL?
    public var data: Data?
    public var name: String
    public var mimeType: String?
    public var originalBytes: Int
    public var bytes: Int
    /// True when the bytes are the picked bytes (Original, or a fallback).
    public var usedOriginal: Bool
    /// One plain line for the user when Smaller could not be applied.
    public var note: String?
    /// True when `url` is an export scratch file owned by the pipeline.
    public var isScratch: Bool

    public init(url: URL?, data: Data?, name: String, mimeType: String?, originalBytes: Int, bytes: Int, usedOriginal: Bool, note: String? = nil, isScratch: Bool = false) {
        self.url = url
        self.data = data
        self.name = name
        self.mimeType = mimeType
        self.originalBytes = originalBytes
        self.bytes = bytes
        self.usedOriginal = usedOriginal
        self.note = note
        self.isScratch = isScratch
    }
}

/// The platform seam. A nil answer means "nothing smaller for this input":
/// the file is uploaded as picked, with no warning. A thrown error is a real
/// failure: the original is uploaded with one trace line.
public protocol AttachmentCompressionNative: Sendable {
    func compressPhoto(_ bytes: Data, maxEdge: Int, quality: Double, keepPNG: Bool) async throws -> Data?
    func exportVideo(path: String, name: String, cancelToken: String?) async throws -> (path: String, bytes: Int)?
    func cancelVideoExport(_ token: String) async
}

public enum AttachmentMediaRules {
    /// The same media rule the picker and the editor share: a photo is
    /// re-encoded, a video is exported, neither guessed from the path alone.
    public static func isVideo(name: String, mimeType: String?) -> Bool {
        if mimeType?.lowercased().hasPrefix("video/") == true { return true }
        let lower = name.lowercased()
        return [".mp4", ".m4v", ".mov", ".webm", ".mkv", ".avi", ".3gp"].contains { lower.hasSuffix($0) }
    }

    /// A screenshot is a PNG: its text has no tolerance for JPEG artifacts,
    /// so it is never re-encoded to JPEG, only downscaled when over the cap.
    public static func isPNG(name: String, mimeType: String?) -> Bool {
        if mimeType?.lowercased() == "image/png" { return true }
        return name.lowercased().hasSuffix(".png")
    }

    /// The one line a video gets before it is transferred, e.g.
    /// `20 MB → about 7 MB`. Nil when there is no useful estimate.
    public static func videoSizeLine(originalBytes: Int) -> String? {
        if originalBytes < (2 << 20) { return nil }
        let estimate = Int((Double(originalBytes) * 0.35).rounded())
        if estimate >= originalBytes { return nil }
        return L10n.Logic.sizeEstimate(bytesLabel(originalBytes), bytesLabel(estimate))
    }

    /// A size a person reads, for the Smaller line.
    public static func bytesLabel(_ bytes: Int) -> String {
        func trimmed(_ value: String) -> String {
            value.hasSuffix(".0") ? String(value.dropLast(2)) : value
        }
        if bytes >= (1 << 30) {
            return "\(trimmed(String(format: "%.1f", Double(bytes) / Double(1 << 30)))) GB"
        }
        if bytes >= (10 << 20) { return "\(Int((Double(bytes) / Double(1 << 20)).rounded())) MB" }
        if bytes >= (1 << 20) {
            return "\(trimmed(String(format: "%.1f", Double(bytes) / Double(1 << 20)))) MB"
        }
        if bytes <= 0 { return "0 KB" }
        return "\(Int((Double(bytes) / 1024).rounded())) KB"
    }

    /// The capsule's preparing lines: `Preparing` or `Preparing 3 files`,
    /// over the one video size estimate, or else the single file's name.
    public static func preparingLines(
        items: [(name: String, video: Bool, bytes: Int)],
        offersSmaller: Bool
    ) -> (primary: String, detail: String?) {
        let primary = items.count == 1 ? L10n.Logic.preparing : L10n.Logic.preparingFiles(items.count)
        if offersSmaller {
            for item in items where item.video {
                if let line = videoSizeLine(originalBytes: item.bytes) {
                    return (primary, line)
                }
            }
        }
        return (primary, items.count == 1 ? items[0].name : nil)
    }

    /// The name the uploaded file gets: the picked stem with the extension
    /// the bytes really are (JPEG/PNG/MP4), delimiters sanitized.
    public static func smallerName(_ name: String, extension fileExtension: String) -> String {
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let stemmed: String
        if let dot = base.lastIndex(of: "."), dot > base.startIndex {
            stemmed = String(base[..<dot])
        } else {
            stemmed = base.isEmpty ? "attachment" : base
        }
        let banned = CharacterSet(charactersIn: "\\/<>:\"|?*\u{01}")
        let cleaned = String(stemmed.unicodeScalars.map { banned.contains($0) || $0.value < 0x20 ? "_" : Character($0) })
        return "\(cleaned)\(fileExtension)"
    }

    /// Deletes an exported video after a cancel. Only a file inside the
    /// export's scratch directory is ever removed; a picked original never is.
    public static func deleteScratchFile(_ path: String) {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            .map(String.init)
        let backslashParts = path.split(separator: "\\", omittingEmptySubsequences: false).map(String.init)
        guard parts.contains("shinphony-compress") || backslashParts.contains("shinphony-compress") else { return }
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return }
        try? fm.removeItem(atPath: path)
        let parent = (path as NSString).deletingLastPathComponent
        if let contents = try? fm.contentsOfDirectory(atPath: parent), contents.isEmpty {
            try? fm.removeItem(atPath: parent)
        }
    }
}

/// Turns picked files into upload files under the Smaller setting. Every
/// failure path returns the original file plus one line, so the caller
/// uploads everything the user picked.
public final class AttachmentPreparer: @unchecked Sendable {
    public static var fallbackNote: String { L10n.Logic.smallerFallback }
    /// Plan V: long edge ≤ 2560 px, JPEG quality 0.8.
    public static let photoMaxEdge = 2560
    public static let photoQuality = 0.8

    private let native: AttachmentCompressionNative
    private let available: Bool
    private let trace: @Sendable (String) -> Void
    nonisolated(unsafe) private static var nextExport = 1
    private static let exportLock = NSLock()

    public init(
        native: AttachmentCompressionNative,
        available: Bool = true,
        trace: @escaping @Sendable (String) -> Void = { print($0) }
    ) {
        self.native = native
        self.available = available
        self.trace = trace
    }

    /// The production preparer: ImageIO photos + the AVFoundation transcoder.
    public static func platform(trace: @escaping @Sendable (String) -> Void = { print($0) }) -> AttachmentPreparer {
        AttachmentPreparer(native: PlatformAttachmentCompression(), available: true, trace: trace)
    }

    public func prepare(
        _ input: AttachmentInput,
        quality: AttachmentQuality = .smaller,
        smallerAllowed: Bool = true,
        batch: AttachmentUploadBatch? = nil
    ) async throws -> PreparedAttachment {
        try batch?.throwIfCancelled()
        let originalBytes = input.byteCount
        func original(note: String? = nil) -> PreparedAttachment {
            PreparedAttachment(
                url: input.url, data: input.data, name: input.name, mimeType: input.mimeType,
                originalBytes: originalBytes, bytes: originalBytes, usedOriginal: true, note: note)
        }
        guard smallerAllowed, quality == .smaller, available else { return original() }
        do {
            guard let smaller = try await smallerFile(input, batch: batch) else { return original() }
            if originalBytes > 0 && smaller.bytes >= originalBytes {
                // Not smaller is not worth uploading or a warning.
                if let url = smaller.url, smaller.isScratch {
                    AttachmentMediaRules.deleteScratchFile(url.path)
                }
                return original()
            }
            return smaller
        } catch is AttachmentUploadCancelled {
            throw AttachmentUploadCancelled()
        } catch {
            try batch?.throwIfCancelled()
            trace("ATTACHMENT stage=compress_failed error=\(String(describing: type(of: error)))")
            return original(note: Self.fallbackNote)
        }
    }

    private func smallerFile(_ input: AttachmentInput, batch: AttachmentUploadBatch?) async throws -> PreparedAttachment? {
        if AttachmentMediaRules.isVideo(name: input.name, mimeType: input.mimeType) {
            let source: URL
            if let url = input.url {
                source = url
            } else if let data = input.data {
                let scratch = try AttachmentCompression.scratchFile(named: AttachmentCompression.safeName(input.name, extension: "tmp"))
                try data.write(to: scratch)
                source = scratch
            } else {
                return nil
            }
            let name = AttachmentMediaRules.smallerName(input.name, extension: ".mp4")
            let exportNumber = Self.exportLock.withLock { () -> Int in
                defer { Self.nextExport += 1 }
                return Self.nextExport
            }
            let token: String? = batch.map { "\($0.id)-\(exportNumber)" }
            // The batch's cancel listener is synchronous, so the native cancel
            // runs as a task of its own; `pendingCancel` carries it back to this
            // path so a cancelled prepare does not return before the export has
            // actually been stopped (#623). `native` is captured strongly: a
            // cancel dropped because the preparer went away would leave the
            // native export running with nothing left to stop it.
            let pendingCancel = PendingExportCancel()
            let stop: (@Sendable () -> Void)? = batch.map { b in
                b.onCancel { [native] in
                    guard let token else { return }
                    pendingCancel.schedule { await native.cancelVideoExport(token) }
                }
            }
            defer { stop?() }
            let result: (path: String, bytes: Int)?
            do {
                result = try await native.exportVideo(path: source.path, name: name, cancelToken: token)
            } catch {
                if batch?.isCancelled == true {
                    await pendingCancel.drain()
                    throw AttachmentUploadCancelled()
                }
                throw error
            }
            if batch?.isCancelled == true {
                // A late completion (H3): the export is stopped first, then its
                // scratch file (which the exporter can no longer re-create) is
                // ours to delete.
                await pendingCancel.drain()
                if let result { AttachmentMediaRules.deleteScratchFile(result.path) }
                throw AttachmentUploadCancelled()
            }
            guard let result else { return nil }
            return PreparedAttachment(
                url: URL(fileURLWithPath: result.path), data: nil, name: name,
                mimeType: "video/mp4", originalBytes: input.byteCount,
                bytes: result.bytes, usedOriginal: false, isScratch: true)
        }
        let bytes: Data
        if let data = input.data {
            bytes = data
        } else if let url = input.url {
            bytes = try Data(contentsOf: url)
        } else {
            return nil
        }
        guard !bytes.isEmpty else { return nil }
        let png = AttachmentMediaRules.isPNG(name: input.name, mimeType: input.mimeType)
        let output = try await native.compressPhoto(
            bytes, maxEdge: Self.photoMaxEdge, quality: Self.photoQuality, keepPNG: png)
        try batch?.throwIfCancelled()
        guard let output, !output.isEmpty else { return nil }
        let name = AttachmentMediaRules.smallerName(input.name, extension: png ? ".png" : ".jpg")
        return PreparedAttachment(
            url: nil, data: output, name: name,
            mimeType: png ? "image/png" : "image/jpeg",
            originalBytes: input.byteCount, bytes: output.count, usedOriginal: false)
    }
}

/// The native export cancel runs as a task of its own (the batch's cancel
/// listener must stay synchronous). This box hands that task back to the
/// export path, so a cancelled prepare waits for the export to be stopped
/// before it reports the cancel (#623).
private final class PendingExportCancel: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var waiters: [CheckedContinuation<Task<Void, Never>, Never>] = []

    /// Called from the batch's cancel listener. `cancel()` invokes its
    /// listeners before it returns, so a `drain()` that observed the cancel
    /// either finds the task here or is resumed when it is stored.
    func schedule(_ work: @escaping @Sendable () async -> Void) {
        let started = Task { await work() }
        let resumed: [CheckedContinuation<Task<Void, Never>, Never>] = lock.withLock {
            task = started
            let pending = waiters
            waiters = []
            return pending
        }
        for waiter in resumed { waiter.resume(returning: started) }
    }

    func drain() async {
        let pending: Task<Void, Never> = await withCheckedContinuation { continuation in
            let started: Task<Void, Never>? = lock.withLock {
                if let task { return task }
                waiters.append(continuation)
                return nil
            }
            if let started { continuation.resume(returning: started) }
        }
        await pending.value
    }
}

/// Photo compression over ImageIO (host-testable, no UIKit): redraws with
/// the long edge capped and orientation baked, drops every metadata block
/// (location included). A PNG within the cap answers nil (nothing smaller);
/// a JPEG is always re-encoded so its metadata is stripped.
public struct PhotoAttachmentCompressor: Sendable {
    public init() {}

    public func compressPhotoSync(_ bytes: Data, maxEdge: Int, quality: Double, keepPNG: Bool) throws -> Data? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        let width = (props?[kCGImagePropertyPixelWidth as String] as? Int) ?? 0
        let height = (props?[kCGImagePropertyPixelHeight as String] as? Int) ?? 0
        let longest = max(width, height)
        guard longest > 0 else { return nil }
        if keepPNG && longest <= maxEdge { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge,
            kCGImageSourceShouldAllowFloat: false,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        let type = keepPNG ? UTType.png : UTType.jpeg
        guard let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        let encodeProps: [CFString: Double] = keepPNG ? [:] : [kCGImageDestinationLossyCompressionQuality: min(max(quality, 0.1), 1)]
        CGImageDestinationAddImage(dest, image, encodeProps as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}

extension PhotoAttachmentCompressor: AttachmentCompressionNative {
    public func compressPhoto(_ bytes: Data, maxEdge: Int, quality: Double, keepPNG: Bool) async throws -> Data? {
        try compressPhotoSync(bytes, maxEdge: maxEdge, quality: quality, keepPNG: keepPNG)
    }

    public func exportVideo(path: String, name: String, cancelToken: String?) async throws -> (path: String, bytes: Int)? {
        throw AttachmentExportError("photo compressor cannot export video")
    }

    public func cancelVideoExport(_ token: String) async {}
}

/// The production native seam: ImageIO photos + VideoAttachmentExporter.
public struct PlatformAttachmentCompression: AttachmentCompressionNative {
    private let photo = PhotoAttachmentCompressor()
    private let video = VideoAttachmentExporter()

    public init() {}

    public func compressPhoto(_ bytes: Data, maxEdge: Int, quality: Double, keepPNG: Bool) async throws -> Data? {
        try await photo.compressPhoto(bytes, maxEdge: maxEdge, quality: quality, keepPNG: keepPNG)
    }

    public func exportVideo(path: String, name: String, cancelToken: String?) async throws -> (path: String, bytes: Int)? {
        try await video.exportVideo(path: path, name: name, cancelToken: cancelToken)
    }

    public func cancelVideoExport(_ token: String) async {
        await video.cancelVideoExport(token)
    }
}
