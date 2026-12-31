import Foundation
import ShinFiles

/// The terminal link outcomes the app routes. Mirrors `TerminalLinkActionResult` without a TerminalUI dependency
/// (AppWiring does not depend on TerminalUI); `AppM5` maps the framework type onto this one.
public enum TerminalImageLinkAction: Equatable, Sendable {
    case showInFiles(String)
    case openURL(URL)
}

/// What tapping a routed terminal link should do.
public enum TerminalImageOpenAction: Equatable, Sendable {
    case previewImage(String)
    case openInFiles(String)
    case openURL(URL)
}

/// Resolves detected terminal image paths into remote file entries and parent directories for SFTP preview.
public enum TerminalImagePathWiring {
    public static let maxThumbnailBytes = 2 << 20

    /// The image file name extensions the app opens straight into the preview sheet.
    public static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tiff", "tif", "svg"
    ]

    /// True for an image path, case-insensitively, accepting `~/` and `file://` forms.
    public static func isImagePath(_ path: String) -> Bool {
        let candidate: String
        if path.lowercased().hasPrefix("file://") {
            candidate = URL(string: path)?.path(percentEncoded: false) ?? path
        } else {
            candidate = path
        }
        guard !candidate.isEmpty else { return false }
        return imageExtensions.contains((candidate as NSString).pathExtension.lowercased())
    }

    /// Routes a terminal link outcome: image paths open the preview sheet, every other file link goes to Files.
    public static func route(linkAction: TerminalImageLinkAction) -> TerminalImageOpenAction {
        switch linkAction {
        case let .showInFiles(path):
            return isImagePath(path) ? .previewImage(path) : .openInFiles(path)
        case let .openURL(url):
            return .openURL(url)
        }
    }

    public static func remoteEntry(forPath path: String) -> RemoteEntry {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = RemotePath.fileName(trimmed)
        return RemoteEntry(name: name.isEmpty ? trimmed : name, path: trimmed, kind: .file)
    }

    public static func parentDirectory(ofPath path: String) -> String {
        RemotePath.parent(path.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Bounded, deduplicated thumbnail fetcher for detected terminal image paths (`NR-91`).
public actor TerminalImageThumbnailLoader {
    public typealias Reader = @Sendable (String, String, Int) async throws -> Data

    private let maxBytes: Int
    private let maxEntries: Int
    private let read: Reader
    private var cache: [String: Data] = [:]
    private var order: [String] = []
    private var inFlight: [String: Task<Data?, Never>] = [:]

    public init(maxBytes: Int = TerminalImagePathWiring.maxThumbnailBytes, maxEntries: Int = 32, read: @escaping Reader) {
        self.maxBytes = max(1, maxBytes)
        self.maxEntries = max(1, maxEntries)
        self.read = read
    }

    public func load(serverID: String, path: String) async -> Data? {
        let key = "\(serverID)\u{0}\(path)"
        if let cached = cache[key] { return cached }
        if let task = inFlight[key] { return await task.value }
        let read = self.read
        let limit = self.maxBytes
        let task = Task<Data?, Never> {
            guard let data = try? await read(serverID, path, limit),
                  !data.isEmpty, data.count <= limit else { return nil }
            return data
        }
        inFlight[key] = task
        let data = await task.value
        inFlight.removeValue(forKey: key)
        if let data {
            store(data, forKey: key)
        }
        return data
    }

    private func store(_ data: Data, forKey key: String) {
        if cache[key] == nil {
            order.append(key)
            while order.count > maxEntries {
                let oldest = order.removeFirst()
                cache.removeValue(forKey: oldest)
            }
        }
        cache[key] = data
    }
}
