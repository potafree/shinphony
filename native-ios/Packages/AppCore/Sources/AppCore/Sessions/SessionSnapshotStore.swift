import Foundation

/// Per-session JPEG snapshots for Home's snapshot cards (DESIGN.md D4, Snapshot Honesty Rule).
///
/// Files live in `Caches/SessionSnapshots` by default, one JPEG per session id, with a small JSON
/// index holding the capture timestamp and LRU order. Saves replace a session's snapshot atomically,
/// the store evicts the least recently used entries beyond 50 snapshots or 30 MiB, and a missing or
/// corrupt index is rebuilt from the JPEG files on disk.
public actor SessionSnapshotStore {
    public let directory: URL

    private struct Entry: Codable {
        var sessionId: String
        var capturedAt: Date
        var byteCount: Int
        var lastUsed: Double
    }

    private struct Index: Codable {
        var entries: [Entry]
    }

    private static let maxEntries = 50
    private static let maxBytes = 30 * 1024 * 1024
    private static let indexName = "index.json"

    private let indexURL: URL
    private var entries: [String: Entry] = [:]
    private var nextOrder: Double = 0
    private(set) var indexWriteCount = 0
    private var indexDirty = false

    /// Creates a store in `directory`; `nil` uses `Caches/SessionSnapshots`.
    public init(directory: URL? = nil) {
        let resolved = directory ?? Self.defaultDirectory()
        self.directory = resolved
        indexURL = resolved.appendingPathComponent(Self.indexName)
        try? FileManager.default.createDirectory(at: resolved, withIntermediateDirectories: true)

        if let loaded = Self.readIndex(at: indexURL) {
            entries = loaded
        } else {
            entries = Self.rebuildEntries(in: resolved)
            Self.writeIndex(entries, to: indexURL)
        }
        nextOrder = (entries.values.map(\.lastUsed).max() ?? 0) + 1
    }

    /// Saves (or replaces) the snapshot for `sessionId`. Writes the file and index atomically.
    public func save(_ jpeg: Data, sessionId: String, capturedAt: Date) {
        ensureDirectory()
        let url = fileURL(for: sessionId)
        do {
            try jpeg.write(to: url, options: .atomic)
        } catch {
            return
        }
        try? FileManager.default.setAttributes(
            [.modificationDate: capturedAt], ofItemAtPath: url.path)
        entries[sessionId] = Entry(
            sessionId: sessionId, capturedAt: capturedAt, byteCount: jpeg.count, lastUsed: takeOrder())
        evict()
        persistIndex()
    }

    /// Loads a snapshot and marks it most recently used. Returns `nil` when there is none.
    public func load(sessionId: String) -> (data: Data, capturedAt: Date)? {
        guard var entry = entries[sessionId] else { return nil }
        let url = fileURL(for: sessionId)
        guard let data = try? Data(contentsOf: url) else {
            entries.removeValue(forKey: sessionId)
            indexDirty = true
            return nil
        }
        entry.byteCount = data.count
        entry.lastUsed = takeOrder()
        entries[sessionId] = entry
        indexDirty = true
        return (data, entry.capturedAt)
    }

    /// Persists the in-memory LRU order ("#680") that `load(...)` updates without writing.
    public func flushIndex() {
        guard indexDirty else { return }
        persistIndex()
    }

    /// Removes a snapshot's file and index entry.
    public func remove(sessionId: String) {
        entries.removeValue(forKey: sessionId)
        try? FileManager.default.removeItem(at: fileURL(for: sessionId))
        persistIndex()
    }

    // MARK: - Files

    private func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func fileURL(for sessionId: String) -> URL {
        directory.appendingPathComponent(Self.fileName(for: sessionId))
    }

    private func takeOrder() -> Double {
        nextOrder += 1
        return nextOrder
    }

    private func evict() {
        while entries.count > Self.maxEntries || totalBytes() > Self.maxBytes {
            guard let oldest = entries.values.min(by: { lhs, rhs in
                lhs.lastUsed == rhs.lastUsed
                    ? lhs.sessionId < rhs.sessionId
                    : lhs.lastUsed < rhs.lastUsed
            }) else { break }
            entries.removeValue(forKey: oldest.sessionId)
            try? FileManager.default.removeItem(at: fileURL(for: oldest.sessionId))
        }
    }

    private func totalBytes() -> Int {
        entries.values.reduce(0) { $0 + $1.byteCount }
    }

    private func persistIndex() {
        indexWriteCount += 1
        indexDirty = false
        Self.writeIndex(entries, to: indexURL)
    }

    // MARK: - Index and recovery

    private static func defaultDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("SessionSnapshots", isDirectory: true)
    }

    private static func readIndex(at url: URL) -> [String: Entry]? {
        guard let data = try? Data(contentsOf: url),
              let index = try? JSONDecoder().decode(Index.self, from: data)
        else { return nil }
        var result: [String: Entry] = [:]
        for entry in index.entries {
            guard !entry.sessionId.isEmpty, entry.byteCount >= 0 else { return nil }
            result[entry.sessionId] = entry
        }
        return result
    }

    private static func writeIndex(_ entries: [String: Entry], to url: URL) {
        let sorted = entries.values.sorted { $0.sessionId < $1.sessionId }
        guard let data = try? JSONEncoder().encode(Index(entries: sorted)) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Rebuilds the metadata from the JPEG files when the index is missing or unreadable.
    private static func rebuildEntries(in directory: URL) -> [String: Entry] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles])
        else { return [:] }
        var result: [String: Entry] = [:]
        for url in urls where url.pathExtension.lowercased() == "jpg" {
            let stem = url.deletingPathExtension().lastPathComponent
            guard let sessionId = decodeSessionId(stem) else { continue }
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = values?.fileSize ?? ((try? Data(contentsOf: url))?.count ?? 0)
            let modified = values?.contentModificationDate ?? Date()
            result[sessionId] = Entry(
                sessionId: sessionId, capturedAt: modified, byteCount: size,
                lastUsed: modified.timeIntervalSinceReferenceDate)
        }
        return result
    }

    /// URL-safe base64 without padding, so any session id becomes one safe filename.
    private static func fileName(for sessionId: String) -> String {
        let encoded = Data(sessionId.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return encoded + ".jpg"
    }

    private static func decodeSessionId(_ stem: String) -> String? {
        var base64 = stem
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 { base64 += String(repeating: "=", count: 4 - remainder) }
        guard let data = Data(base64Encoded: base64),
              let sessionId = String(data: data, encoding: .utf8)
        else { return nil }
        return sessionId
    }
}
