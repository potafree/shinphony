package net.potafree.shinphony.feature.filesgit

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import net.potafree.shinphony.core.files.RemotePath
import net.potafree.shinphony.core.files.SftpFileBrowser
import net.potafree.shinphony.core.git.GitBranch
import net.potafree.shinphony.core.git.GitClient
import net.potafree.shinphony.core.git.GitCommit
import net.potafree.shinphony.core.git.GitDiffDocument
import net.potafree.shinphony.core.git.GitDiffParser
import net.potafree.shinphony.core.git.GitStatusSummary

enum class GitWorkspaceTab {
    CHANGES,
    DIFF,
    BRANCHES,
}

data class GitWorkspaceUiState(
    val repoRoot: String = "/",
    val selectedTab: GitWorkspaceTab = GitWorkspaceTab.CHANGES,
    val status: GitStatusSummary? = null,
    val diffDocument: GitDiffDocument = GitDiffDocument.EMPTY,
    val selectedDiffPath: String? = null,
    val branches: List<GitBranch> = emptyList(),
    val recentCommits: List<GitCommit> = emptyList(),
    val selectedCommit: GitCommit? = null,
    val selectedCommitDiff: GitDiffDocument = GitDiffDocument.EMPTY,
    val isLoadingCommitDetail: Boolean = false,
    val isPickingDirectory: Boolean = false,
    val canPickDirectory: Boolean = false,
    val isLoading: Boolean = false,
    val isBusyAction: Boolean = false,
    val errorMessage: String? = null,
    val lastActionOutput: String? = null,
)

class GitWorkspaceController(
    private val gitClient: GitClient,
    repoRoot: String,
    private val commitLimit: Int = DEFAULT_COMMIT_LIMIT,
    val fileBrowser: SftpFileBrowser? = null,
) {
    private val _state = MutableStateFlow(
        GitWorkspaceUiState(
            repoRoot = repoRoot,
            canPickDirectory = fileBrowser != null,
        ),
    )
    val state: StateFlow<GitWorkspaceUiState> = _state.asStateFlow()

    private val currentRepoRoot: String
        get() = _state.value.repoRoot

    fun updateStateForPreview(transform: (GitWorkspaceUiState) -> GitWorkspaceUiState) {
        _state.update(transform)
    }

    fun selectTab(tab: GitWorkspaceTab) {
        _state.update {
            if (tab == GitWorkspaceTab.BRANCHES) {
                it.copy(selectedTab = tab, isLoading = if (it.selectedTab == GitWorkspaceTab.DIFF) false else it.isLoading)
            } else {
                it.copy(
                    selectedTab = tab,
                    isLoading = if (it.selectedTab == GitWorkspaceTab.DIFF && tab != GitWorkspaceTab.DIFF) false else it.isLoading,
                    selectedCommit = null,
                    selectedCommitDiff = GitDiffDocument.EMPTY,
                    isLoadingCommitDetail = false,
                )
            }
        }
    }

    fun clearError() {
        _state.update { it.copy(errorMessage = null) }
    }

    fun openDirectoryPicker() {
        if (fileBrowser == null) return
        _state.update { it.copy(isPickingDirectory = true, errorMessage = null) }
    }

    fun closeDirectoryPicker() {
        _state.update { it.copy(isPickingDirectory = false) }
    }

    suspend fun changeRepoRoot(newRoot: String) {
        val normalized = try {
            RemotePath.normalize(newRoot)
        } catch (_: Throwable) {
            newRoot
        }
        _state.update {
            it.copy(
                repoRoot = normalized,
                isPickingDirectory = false,
                selectedCommit = null,
                selectedCommitDiff = GitDiffDocument.EMPTY,
                selectedDiffPath = null,
                diffDocument = GitDiffDocument.EMPTY,
            )
        }
        refresh()
    }

    suspend fun openCommitDetail(commit: GitCommit) {
        val root = currentRepoRoot
        _state.update {
            it.copy(
                selectedTab = GitWorkspaceTab.BRANCHES,
                selectedCommit = commit,
                selectedCommitDiff = GitDiffDocument.EMPTY,
                isLoadingCommitDetail = true,
                errorMessage = null,
            )
        }
        try {
            val rawPatch = gitClient.showCommit(root, commit.hash)
            val parsed = GitDiffParser.parse(rawPatch)
            _state.update {
                if (it.repoRoot != root || it.selectedCommit != commit) return@update it
                it.copy(
                    selectedCommitDiff = parsed,
                    isLoadingCommitDetail = false,
                    errorMessage = null,
                )
            }
        } catch (e: CancellationException) {
            _state.update { if (it.repoRoot == root && it.selectedCommit == commit) it.copy(isLoadingCommitDetail = false) else it }
            throw e
        } catch (e: Throwable) {
            _state.update {
                if (it.repoRoot != root || it.selectedCommit != commit) return@update it
                it.copy(
                    isLoadingCommitDetail = false,
                    errorMessage = e.message ?: e.javaClass.simpleName,
                )
            }
        }
    }

    fun closeCommitDetail() {
        _state.update {
            it.copy(
                selectedCommit = null,
                selectedCommitDiff = GitDiffDocument.EMPTY,
                isLoadingCommitDetail = false,
            )
        }
    }

    suspend fun refresh() {
        val root = currentRepoRoot
        _state.update { it.copy(isLoading = true, errorMessage = null) }
        try {
            val status = gitClient.status(root)
            val branches = gitClient.branches(root)
            val commits = gitClient.recentCommits(root, limit = commitLimit)
            val diff = if (_state.value.selectedTab == GitWorkspaceTab.DIFF) {
                gitClient.diff(root, _state.value.selectedDiffPath)
            } else {
                _state.value.diffDocument
            }
            _state.update {
                it.copy(
                    status = status,
                    branches = branches,
                    recentCommits = commits,
                    diffDocument = diff,
                    isLoading = false,
                    errorMessage = null,
                )
            }
        } catch (e: CancellationException) {
            _state.update { it.copy(isLoading = false) }
            throw e
        } catch (e: Throwable) {
            _state.update {
                it.copy(
                    isLoading = false,
                    errorMessage = e.message ?: e.javaClass.simpleName,
                )
            }
        }
    }

    suspend fun openDiff(path: String? = null) {
        val root = currentRepoRoot
        _state.update {
            it.copy(
                selectedTab = GitWorkspaceTab.DIFF,
                selectedDiffPath = path,
                diffDocument = GitDiffDocument.EMPTY,
                selectedCommit = null,
                selectedCommitDiff = GitDiffDocument.EMPTY,
                isLoadingCommitDetail = false,
                isLoading = true,
                errorMessage = null,
            )
        }
        try {
            val doc = gitClient.diff(root, path)
            _state.update {
                if (it.repoRoot != root || it.selectedTab != GitWorkspaceTab.DIFF || it.selectedDiffPath != path) return@update it
                it.copy(
                    diffDocument = doc,
                    isLoading = false,
                    errorMessage = null,
                )
            }
        } catch (e: CancellationException) {
            _state.update { if (it.repoRoot == root && it.selectedTab == GitWorkspaceTab.DIFF && it.selectedDiffPath == path) it.copy(isLoading = false) else it }
            throw e
        } catch (e: Throwable) {
            _state.update {
                if (it.repoRoot != root || it.selectedTab != GitWorkspaceTab.DIFF || it.selectedDiffPath != path) return@update it
                it.copy(
                    isLoading = false,
                    errorMessage = e.message ?: e.javaClass.simpleName,
                )
            }
        }
    }

    suspend fun stage(path: String) {
        runAction {
            gitClient.stage(currentRepoRoot, path)
            null
        }
    }

    suspend fun unstage(path: String) {
        runAction {
            gitClient.unstage(currentRepoRoot, path)
            null
        }
    }

    suspend fun stageAll() {
        val status = _state.value.status ?: return
        val targets = (status.unstagedFiles + status.untrackedFiles).map { it.path }.distinct()
        if (targets.isEmpty()) return
        runAction {
            for (path in targets) {
                gitClient.stage(currentRepoRoot, path)
            }
            null
        }
    }

    suspend fun unstageAll() {
        val status = _state.value.status ?: return
        val targets = status.stagedFiles.map { it.path }.distinct()
        if (targets.isEmpty()) return
        runAction {
            for (path in targets) {
                gitClient.unstage(currentRepoRoot, path)
            }
            null
        }
    }

    fun closeDiff() {
        _state.update {
            it.copy(
                selectedTab = GitWorkspaceTab.CHANGES,
                selectedDiffPath = null,
                isLoading = false,
            )
        }
    }

    suspend fun fetch() {
        runAction { gitClient.fetch(currentRepoRoot) }
    }

    suspend fun pull() {
        runAction { gitClient.pull(currentRepoRoot) }
    }

    suspend fun push() {
        runAction { gitClient.push(currentRepoRoot) }
    }

    private suspend fun runAction(block: suspend () -> String?) {
        val root = currentRepoRoot
        _state.update { it.copy(isBusyAction = true, errorMessage = null) }
        try {
            val output = block()
            val status = gitClient.status(root)
            val branches = gitClient.branches(root)
            val commits = gitClient.recentCommits(root, limit = commitLimit)
            _state.update {
                it.copy(
                    status = status,
                    branches = branches,
                    recentCommits = commits,
                    isBusyAction = false,
                    errorMessage = null,
                    lastActionOutput = output?.trim()?.takeIf { text -> text.isNotEmpty() },
                )
            }
        } catch (e: CancellationException) {
            _state.update { it.copy(isBusyAction = false) }
            throw e
        } catch (e: Throwable) {
            _state.update {
                it.copy(
                    isBusyAction = false,
                    errorMessage = e.message ?: e.javaClass.simpleName,
                )
            }
        }
    }

    companion object {
        const val DEFAULT_COMMIT_LIMIT: Int = 30
    }
}
