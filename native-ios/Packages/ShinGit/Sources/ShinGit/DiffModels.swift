import Foundation

public enum DiffLineKind: String, Sendable, Equatable {
    case context
    case added
    case removed
    case metadata
}

public struct DiffLine: Sendable, Equatable {
    public var kind: DiffLineKind
    public var content: String
    public var oldLine: Int?
    public var newLine: Int?

    public init(kind: DiffLineKind, content: String, oldLine: Int? = nil, newLine: Int? = nil) {
        self.kind = kind
        self.content = content
        self.oldLine = oldLine
        self.newLine = newLine
    }
}

public struct DiffHunk: Sendable, Equatable {
    public var oldStart: Int
    public var oldCount: Int
    public var newStart: Int
    public var newCount: Int
    public var header: String
    public var lines: [DiffLine]

    public init(oldStart: Int, oldCount: Int, newStart: Int, newCount: Int, header: String, lines: [DiffLine]) {
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        self.header = header
        self.lines = lines
    }
}

public struct DiffFile: Sendable, Equatable {
    public var oldPath: String
    public var newPath: String
    public var hunks: [DiffHunk]
    public var isBinary: Bool
    public var metadata: [String]

    public init(oldPath: String, newPath: String, hunks: [DiffHunk], isBinary: Bool = false, metadata: [String] = []) {
        self.oldPath = oldPath
        self.newPath = newPath
        self.hunks = hunks
        self.isBinary = isBinary
        self.metadata = metadata
    }

    public var displayPath: String { newPath == "/dev/null" ? oldPath : newPath }
}

public struct DiffDocument: Sendable, Equatable {
    public var files: [DiffFile]

    public init(files: [DiffFile]) {
        self.files = files
    }

    public var isEmpty: Bool { files.isEmpty }

    public static let empty = DiffDocument(files: [])
}

/// Port of Dart `DiffParser` (`lib/src/models.dart`): unified diff files,
/// hunks, line numbers, quoted paths, binary files and mode-only diffs.
public enum DiffParser {
    public static func parse(_ text: String) -> DiffDocument {
        let rawLines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var lines = rawLines.map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        if let last = lines.last, last.isEmpty { lines.removeLast() }

        var files: [DiffFile] = []
        var oldPath = ""
        var newPath = ""
        var metadata: [String] = []
        var hunks: [DiffHunk] = []
        var currentHunk: MutableDiffHunk?
        var inFile = false
        var binary = false

        func finishHunk() {
            guard let hunk = currentHunk else { return }
            hunks.append(hunk.snapshot())
            currentHunk = nil
        }

        func finishFile() {
            guard inFile else { return }
            finishHunk()
            if hunks.isEmpty && !binary {
                oldPath = ""
                newPath = ""
                metadata = []
                hunks = []
                inFile = false
                return
            }
            files.append(DiffFile(
                oldPath: trimDiffPath(oldPath),
                newPath: trimDiffPath(newPath),
                hunks: hunks,
                isBinary: binary,
                metadata: metadata
            ))
            oldPath = ""
            newPath = ""
            metadata = []
            hunks = []
            inFile = false
            binary = false
        }

        for line in lines {
            if line.hasPrefix("diff --git ") {
                finishFile()
                inFile = true
                metadata.append(line)
                if let paths = parseDiffGitPaths(line) {
                    oldPath = paths.0
                    newPath = paths.1
                }
                continue
            }

            if !inFile && line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            if !inFile { inFile = true }

            if line.hasPrefix("--- ") {
                oldPath = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                metadata.append(line)
                continue
            }
            if line.hasPrefix("+++ ") {
                newPath = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                metadata.append(line)
                continue
            }
            if line.hasPrefix("Binary files ") || line.hasPrefix("GIT binary patch") {
                binary = true
                metadata.append(line)
                continue
            }

            if let hunk = parseHunkHeader(line) {
                finishHunk()
                currentHunk = MutableDiffHunk(
                    oldStart: hunk.oldStart,
                    oldCount: hunk.oldCount,
                    newStart: hunk.newStart,
                    newCount: hunk.newCount,
                    header: line
                )
                continue
            }

            guard let hunk = currentHunk else {
                metadata.append(line)
                continue
            }

            if line.hasPrefix("+") {
                hunk.add(kind: .added, content: String(line.dropFirst()))
            } else if line.hasPrefix("-") {
                hunk.add(kind: .removed, content: String(line.dropFirst()))
            } else if line.hasPrefix(" ") {
                hunk.add(kind: .context, content: String(line.dropFirst()))
            } else if line.hasPrefix("\\") {
                hunk.addMetadata(line)
            } else {
                hunk.add(kind: .context, content: line)
            }
        }

        finishFile()
        return DiffDocument(files: files)
    }

    private static func parseHunkHeader(_ line: String) -> (oldStart: Int, oldCount: Int, newStart: Int, newCount: Int)? {
        guard let regex = try? NSRegularExpression(pattern: #"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@(.*)$"#) else { return nil }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let match = regex.firstMatch(in: line, range: range) else { return nil }
        func group(_ index: Int) -> String? {
            let r = match.range(at: index)
            guard r.location != NSNotFound, let swiftRange = Range(r, in: line) else { return nil }
            return String(line[swiftRange])
        }
        guard let oldStart = group(1).flatMap(Int.init), let newStart = group(3).flatMap(Int.init) else { return nil }
        return (oldStart, group(2).flatMap(Int.init) ?? 1, newStart, group(4).flatMap(Int.init) ?? 1)
    }

    private static func trimDiffPath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        if trimmed == "/dev/null" { return trimmed }
        let unquoted = unquoteDiffPath(trimmed)
        if unquoted.hasPrefix("a/") || unquoted.hasPrefix("b/") {
            return String(unquoted.dropFirst(2))
        }
        return unquoted
    }

    private static func unquoteDiffPath(_ path: String) -> String {
        guard path.count >= 2, path.hasPrefix("\""), path.hasSuffix("\"") else { return path }
        var out = ""
        let chars = Array(path)
        var i = 1
        while i < chars.count - 1 {
            let char = chars[i]
            if char == "\\" && i + 1 < chars.count - 1 {
                out.append(chars[i + 1])
                i += 2
                continue
            }
            out.append(char)
            i += 1
        }
        return out
    }

    private static func parseDiffGitPaths(_ line: String) -> (String, String)? {
        let prefix = "diff --git "
        guard line.hasPrefix(prefix) else { return nil }
        let body = String(line.dropFirst(prefix.count))
        let tokens = parseDiffPathTokens(body)
        if tokens.count == 2 { return (tokens[0], tokens[1]) }
        if let split = splitDiffGitBody(body) { return split }
        if tokens.count < 2 { return nil }
        return (tokens[0], tokens[1])
    }

    private static func splitDiffGitBody(_ body: String) -> (String, String)? {
        var quote: Character?
        let chars = Array(body)
        for i in 0..<chars.count {
            let char = chars[i]
            if let q = quote {
                if char == "\\" && i + 1 < chars.count { continue }
                if char == q { quote = nil }
                continue
            }
            if char == "\"" || char == "'" {
                quote = char
                continue
            }
            if !char.isWhitespace { continue }
            let rest = String(chars[i...]).trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("b/") {
                let oldPath = String(chars[..<i]).trimmingCharacters(in: .whitespaces)
                return oldPath.isEmpty ? nil : (oldPath, rest)
            }
        }
        return nil
    }

    private static func parseDiffPathTokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var buffer = ""
        var tokenStarted = false
        var quote: Character?
        let chars = Array(text)

        func flush() {
            guard tokenStarted || !buffer.isEmpty else { return }
            tokens.append(buffer)
            buffer = ""
            tokenStarted = false
        }

        var i = 0
        while i < chars.count {
            let char = chars[i]
            if let q = quote {
                if char == q {
                    quote = nil
                    i += 1
                    continue
                }
                if char == "\\" && i + 1 < chars.count {
                    buffer.append(chars[i + 1])
                    tokenStarted = true
                    i += 2
                    continue
                }
                buffer.append(char)
                tokenStarted = true
                i += 1
                continue
            }
            if char.isWhitespace {
                flush()
                i += 1
                continue
            }
            if char == "\"" || char == "'" {
                quote = char
                tokenStarted = true
                i += 1
                continue
            }
            if char == "\\" && i + 1 < chars.count {
                buffer.append(chars[i + 1])
                tokenStarted = true
                i += 2
                continue
            }
            buffer.append(char)
            tokenStarted = true
            i += 1
        }
        flush()
        return tokens
    }
}

private final class MutableDiffHunk {
    let oldStart: Int
    let oldCount: Int
    let newStart: Int
    let newCount: Int
    let header: String
    private(set) var lines: [DiffLine] = []
    private var oldLine: Int
    private var newLine: Int

    init(oldStart: Int, oldCount: Int, newStart: Int, newCount: Int, header: String) {
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        self.header = header
        self.oldLine = oldStart
        self.newLine = newStart
    }

    func add(kind: DiffLineKind, content: String) {
        switch kind {
        case .added:
            lines.append(DiffLine(kind: .added, content: content, newLine: newLine))
            newLine += 1
        case .removed:
            lines.append(DiffLine(kind: .removed, content: content, oldLine: oldLine))
            oldLine += 1
        case .context:
            lines.append(DiffLine(kind: .context, content: content, oldLine: oldLine, newLine: newLine))
            oldLine += 1
            newLine += 1
        case .metadata:
            addMetadata(content)
        }
    }

    func addMetadata(_ content: String) {
        lines.append(DiffLine(kind: .metadata, content: content))
    }

    func snapshot() -> DiffHunk {
        DiffHunk(oldStart: oldStart, oldCount: oldCount, newStart: newStart, newCount: newCount, header: header, lines: lines)
    }
}
