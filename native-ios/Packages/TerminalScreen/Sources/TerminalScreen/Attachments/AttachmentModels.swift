import Foundation
import ShinFiles
import ShinL10n

/// Where an attachment comes from. Only a photo/video pick and a clipboard
/// image go through the Smaller rules; files the user chose are uploaded
/// exactly as picked.
public enum AttachmentPickerSource: String, CaseIterable, Sendable {
    case photos
    case files
    case clipboardImage
    /// One image, opened in the editor (crop, markup) before it is uploaded.
    case editImage

    public var smallerAllowed: Bool { self != .files }
}

public struct AttachmentPickerMenuItem: Equatable, Sendable {
    public let source: AttachmentPickerSource
    public let title: String
    public let detail: String
    public let isEnabled: Bool

    public init(source: AttachmentPickerSource, title: String, detail: String, isEnabled: Bool = true) {
        self.source = source
        self.title = title
        self.detail = detail
        self.isEnabled = isEnabled
    }
}

public enum AttachmentPickerMenu {
    /// The attach menu. The clipboard entry appears only when it holds an
    /// image, so the menu never offers a dead action.
    public static func items(hasClipboardImage: Bool) -> [AttachmentPickerMenuItem] {
        var items: [AttachmentPickerMenuItem] = []
        if hasClipboardImage {
            items.append(AttachmentPickerMenuItem(
                source: .clipboardImage,
                title: L10n.Terminal.pasteImage,
                detail: L10n.Terminal.pasteImageDetail))
        }
        items.append(AttachmentPickerMenuItem(
            source: .photos,
            title: L10n.Terminal.choosePhotos,
            detail: L10n.Terminal.choosePhotosDetail))
        items.append(AttachmentPickerMenuItem(
            source: .editImage,
            title: L10n.Terminal.editImage,
            detail: L10n.Terminal.editImageDetail))
        items.append(AttachmentPickerMenuItem(
            source: .files,
            title: L10n.Terminal.chooseFiles,
            detail: L10n.Terminal.chooseFilesDetail))
        return items
    }
}

/// The Still/Smaller rule: only a photo or a video can be made smaller, and
/// only on iOS (the platform with the ImageIO and video transcoder seams).
public enum AttachmentQualityPolicy {
    public static var defaultCompressionAvailable: Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #elseif os(iOS)
        return true
        #else
        return false
        #endif
    }

    public static func canBeSmaller(_ input: AttachmentInput) -> Bool {
        if AttachmentMediaRules.isVideo(name: input.name, mimeType: input.mimeType) { return true }
        if input.mimeType?.lowercased().hasPrefix("image/") == true { return true }
        let lower = input.name.lowercased()
        return [".jpg", ".jpeg", ".png", ".heic", ".heif", ".gif", ".webp", ".bmp", ".tif", ".tiff"]
            .contains { lower.hasSuffix($0) }
    }

    public static func offersChoice(
        compressionAvailable: Bool = defaultCompressionAvailable,
        source: AttachmentPickerSource,
        files: [AttachmentInput]
    ) -> Bool {
        compressionAvailable && source.smallerAllowed && files.contains(where: canBeSmaller)
    }
}

/// What the quality sheet shows: the remembered value, the video's picked
/// size and estimate, and how many files ride along.
public struct AttachmentQualityOffer: Equatable, Sendable {
    public let stored: AttachmentQuality
    public let videoSizeLine: String?
    public let fileCount: Int

    public init(stored: AttachmentQuality, videoSizeLine: String?, fileCount: Int) {
        self.stored = stored
        self.videoSizeLine = videoSizeLine
        self.fileCount = fileCount
    }

    public static func videoSizeLine(for files: [AttachmentInput]) -> String? {
        for file in files where AttachmentMediaRules.isVideo(name: file.name, mimeType: file.mimeType) {
            if let line = AttachmentMediaRules.videoSizeLine(originalBytes: file.byteCount) { return line }
        }
        return nil
    }
}

public struct AttachmentPreparingLines: Equatable, Sendable {
    public let primary: String
    public let detail: String?

    public init(primary: String, detail: String?) {
        self.primary = primary
        self.detail = detail
    }
}

/// Everything one upload fixes before any picker, credential or transfer:
/// the root, the files, the remembered size choice and whether the picked
/// files may be re-encoded.
public struct AttachmentUploadPlan: Sendable {
    public let root: String
    public let files: [AttachmentInput]
    public let source: AttachmentPickerSource
    public let quality: AttachmentQuality
    public let hostName: String
    public let preparingLines: AttachmentPreparingLines

    public init(root: String, files: [AttachmentInput], source: AttachmentPickerSource,
                quality: AttachmentQuality, hostName: String) {
        self.root = root
        self.files = files
        self.source = source
        self.quality = quality
        self.hostName = hostName
        let lines = AttachmentMediaRules.preparingLines(
            items: files.map {
                (name: $0.name, video: AttachmentMediaRules.isVideo(name: $0.name, mimeType: $0.mimeType),
                 bytes: $0.byteCount)
            },
            offersSmaller: source.smallerAllowed && quality == .smaller)
        preparingLines = AttachmentPreparingLines(primary: lines.primary, detail: lines.detail)
    }

    public var smallerAllowed: Bool { source.smallerAllowed }

    /// The first video that needs the one 500 MB confirmation, if any.
    public var largeVideoBytes: Int? {
        files.first {
            AttachmentMediaRules.isVideo(name: $0.name, mimeType: $0.mimeType)
                && $0.byteCount > AttachmentUploadPipeline.largeVideoConfirmBytes
        }?.byteCount
    }
}

public enum AttachmentCapsuleStage: String, Sendable {
    case preparing
    case uploading
    case finishing
    case done
    case cancelled
    case failed
}

/// What the upload capsule says, built from the running batch or kept for a
/// moment after it as the result.
public struct AttachmentCapsuleState: Equatable, Sendable {
    public var stage: AttachmentCapsuleStage
    public var primary: String
    public var detail: String?
    public var detailIsName: Bool
    public var progress: Double?
    /// Local bytes for the 28pt thumbnail chip inside the capsule (TF237 PR-B,
    /// Demand A2a). Optional for backward compatibility: nil keeps the old
    /// ring + two lines + × capsule exactly as before.
    public var thumbnailData: Data?

    public init(stage: AttachmentCapsuleStage, primary: String, detail: String?,
                detailIsName: Bool, progress: Double?, thumbnailData: Data? = nil) {
        self.stage = stage
        self.primary = primary
        self.detail = detail
        self.detailIsName = detailIsName
        self.progress = progress
        self.thumbnailData = thumbnailData
    }

    public var isResult: Bool {
        stage == .done || stage == .cancelled || stage == .failed
    }

    public var spoken: String {
        detail.map { "\(primary), \($0)" } ?? primary
    }

    /// The check holds 0.6 s after its 0.35 s morph; a cancel or a failure
    /// reads for 2 s.
    public var holdDuration: TimeInterval {
        stage == .done ? 0.95 : 2
    }

    public static func forBatch(_ batch: AttachmentUploadBatch) -> AttachmentCapsuleState {
        let lines = batch.lines
        return AttachmentCapsuleState(
            stage: batch.phase == .preparing ? .preparing : .uploading,
            primary: lines.primary,
            detail: lines.detail,
            detailIsName: lines.detailIsName,
            progress: batch.fraction)
    }

    public static func result(for result: AttachmentUploadResult,
                              files: [AttachmentInput] = []) -> AttachmentCapsuleState {
        switch result {
        case let .inserted(_, remotePaths):
            let single = remotePaths.count == 1
            return AttachmentCapsuleState(
                stage: .done,
                primary: single ? L10n.Terminal.uploaded : L10n.Terminal.uploadedFiles(remotePaths.count),
                detail: single ? files.first?.name : nil,
                detailIsName: single && files.first != nil,
                progress: 1)
        case let .partial(completedRemotePaths, _, _, detail):
            let completed = completedRemotePaths.count
            let total = max(files.count, completed + 1)
            return AttachmentCapsuleState(
                stage: .failed,
                primary: completed == 0 ? L10n.Terminal.uploadFailed : L10n.Terminal.uploadedPartial(completed, total),
                detail: detail,
                detailIsName: false,
                progress: nil)
        case let .cancelled(leftoverDetail):
            return AttachmentCapsuleState(
                stage: .cancelled,
                primary: L10n.Terminal.uploadCancelled,
                detail: leftoverDetail,
                detailIsName: false,
                progress: nil)
        case let .failed(detail):
            return AttachmentCapsuleState(
                stage: .failed, primary: L10n.Terminal.uploadFailed, detail: detail,
                detailIsName: false, progress: nil)
        }
    }
}

public enum AttachmentControlVRoute: Equatable, Sendable {
    case passThrough
    case uploadClipboardImage
    case remoteControlV
}

public enum AttachmentControlVPolicy {
    /// Ctrl+V is the Windows paste convention: with an image on the clipboard
    /// it uploads it, otherwise the remote still receives its 0x16 byte.
    public static func route(isWindowsTarget: Bool, hasClipboardImage: Bool) -> AttachmentControlVRoute {
        guard isWindowsTarget else { return .passThrough }
        return hasClipboardImage ? .uploadClipboardImage : .remoteControlV
    }
}

public enum AttachmentReferenceInsertion {
    /// The pipeline's reference goes in as typed text without a trailing
    /// Enter, so the user can add instructions before sending it.
    public static func bytes(for reference: String) -> Data {
        Data(reference.utf8)
    }
}
