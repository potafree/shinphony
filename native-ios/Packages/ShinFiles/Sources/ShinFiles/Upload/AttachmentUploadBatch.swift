import Foundation
import ShinL10n

/// Thrown into every step of an attachment batch once the user cancelled it
/// (or the batch lost its target, H5). Never shown as an error.
public struct AttachmentUploadCancelled: Error, Sendable {
    public init() {}
}

public enum AttachmentCancelReason: Sendable {
    case user
    case targetChanged
    case disposed
}

public enum AttachmentUploadPhase: Sendable {
    case preparing
    case uploading
}

/// One attachment upload, from "Preparing" until its reference is inserted.
/// The batch is the cancel token for every step (native export, transfer
/// stream, insert) and the progress the capsule reads. Invariants H1–H5:
/// a cancelled batch inserts nothing, leaves no file behind, ignores late
/// completions, and a new batch never shares anything with it.
public final class AttachmentUploadBatch: @unchecked Sendable {
    nonisolated(unsafe) private static var nextId = 1
    private static let idLock = NSLock()
    private static func makeId() -> String {
        idLock.lock()
        defer { idLock.unlock() }
        let id = "upload-\(nextId)"
        nextId += 1
        return id
    }

    public let id: String
    public let count: Int
    public let preparingLabel: String
    public let preparingDetail: String?
    public let names: [String]

    public var phase: AttachmentUploadPhase = .preparing
    public var confirming = false
    public var index = 0
    public var sentBytes = 0
    public var totalBytes = 0

    private let lock = NSLock()
    private var reason: AttachmentCancelReason?
    private var listeners: [UUID: @Sendable () -> Void] = [:]

    public init(count: Int, preparingLabel: String, preparingDetail: String? = nil, names: [String] = []) {
        self.id = Self.makeId()
        self.count = count
        self.preparingLabel = preparingLabel
        self.preparingDetail = preparingDetail
        self.names = names
    }

    public var isCancelled: Bool { lock.withLock { reason != nil } }
    public var cancelReason: AttachmentCancelReason? { lock.withLock { reason } }

    /// Returns true for the first cancel only.
    @discardableResult
    public func cancel(_ reason: AttachmentCancelReason = .user) -> Bool {
        let claimed: [@Sendable () -> Void]? = lock.withLock {
            if self.reason != nil { return nil }
            self.reason = reason
            let snapshot = Array(listeners.values)
            listeners.removeAll()
            return snapshot
        }
        guard let claimed else { return false }
        for listener in claimed {
            // A cleanup hook must never stop the others.
            listener()
        }
        return true
    }

    /// Runs `listener` once when the batch is cancelled (now, if it already
    /// is). The returned closure removes it again.
    @discardableResult
    public func onCancel(_ listener: @escaping @Sendable () -> Void) -> @Sendable () -> Void {
        let token = UUID()
        let alreadyCancelled = lock.withLock { () -> Bool in
            if reason != nil { return true }
            listeners[token] = listener
            return false
        }
        if alreadyCancelled {
            listener()
            return {}
        }
        return { [weak self] in
            _ = self?.lock.withLock { self?.listeners.removeValue(forKey: token) }
        }
    }

    public func throwIfCancelled() throws {
        if isCancelled { throw AttachmentUploadCancelled() }
    }


    /// `work` as seen by the batch: it fails with AttachmentUploadCancelled
    /// the moment the batch is cancelled, and a result arriving after that is
    /// ignored (H3). `work` itself keeps running; its errors are absorbed.
    public func `guard`<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try throwIfCancelled()
        let box = GuardBox<T>()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            box.setContinuation(continuation)
            let remover = onCancel { box.resumeThrowing(AttachmentUploadCancelled()) }
            box.setRemover(remover)
            Task {
                do {
                    let value = try await work()
                    box.resumeReturning(value)
                } catch {
                    box.resumeThrowing(box.isCancelledFlag ? AttachmentUploadCancelled() : error)
                }
            }
        }
    }

    /// `source` until the batch is cancelled; then one
    /// AttachmentUploadCancelled error, so the writer stops between chunks
    /// (and after the last one, before it closes the file).
    public func guardStream<T: Sendable>(_ source: AsyncThrowingStream<T, Error>) -> AsyncThrowingStream<T, Error> {
        AsyncThrowingStream { continuation in
            let producer = Task {
                do {
                    try throwIfCancelled()
                    for try await item in source {
                        try throwIfCancelled()
                        continuation.yield(item)
                    }
                    try throwIfCancelled()
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            let remover = onCancel {
                producer.cancel()
                continuation.finish(throwing: AttachmentUploadCancelled())
            }
            continuation.onTermination = { _ in
                remover()
                producer.cancel()
            }
        }
    }

    /// 0…1 while bytes travel; nil while preparing or sizes are unknown.
    public var fraction: Double? {
        if phase != .uploading || totalBytes <= 0 { return nil }
        return min(max(Double(sentBytes) / Double(totalBytes), 0), 1)
    }

    public var lines: AttachmentUploadLines {
        attachmentUploadProgressLines(
            phase: phase,
            preparingLabel: preparingLabel,
            preparingDetail: preparingDetail,
            count: count,
            index: index,
            sentBytes: sentBytes,
            totalBytes: totalBytes,
            name: names.count == 1 ? names[0] : nil)
    }
}

private final class GuardBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var remover: (@Sendable () -> Void)?
    private var finished = false
    var isCancelledFlag = false

    func setContinuation(_ continuation: CheckedContinuation<T, Error>) {
        lock.withLock { self.continuation = continuation }
    }

    func setRemover(_ remover: @escaping @Sendable () -> Void) {
        lock.withLock { self.remover = remover }
    }

    private func claim() -> CheckedContinuation<T, Error>? {
        lock.withLock {
            if finished { return nil }
            finished = true
            let cont = continuation
            continuation = nil
            return cont
        }
    }

    func resumeReturning(_ value: T) {
        guard let cont = claim() else { return }
        remover?()
        cont.resume(returning: value)
    }

    func resumeThrowing(_ error: Error) {
        if error is AttachmentUploadCancelled { isCancelledFlag = true }
        guard let cont = claim() else { return }
        remover?()
        cont.resume(throwing: error)
    }
}

public struct AttachmentUploadLines: Equatable, Sendable {
    public var primary: String
    public var detail: String?
    public var detailIsName: Bool

    public init(primary: String, detail: String?, detailIsName: Bool) {
        self.primary = primary
        self.detail = detail
        self.detailIsName = detailIsName
    }
}

/// The capsule's primary line, secondary line, and whether that second line
/// is a file name (shortened in the middle, never at the end).
public func attachmentUploadProgressLines(
    phase: AttachmentUploadPhase,
    preparingLabel: String,
    preparingDetail: String?,
    count: Int,
    index: Int,
    sentBytes: Int,
    totalBytes: Int,
    name: String?
) -> AttachmentUploadLines {
    if phase == .preparing {
        return AttachmentUploadLines(
            primary: preparingLabel,
            detail: preparingDetail,
            detailIsName: preparingDetail != nil && preparingDetail == name)
    }
    let bytes = totalBytes <= 0 ? nil : attachmentProgressBytes(sentBytes, totalBytes)
    if count <= 1 {
        return AttachmentUploadLines(
            primary: bytes.map { L10n.Logic.uploadingBytes($0) } ?? L10n.Logic.uploading,
            detail: name,
            detailIsName: name != nil)
    }
    let clampedIndex = min(max(index, 1), count)
    return AttachmentUploadLines(
        primary: L10n.Logic.uploadingIndex(clampedIndex, count),
        detail: bytes,
        detailIsName: false)
}

/// `4.8 of 12 MB`: both numbers in the total's unit, so `800 KB of 40 MB`
/// never appears, and the unit is said once.
public func attachmentProgressBytes(_ sent: Int, _ total: Int) -> String {
    func trim(_ value: String) -> String {
        value.hasSuffix(".0") ? String(value.dropLast(2)) : value
    }
    let done = min(max(sent, 0), total)
    if total >= (1 << 30) {
        return L10n.Logic.bytesOf(trim(String(format: "%.1f", Double(done) / Double(1 << 30))),
                                  trim(String(format: "%.1f", Double(total) / Double(1 << 30))), "GB")
    }
    if total >= (1 << 20) {
        let mb = Double(done) / Double(1 << 20)
        let sentText = total >= (100 << 20)
            ? "\(Int(mb.rounded(.down)))"
            : trim(String(format: "%.1f", (mb * 10).rounded(.down) / 10))
        let totalText = total >= (10 << 20)
            ? "\(Int((Double(total) / Double(1 << 20)).rounded()))"
            : trim(String(format: "%.1f", Double(total) / Double(1 << 20)))
        return L10n.Logic.bytesOf(sentText, totalText, "MB")
    }
    let kb = min(max((total + 1023) / 1024, 1), 1024)
    let sentKb = min(max(done / 1024, 0), kb)
    return L10n.Logic.bytesOf("\(sentKb)", "\(kb)", "KB")
}

/// The capsule's second line when removing the batch's files failed: which
/// files are still on the computer, once (H2). The first line is
/// `Upload cancelled`.
public func attachmentCancelLeftoverDetail(_ remotePaths: [String], host: String) -> String {
    let names = remotePaths.map { path -> String in
        let parts = path.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        return parts.last.map(String.init) ?? path
    }
    let shown = names.count <= 2
        ? names.joined(separator: ", ")
        : L10n.Logic.andMore(names.prefix(2).joined(separator: ", "), names.count - 2)
    return L10n.Logic.couldNotRemove(host, shown)
}
