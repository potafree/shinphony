import Foundation

public enum RemotePath {
    public static func normalize(_ path: String) -> String {
        if path.isEmpty || path == "." { return "/" }
        if path == "/" { return "/" }
        if isWindowsPath(path) {
            let chars = Array(path)
            let root = windowsRootLength(chars)
            var end = chars.count
            while end > root && isSeparator(chars[end - 1]) { end -= 1 }
            return String(chars[..<end])
        }
        var end = path.endIndex
        while end > path.startIndex && path[path.index(before: end)] == "/" {
            end = path.index(before: end)
        }
        return String(path[..<end])
    }

    /// Expands a leading `~` or `~/` against an already-resolved `home`; absolute
    /// and relative paths (and `~user/...`) pass through unchanged.
    public static func expandingHome(_ path: String, home: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return join(home, String(path.dropFirst(2))) }
        return path
    }

    public static func join(_ parent: String, _ child: String) -> String {
        let trimmedParent = parent.isEmpty ? "." : parent
        if isWindowsPath(trimmedParent) && isWindowsPath(child) {
            return normalize(child)
        }
        if isWindowsPath(trimmedParent) {
            let normalizedParent = normalize(trimmedParent)
            let separator: Character = preferredSeparator(trimmedParent)
            let relativeChild = trimLeadingSeparators(child)
            if normalizedParent.last == separator {
                return normalizedParent + relativeChild
            }
            return normalizedParent + String(separator) + relativeChild
        }
        if trimmedParent == "/" { return "/" + child }
        if trimmedParent == "." {
            return isWindowsPath(child) ? "./" + child : child
        }
        return dropTrailingSlashes(trimmedParent) + "/" + child
    }

    public static func sibling(_ path: String, _ name: String) -> String {
        if isWindowsPath(path) {
            let normalized = normalize(path)
            let chars = Array(normalized)
            guard let separatorIndex = lastSeparatorIndex(chars) else { return name }
            let root = windowsRootLength(chars)
            if separatorIndex < root {
                return String(chars[..<root]) + name
            }
            return String(chars[...separatorIndex]) + name
        }
        guard let slash = path.lastIndex(of: "/") else { return name }
        if slash == path.startIndex { return "/" + name }
        return String(path[..<slash]) + "/" + name
    }

    public static func parent(_ path: String) -> String {
        if path.isEmpty || path == "." || path == "/" { return "/" }
        if isWindowsPath(path) {
            let normalized = normalize(path)
            let chars = Array(normalized)
            let root = windowsRootLength(chars)
            if chars.count <= root { return normalized }
            guard let separatorIndex = lastSeparatorIndex(chars) else {
                return String(chars[..<root])
            }
            if separatorIndex < root { return String(chars[..<root]) }
            return String(chars[..<separatorIndex])
        }
        let normalized = dropTrailingSlashes(path)
        guard let slash = normalized.lastIndex(of: "/") else { return "/" }
        if slash == normalized.startIndex { return "/" }
        return String(normalized[..<slash])
    }

    public static func sftpPathCandidates(_ path: String) -> [String] {
        guard isWindowsPath(path) else { return [path] }
        var candidates: [String] = []
        func add(_ candidate: String) {
            if !candidate.isEmpty && !candidates.contains(candidate) {
                candidates.append(candidate)
            }
        }
        add(path)
        let normalized = normalize(path)
        add(normalized)
        add(windowsOpenSSHPath(normalized))
        return candidates
    }

    public static func isWindowsPath(_ path: String) -> Bool {
        let chars = Array(path)
        return isDrivePath(chars) || hasUNCPrefix(chars)
    }

    public static func isAbsolute(_ path: String) -> Bool {
        if path.hasPrefix("/") { return true }
        let chars = Array(path)
        if chars.count >= 3 && isASCIILetter(chars[0]) && chars[1] == ":" && isSeparator(chars[2]) {
            return true
        }
        return hasUNCPrefix(chars)
    }

    public static func numberedSibling(_ path: String, _ number: Int) -> String {
        let name = fileName(path)
        var stem = name
        var ext = ""
        if let dot = name.lastIndex(of: "."), dot != name.startIndex {
            stem = String(name[..<dot])
            ext = String(name[dot...])
        }
        return sibling(path, "\(stem) \(number)\(ext)")
    }

    public static func fileName(_ path: String) -> String {
        if isWindowsPath(path) {
            let chars = Array(path)
            if let idx = lastSeparatorIndex(chars) {
                return String(chars[(idx + 1)...])
            }
            return path
        }
        guard let slash = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: slash)...])
    }

    private static func hasUNCPrefix(_ chars: [Character]) -> Bool {
        chars.count >= 2 && chars[0] == "\\" && chars[1] == "\\"
    }

    private static func isDrivePath(_ chars: [Character]) -> Bool {
        guard chars.count >= 2 && isASCIILetter(chars[0]) && chars[1] == ":" else { return false }
        return chars.count == 2 || isSeparator(chars[2])
    }

    private static func isASCIILetter(_ c: Character) -> Bool {
        ("A"..."Z").contains(c) || ("a"..."z").contains(c)
    }

    private static func isSeparator(_ c: Character) -> Bool { c == "/" || c == "\\" }

    private static func preferredSeparator(_ path: String) -> Character {
        path.contains("\\") ? "\\" : "/"
    }

    private static func trimLeadingSeparators(_ path: String) -> String {
        var start = path.startIndex
        while start < path.endIndex && isSeparator(path[start]) {
            start = path.index(after: start)
        }
        return String(path[start...])
    }

    private static func dropTrailingSlashes(_ path: String) -> String {
        var end = path.endIndex
        while end > path.startIndex && path[path.index(before: end)] == "/" {
            end = path.index(before: end)
        }
        return String(path[..<end])
    }

    private static func windowsRootLength(_ chars: [Character]) -> Int {
        if chars.count >= 3 && isASCIILetter(chars[0]) && chars[1] == ":" && isSeparator(chars[2]) {
            return 3
        }
        if chars.count == 2 && isASCIILetter(chars[0]) && chars[1] == ":" {
            return 2
        }
        if hasUNCPrefix(chars) {
            guard let first = nextSeparatorIndex(chars, from: 2) else { return chars.count }
            guard let second = nextSeparatorIndex(chars, from: first + 1) else { return chars.count }
            return second + 1
        }
        return 0
    }

    private static func windowsOpenSSHPath(_ path: String) -> String {
        let chars = Array(path)
        if chars.count >= 2 && isASCIILetter(chars[0]) && chars[1] == ":" {
            let drive = String(chars[0])
            let rest = trimLeadingSeparators(String(chars[2...])).replacingOccurrences(of: "\\", with: "/")
            return rest.isEmpty ? "/\(drive):/" : "/\(drive):/\(rest)"
        }
        if hasUNCPrefix(chars) {
            return "//" + trimLeadingSeparators(path).replacingOccurrences(of: "\\", with: "/")
        }
        return path
    }

    private static func nextSeparatorIndex(_ chars: [Character], from start: Int) -> Int? {
        var i = start
        while i < chars.count {
            if isSeparator(chars[i]) { return i }
            i += 1
        }
        return nil
    }

    private static func lastSeparatorIndex(_ chars: [Character]) -> Int? {
        var i = chars.count - 1
        while i >= 0 {
            if isSeparator(chars[i]) { return i }
            i -= 1
        }
        return nil
    }
}
