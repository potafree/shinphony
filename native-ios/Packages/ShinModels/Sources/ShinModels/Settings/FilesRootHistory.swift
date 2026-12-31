import Foundation

public struct FilesRootHistory: Equatable, Sendable {
    public var rootsByServer: [String: [String]]

    public static let maxRootsPerServer = 6

    public init(rootsByServer: [String: [String]] = [:]) {
        self.rootsByServer = Self.normalizedHistory(rootsByServer)
    }

    public func normalized() -> FilesRootHistory {
        return FilesRootHistory(rootsByServer: rootsByServer)
    }

    public func roots(forServer serverId: String) -> [String] {
        return rootsByServer[serverId] ?? []
    }

    public func mostRecentRoot(forServer serverId: String) -> String? {
        return roots(forServer: serverId).first
    }

    public func recording(serverId: String, rootPath: String) -> FilesRootHistory {
        guard let root = Self.normalizeFilesRoot(rootPath) else { return self }
        var next = rootsByServer
        var updated = [root]
        for existing in roots(forServer: serverId) where existing != root {
            updated.append(existing)
        }
        updated = Array(updated.prefix(Self.maxRootsPerServer))
        if updated.isEmpty {
            next.removeValue(forKey: serverId)
        } else {
            next[serverId] = updated
        }
        return FilesRootHistory(rootsByServer: next)
    }

    public func removingRoots(forServer serverId: String) -> FilesRootHistory {
        var next = rootsByServer
        next.removeValue(forKey: serverId)
        return FilesRootHistory(rootsByServer: next)
    }

    static func normalizedHistory(_ source: [String: [String]]) -> [String: [String]] {
        var result: [String: [String]] = [:]
        for (rawServerId, rawRoots) in source {
            let serverId = rawServerId.trimmingCharacters(in: .whitespacesAndNewlines)
            if serverId.isEmpty { continue }
            var seen = Set<String>()
            var roots: [String] = []
            for value in rawRoots {
                guard let normalized = normalizeFilesRoot(value), !seen.contains(normalized) else { continue }
                seen.insert(normalized)
                roots.append(normalized)
                if roots.count == maxRootsPerServer { break }
            }
            if !roots.isEmpty {
                result[serverId] = roots
            }
        }
        return result
    }

    static func normalizeFilesRoot(_ path: String) -> String? {
        let trimmed = path
        if trimmed.isEmpty { return nil }
        if trimmed == "." { return "." }
        return normalizeRemotePath(trimmed)
    }

    static func normalizeRemotePath(_ path: String) -> String {
        if path.isEmpty || path == "." || path == "/" { return "/" }
        if isWindowsPath(path) {
            let rootLength = windowsRootLength(path)
            var end = path.count
            while end > rootLength && isPathSeparator(path[path.index(path.startIndex, offsetBy: end - 1)]) {
                end -= 1
            }
            return String(path.prefix(end))
        }
        var result = path
        while result.hasSuffix("/") && result.count > 1 {
            result.removeLast()
        }
        if result.isEmpty { return "/" }
        return result
    }

    static func isWindowsPath(_ path: String) -> Bool {
        let chars = Array(path)
        if chars.count >= 2 && chars[1] == ":" && chars[0].isLetter {
            return chars.count == 2 || chars[2] == "/" || chars[2] == "\\"
        }
        return path.hasPrefix("\\\\")
    }

    static func windowsRootLength(_ path: String) -> Int {
        let chars = Array(path)
        if chars.count >= 3 && chars[1] == ":" && (chars[2] == "/" || chars[2] == "\\") {
            return 3
        }
        if chars.count == 2 && chars[1] == ":" {
            return 2
        }
        if path.hasPrefix("\\\\") {
            var index = 2
            while index < chars.count && !isPathSeparator(chars[index]) { index += 1 }
            if index >= chars.count { return chars.count }
            let secondStart = index + 1
            index = secondStart
            while index < chars.count && !isPathSeparator(chars[index]) { index += 1 }
            if index >= chars.count { return chars.count }
            return index + 1
        }
        return 0
    }

    static func isPathSeparator(_ character: Character) -> Bool {
        return character == "/" || character == "\\"
    }
}

extension FilesRootHistory: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let decoded = (try? container.decode([String: [String]].self)) ?? [:]
        self.init(rootsByServer: decoded)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rootsByServer)
    }
}
