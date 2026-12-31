import Foundation
import ShinGit
import ShinL10n

/// The Git operations the panel needs. `GitClient` is the production
/// implementation; tests use a scripted service.
public protocol GitServicing: Sendable {
    func status(root: String) async throws -> [GitFileChange]
    func diff(root: String, path: String) async throws -> String
    func history(root: String, page: Int, pageSize: Int) async throws -> [GitCommit]
    func showCommit(root: String, hash: String) async throws -> String
    func stage(root: String, path: String) async throws
    func unstage(root: String, path: String) async throws
}

extension GitClient: GitServicing {}

/// Optional remote verb service: branch lookup and fetch/pull/push. The UI shows
/// a branch capsule and a remote menu; a service that conforms supplies them.
public protocol GitRemoteServicing: Sendable {
    func currentBranch(root: String) async throws -> String
    func fetch(root: String) async throws -> String
    func pull(root: String) async throws -> String
    func push(root: String) async throws -> String
}

public enum GitRemoteAction: String, Sendable, CaseIterable {
    case fetch
    case pull
    case push

    public var title: String {
        switch self {
        case .fetch: L10n.Git.fetch
        case .pull: L10n.Git.pull
        case .push: L10n.Git.push
        }
    }
}

public enum GitStatusBadgeTone: Equatable, Sendable {
    case success
    case warning
    case danger
    case neutral
}

/// The single-letter change badge (M/A/D/R) and its semantic tone role.
public struct GitStatusBadge: Equatable, Sendable {
    public let letter: String
    public let tone: GitStatusBadgeTone

    public init(letter: String, tone: GitStatusBadgeTone) {
        self.letter = letter
        self.tone = tone
    }

    public init(status: GitFileStatus) {
        switch status {
        case .modified:
            self.init(letter: "M", tone: .warning)
        case .added, .untracked:
            self.init(letter: "A", tone: .success)
        case .deleted:
            self.init(letter: "D", tone: .danger)
        case .renamed, .copied:
            self.init(letter: "R", tone: .neutral)
        case .unmerged:
            self.init(letter: "U", tone: .danger)
        case .ignored, .unknown:
            self.init(letter: "M", tone: .warning)
        }
    }
}

/// Relative commit day label ("Today", "Yesterday", "3 days ago") for short
/// `git log --date=short` dates. Unparseable dates pass through unchanged.
public enum GitRelativeTime {
    public static func describe(_ dateString: String, now: Date = Date()) -> String {
        let trimmed = dateString.trimmingCharacters(in: .whitespacesAndNewlines)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: trimmed) else { return trimmed }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: day, to: today).day ?? 0
        switch days {
        case 0: return L10n.Git.today
        case 1: return L10n.Git.yesterday
        case 2...: return L10n.Git.daysAgo(days)
        default: return trimmed
        }
    }
}

/// Display names for `git log --decorate` refs: `HEAD -> main` becomes `main`,
/// `tag: v1.0` becomes `v1.0`, full refs lose their `refs/heads|tags/` prefix.
public enum GitCommitRefs {
    public static func displayNames(from refs: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in refs {
            var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let arrow = text.range(of: "->", options: .backwards) {
                text = String(text[arrow.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
            if text.lowercased().hasPrefix("tag:") {
                text = String(text.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            }
            if text.hasPrefix("refs/heads/") {
                text = String(text.dropFirst("refs/heads/".count))
            } else if text.hasPrefix("refs/tags/") {
                text = String(text.dropFirst("refs/tags/".count))
            }
            guard !text.isEmpty, seen.insert(text).inserted else { continue }
            out.append(text)
        }
        return out
    }
}

public enum GitWorkspaceMode: String, Sendable, CaseIterable {
    case changes
    case history

    public var label: String {
        switch self {
        case .changes: L10n.Git.changes
        case .history: L10n.Git.history
        }
    }
}

/// Port of the `_GitPanelState` Git workspace: one root, Changes/History
/// modes, auto-selected diff, paging history, stage/unstage and root presets.
/// No connection or credential work: commands run on the injected channel.
@MainActor
public final class GitWorkspaceModel {
    public typealias Authorizer = () async -> Bool

    public let pageSize: Int
    public var onChange: (() -> Void)?
    public var onRootChosen: ((String) -> Void)?

    public private(set) var root: String
    public private(set) var mode: GitWorkspaceMode = .changes
    public private(set) var changes: [GitFileChange] = []
    public private(set) var history: [GitCommit] = []
    public private(set) var selectedChange: GitFileChange?
    public private(set) var selectedCommit: GitCommit?
    public private(set) var diff: DiffDocument?
    public private(set) var plainDetailText = ""
    public private(set) var diffMessage = L10n.Git.noFileSelected
    public private(set) var changesStatus = L10n.Git.loadGitStatus
    public private(set) var historyStatus = L10n.Git.loadGitHistory
    public private(set) var historyPage = 0
    public private(set) var historyHasMore = false
    public private(set) var historyLoading = false
    public private(set) var loading = false
    public private(set) var workspaceLoading = false
    public private(set) var pathOptions: [GitRootOption] = []
    public private(set) var detailRequested = false
    public private(set) var branchName = ""
    public private(set) var remoteStatus = ""
    public private(set) var remoteBusy: GitRemoteAction?

    private let service: any GitServicing
    private let remote: (any GitRemoteServicing)?
    private let authorize: Authorizer?
    private var fallbackRoot: String?

    public init(
        service: any GitServicing,
        root: String,
        pageSize: Int = 80,
        authorize: Authorizer? = nil,
        remote: (any GitRemoteServicing)? = nil
    ) {
        self.service = service
        self.root = root.isEmpty ? "." : root
        self.pageSize = pageSize
        self.authorize = authorize
        self.remote = remote ?? (service as? any GitRemoteServicing)
    }

    /// The repository folder name shown in the header capsule.
    public var repoName: String {
        let trimmed = root.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
        let parts = trimmed.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        if let last = parts.last { return String(last) }
        return root.isEmpty ? "." : root
    }

    public var branchDisplayName: String {
        branchName.isEmpty ? "—" : branchName
    }

    public var statusLineText: String {
        if let remoteBusy { return "\(remoteBusy.title)…" }
        if !remoteStatus.isEmpty { return remoteStatus }
        return modeStatus
    }

    public func setBranch(_ name: String?) {
        branchName = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        notify()
    }

    public func refreshBranch() async {
        guard let remote else { return }
        do {
            let branch = try await remote.currentBranch(root: root)
            branchName = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            branchName = ""
        }
        notify()
    }

    public func performRemote(_ action: GitRemoteAction) async {
        guard let remote else {
            remoteStatus = L10n.Git.remoteUnavailable(action.title)
            notify()
            return
        }
        let permitted = await allowed()
        guard permitted else { return }
        remoteBusy = action
        remoteStatus = ""
        notify()
        do {
            let message: String
            switch action {
            case .fetch: message = try await remote.fetch(root: root)
            case .pull: message = try await remote.pull(root: root)
            case .push: message = try await remote.push(root: root)
            }
            remoteBusy = nil
            remoteStatus = message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? L10n.Git.remoteComplete(action.title) : message
            notify()
            await loadWorkspace()
        } catch {
            remoteBusy = nil
            remoteStatus = describe(error)
            notify()
        }
    }

    public var modeStatus: String {
        mode == .changes ? changesStatus : historyStatus
    }

    public var emptyTitle: String {
        mode == .changes ? L10n.Git.noChangesTitle : L10n.Git.noHistoryTitle
    }

    public var parentRoot: String {
        GitPath.parent(root)
    }

    public var selectedChangeIsStaged: Bool {
        selectedChange?.isStaged == true
    }

    public func setMode(_ mode: GitWorkspaceMode) {
        self.mode = mode
        remoteStatus = ""
        switch mode {
        case .changes:
            selectedCommit = nil
            plainDetailText = ""
            if selectedChange == nil {
                diff = nil
                diffMessage = changes.isEmpty ? L10n.Git.noChangedFiles : L10n.Git.noFileSelected
            }
        case .history:
            selectedChange = nil
            diff = nil
            if selectedCommit == nil || plainDetailText.isEmpty {
                plainDetailText = ""
                diffMessage = history.isEmpty ? L10n.Git.noCommitSelected : L10n.Git.selectACommit
            }
        }
        notify()
    }

    public func setRoot(_ path: String) {
        let normalized = GitPath.normalize(path)
        root = normalized
        rememberSelectedPath(normalized)
        notify()
    }

    public func setRequestedRoot(_ path: String?) async {
        guard let path, !path.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        root = GitPath.normalize(path)
        history = []
        historyPage = 0
        historyHasMore = false
        selectedCommit = nil
        await loadWorkspace()
    }

    public func setPathOptions(_ options: [GitRootOption]) {
        pathOptions = GitRootOption.merging(options)
        notify()
    }

    public func rememberSelectedPath(_ path: String) {
        pathOptions = GitRootOption.merging([GitRootOption(label: L10n.Git.selectedRoot, path: path)] + pathOptions)
    }

    public func applyRootOption(_ option: GitRootOption) async {
        await loadRoot(option.path)
    }

    public func loadRoot(_ path: String) async {
        let normalized = GitPath.normalize(path)
        root = normalized
        rememberSelectedPath(normalized)
        await loadWorkspace()
    }

    public func loadWorkspace() async {
        guard !workspaceLoading else { return }
        workspaceLoading = true
        notify()
        defer {
            workspaceLoading = false
            loading = false
            notify()
        }
        let permitted = await allowed()
        guard permitted else { return }
        await refreshBranch()
        await loadStatus(authorized: true, allowRecovery: true)
        await loadHistory(reset: true, authorized: true, activateMode: false)
    }

    public func loadStatus() async {
        await loadStatus(authorized: false, allowRecovery: true)
    }

    private func loadStatus(authorized: Bool, allowRecovery: Bool) async {
        if !authorized {
            let permitted = await allowed()
            guard permitted else { return }
        }
        let requestedRoot = root
        mode = .changes
        loading = true
        changesStatus = L10n.Git.loadingStatus
        selectedCommit = nil
        notify()
        do {
            let fetched = try await service.status(root: requestedRoot)
            guard root == requestedRoot else { return }
            if requestedRoot != fallbackRoot { onRootChosen?(requestedRoot) }
            let selectedPath = selectedChange?.path
            let nextSelected = selectedPath.flatMap { path in fetched.first { $0.path == path } }
                ?? fetched.first
            changes = fetched
            if let nextSelected {
                selectedChange = nextSelected
            } else {
                selectedChange = nil
                diff = nil
                plainDetailText = ""
                diffMessage = fetched.isEmpty ? L10n.Git.noChangedFiles : L10n.Git.noFileSelected
            }
            changesStatus = L10n.Git.changedFilesCount(fetched.count)
            notify()
            if let nextSelected {
                await selectChange(nextSelected, authorized: true, presentDetail: false)
            }
        } catch {
            guard root == requestedRoot else { return }
            if allowRecovery, let fallback = fallbackRoot, fallback != requestedRoot {
                self.fallbackRoot = fallback
                root = fallback
                await loadStatus(authorized: true, allowRecovery: false)
                changesStatus = L10n.Git.couldNotOpenRoot(requestedRoot, fallback)
                notify()
                return
            }
            changesStatus = describe(error)
            notify()
        }
    }

    public func selectChange(_ change: GitFileChange, presentDetail: Bool = true) async {
        await selectChange(change, authorized: false, presentDetail: presentDetail)
    }

    private func selectChange(_ change: GitFileChange, authorized: Bool, presentDetail: Bool) async {
        if !authorized {
            let permitted = await allowed()
            guard permitted else { return }
        }
        selectedChange = change
        selectedCommit = nil
        diff = nil
        plainDetailText = ""
        diffMessage = L10n.Git.loadingDiff
        notify()
        do {
            let text = try await service.diff(root: root, path: change.path)
            var updated = change
            updated.diff = text
            if let index = changes.firstIndex(where: { $0.path == change.path }) {
                changes[index] = updated
            }
            selectedChange = updated
            if text.isEmpty {
                diff = nil
                plainDetailText = updated.noUnifiedDiffMessage
                diffMessage = ""
            } else {
                let parsed = DiffParser.parse(text)
                if parsed.isEmpty {
                    diff = nil
                    plainDetailText = updated.noUnifiedDiffMessage
                    diffMessage = ""
                } else {
                    diff = parsed
                    diffMessage = ""
                }
            }
        } catch {
            diff = nil
            diffMessage = describe(error)
        }
        if presentDetail { detailRequested = true }
        notify()
    }

    public func selectCommit(_ commit: GitCommit, presentDetail: Bool = true) async {
        let permitted = await allowed()
        guard permitted else { return }
        selectedChange = nil
        selectedCommit = commit
        diff = nil
        plainDetailText = ""
        diffMessage = L10n.Git.loadingCommit(commit.shortHash)
        notify()
        do {
            let detail = try await service.showCommit(root: root, hash: commit.hash)
            plainDetailText = detail
            diffMessage = detail.isEmpty
                ? L10n.Git.noCommitDetail(commit.shortHash)
                : L10n.Git.commitAtRoot(commit.shortHash, root)
        } catch {
            plainDetailText = ""
            diffMessage = describe(error)
        }
        if presentDetail { detailRequested = true }
        notify()
    }

    @discardableResult
    public func copyCommitHash(_ commit: GitCommit) -> String {
        selectedCommit = commit
        notify()
        return L10n.Git.copiedHash(commit.shortHash)
    }

    public func dismissDetail() {
        detailRequested = false
        notify()
    }

    public func stage(_ change: GitFileChange) async {
        selectedChange = change
        await stageSelected()
    }

    public func unstage(_ change: GitFileChange) async {
        selectedChange = change
        await unstageSelected()
    }

    public func stageSelected() async {
        guard let selected = selectedChange else { return }
        let permitted = await allowed()
        guard permitted else { return }
        changesStatus = L10n.Git.stagingPath(selected.path)
        notify()
        do {
            try await service.stage(root: root, path: selected.path)
            await loadStatus(authorized: true, allowRecovery: false)
        } catch {
            changesStatus = describe(error)
            notify()
        }
    }

    public func unstageSelected() async {
        guard let selected = selectedChange else { return }
        let permitted = await allowed()
        guard permitted else { return }
        changesStatus = L10n.Git.unstagingPath(selected.path)
        notify()
        do {
            try await service.unstage(root: root, path: selected.path)
            await loadStatus(authorized: true, allowRecovery: false)
        } catch {
            changesStatus = describe(error)
            notify()
        }
    }

    // MARK: - Staged / unstaged groups (F4b, B11)

    /// Files with something in the index. A file changed in both places is listed here, with Unstage.
    public var stagedChanges: [GitFileChange] { changes.filter(\.isStaged) }

    /// Files with nothing in the index yet (modified, untracked, ignored).
    public var unstagedChanges: [GitFileChange] { changes.filter { !$0.isStaged } }

    public func stageAll() async {
        await applyToAll(unstagedChanges, verb: L10n.Git.stagingVerb) { [service, root] path in
            try await service.stage(root: root, path: path)
        }
    }

    public func unstageAll() async {
        await applyToAll(stagedChanges, verb: L10n.Git.unstagingVerb) { [service, root] path in
            try await service.unstage(root: root, path: path)
        }
    }

    /// Runs `operation` for each file, stops at the first failure, and reloads the status once.
    private func applyToAll(
        _ targets: [GitFileChange], verb: String, operation: (String) async throws -> Void
    ) async {
        guard !targets.isEmpty else { return }
        let permitted = await allowed()
        guard permitted else { return }
        changesStatus = L10n.Git.verbFiles(verb, targets.count)
        notify()
        var failure: String?
        for change in targets {
            do {
                try await operation(change.path)
            } catch {
                failure = describe(error)
                break
            }
        }
        await loadStatus(authorized: true, allowRecovery: false)
        if let failure {
            changesStatus = failure
            notify()
        }
    }

    public func loadHistory(reset: Bool = true, activateMode: Bool = true) async {
        await loadHistory(reset: reset, authorized: false, activateMode: activateMode)
    }

    public func loadMoreHistory() async {
        await loadHistory(reset: false, activateMode: false)
    }

    private func loadHistory(reset: Bool, authorized: Bool, activateMode: Bool) async {
        if historyLoading || (!reset && !historyHasMore) { return }
        if !authorized {
            let permitted = await allowed()
            guard permitted else { return }
        }
        let requestedRoot = root
        if activateMode {
            mode = .history
            selectedChange = nil
        }
        historyLoading = true
        historyStatus = reset ? L10n.Git.loadingHistory : L10n.Git.loadingMoreCommits
        if reset {
            historyPage = 0
            historyHasMore = false
            if activateMode {
                diff = nil
                plainDetailText = ""
                diffMessage = L10n.Git.selectACommit
            }
        }
        notify()
        do {
            let page = reset ? 0 : historyPage
            let fetched = try await service.history(root: requestedRoot, page: page, pageSize: pageSize)
            guard root == requestedRoot else { return }
            if requestedRoot != fallbackRoot { onRootChosen?(requestedRoot) }
            let pageCommits = Array(fetched.prefix(pageSize))
            let previousHash = selectedCommit?.hash
            if reset {
                history = pageCommits
            } else {
                var seen = Set(history.map(\.hash))
                history.append(contentsOf: pageCommits.filter { seen.insert($0.hash).inserted })
            }
            historyPage = history.isEmpty ? 0 : (reset ? 1 : historyPage + 1)
            historyHasMore = fetched.count > pageSize
            selectedCommit = previousHash.flatMap { hash in history.first { $0.hash == hash } }
                ?? history.first
            historyStatus = history.isEmpty
                ? L10n.Git.noCommitsAtRoot(root)
                : L10n.Git.commitsLoaded(history.count, root)
        } catch {
            guard root == requestedRoot else { return }
            historyStatus = describe(error)
        }
        historyLoading = false
        notify()
    }

    private func allowed() async -> Bool {
        guard let authorize else { return true }
        return await authorize()
    }

    private func describe(_ error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain != NSCocoaErrorDomain || nsError.code != 0 {
            return nsError.localizedDescription
        }
        return "\(error)"
    }

    private func notify() {
        onChange?()
    }
}
