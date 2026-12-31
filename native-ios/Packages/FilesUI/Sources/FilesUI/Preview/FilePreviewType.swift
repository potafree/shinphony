import Foundation
import ShinFiles
import ShinL10n

/// Mirrors the Flutter `RemoteFilePreviewType` contract (`lib/src/remote_file_preview.dart`).
public enum FilePreviewType: String, CaseIterable, Sendable, Equatable {
    case text
    case code
    case markdown
    case image
    case video
    case audio
    case pdf
    case archive
}

private let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "bmp"]
private let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]
private let codeExtensions: Set<String> = [
    "dart", "js", "ts", "tsx", "jsx", "py", "rb", "go", "rs", "java", "kt", "swift",
    "c", "cc", "cpp", "h", "hpp", "sh", "zsh", "bash", "json", "yaml", "yml", "toml",
    "xml", "svg", "html", "css", "sql", "txt", "log",
]
private let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "webm"]
private let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "flac", "ogg"]
private let archiveExtensions: Set<String> = ["zip", "tar", "gz", "tgz"]

public func remoteFilePreviewType(for name: String) -> FilePreviewType {
    let lower = name.lowercased()
    let ext = lower.contains(".") ? String(lower.split(separator: ".").last ?? "") : ""
    if imageExtensions.contains(ext) { return .image }
    if markdownExtensions.contains(ext) { return .markdown }
    if codeExtensions.contains(ext) { return .code }
    if videoExtensions.contains(ext) { return .video }
    if audioExtensions.contains(ext) { return .audio }
    if ext == "pdf" { return .pdf }
    if archiveExtensions.contains(ext) { return .archive }
    return .text
}

public func remoteFilePreviewOpensLocally(_ type: FilePreviewType) -> Bool {
    switch type {
    case .video, .audio, .pdf, .archive: return true
    case .text, .code, .markdown, .image: return false
    }
}

/// The concrete rendering kind, including content-derived empty/binary states.
public enum FilePreviewKind: String, Sendable, Equatable {
    case empty
    case text
    case code
    case markdown
    case image
    case media
    case video
    case audio
    case pdf
    case archive
    case binary

    public init(type: FilePreviewType, isEmpty: Bool = false, isBinary: Bool = false) {
        if isBinary {
            self = .binary
            return
        }
        if isEmpty, type == .text || type == .code || type == .markdown {
            self = .empty
            return
        }
        switch type {
        case .text: self = .text
        case .code: self = .code
        case .markdown: self = .markdown
        case .image: self = .image
        case .video: self = .video
        case .audio: self = .audio
        case .pdf: self = .pdf
        case .archive: self = .archive
        }
    }

    public var previewType: FilePreviewType {
        switch self {
        case .empty, .binary: return .text
        case .text, .media: return .text
        case .code: return .code
        case .markdown: return .markdown
        case .image: return .image
        case .video: return .video
        case .audio: return .audio
        case .pdf: return .pdf
        case .archive: return .archive
        }
    }

    public var isEditable: Bool {
        switch self {
        case .text, .code, .markdown, .empty: return true
        case .image, .media, .video, .audio, .pdf, .archive, .binary: return false
        }
    }

    public var opensLocally: Bool {
        remoteFilePreviewOpensLocally(previewType)
    }

    /// "Code .dart", "Markdown .md", "Image .png", …
    public func label(for name: String) -> String {
        let lower = name.lowercased()
        let ext = lower.contains(".") ? String(lower.split(separator: ".").last ?? "") : ""
        let suffix = ext.isEmpty ? "" : " .\(ext)"
        switch self {
        case .empty: return L10n.Files.kindFile(suffix)
        case .text: return L10n.Files.kindText(suffix)
        case .code: return L10n.Files.kindCode(suffix)
        case .markdown: return L10n.Files.kindMarkdown(suffix)
        case .image: return L10n.Files.kindImage(suffix)
        case .media: return L10n.Files.kindMedia(suffix)
        case .video: return L10n.Files.kindVideo(suffix)
        case .audio: return L10n.Files.kindAudio(suffix)
        case .pdf: return L10n.Files.kindPdf(suffix)
        case .archive: return L10n.Files.kindArchive(suffix)
        case .binary: return L10n.Files.kindBinary(suffix)
        }
    }
}

public struct FilePreviewMetadata: Equatable, Sendable {
    public var kind: FilePreviewKind
    public var name: String
    public var path: String
    public var size: UInt64?
    public var modified: Date?
    public var permissions: UInt32?
    public var width: Int?
    public var height: Int?

    public init(
        kind: FilePreviewKind, name: String, path: String, size: UInt64? = nil,
        modified: Date? = nil, permissions: UInt32? = nil, width: Int? = nil, height: Int? = nil
    ) {
        self.kind = kind
        self.name = name
        self.path = path
        self.size = size
        self.modified = modified
        self.permissions = permissions
        self.width = width
        self.height = height
    }

    public init(entry: RemoteEntry, kind: FilePreviewKind, dimensions: (width: Int, height: Int)? = nil) {
        self.init(
            kind: kind, name: entry.name, path: entry.path, size: entry.size,
            modified: entry.modified, permissions: entry.permissions,
            width: dimensions?.width, height: dimensions?.height
        )
    }

    public var rows: [String] {
        var result = [kind.label(for: name)]
        if let size { result.append(Self.formatByteSize(size)) }
        if let width, let height { result.append("\(width)x\(height)") }
        if let permissions {
            let octal = String(permissions & 0x0fff, radix: 8)
            result.append(L10n.Files.fileMode(String(repeating: "0", count: max(0, 4 - octal.count)) + octal))
        }
        if let modified {
            result.append(Self.formatDetailDate(modified))
        }
        result.append(path)
        return result
    }

    static func formatDetailDate(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "%04d-%02d-%02d %02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
    }

    public static func formatByteSize(_ value: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var amount = Double(value)
        var unit = 0
        while amount >= 1024 && unit < units.count - 1 {
            amount /= 1024
            unit += 1
        }
        return unit == 0
            ? String(format: "%.0f %@", amount, units[unit])
            : String(format: "%.1f %@", amount, units[unit])
    }
}
