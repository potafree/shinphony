import Foundation

extension L10n {
    /// Git workspace: Changes/History, staging, remote actions, commit detail (#906 PR 3).
    public enum Git {
        public static var changes: String { ShinL10n.tr("git.changes", fallback: "Changes") }
        public static var history: String { ShinL10n.tr("git.history", fallback: "History") }
        public static var stage: String { ShinL10n.tr("git.stage", fallback: "Stage") }
        public static var unstage: String { ShinL10n.tr("git.unstage", fallback: "Unstage") }
        public static var stageAll: String { ShinL10n.tr("git.stageAll", fallback: "Stage All") }
        public static var unstageAll: String { ShinL10n.tr("git.unstageAll", fallback: "Unstage All") }
        public static var staged: String { ShinL10n.tr("git.staged", fallback: "Staged") }
        public static var loadMoreCommits: String {
            ShinL10n.tr(
                "git.loadMoreCommits",
                fallback: "Load More Commits")
        }
        public static var repositoryActions: String {
            ShinL10n.tr(
                "git.repositoryActions",
                fallback: "Repository actions")
        }
        public static var gitMode: String { ShinL10n.tr("git.gitMode", fallback: "Git mode") }
        public static var parentFolder: String { ShinL10n.tr("git.parentFolder", fallback: "Parent folder") }
        public static var repository: String { ShinL10n.tr("git.repository", fallback: "Repository") }
        public static var fetch: String { ShinL10n.tr("git.fetch", fallback: "Fetch") }
        public static var pull: String { ShinL10n.tr("git.pull", fallback: "Pull") }
        public static var push: String { ShinL10n.tr("git.push", fallback: "Push") }
        public static func repositoryNamed(_ value: String) -> String {
            ShinL10n.trFormat(
                "git.repositoryNamed",
                fallback: "Repository %@",
                value)
        }
        public static func branchNamed(_ value: String) -> String {
            ShinL10n.trFormat(
                "git.branchNamed",
                fallback: "Branch %@",
                value)
        }
        public static var copyHash: String { ShinL10n.tr("git.copyHash", fallback: "Copy Hash") }
        public static func copyShortHash(_ value: String) -> String {
            ShinL10n.trFormat(
                "git.copyShortHash",
                fallback: "Copy %@",
                value)
        }
        public static var copyPath: String { ShinL10n.tr("git.copyPath", fallback: "Copy Path") }
        public static var copyFileDiff: String { ShinL10n.tr("git.copyFileDiff", fallback: "Copy File Diff") }
        public static var copyHunk: String { ShinL10n.tr("git.copyHunk", fallback: "Copy Hunk") }
        public static var copyMessage: String { ShinL10n.tr("git.copyMessage", fallback: "Copy Message") }
        public static var commitFallbackTitle: String { ShinL10n.tr("git.commitFallbackTitle", fallback: "Commit") }
        public static var binarySuffix: String { ShinL10n.tr("git.binarySuffix", fallback: "  · Binary") }
        public static func fromPath(_ value: String) -> String {
            ShinL10n.trFormat(
                "git.fromPath",
                fallback: "from %@",
                value)
        }
        public static var today: String { ShinL10n.tr("git.today", fallback: "Today") }
        public static var yesterday: String { ShinL10n.tr("git.yesterday", fallback: "Yesterday") }
        public static func daysAgo(_ value: Int) -> String {
            ShinL10n.trFormat(
                "git.daysAgo",
                fallback: "%lld days ago",
                value)
        }
        public static func remoteUnavailable(_ value: String) -> String {
            ShinL10n.trFormat(
                "git.remoteUnavailable",
                fallback: "%@ is unavailable.",
                value)
        }
        public static func remoteComplete(_ value: String) -> String {
            ShinL10n.trFormat(
                "git.remoteComplete",
                fallback: "%@ complete",
                value)
        }
        public static var noChangesTitle: String { ShinL10n.tr("git.noChangesTitle", fallback: "No Changes") }
        public static var noHistoryTitle: String { ShinL10n.tr("git.noHistoryTitle", fallback: "No History") }
        public static var noFileSelected: String { ShinL10n.tr("git.noFileSelected", fallback: "No file selected") }
        public static var noChangedFiles: String { ShinL10n.tr("git.noChangedFiles", fallback: "No changed files") }
        public static var noCommitSelected: String {
            ShinL10n.tr(
                "git.noCommitSelected",
                fallback: "No commit selected")
        }
        public static var selectACommit: String { ShinL10n.tr("git.selectACommit", fallback: "Select a commit") }
        public static var loadGitStatus: String { ShinL10n.tr("git.loadGitStatus", fallback: "Load git status.") }
        public static var loadGitHistory: String { ShinL10n.tr("git.loadGitHistory", fallback: "Load git history.") }
        public static var selectedRoot: String { ShinL10n.tr("git.selectedRoot", fallback: "Selected") }
        public static var loadingStatus: String { ShinL10n.tr("git.loadingStatus", fallback: "Loading git status") }
        public static func changedFilesCount(_ value: Int) -> String {
            ShinL10n.trFormat(
                "git.changedFilesCount",
                fallback: "%lld changed files",
                value)
        }
        public static func couldNotOpenRoot(_ first: String, _ second: String) -> String {
            ShinL10n.trFormat(
                "git.couldNotOpenRoot",
                fallback: "Could not open %1$@; showing %2$@. Saved root unchanged.",
                first, second)
        }
        public static var loadingDiff: String { ShinL10n.tr("git.loadingDiff", fallback: "Loading diff...") }
        public static func loadingCommit(_ value: String) -> String {
            ShinL10n.trFormat(
                "git.loadingCommit",
                fallback: "Loading %@...",
                value)
        }
        public static func noCommitDetail(_ value: String) -> String {
            ShinL10n.trFormat(
                "git.noCommitDetail",
                fallback: "No detail for %@",
                value)
        }
        public static func commitAtRoot(_ first: String, _ second: String) -> String {
            ShinL10n.trFormat(
                "git.commitAtRoot",
                fallback: "%1$@ at %2$@",
                first, second)
        }
        public static func copiedHash(_ value: String) -> String {
            ShinL10n.trFormat(
                "git.copiedHash",
                fallback: "Copied %@",
                value)
        }
        public static func stagingPath(_ value: String) -> String {
            ShinL10n.trFormat(
                "git.stagingPath",
                fallback: "Staging %@...",
                value)
        }
        public static func unstagingPath(_ value: String) -> String {
            ShinL10n.trFormat(
                "git.unstagingPath",
                fallback: "Unstaging %@...",
                value)
        }
        public static var stagingVerb: String { ShinL10n.tr("git.stagingVerb", fallback: "Staging") }
        public static var unstagingVerb: String { ShinL10n.tr("git.unstagingVerb", fallback: "Unstaging") }
        public static func verbFiles(_ first: String, _ second: Int) -> String {
            ShinL10n.trFormat(
                "git.verbFiles",
                fallback: "%1$@ %2$lld files...",
                first, second)
        }
        public static var loadingHistory: String {
            ShinL10n.tr(
                "git.loadingHistory",
                fallback: "Loading git history")
        }
        public static var loadingMoreCommits: String {
            ShinL10n.tr(
                "git.loadingMoreCommits",
                fallback: "Loading more commits")
        }
        public static func noCommitsAtRoot(_ value: String) -> String {
            ShinL10n.trFormat(
                "git.noCommitsAtRoot",
                fallback: "No commits found at %@",
                value)
        }
        public static func commitsLoaded(_ first: Int, _ second: String) -> String {
            ShinL10n.trFormat(
                "git.commitsLoaded",
                fallback: "%1$lld commits loaded at %2$@",
                first, second)
        }
    }
}
