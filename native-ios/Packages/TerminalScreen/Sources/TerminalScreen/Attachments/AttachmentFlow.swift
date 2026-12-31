import Foundation
import ShinFiles
import ShinL10n

/// The UIKit attachment flow: the Pro gate runs before any picker or
/// credential request; the quality choice is offered only where it applies;
/// the upload capsule follows the batch, and a reference is inserted without
/// Enter. The host supplies the pickers, pipeline and capsule; this type owns
/// the order and the cancel reasons.
@MainActor
public final class TerminalAttachmentFlow {
    public struct Dependencies {
        /// Terminal Attachments is a Pro feature: this runs first, and a false
        /// answer must not open a picker or ask for a credential.
        public var requestAccess: @MainActor () async -> Bool
        public var presentPicker: @MainActor (_ hasClipboardImage: Bool) async -> AttachmentPickerSource?
        public var pick: @MainActor (AttachmentPickerSource) async -> [AttachmentInput]
        /// The picked files, before any preparation or transfer: the composer
        /// stages their local thumbnails here so the chip is instant.
        public var didPickFiles: @MainActor ([AttachmentInput]) -> Void
        /// The remote paths that landed, once. The composer marks its ready
        /// chips with these; a non-composer caller ignores it.
        public var completeStaged: @MainActor ([String]) -> Void
        public var hasClipboardImage: @MainActor () -> Bool
        public var presentQuality: @MainActor (AttachmentQualityOffer) async -> AttachmentQuality?
        /// "Edit an image": shows the editor for the picked image and returns
        /// the edited one, or nil when the user cancelled (nothing is uploaded).
        public var editImage: @MainActor (AttachmentInput) async -> AttachmentInput?
        public var runUpload: @MainActor (AttachmentUploadPlan, AttachmentUploadBatch) async -> AttachmentUploadResult
        public var insert: @MainActor (String) -> Void
        public var sendRemoteControlV: @MainActor () -> Void
        public var showCapsule: @MainActor (AttachmentCapsuleState) -> Void
        public var hideCapsule: @MainActor () -> Void
        public var notice: @MainActor (String) -> Void
        public var hold: @MainActor (TimeInterval) async -> Void
        public var compressionAvailable: Bool
        public var qualityStore: AttachmentQualityStore
        public var trace: @MainActor (String) -> Void

        public init(
            requestAccess: @escaping @MainActor () async -> Bool,
            presentPicker: @escaping @MainActor (Bool) async -> AttachmentPickerSource?,
            pick: @escaping @MainActor (AttachmentPickerSource) async -> [AttachmentInput],
            didPickFiles: @escaping @MainActor ([AttachmentInput]) -> Void = { _ in },
            completeStaged: @escaping @MainActor ([String]) -> Void = { _ in },
            hasClipboardImage: @escaping @MainActor () -> Bool = { false },
            presentQuality: @escaping @MainActor (AttachmentQualityOffer) async -> AttachmentQuality? = { _ in nil },
            editImage: @escaping @MainActor (AttachmentInput) async -> AttachmentInput? = { _ in nil },
            runUpload: @escaping @MainActor (AttachmentUploadPlan, AttachmentUploadBatch) async -> AttachmentUploadResult,
            insert: @escaping @MainActor (String) -> Void = { _ in },
            sendRemoteControlV: @escaping @MainActor () -> Void = {},
            showCapsule: @escaping @MainActor (AttachmentCapsuleState) -> Void = { _ in },
            hideCapsule: @escaping @MainActor () -> Void = {},
            notice: @escaping @MainActor (String) -> Void = { _ in },
            hold: @escaping @MainActor (TimeInterval) async -> Void = { seconds in
                if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
            },
            compressionAvailable: Bool = AttachmentQualityPolicy.defaultCompressionAvailable,
            qualityStore: AttachmentQualityStore = AttachmentQualityStore(),
            trace: @escaping @MainActor (String) -> Void = { _ in }
        ) {
            self.requestAccess = requestAccess
            self.presentPicker = presentPicker
            self.pick = pick
            self.didPickFiles = didPickFiles
            self.completeStaged = completeStaged
            self.hasClipboardImage = hasClipboardImage
            self.presentQuality = presentQuality
            self.editImage = editImage
            self.runUpload = runUpload
            self.insert = insert
            self.sendRemoteControlV = sendRemoteControlV
            self.showCapsule = showCapsule
            self.hideCapsule = hideCapsule
            self.notice = notice
            self.hold = hold
            self.compressionAvailable = compressionAvailable
            self.qualityStore = qualityStore
            self.trace = trace
        }
    }

    public let dependencies: Dependencies
    public private(set) var activeBatch: AttachmentUploadBatch?

    public init(dependencies: Dependencies) {
        self.dependencies = dependencies
    }

    public var isBusy: Bool { activeBatch != nil }

    public func attach(root: String, hostName: String = L10n.Terminal.theComputer) async {
        guard !isBusy else { return }
        guard await dependencies.requestAccess() else { return }
        let source = await dependencies.presentPicker(dependencies.hasClipboardImage())
        guard let source else { return }
        var files = await dependencies.pick(source)
        guard !files.isEmpty else {
            if source == .clipboardImage { dependencies.notice(L10n.Terminal.clipboardNoImage) }
            return
        }
        if source == .editImage {
            guard files.count == 1, ImageEditRules.isEditable(files[0]) else {
                dependencies.notice(ImageEditRules.rejectedNotice)
                return
            }
            // Cancel in the editor: nothing is uploaded and nothing is reported.
            guard let edited = await dependencies.editImage(files[0]) else { return }
            files = [edited]
        }
        dependencies.didPickFiles(files)
        await upload(files: files, source: source, root: root, hostName: hostName)
    }

    /// Returns true when the key was consumed. On a Windows target an image
    /// on the clipboard is uploaded (behind the same gate); otherwise the
    /// remote receives its Ctrl+V byte.
    public func pasteControlV(isWindowsTarget: Bool, root: String,
                              hostName: String = L10n.Terminal.theComputer) async -> Bool {
        let hasImage = isWindowsTarget && dependencies.hasClipboardImage()
        switch AttachmentControlVPolicy.route(isWindowsTarget: isWindowsTarget, hasClipboardImage: hasImage) {
        case .passThrough:
            return false
        case .remoteControlV:
            dependencies.sendRemoteControlV()
            return true
        case .uploadClipboardImage:
            guard !isBusy else { return true }
            guard await dependencies.requestAccess() else { return true }
            let files = await dependencies.pick(.clipboardImage)
            guard !files.isEmpty else {
                dependencies.notice(L10n.Terminal.clipboardNoImage)
                return true
            }
            await upload(files: files, source: .clipboardImage, root: root, hostName: hostName)
            return true
        }
    }

    /// The capsule's × — the batch reports a late result as cancelled.
    public func cancel() {
        activeBatch?.cancel(.user)
    }

    /// Leaving the workspace cancels quietly: no result capsule and no banner,
    /// because there is nothing left to show it on.
    public func leaveWorkspace() {
        guard let batch = activeBatch else { return }
        batch.cancel(.disposed)
        dependencies.hideCapsule()
    }

    private func upload(files: [AttachmentInput], source: AttachmentPickerSource,
                        root: String, hostName: String) async {
        let offersChoice = AttachmentQualityPolicy.offersChoice(
            compressionAvailable: dependencies.compressionAvailable, source: source, files: files)
        var quality: AttachmentQuality = .original
        if offersChoice {
            let stored = dependencies.qualityStore.load()
            let offer = AttachmentQualityOffer(
                stored: stored,
                videoSizeLine: AttachmentQualityOffer.videoSizeLine(for: files),
                fileCount: files.count)
            if let chosen = await dependencies.presentQuality(offer) {
                quality = chosen
                dependencies.qualityStore.save(chosen)
            } else {
                quality = stored
            }
        }

        let plan = AttachmentUploadPlan(
            root: root, files: files, source: source, quality: quality, hostName: hostName)
        let batch = AttachmentUploadBatch(
            count: files.count,
            preparingLabel: plan.preparingLines.primary,
            preparingDetail: plan.preparingLines.detail,
            names: files.map(\.name))
        activeBatch = batch
        dependencies.showCapsule(.forBatch(batch))
        dependencies.trace("ATTACHMENT ui-start count=\(files.count) source=\(source.rawValue)")

        let result = await dependencies.runUpload(plan, batch)
        activeBatch = nil
        if batch.cancelReason == .disposed {
            // leaveWorkspace() already hid the capsule; stay quiet.
            return
        }

        switch result {
        case let .inserted(references, remotePaths):
            dependencies.completeStaged(remotePaths)
            dependencies.insert(references)
        case let .partial(completedRemotePaths, references, _, _):
            dependencies.completeStaged(completedRemotePaths)
            dependencies.insert(references)
        case .cancelled, .failed:
            break
        }

        var state = AttachmentCapsuleState.result(for: result, files: files)
        if state.stage == .cancelled, batch.cancelReason == .targetChanged {
            state.primary = L10n.Terminal.uploadCancelledSession
        }
        dependencies.showCapsule(state)
        await dependencies.hold(state.holdDuration)
        dependencies.hideCapsule()
    }
}

public extension AttachmentUploadPlan {
    /// Builds the pipeline from the plan, so the remembered size choice and
    /// the picked-file rule cannot drift from what the sheet showed.
    func makePipeline(
        fetchCredential: @escaping @Sendable () async throws -> String,
        backend: any AttachmentUploadBackend,
        preparer: AttachmentPreparer,
        batch: AttachmentUploadBatch,
        confirmLargeVideo: @escaping @Sendable (Int) async -> Bool = { _ in true },
        isTargetValid: @escaping @Sendable () -> Bool = { true },
        trace: @escaping @Sendable (String) -> Void = { _ in },
        insert: @escaping @Sendable (String, [String]) -> Void = { _, _ in },
        stamp: String
    ) -> AttachmentUploadPipeline {
        AttachmentUploadPipeline(
            root: root,
            fetchCredential: fetchCredential,
            backend: backend,
            preparer: preparer,
            files: files,
            quality: quality,
            smallerAllowed: smallerAllowed,
            batch: batch,
            confirmLargeVideo: confirmLargeVideo,
            isTargetValid: isTargetValid,
            trace: trace,
            insert: insert,
            stamp: stamp,
            hostName: hostName)
    }
}
