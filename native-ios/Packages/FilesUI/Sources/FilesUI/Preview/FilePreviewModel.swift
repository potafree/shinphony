import Foundation
import ImageIO
import ShinFiles
import ShinL10n

public enum FilePreviewError: Error, LocalizedError, Equatable {
    case tooLarge(String)
    case binary(String)
    case localCopyFailed(String)
    /// Nothing exists at this (resolved, absolute) path.
    case notFound(String)
    /// The backend cannot `stat` (an older or demo seam); the model then reads as before.
    case statUnavailable

    public var errorDescription: String? {
        switch self {
        case .tooLarge(let name): return L10n.Files.largerThanOneMb(name)
        case .binary(let name): return L10n.Files.looksBinary(name)
        case .localCopyFailed(let name): return L10n.Files.couldNotPrepare(name)
        case .notFound(let path): return L10n.Files.nothingAt(path)
        case .statUnavailable: return nil
        }
    }
}

/// The remote operations a preview/editor needs. NR-100 supplies this over SFTP.
public protocol FilePreviewBackend: Sendable {
    func credential() async throws -> String?
    func readBytes(path: String, secret: String?) async throws -> Data
    func writeText(path: String, content: String, secret: String?) async throws
    func createFile(path: String, secret: String?) async throws
    /// #958 F7: what is at `path` (following symlinks), before any byte is read. Missing → `FilePreviewError.notFound`.
    func stat(path: String) async throws -> RemoteEntry
    /// #960: drop a cached transport so the next call checks the connection again (Retry). Named apart from
    /// `FileBrowserBackend.reconnect()` so one type can be both seams with the default of each.
    func reconnectPreview() async
}

public extension FilePreviewBackend {
    func stat(path: String) async throws -> RemoteEntry { throw FilePreviewError.statUnavailable }
    func reconnectPreview() async {}
}

/// SR-A4: one cached picture, valid only for the computer, the resolved path and the `stat` it was read under.
public struct ImagePreviewCacheKey: Hashable, Sendable {
    public var serverID: String
    public var path: String
    public var size: UInt64?
    public var modified: Date?

    public init(serverID: String, path: String, size: UInt64?, modified: Date?) {
        self.serverID = serverID
        self.path = path
        self.size = size
        self.modified = modified
    }

    var location: String { serverID + "\u{0}" + path }
}

/// Shared with terminal image previews so a picture already fetched is not read again. Keyed by
/// `(serverID, path, size, modified)`, so `/tmp/out.png` on two computers, or a picture regenerated at the same path,
/// never shows stale pixels; least recently used entries go first past 32 MiB or 24 pictures.
@MainActor
public final class ImagePreviewCache {
    public static let defaultMaxBytes = 32 << 20
    public static let defaultMaxEntries = 24

    public let maxBytes: Int
    public let maxEntries: Int
    private var storage: [ImagePreviewCacheKey: Data] = [:]
    private var order: [ImagePreviewCacheKey] = []

    public init(maxBytes: Int = ImagePreviewCache.defaultMaxBytes, maxEntries: Int = ImagePreviewCache.defaultMaxEntries) {
        self.maxBytes = maxBytes
        self.maxEntries = maxEntries
    }

    public var count: Int { storage.count }
    public var totalBytes: Int { storage.values.reduce(0) { $0 + $1.count } }

    public func data(for key: ImagePreviewCacheKey) -> Data? {
        guard let data = storage[key] else { return nil }
        touch(key)
        return data
    }

    public func insert(_ data: Data, for key: ImagePreviewCacheKey) {
        guard data.count <= maxBytes else { return }
        // An older read of the same file (other size or date) is stale now.
        for stale in order where stale.location == key.location && stale != key { remove(stale) }
        storage[key] = data
        touch(key)
        while storage.count > maxEntries || totalBytes > maxBytes, let oldest = order.first {
            remove(oldest)
        }
    }

    public func removeAll() {
        storage.removeAll()
        order.removeAll()
    }

    private func touch(_ key: ImagePreviewCacheKey) {
        order.removeAll { $0 == key }
        order.append(key)
    }

    private func remove(_ key: ImagePreviewCacheKey) {
        storage[key] = nil
        order.removeAll { $0 == key }
    }
}

/// A line a terminal link points at (`:42`, `#L10-L20`), 1-based.
public struct FilePreviewLineTarget: Equatable, Sendable {
    public var start: Int
    public var end: Int?

    public init(start: Int, end: Int? = nil) {
        self.start = max(1, start)
        self.end = end.map { max(self.start, $0) }
    }

    public var lastLine: Int { end ?? start }

    /// "L42" or "L10–20".
    public var label: String {
        guard let end, end != start else { return L10n.Files.lineChip(start) }
        return L10n.Files.lineRangeChip(start, end)
    }

    /// The UTF-16 range of the target lines in `text`, or nil when the file is shorter.
    public func utf16Range(in text: String) -> NSRange? {
        let ns = text as NSString
        var line = 1
        var location = 0
        var startOffset: Int?
        while location <= ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: min(location, ns.length), length: 0))
            if line == start { startOffset = lineRange.location }
            if line == lastLine, let startOffset {
                var end = lineRange.location + lineRange.length
                while end > startOffset, let scalar = UnicodeScalar(ns.character(at: end - 1)),
                      CharacterSet.newlines.contains(scalar) { end -= 1 }
                return NSRange(location: startOffset, length: max(0, end - startOffset))
            }
            if lineRange.length == 0 || lineRange.location + lineRange.length >= ns.length {
                break
            }
            location = lineRange.location + lineRange.length
            line += 1
        }
        if let startOffset { return NSRange(location: startOffset, length: ns.length - startOffset) }
        return nil
    }
}

@MainActor
public final class FilePreviewModel {
    public typealias TemporaryCopyWriter = @MainActor (RemoteEntry, Data) async throws -> URL

    public enum State: Equatable, Sendable {
        case idle
        case loading
        case ready
        case failed(String)
    }

    public static let maxTextBytes: UInt64 = 1_048_576

    public let backend: any FilePreviewBackend
    public let imageCache: ImagePreviewCache
    /// The computer the files are on: part of the image cache key (SR-A4).
    public let serverID: String
    public private(set) var directory: String
    public private(set) var current: RemoteEntry?
    public private(set) var previewType: FilePreviewType?
    public private(set) var kind: FilePreviewKind?
    public private(set) var metadata: FilePreviewMetadata?
    public private(set) var state: State = .idle
    public private(set) var draft: String = ""
    public private(set) var savedText: String = ""
    public private(set) var errorMessage: String?
    public private(set) var isSaving = false
    public private(set) var imageData: Data?
    public private(set) var localOpenURL: URL?
    /// The line a terminal link asked for (`:42`, `#L10-L20`); nil for a plain open.
    public private(set) var lineTarget: FilePreviewLineTarget?
    /// The file is over `maxTextBytes`: nothing was downloaded, and it cannot be edited here.
    public private(set) var isTooLarge = false
    /// The resolved path when nothing exists there (read-only Not Found state).
    public private(set) var notFoundPath: String?
    /// A link preview never edits (Not Found, Too Large) and never creates files.
    public var allowsEditing = true

    public var onChange: (() -> Void)?
    public var onSaved: ((RemoteEntry) -> Void)?
    public var onSelectionInvalidated: (() -> Void)?
    /// `stat` found a directory where a file was expected; the host shows it in Files instead.
    public var onDirectory: ((RemoteEntry) -> Void)?
    public var temporaryCopyWriter: TemporaryCopyWriter

    private var drafts: [String: String] = [:]
    private var baselines: [String: String] = [:]
    private var generation = 0

    public init(
        backend: any FilePreviewBackend,
        directory: String,
        imageCache: ImagePreviewCache = ImagePreviewCache(),
        serverID: String = "",
        temporaryCopyWriter: TemporaryCopyWriter? = nil
    ) {
        self.backend = backend
        self.directory = directory
        self.imageCache = imageCache
        self.serverID = serverID
        self.temporaryCopyWriter = temporaryCopyWriter ?? Self.writeTemporaryCopy
    }

    public var isLoading: Bool { state == .loading }
    public var isEditable: Bool {
        (kind?.isEditable ?? false) && allowsEditing && !isTooLarge && notFoundPath == nil
    }
    public var isDirty: Bool { current != nil && isEditable && draft != savedText }
    public var canSave: Bool {
        current != nil && isEditable && errorMessage == nil && !isSaving && state == .ready
    }


    /// Puts the model in `.loading` for `entry` before any network work, so a sheet presented now shows its spinner
    /// on the first frame. `open(_:)` then performs the load inside the already-presented sheet.
    public func beginLoading(_ entry: RemoteEntry, lineTarget: FilePreviewLineTarget? = nil) {
        if current?.path == entry.path, state == .loading { return }
        persistCurrentDraft()
        generation &+= 1
        self.lineTarget = lineTarget
        isTooLarge = false
        notFoundPath = nil
        current = entry
        previewType = remoteFilePreviewType(for: entry.name)
        let provisional = FilePreviewKind(type: previewType ?? .text)
        kind = provisional
        metadata = FilePreviewMetadata(entry: entry, kind: provisional)
        state = .loading
        errorMessage = nil
        imageData = nil
        localOpenURL = nil
        notify()
    }

    /// Shows the read-only Not Found state for `path` (no read, no Edit, no Create).
    public func showNotFound(path: String) {
        persistCurrentDraft()
        generation &+= 1
        current = RemoteEntry(name: RemotePath.fileName(path), path: path, kind: .file)
        previewType = nil
        kind = nil
        metadata = nil
        lineTarget = nil
        isTooLarge = false
        notFoundPath = path
        draft = ""
        savedText = ""
        imageData = nil
        localOpenURL = nil
        errorMessage = FilePreviewError.notFound(path).errorDescription
        state = .failed(errorMessage ?? "")
        notify()
    }

    /// Retry after a failure: the backend checks its connection again (#960), then the file is read once more.
    public func retry() async {
        guard let entry = current else { return }
        await backend.reconnectPreview()
        let target = lineTarget
        let path = notFoundPath
        state = .idle
        if path != nil { notFoundPath = nil }
        beginLoading(entry, lineTarget: target)
        await open(entry, lineTarget: target)
    }

    public func open(_ entry: RemoteEntry, lineTarget: FilePreviewLineTarget? = nil) async {
        if current?.path == entry.path, state != .loading { return }
        if current?.path != entry.path || state != .loading {
            beginLoading(entry, lineTarget: lineTarget)
        } else if let lineTarget {
            self.lineTarget = lineTarget
        }
        let gen = generation
        var entry = entry
        var provisional = FilePreviewKind(type: previewType ?? .text)

        if let existing = drafts[entry.path] {
            draft = existing
            savedText = baselines[entry.path] ?? existing
            state = .ready
            kind = FilePreviewKind(type: provisional.previewType, isEmpty: existing.isEmpty)
            notify()
            return
        }

        // F7: stat first when the size or date is unknown (a terminal link, a fresh open): a directory goes to Files,
        // a missing file shows Not Found, and a large text file stops before any byte is read.
        if entry.size == nil || entry.modified == nil {
            do {
                let found = try await backend.stat(path: entry.path)
                guard gen == generation else { return }
                if found.isDirectory {
                    state = .idle
                    notify()
                    onDirectory?(found)
                    return
                }
                entry.size = found.size ?? entry.size
                entry.modified = found.modified ?? entry.modified
                entry.permissions = found.permissions ?? entry.permissions
                current = entry
                metadata = FilePreviewMetadata(entry: entry, kind: provisional)
            } catch FilePreviewError.statUnavailable {
                // An older seam: read as before.
            } catch FilePreviewError.notFound(let path) {
                guard gen == generation else { return }
                showNotFound(path: path)
                return
            } catch {
                guard gen == generation else { return }
                errorMessage = error.localizedDescription
                state = .failed(error.localizedDescription)
                notify()
                return
            }
        }
        provisional = FilePreviewKind(type: previewType ?? .text)

        if provisional.opensLocally {
            state = .ready
            notify()
            return
        }

        if let size = entry.size, size > Self.maxTextBytes, provisional.isEditable {
            kind = provisional
            isTooLarge = true
            errorMessage = FilePreviewError.tooLarge(entry.name).errorDescription
            state = .ready
            notify()
            return
        }

        let cacheKey = ImagePreviewCacheKey(
            serverID: serverID, path: entry.path, size: entry.size, modified: entry.modified)
        if provisional == .image, let cached = imageCache.data(for: cacheKey) {
            imageData = cached
            kind = .image
            metadata = FilePreviewMetadata(
                entry: entry, kind: .image, dimensions: ImageDimensions.decode(cached))
            state = .ready
            notify()
            return
        }

        do {
            let secret = try await backend.credential()
            let data = try await backend.readBytes(path: entry.path, secret: secret)
            guard gen == generation else { return }

            if provisional == .image {
                imageData = data
                imageCache.insert(data, for: cacheKey)
                kind = .image
                metadata = FilePreviewMetadata(
                    entry: entry, kind: .image, dimensions: ImageDimensions.decode(data))
                state = .ready
                notify()
                return
            }

            guard let text = Self.decodeText(data) else {
                kind = .binary
                metadata = FilePreviewMetadata(entry: entry, kind: .binary)
                errorMessage = FilePreviewError.binary(entry.name).errorDescription
                draft = ""
                savedText = ""
                state = .ready
                notify()
                return
            }

            kind = FilePreviewKind(type: provisional.previewType, isEmpty: text.isEmpty)
            metadata = FilePreviewMetadata(
                entry: entry, kind: kind ?? provisional, dimensions: nil)
            draft = text
            savedText = text
            baselines[entry.path] = text
            state = .ready
            notify()
        } catch {
            guard gen == generation else { return }
            errorMessage = error.localizedDescription
            state = .failed(error.localizedDescription)
            notify()
        }
    }

    public func setDraft(_ text: String) {
        guard isEditable else { return }
        draft = text
        notify()
    }


    public func save() async {
        guard let entry = current, isEditable, !isSaving else { return }
        let snapshot = draft
        let path = entry.path
        let gen = generation
        isSaving = true
        errorMessage = nil
        notify()

        do {
            let secret = try await backend.credential()
            try await backend.writeText(path: path, content: snapshot, secret: secret)
            baselines[path] = snapshot
            if current?.path == path { savedText = snapshot }
            isSaving = false
            onSaved?(entry)
            notify()
        } catch {
            if gen == generation {
                errorMessage = error.localizedDescription
            }
            isSaving = false
            notify()
        }
    }

    public func createFile(named name: String) async {
        guard allowsEditing else { return }
        let path = RemotePath.join(directory, name)
        do {
            let secret = try await backend.credential()
            try await backend.createFile(path: path, secret: secret)
            errorMessage = nil
            let entry = RemoteEntry(
                name: RemotePath.fileName(path), path: path, kind: .file, size: 0)
            await open(entry)
        } catch {
            errorMessage = error.localizedDescription
            notify()
        }
    }


    public func openLocally() async -> URL? {
        guard let entry = current, let kind, kind.opensLocally else { return nil }
        let gen = generation
        do {
            let secret = try await backend.credential()
            let data = try await backend.readBytes(path: entry.path, secret: secret)
            let url = try await temporaryCopyWriter(entry, data)
            guard gen == generation else { return nil }
            localOpenURL = url
            notify()
            return url
        } catch {
            guard gen == generation else { return nil }
            errorMessage = error.localizedDescription
            notify()
            return nil
        }
    }


    /// The editor belongs to one folder; changing folders drops its drafts.
    public func changeDirectory(to path: String) {
        clearSelection()
        directory = path
        drafts.removeAll()
        baselines.removeAll()
    }

    public func clearSelection() {
        persistCurrentDraft()
        generation &+= 1
        current = nil
        previewType = nil
        kind = nil
        metadata = nil
        state = .idle
        draft = ""
        savedText = ""
        errorMessage = nil
        imageData = nil
        localOpenURL = nil
        lineTarget = nil
        isTooLarge = false
        notFoundPath = nil
        notify()
    }

    /// A rename of the open file invalidates the editor and its quick actions.
    public func noteRenamed(from oldPath: String, to newEntry: RemoteEntry) {
        drafts.removeValue(forKey: oldPath)
        baselines.removeValue(forKey: oldPath)
        guard current?.path == oldPath else { return }
        generation &+= 1
        current = nil
        previewType = nil
        kind = nil
        metadata = nil
        state = .idle
        draft = ""
        savedText = ""
        errorMessage = nil
        imageData = nil
        localOpenURL = nil
        onSelectionInvalidated?()
        notify()
    }


    private func persistCurrentDraft() {
        // Only a loaded file has a draft: a failed or loading one would save "" over the real text (#960 Retry).
        guard let entry = current, isEditable, state == .ready else { return }
        drafts[entry.path] = draft
        baselines[entry.path] = savedText
    }

    private func notify() { onChange?() }

    public static func decodeText(_ data: Data) -> String? {
        if data.contains(0) { return nil }
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    public static func writeTemporaryCopy(entry: RemoteEntry, data: Data) async throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("shinphony-preview", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(safeTemporaryName(entry.name))
        try data.write(to: url, options: .atomic)
        return url
    }

    /// A remote name is untrusted: keep it inside the preview directory.
    static func safeTemporaryName(_ raw: String) -> String {
        var name = raw
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
        name = name.unicodeScalars
            .map { $0.value < 0x20 || $0.value == 0x7F ? "_" : String($0) }
            .joined()
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty || name == "." || name == ".." { return "remote-file" }
        return name
    }
}

enum ImageDimensions {
    static func decode(_ data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return (width, height)
    }
}
