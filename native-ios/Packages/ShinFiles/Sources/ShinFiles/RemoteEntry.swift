import Foundation

public enum ShinFilesError: Error, Equatable, Sendable {
    case fileExists(String)
    case notRegularFile(String)
    case notAbsoluteCanonical(String)
}

public enum RemoteEntryKind: Sendable, Equatable {
    case directory
    case file
    case symlink
    case other
}

public struct RawDirectoryEntry: Sendable, Equatable {
    public var name: String
    public var kind: RemoteEntryKind
    public var size: UInt64?
    public var modified: Date?
    public var permissions: UInt32?
    public var symlinkTarget: String?

    public init(name: String, kind: RemoteEntryKind, size: UInt64? = nil, modified: Date? = nil,
                permissions: UInt32? = nil, symlinkTarget: String? = nil) {
        self.name = name
        self.kind = kind
        self.size = size
        self.modified = modified
        self.permissions = permissions
        self.symlinkTarget = symlinkTarget
    }
}

public struct RemoteEntry: Sendable, Equatable {
    public var name: String
    public var path: String
    public var kind: RemoteEntryKind
    public var size: UInt64?
    public var modified: Date?
    public var permissions: UInt32?
    public var symlinkTarget: String?

    public init(name: String, path: String, kind: RemoteEntryKind, size: UInt64? = nil,
                modified: Date? = nil, permissions: UInt32? = nil, symlinkTarget: String? = nil) {
        self.name = name
        self.path = path
        self.kind = kind
        self.size = size
        self.modified = modified
        self.permissions = permissions
        self.symlinkTarget = symlinkTarget
    }

    public var isDirectory: Bool { kind == .directory }
    public var isFile: Bool { kind == .file }

    public var formattedPermissions: String {
        guard let permissions else { return "" }
        let octal = String(permissions & 0x0fff, radix: 8)
        return String(repeating: "0", count: max(0, 4 - octal.count)) + octal
    }

    public var detail: String {
        var parts: [String] = []
        if !formattedPermissions.isEmpty { parts.append(formattedPermissions) }
        if let size { parts.append("\(size) bytes") }
        if let modified { parts.append(RemoteEntry.formatDetailDate(modified)) }
        return parts.joined(separator: "  ")
    }

    static func formatDetailDate(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "%04d-%02d-%02d %02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
    }
}

public struct DirectoryListing: Sendable {
    public var path: String
    public var entries: [RemoteEntry]

    public init(path: String, entries: [RemoteEntry]) {
        self.path = path
        self.entries = entries
    }
}

public protocol RemoteDirectoryBackend: Sendable {
    func realPath(_ path: String) async throws -> String
    func listRaw(_ path: String) async throws -> [RawDirectoryEntry]
}

public struct DirectoryLister<B: RemoteDirectoryBackend>: Sendable {
    public let backend: B

    public init(backend: B) { self.backend = backend }

    public func load(_ path: String, includeHidden: Bool = false) async throws -> DirectoryListing {
        let input = path.isEmpty ? "." : path
        let target: String
        if input == "~" || input.hasPrefix("~/") || input.hasPrefix("~\\") {
            let home = try await backend.realPath(".")
            target = input == "~" ? home : RemotePath.join(home, String(input.dropFirst(2)))
        } else {
            target = input
        }
        let canonical = try await backend.realPath(target)
        guard RemotePath.isAbsolute(canonical) else {
            throw ShinFilesError.notAbsoluteCanonical(canonical)
        }
        let raw = try await backend.listRaw(canonical)
        var entries = raw.map { rawEntry in
            RemoteEntry(
                name: rawEntry.name,
                path: RemotePath.join(canonical, rawEntry.name),
                kind: rawEntry.kind,
                size: rawEntry.size,
                modified: rawEntry.modified,
                permissions: rawEntry.permissions,
                symlinkTarget: rawEntry.symlinkTarget
            )
        }
        if !includeHidden {
            entries.removeAll { $0.name.hasPrefix(".") }
        }
        return DirectoryListing(path: canonical, entries: Self.sorted(entries))
    }

    public static func sorted(_ entries: [RemoteEntry]) -> [RemoteEntry] {
        let keyed = entries.map { entry in
            (entry, entry.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale.current))
        }
        return keyed.sorted { lhs, rhs in
            let lDir = lhs.0.kind == .directory ? 0 : 1
            let rDir = rhs.0.kind == .directory ? 0 : 1
            if lDir != rDir { return lDir < rDir }
            if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
            return lhs.0.name < rhs.0.name
        }.map(\.0)
    }
}
