import Foundation

public enum GitFileStatus: String, Sendable, Equatable, CaseIterable {
    case modified
    case added
    case deleted
    case renamed
    case copied
    case unmerged
    case untracked
    case ignored
    case unknown
}

/// One `git status --porcelain=v1 -z` entry (port of Dart `GitFileChange`).
public struct GitFileChange: Sendable, Equatable, Identifiable {
    public var path: String
    public var index: String
    public var worktree: String
    public var originalPath: String?
    public var diff: String

    public var id: String { path }

    public init(path: String, index: String, worktree: String, originalPath: String? = nil, diff: String = "") {
        self.path = path
        self.index = index
        self.worktree = worktree
        self.originalPath = originalPath
        self.diff = diff
    }

    public var displayStatus: String {
        let combined = "\(index)\(worktree)".trimmingCharacters(in: .whitespaces)
        return combined.isEmpty ? "M" : combined
    }

    public var isStaged: Bool {
        let normalized = index.trimmingCharacters(in: .whitespaces)
        return !normalized.isEmpty && normalized != "?" && normalized != "!"
    }

    public var status: GitFileStatus {
        let code = "\(index)\(worktree)".trimmingCharacters(in: .whitespaces)
        if code.isEmpty { return .unknown }
        if code == "??" { return .untracked }
        if code == "!!" { return .ignored }
        if code.contains("U") { return .unmerged }
        if code.contains("R") { return .renamed }
        if code.contains("C") { return .copied }
        if code.contains("A") { return .added }
        if code.contains("D") { return .deleted }
        if code.contains("M") { return .modified }
        return .unknown
    }

    public var additions: Int { countDiffLines(marker: "+", metadataPrefix: "+++") }

    public var deletions: Int { countDiffLines(marker: "-", metadataPrefix: "---") }

    public var changeSummary: String { "+\(additions) -\(deletions)" }

    public var statusLine: String {
        let left = String(index.padding(toLength: max(index.count, 1), withPad: " ", startingAt: 0).prefix(1))
        let right = String(worktree.padding(toLength: max(worktree.count, 1), withPad: " ", startingAt: 0).prefix(1))
        let displayPath = originalPath == nil ? path : "\(originalPath!) -> \(path)"
        return "\(left)\(right) \(displayPath)"
    }

    public var noUnifiedDiffMessage: String {
        "\(statusLine)\nNo unified diff is available for this status entry yet."
    }

    private func countDiffLines(marker: String, metadataPrefix: String) -> Int {
        guard !diff.isEmpty else { return 0 }
        return diff
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.hasSuffix("\r") ? String($0.dropLast()) : String($0) }
            .filter { $0.hasPrefix(marker) && !$0.hasPrefix(metadataPrefix) }
            .count
    }
}

public struct GitCommit: Sendable, Equatable, Identifiable {
    public var hash: String
    public var author: String
    public var date: String
    public var subject: String
    public var decorations: String
    public var graph: String

    public var id: String { hash }

    public init(hash: String, author: String, date: String, subject: String, decorations: String = "", graph: String = "") {
        self.hash = hash
        self.author = author
        self.date = date
        self.subject = subject
        self.decorations = decorations
        self.graph = graph
    }

    public var shortHash: String { hash.count <= 8 ? hash : String(hash.prefix(8)) }

    public var refs: [String] {
        decorations
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    public var graphDisplay: String {
        let trimmed = graph.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "*" : trimmed
    }
}

public enum GitStatusParser {
    /// Port of Dart `GitParser.parsePorcelainZ`: NUL-separated entries, a rename/copy
    /// source path follows its entry, and ignored entries are present (`!!`).
    public static func parsePorcelainZ(_ raw: String) -> [GitFileChange] {
        let entries = raw.split(separator: "\u{0}", omittingEmptySubsequences: true).map(String.init)
        var files: [GitFileChange] = []
        var index = 0
        while index < entries.count {
            let entry = entries[index]
            index += 1
            if entry.count < 4 { continue }
            let chars = Array(entry)
            let indexStatus = String(chars[0])
            let worktreeStatus = String(chars[1])
            let path = String(chars[3...])
            var originalPath: String?
            if (indexStatus == "R" || indexStatus == "C") && index < entries.count {
                originalPath = entries[index]
                index += 1
            }
            files.append(GitFileChange(path: path, index: indexStatus, worktree: worktreeStatus, originalPath: originalPath))
        }
        return files
    }
}

public enum GitLogParser {
    /// Port of Dart `GitParser.parseLog`: graph-prefixed lines with unit separators,
    /// plus the legacy record-separator format.
    public static func parse(_ text: String) -> [GitCommit] {
        if text.contains("\u{1e}") { return parseLegacyLog(text) }
        return text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.hasSuffix("\r") ? String($0.dropLast()) : String($0) }
            .compactMap(parseGraphLogLine)
    }

    private static func parseLegacyLog(_ text: String) -> [GitCommit] {
        text
            .split(separator: "\u{1e}")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .compactMap { entry in
                let parts = entry.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
                func part(_ i: Int) -> String { i < parts.count ? parts[i] : "" }
                return GitCommit(
                    hash: part(0),
                    author: part(1),
                    date: part(2),
                    subject: part(3)
                )
            }
            .filter { !$0.hash.isEmpty }
    }

    private static func parseGraphLogLine(_ line: String) -> GitCommit? {
        let parts = line.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 7 else { return nil }
        let hash = parts[1].trimmingCharacters(in: .whitespaces)
        guard !hash.isEmpty else { return nil }
        return GitCommit(
            hash: hash,
            author: parts[3].trimmingCharacters(in: .whitespaces),
            date: parts[4].trimmingCharacters(in: .whitespaces),
            subject: parts[6...].joined(separator: "\u{1f}").trimmingCharacters(in: .whitespaces),
            decorations: parts[5].trimmingCharacters(in: .whitespaces),
            graph: parts[0]
        )
    }
}
