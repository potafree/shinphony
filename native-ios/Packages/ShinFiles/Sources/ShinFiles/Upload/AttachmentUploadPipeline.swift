import Foundation
import ShinL10n

/// The transfer seam the pipeline drives: write one remote file from a chunk
/// stream (a cancelled stream stops the writer, which removes its partial
/// file), and remove a batch's files after a cancel.
public protocol AttachmentUploadBackend: Sendable {
    func write(remotePath: String, chunks: AsyncThrowingStream<Data, Error>, progress: @escaping @Sendable (Int) -> Void) async throws
    /// Removes the files; returns the paths that could not be removed.
    func remove(remotePaths: [String]) async throws -> [String]
}

public enum AttachmentUploadResult: Equatable, Sendable {
    case inserted(references: String, remotePaths: [String])
    /// Some files landed and their reference was handed over; the rest were
    /// not tried. `failedName` is the picked name that stopped the batch.
    case partial(completedRemotePaths: [String], references: String, failedName: String, detail: String)
    /// Nothing was inserted and no file of this batch remains (except any
    /// named in the leftover detail, reported once).
    case cancelled(leftoverDetail: String?)
    case failed(detail: String)
}

/// The attachment upload pipeline (NR-52a): fix the upload root, fetch the
/// credential, prepare every file (Smaller rules, per-file staged trace),
/// transfer files in order, then hand the reference over exactly once.
/// Cancel (user, target change, disposal) at any point stops the export and
/// the transfer, removes the batch's remote files and scratch files, and
/// inserts nothing (H1–H5).
public struct AttachmentUploadPipeline: Sendable {
    /// A picked video larger than this asks once before any transfer (500 MB).
    public static let largeVideoConfirmBytes = 500 * 1024 * 1024

    /// Fixed at construction — before the async credential fetch — so the
    /// upload lands in the folder it started from even if the caller
    /// navigates away while waiting for credentials.
    public let root: String
    public let files: [AttachmentInput]

    private let fetchCredential: @Sendable () async throws -> String
    private let backend: any AttachmentUploadBackend
    private let preparer: AttachmentPreparer
    private let batch: AttachmentUploadBatch
    private let confirmLargeVideo: @Sendable (Int) async -> Bool
    private let isTargetValid: @Sendable () -> Bool
    private let trace: @Sendable (String) -> Void
    private let insert: @Sendable (String, [String]) -> Void
    private let stamp: String
    private let hostName: String

    public init(
        root: String,
        fetchCredential: @escaping @Sendable () async throws -> String,
        backend: any AttachmentUploadBackend,
        preparer: AttachmentPreparer,
        files: [AttachmentInput],
        quality: AttachmentQuality = .smaller,
        smallerAllowed: Bool = true,
        batch: AttachmentUploadBatch,
        confirmLargeVideo: @escaping @Sendable (Int) async -> Bool = { _ in true },
        isTargetValid: @escaping @Sendable () -> Bool = { true },
        trace: @escaping @Sendable (String) -> Void = { _ in },
        insert: @escaping @Sendable (String, [String]) -> Void = { _, _ in },
        stamp: String,
        hostName: String = L10n.Logic.theComputer
    ) {
        self.root = root
        self.fetchCredential = fetchCredential
        self.backend = backend
        self.preparer = preparer
        self.files = files
        self.quality = quality
        self.smallerAllowed = smallerAllowed
        self.batch = batch
        self.confirmLargeVideo = confirmLargeVideo
        self.isTargetValid = isTargetValid
        self.trace = trace
        self.insert = insert
        self.stamp = stamp
        self.hostName = hostName
    }

    private let quality: AttachmentQuality
    private let smallerAllowed: Bool

    // MARK: - Pure helpers (ported terminal naming/reference rules)

    public static func remoteFileName(_ originalName: String, stamp: String, index: Int) -> String {
        // Sanitize delimiters/controls; spaces are kept (picked names may
        // carry significant whitespace).
        var safe = String(originalName.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.map { scalar -> Character in
            let banned = CharacterSet(charactersIn: "\\/<>:\"|?*")
            return (banned.contains(scalar) || scalar.value < 0x20) ? "_" : Character(scalar)
        })
        if safe.isEmpty || safe == "." || safe == ".." { safe = "attachment" }
        if safe.count > 120 {
            var ext = ""
            if let dot = safe.lastIndex(of: "."), dot != safe.startIndex, safe.distance(from: dot, to: safe.endIndex) <= 16 {
                ext = String(safe[dot...])
            }
            safe = String(safe.prefix(120 - ext.count)) + ext
        }
        return "shinphony-\(stamp)-\(index + 1)-\(safe)"
    }

    public static func references(for remotePaths: [String]) -> String {
        let quoted = remotePaths.map { "`\($0.replacingOccurrences(of: "`", with: "\\`"))`" }.joined(separator: ", ")
        if remotePaths.count == 1, looksLikeImagePath(remotePaths[0]) {
            return "Please inspect this image: \(quoted)"
        }
        return remotePaths.count == 1
            ? "Please inspect this file: \(quoted)"
            : "Please inspect these files: \(quoted)"
    }

    private static func looksLikeImagePath(_ path: String) -> Bool {
        let lower = path.lowercased()
        return [".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".heic", ".heif"].contains { lower.hasSuffix($0) }
    }

    // MARK: - Run

    public func run() async -> AttachmentUploadResult {
        var prepared: [PreparedAttachment] = []
        var attempted: [String] = []
        var remotePaths: [String] = []
        var inFlight: Task<Void, Error>?

        func discardScratch() {
            for item in prepared where item.isScratch {
                if let url = item.url {
                    AttachmentMediaRules.deleteScratchFile(url.path)
                }
            }
        }
        func cleanupCancelled() async -> AttachmentUploadResult {
            // The writer stops on the cancelled stream and removes its own
            // partial file; wait (bounded) for it, then remove every file
            // this batch attempted and its scratch exports. A removal
            // failure is reported once (H2).
            if let inFlight {
                _ = await boundedAwait(inFlight)
            }
            discardScratch()
            guard !attempted.isEmpty else { return .cancelled(leftoverDetail: nil) }
            let remaining: [String]
            do {
                remaining = try await backend.remove(remotePaths: attempted)
            } catch {
                remaining = attempted
            }
            if remaining.isEmpty { return .cancelled(leftoverDetail: nil) }
            trace("ATTACHMENT stage=cancel-leftover count=\(remaining.count)")
            return .cancelled(leftoverDetail: attachmentCancelLeftoverDetail(remaining, host: hostName))
        }
        func stillValid() throws {
            if !isTargetValid() {
                batch.cancel(.targetChanged)
            }
            try batch.throwIfCancelled()
        }

        do {
            _ = try await batch.guard { try await fetchCredential() }
            try stillValid()
        } catch is AttachmentUploadCancelled {
            return await cleanupCancelled()
        } catch {
            discardScratch()
            return .failed(detail: L10n.Logic.uploadFailedBare(Self.shortError(error)))
        }

        // A large video asks once before any transfer, never a second time.
        let largeVideos = files.filter {
            AttachmentMediaRules.isVideo(name: $0.name, mimeType: $0.mimeType)
                && $0.byteCount > Self.largeVideoConfirmBytes
        }
        if let first = largeVideos.first {
            let approved: Bool
            do {
                approved = try await batch.guard { await confirmLargeVideo(first.byteCount) }
            } catch is AttachmentUploadCancelled {
                return await cleanupCancelled()
            } catch {
                return .failed(detail: Self.shortError(error))
            }
            if !approved {
                return .cancelled(leftoverDetail: nil)
            }
            do { try stillValid() } catch is AttachmentUploadCancelled {
                return await cleanupCancelled()
            } catch { return .failed(detail: Self.shortError(error)) }
        }

        // Prepare every file before any byte is sent (progress and the
        // estimate then describe what actually travels).
        for (index, input) in files.enumerated() {
            trace("ATTACHMENT index=\(index + 1) stage=prepare-start name=\(input.name)")
            do {
                try batch.throwIfCancelled()
                let item = try await preparer.prepare(
                    input, quality: quality, smallerAllowed: smallerAllowed, batch: batch)
                prepared.append(item)
                trace("ATTACHMENT index=\(index + 1) stage=prepare-complete usedOriginal=\(item.usedOriginal) bytes=\(item.bytes)")
                if let note = item.note {
                    trace("ATTACHMENT index=\(index + 1) stage=prepare-note note=\(note)")
                }
            } catch is AttachmentUploadCancelled {
                return await cleanupCancelled()
            } catch {
                // The preparer falls back to the original for its own
                // failures; anything escaping here is treated the same way.
                let fallback = PreparedAttachment(
                    url: input.url, data: input.data, name: input.name, mimeType: input.mimeType,
                    originalBytes: input.byteCount, bytes: input.byteCount, usedOriginal: true,
                    note: AttachmentPreparer.fallbackNote)
                prepared.append(fallback)
                trace("ATTACHMENT index=\(index + 1) stage=prepare-failed error=\(String(describing: type(of: error)))")
            }
            do { try stillValid() } catch is AttachmentUploadCancelled {
                return await cleanupCancelled()
            } catch { return .failed(detail: Self.shortError(error)) }
        }

        batch.phase = .uploading
        let totalBytes = prepared.reduce(0) { $0 + $1.bytes }
        var completedBytes = 0
        var failure: Error?
        var failedIndex = 0

        for (index, item) in prepared.enumerated() {
            do { try stillValid() } catch is AttachmentUploadCancelled {
                return await cleanupCancelled()
            } catch { return .failed(detail: Self.shortError(error)) }
            let remoteName = Self.remoteFileName(item.name, stamp: stamp, index: index)
            let remotePath = RemotePath.join(root, remoteName)
            trace("ATTACHMENT index=\(index + 1) stage=upload-start name=\(item.name)")
            attempted.append(remotePath)
            batch.index = index + 1
            batch.totalBytes = totalBytes
            batch.sentBytes = completedBytes
            let source = chunkStream(for: item)
            let completedBefore = completedBytes
            let writeTask = Task {
                try await backend.write(
                    remotePath: remotePath,
                    chunks: batch.guardStream(source),
                    progress: { sent in
                        if batch.isCancelled { return }
                        if !isTargetValid() {
                            batch.cancel(.targetChanged)
                            return
                        }
                        batch.sentBytes = completedBefore + sent
                    })
            }
            inFlight = writeTask
            do {
                try await batch.guard { try await writeTask.value }
                inFlight = nil
                remotePaths.append(remotePath)
                completedBytes += item.bytes
                trace("ATTACHMENT index=\(index + 1) stage=upload-complete bytes=\(item.bytes)")
            } catch is AttachmentUploadCancelled {
                return await cleanupCancelled()
            } catch {
                inFlight = nil
                attempted.removeLast()
                failure = error
                failedIndex = index
                trace("ATTACHMENT index=\(index + 1) stage=upload-failed error=\(String(describing: type(of: error)))")
                break
            }
        }

        if failure != nil {
            discardScratch()
            if remotePaths.isEmpty {
                let name = prepared.indices.contains(failedIndex) ? prepared[failedIndex].name : L10n.Logic.attachment
                return .failed(detail: L10n.Logic.uploadFailedNamed(name, Self.shortError(failure!)))
            }
            let reference = Self.references(for: remotePaths)
            let failedName = prepared.indices.contains(failedIndex)
                ? prepared[failedIndex].name : L10n.Logic.attachmentNumber(failedIndex + 1)
            insert(reference, remotePaths)
            return .partial(
                completedRemotePaths: remotePaths,
                references: reference,
                failedName: failedName,
                detail: L10n.Logic.uploadFailedNamed(failedName, Self.shortError(failure!)))
        }

        // The last point a cancel applies (H1): after this the reference is
        // being inserted.
        do {
            if !remotePaths.isEmpty { try stillValid() }
            try batch.throwIfCancelled()
        } catch is AttachmentUploadCancelled {
            return await cleanupCancelled()
        } catch {
            return .failed(detail: Self.shortError(error))
        }
        let reference = Self.references(for: remotePaths)
        insert(reference, remotePaths)
        discardScratch()
        return .inserted(references: reference, remotePaths: remotePaths)
    }

    private func chunkStream(for item: PreparedAttachment) -> AsyncThrowingStream<Data, Error> {
        if let data = item.data {
            return AsyncThrowingStream { continuation in
                let task = Task {
                    let chunkSize = 256 * 1024
                    var offset = 0
                    while offset < data.count {
                        try Task.checkCancellation()
                        let end = min(offset + chunkSize, data.count)
                        continuation.yield(data.subdata(in: offset..<end))
                        offset = end
                    }
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
        let url = item.url!
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let handle = try FileHandle(forReadingFrom: url)
                    defer { try? handle.close() }
                    while true {
                        try Task.checkCancellation()
                        guard let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty else { break }
                        continuation.yield(chunk)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func boundedAwait(_ task: Task<Void, Error>) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                do { try await task.value; return true } catch { return false }
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }

    private static func shortError(_ error: Error) -> String {
        let text = String(describing: error)
            .split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            .first.map(String.init) ?? "error"
        return text.count > 160 ? String(text.prefix(160)) : text
    }
}
