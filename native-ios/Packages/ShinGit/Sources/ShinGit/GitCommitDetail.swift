import Foundation

public enum GitCommitDetailLineKind: String, Sendable, Equatable, CaseIterable {
    case commit
    case commitMetadata
    case message
    case stat
    case diffMetadata
    case hunk
    case added
    case removed
    case context
    case blank

    /// Port of Dart `GitCommitDetailLineKind.fromRawLine`.
    public static func fromRawLine(_ rawLine: String, isInDiff: Bool) -> GitCommitDetailLineKind {
        if rawLine.isEmpty { return .blank }
        if rawLine.hasPrefix("commit ") { return .commit }
        if rawLine.hasPrefix("Author:") || rawLine.hasPrefix("AuthorDate:")
            || rawLine.hasPrefix("Commit:") || rawLine.hasPrefix("CommitDate:")
            || rawLine.hasPrefix("Date:") {
            return .commitMetadata
        }
        if rawLine.hasPrefix("diff --git ") || rawLine.hasPrefix("index ")
            || rawLine.hasPrefix("--- ") || rawLine.hasPrefix("+++ ")
            || rawLine.hasPrefix("new file") || rawLine.hasPrefix("deleted file")
            || rawLine.hasPrefix("similarity index") || rawLine.hasPrefix("rename from")
            || rawLine.hasPrefix("rename to") {
            return .diffMetadata
        }
        if rawLine.hasPrefix("@@") { return .hunk }
        if rawLine.hasPrefix("+") && !rawLine.hasPrefix("+++") { return .added }
        if rawLine.hasPrefix("-") && !rawLine.hasPrefix("---") { return .removed }
        if !isInDiff && (rawLine.contains("|") || rawLine.contains(" file changed")) { return .stat }
        if !isInDiff && rawLine.hasPrefix("    ") { return .message }
        return .context
    }

    public var startsDiffSection: Bool {
        switch self {
        case .diffMetadata, .hunk, .added, .removed: return true
        default: return false
        }
    }

    public var marker: String {
        switch self {
        case .commit: return "c"
        case .commitMetadata: return "i"
        case .message: return ">"
        case .stat: return "~"
        case .diffMetadata: return "d"
        case .hunk: return "@"
        case .added: return "+"
        case .removed: return "-"
        case .context, .blank: return " "
        }
    }
}

public struct GitCommitDetailLine: Sendable, Equatable, Identifiable {
    public var index: Int
    public var text: String
    public var kind: GitCommitDetailLineKind

    public var id: Int { index }

    public init(index: Int, text: String, kind: GitCommitDetailLineKind) {
        self.index = index
        self.text = text
        self.kind = kind
    }

    /// Port of Dart `GitCommitDetailLine.parse`.
    public static func parse(_ text: String) -> [GitCommitDetailLine] {
        var isInDiff = false
        return text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.hasSuffix("\r") ? String($0.dropLast()) : String($0) }
            .enumerated()
            .map { index, rawLine in
                let kind = GitCommitDetailLineKind.fromRawLine(rawLine, isInDiff: isInDiff)
                if kind.startsDiffSection { isInDiff = true }
                return GitCommitDetailLine(index: index, text: rawLine, kind: kind)
            }
    }
}
