import Foundation
import ShinModels

/// What a host's session list does for a tap that named a project but no pane (session fallback).
public enum ProjectPick: Sendable, Equatable {
    /// Exactly one session in the project: it opens by itself, in its own workspace.
    case open(RemoteSessionTarget, newWorkspace: Bool)
    /// Several: the list stays, searched by the project, other projects filtered out.
    case filter(query: String, matches: [RemoteSessionTarget])
    /// None: the whole list; the tap's row is reported gone once.
    case noMatch(all: [RemoteSessionTarget])
    /// The list was opened by hand (no project): nothing is decided for any tap.
    case plain(all: [RemoteSessionTarget])

    /// The sessions the list shows.
    public var shown: [RemoteSessionTarget] {
        switch self {
        case let .open(target, _): return [target]
        case let .filter(_, matches): return matches
        case let .noMatch(all), let .plain(all): return all
        }
    }
}

/// One list opened for one tap. `loaded` runs on every (re)load; the no-match report fires at most once.
public struct ProjectFallback: Sendable, Equatable {
    public let project: String?
    private var noMatchPending = false
    private var noMatchReported = false

    public init(project: String?) {
        self.project = project
    }

    /// Sessions whose directory's last component is the project, exactly.
    public static func inProject(_ sessions: [RemoteSessionTarget], _ project: String) -> [RemoteSessionTarget] {
        sessions.filter { target in
            guard let directory = target.directory else { return false }
            let last = directory.split(separator: "/", omittingEmptySubsequences: true).last.map(String.init)
            return last == project
        }
    }

    public mutating func loaded(_ sessions: [RemoteSessionTarget]) -> ProjectPick {
        guard let project else { return .plain(all: sessions) }
        let matches = Self.inProject(sessions, project)
        switch matches.count {
        case 0:
            if !noMatchReported { noMatchPending = true }
            return .noMatch(all: sessions)
        case 1: return .open(matches[0], newWorkspace: true)
        default: return .filter(query: project, matches: matches)
        }
    }

    /// True once when the tap's project matched nothing: the caller marks that tap's row gone.
    public mutating func takeNoMatchReport() -> Bool {
        guard noMatchPending else { return false }
        noMatchPending = false
        noMatchReported = true
        return true
    }
}
