import Foundation

/// Git root paths on POSIX and Windows hosts (port of the `RemotePath` subset
/// the Git panel uses for root switching and parent navigation).
public enum GitPath {
    public static func isWindows(_ path: String) -> Bool {
        if path.range(of: #"^[A-Za-z]:([\\/]|$)"#, options: .regularExpression) != nil { return true }
        return path.hasPrefix("\\\\")
    }

    public static func normalize(_ path: String) -> String {
        if path.isEmpty || path == "." { return "/" }
        if path == "/" { return "/" }
        if isWindows(path) {
            let rootLength = windowsRootLength(path)
            var end = path.count
            let chars = Array(path)
            while end > rootLength && isSeparator(chars[end - 1]) {
                end -= 1
            }
            return String(chars[0..<end])
        }
        var trimmed = path
        while trimmed.count > 1 && trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    public static func parent(_ path: String) -> String {
        if path.isEmpty || path == "." || path == "/" { return "/" }
        if isWindows(path) {
            let normalized = normalize(path)
            let normalizedChars = Array(normalized)
            let rootLength = windowsRootLength(normalized)
            if normalizedChars.count <= rootLength { return normalized }
            guard let separatorIndex = lastSeparatorIndex(normalizedChars) else { return normalized }
            if separatorIndex < rootLength { return String(normalizedChars[0..<rootLength]) }
            return String(normalizedChars[0..<separatorIndex])
        }
        var normalized = path
        while normalized.count > 1 && normalized.hasSuffix("/") { normalized.removeLast() }
        guard let separatorIndex = normalized.lastIndex(of: "/") else { return "/" }
        if normalized.distance(from: normalized.startIndex, to: separatorIndex) <= 0 { return "/" }
        return String(normalized[..<separatorIndex])
    }

    public static func join(_ parent: String, _ child: String) -> String {
        let base = parent.isEmpty ? "." : parent
        if isWindows(base) && isWindows(child) { return normalize(child) }
        if isWindows(base) {
            let normalized = normalize(base)
            let separator = base.contains("\\") ? "\\" : "/"
            var relative = child
            while relative.hasPrefix("/") || relative.hasPrefix("\\") { relative.removeFirst() }
            if normalized.hasSuffix(separator) { return normalized + relative }
            return normalized + separator + relative
        }
        if base == "/" { return "/" + child }
        if base == "." { return isWindows(child) ? "./" + child : child }
        var trimmed = base
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        return trimmed + "/" + child
    }

    public static func preferredSeparator(_ path: String) -> String {
        path.contains("\\") ? "\\" : "/"
    }

    private static func isSeparator(_ char: Character) -> Bool {
        char == "/" || char == "\\"
    }

    private static func lastSeparatorIndex(_ chars: [Character]) -> Int? {
        for index in stride(from: chars.count - 1, through: 0, by: -1) where isSeparator(chars[index]) {
            return index
        }
        return nil
    }

    private static func nextSeparatorIndex(_ chars: [Character], from start: Int) -> Int? {
        guard start < chars.count else { return nil }
        for index in start..<chars.count where isSeparator(chars[index]) { return index }
        return nil
    }

    private static func windowsRootLength(_ path: String) -> Int {
        let chars = Array(path)
        if chars.count >= 3, chars[0].isLetter, chars[1] == ":", isSeparator(chars[2]) { return 3 }
        if chars.count == 2, chars[0].isLetter, chars[1] == ":" { return 2 }
        if path.hasPrefix("\\\\") {
            guard let first = nextSeparatorIndex(chars, from: 2) else { return chars.count }
            guard let second = nextSeparatorIndex(chars, from: first + 1) else { return chars.count }
            return second + 1
        }
        return 0
    }
}

/// A Git root choice shown by the root menu, with the Flutter labels.
public struct GitRootOption: Sendable, Equatable, Identifiable {
    public var label: String
    public var path: String

    public var id: String { "\(label)|\(path)" }

    public init(label: String, path: String) {
        self.label = label
        self.path = path
    }

    /// Port of Dart `RemotePathOption.merging`: first occurrence of a path wins,
    /// and blank or duplicate entries are dropped.
    public static func merging(_ options: [GitRootOption]) -> [GitRootOption] {
        var out: [GitRootOption] = []
        var seen = Set<String>()
        for option in options {
            let path = option.path
            if path.isEmpty || seen.contains(path) { continue }
            seen.insert(path)
            out.append(option)
        }
        return out
    }

    /// Root presets from the values the host can report, in the Flutter order.
    public static func presets(
        tmuxDirectory: String = "",
        terminalDirectory: String? = nil,
        pwd: String = "",
        workspacePath: String? = nil,
        home: String = "",
        root: String = ""
    ) -> [GitRootOption] {
        var options: [GitRootOption] = []
        func add(_ label: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            options.append(GitRootOption(label: label, path: value))
        }
        add("tmux", tmuxDirectory)
        add("Terminal", terminalDirectory)
        add("Current", pwd)
        add("Workspace", workspacePath)
        add("Home", home)
        add("Root", root)
        if root.isEmpty { options.append(GitRootOption(label: "Root", path: "/")) }
        return merging(options)
    }
}
