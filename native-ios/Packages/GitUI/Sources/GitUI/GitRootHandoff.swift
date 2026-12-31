import Foundation
import ShinGit

/// The Files/Git roots a directory-menu choice hands to both tools. It keeps
/// the host's separator: a Windows path stays a Windows path (`GitPath`).
public struct GitRootHandoff: Sendable, Equatable {
    public var filesRoot: String
    public var gitRoot: String

    public init(filesRoot: String, gitRoot: String) {
        self.filesRoot = filesRoot
        self.gitRoot = gitRoot
    }

    public static func fromDirectoryMenu(directory: String, isWindows: Bool) -> GitRootHandoff {
        let normalized = normalize(directory, isWindows: isWindows)
        return GitRootHandoff(filesRoot: normalized, gitRoot: normalized)
    }

    private static func normalize(_ path: String, isWindows: Bool) -> String {
        if isWindows {
            let normalized = GitPath.normalize(path)
            return normalized.isEmpty ? path : normalized
        }
        return GitPath.normalize(path)
    }
}
