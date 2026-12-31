package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.unit.Dp
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.launch
import net.potafree.shinphony.core.files.RemotePath
import net.potafree.shinphony.core.git.GitCommit
import net.potafree.shinphony.core.git.GitDiffDocument
import net.potafree.shinphony.core.git.GitDiffFile
import net.potafree.shinphony.core.git.GitDiffHunk
import net.potafree.shinphony.core.git.GitDiffLine
import net.potafree.shinphony.core.git.GitDiffLineKind
import net.potafree.shinphony.core.git.GitFileChange
import net.potafree.shinphony.core.git.GitFileStatus
import net.potafree.shinphony.core.git.GitStatusSummary
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinBadge
import net.potafree.shinphony.design.compose.ShinBadgeTone
import net.potafree.shinphony.design.compose.ShinEmptyState
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

@Composable
fun GitWorkspaceSheet(
    controller: GitWorkspaceController,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val state by controller.state.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()

    val browser = controller.fileBrowser
    if (state.isPickingDirectory && browser != null) {
        val pickerController = remember(browser, state.repoRoot) {
            DirectoryPickerController(browser = browser, initialPath = state.repoRoot)
        }
        BoxWithConstraints(modifier.fillMaxSize().background(Color(ShinTheme.palette.groupedBackground))) {
            val book = hasBookHinge(maxWidth, bookHingeLeftDp, bookHingeWidthDp)
            val rightWidth = maxWidth - bookHingeLeftDp - bookHingeWidthDp
            val pickerModifier = when {
                !book -> Modifier.fillMaxSize()
                rightWidth > bookHingeLeftDp -> Modifier.align(Alignment.CenterEnd).width(rightWidth).fillMaxHeight()
                else -> Modifier.align(Alignment.CenterStart).width(bookHingeLeftDp).fillMaxHeight()
            }
            DirectoryPickerSheet(
                controller = pickerController,
                onSelectDirectory = { picked -> scope.launch { controller.changeRepoRoot(picked) } },
                onDismiss = { controller.closeDirectoryPicker() },
                modifier = pickerModifier,
            )
        }
        return
    }

    GitWorkspaceSheet(
        state = state,
        onSelectTab = { tab ->
            controller.selectTab(tab)
            if (tab == GitWorkspaceTab.DIFF && state.diffDocument.isEmpty) {
                scope.launch { controller.openDiff(state.selectedDiffPath) }
            }
        },
        onRefresh = { scope.launch { controller.refresh() } },
        onFetch = { scope.launch { controller.fetch() } },
        onPull = { scope.launch { controller.pull() } },
        onPush = { scope.launch { controller.push() } },
        onStage = { path -> scope.launch { controller.stage(path) } },
        onUnstage = { path -> scope.launch { controller.unstage(path) } },
        onStageAll = { scope.launch { controller.stageAll() } },
        onUnstageAll = { scope.launch { controller.unstageAll() } },
        onOpenDiff = { path -> scope.launch { controller.openDiff(path) } },
        onCloseDiff = { controller.closeDiff() },
        onOpenCommitDetail = { commit -> scope.launch { controller.openCommitDetail(commit) } },
        onCloseCommitDetail = { controller.closeCommitDetail() },
        onOpenDirectoryPicker = { controller.openDirectoryPicker() },
        onChangeRepoRoot = { path -> scope.launch { controller.changeRepoRoot(path) } },
        onClearError = { controller.clearError() },
        onDismiss = onDismiss,
        modifier = modifier,
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
    )
}

/**
 * True 1:1 iOS-parity monochrome Git Workspace sheet matching `git-workspace-diff-rich.png`,
 * `git-workspace-history.png`, and `GitWorkspaceViewController.swift`:
 * - Row 1: `[repoCapsule DropdownMenu | read-only branchCapsule | More DropdownMenu (Refresh/Fetch/Pull/Push)]`
 * - Row 2: `[Changes | History]` 2-segment control (Diff opens as detail view on tap).
 * - Changes section headers have inline trailing `Unstage All` / `Stage All` text buttons.
 * - Changes rows have ZERO inline buttons; trailing swipe = Stage/Unstage, long-press = Context Menu.
 * - History rows keep ONLY the trailing copy-hash icon button (`ShinIcons.Copy`).
 * - Diff detail supports long-press Copy path / Copy file diff / Copy hunk.
 */
@Composable
fun GitWorkspaceSheet(
    state: GitWorkspaceUiState,
    onSelectTab: (GitWorkspaceTab) -> Unit,
    onRefresh: () -> Unit,
    onFetch: () -> Unit,
    onPull: () -> Unit,
    onPush: () -> Unit,
    onStage: (String) -> Unit,
    onUnstage: (String) -> Unit,
    onOpenDiff: (String) -> Unit,
    onDismiss: () -> Unit,
    onClearError: () -> Unit = {},
    onOpenCommitDetail: (GitCommit) -> Unit = {},
    onCloseCommitDetail: () -> Unit = {},
    onOpenDirectoryPicker: () -> Unit = {},
    onStageAll: () -> Unit = {},
    onUnstageAll: () -> Unit = {},
    onCloseDiff: () -> Unit = { onSelectTab(GitWorkspaceTab.CHANGES) },
    onChangeRepoRoot: (String) -> Unit = {},
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val activeCommit = state.selectedCommit
    val palette = ShinTheme.palette
    val status = state.status
    val branchName = status?.branch?.takeIf { it.isNotBlank() } ?: "—"
    val actionsEnabled = !state.isLoading && !state.isBusyAction

    val history = state.selectedTab == GitWorkspaceTab.BRANCHES || activeCommit != null
    val detail: @Composable (Modifier) -> Unit = { paneModifier ->
        Column(paneModifier.fillMaxSize().background(Color(palette.groupedBackground))) {
            if (activeCommit != null) {
                GitCommitDetailSheet(
                    commit = activeCommit,
                    diffDocument = state.selectedCommitDiff,
                    isLoading = state.isLoadingCommitDetail,
                    errorMessage = state.errorMessage,
                    onClearError = onClearError,
                    onDismiss = onCloseCommitDetail,
                    modifier = Modifier.fillMaxSize(),
                )
            } else if (state.selectedTab == GitWorkspaceTab.DIFF) {
                val diffPath = state.selectedDiffPath
                    ?: state.diffDocument.files.firstOrNull()?.displayPath
                val detailTitle = diffPath?.let { RemotePath.basename(it).ifEmpty { it } }
                    ?: stringResource(ShinStrings.GitTabDiff.resourceId)
                val isStagedFile = diffPath != null && status?.stagedFiles?.any { it.path == diffPath } == true
                val isUnstagedFile = diffPath != null && (
                    status?.unstagedFiles?.any { it.path == diffPath } == true ||
                        status?.untrackedFiles?.any { it.path == diffPath } == true
                    )

                GitDetailNavBar(
                    title = detailTitle,
                    stageActionLabel = when {
                        isStagedFile -> stringResource(ShinStrings.GitUnstage.resourceId)
                        isUnstagedFile -> stringResource(ShinStrings.GitStage.resourceId)
                        else -> null
                    },
                    actionsEnabled = actionsEnabled,
                    onClose = onCloseDiff,
                    onStageAction = {
                        if (diffPath != null) {
                            if (isStagedFile) onUnstage(diffPath) else onStage(diffPath)
                        }
                    },
                )

                state.errorMessage?.let { err ->
                    FilesGitInlineErrorBanner(
                        message = err,
                        onDismiss = onClearError,
                        testTag = "git-error-banner",
                        modifier = Modifier.padding(horizontal = ShinSpacing.lg.dp, vertical = 4.dp),
                    )
                }

                GitDiffPane(
                    document = state.diffDocument,
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth(),
                )
            } else {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    ShinEmptyState(
                        icon = ShinIcons.Code,
                        title = if (history) FilesGitLabels.SELECT_COMMIT else FilesGitLabels.SELECT_CHANGE,
                        subtitle = state.repoRoot,
                        compact = true,
                    )
                }
            }
        }
    }
    val list: @Composable (Modifier) -> Unit = { paneModifier ->
        Column(paneModifier.fillMaxSize().background(Color(palette.groupedBackground)).testTag("git-workspace-sheet")) {
            // Compact top dismissal bar
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = ShinSpacing.lg.dp, end = ShinSpacing.lg.dp, top = 8.dp, bottom = 4.dp)
                    .testTag("git-top-bar"),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                ShinIconButton(
                    icon = ShinIcons.Close,
                    contentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
                    onClick = onDismiss,
                    elevated = true,
                    iconSize = 16.dp,
                    modifier = Modifier.testTag("git-close-button"),
                )
            }

            // Row 1: [repoCapsule DropdownMenu | read-only branchCapsule | More DropdownMenu]
            GitWorkspaceHeaderBar(
                repoRoot = state.repoRoot,
                canPickDirectory = state.canPickDirectory,
                branchName = branchName,
                ahead = status?.ahead ?: 0,
                behind = status?.behind ?: 0,
                actionsEnabled = actionsEnabled,
                onRefresh = onRefresh,
                onFetch = onFetch,
                onPull = onPull,
                onPush = onPush,
                onOpenDirectoryPicker = onOpenDirectoryPicker,
                onChangeRepoRoot = onChangeRepoRoot,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = ShinSpacing.lg.dp, vertical = 4.dp),
            )

            // Row 2: 2-segment [Changes | History] segmented control matching git-workspace-diff-rich.png
            val modeOptions = listOf(
                GitWorkspaceTab.CHANGES to stringResource(ShinStrings.GitTabChanges.resourceId),
                GitWorkspaceTab.BRANCHES to stringResource(ShinStrings.GitTabBranches.resourceId),
            )
            FilesGitSegmentedBar(
                options = modeOptions,
                selected = if (history) {
                    GitWorkspaceTab.BRANCHES
                } else {
                    GitWorkspaceTab.CHANGES
                },
                onSelect = onSelectTab,
                tagFor = { tab ->
                    if (tab == GitWorkspaceTab.BRANCHES) "git-tab-history" else "git-tab-changes"
                },
                modifier = Modifier
                    .padding(horizontal = ShinSpacing.lg.dp, vertical = 6.dp)
                    .testTag("git-mode-segmented"),
            )

            state.errorMessage?.let { err ->
                FilesGitInlineErrorBanner(
                    message = err,
                    onDismiss = onClearError,
                    testTag = "git-error-banner",
                    modifier = Modifier.padding(horizontal = ShinSpacing.lg.dp, vertical = 4.dp),
                )
            }

            when {
                history -> GitHistoryPane(
                    repoRoot = state.repoRoot,
                    commits = state.recentCommits,
                    selectedHash = activeCommit?.hash,
                    onSelectCommit = onOpenCommitDetail,
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth(),
                )
                else -> GitChangesPane(
                    status = status,
                    selectedPath = state.selectedDiffPath.takeIf { state.selectedTab == GitWorkspaceTab.DIFF },
                    branchName = branchName,
                    actionsEnabled = actionsEnabled,
                    onStage = onStage,
                    onUnstage = onUnstage,
                    onStageAll = onStageAll,
                    onUnstageAll = onUnstageAll,
                    onOpenDiff = onOpenDiff,
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth(),
                )
            }
        }
    }
    BoxWithConstraints(modifier.fillMaxSize().background(Color(palette.groupedBackground))) {
        val book = hasBookHinge(maxWidth, bookHingeLeftDp, bookHingeWidthDp)
        val split = usesTwoPanes(maxWidth, LocalDensity.current.fontScale, book)
        if (split) {
            val left = if (book) bookHingeLeftDp else (maxWidth * 0.34f).coerceIn(300.dp, 400.dp)
            Row(Modifier.fillMaxSize()) {
                list(Modifier.width(left).fillMaxHeight().clipToBounds())
                FilesGitPaneDivider(book, bookHingeWidthDp)
                detail(Modifier.weight(1f).fillMaxHeight().clipToBounds().testTag("git-detail-pane"))
            }
        } else if (activeCommit != null || state.selectedTab == GitWorkspaceTab.DIFF) {
            detail(Modifier.fillMaxSize().testTag("git-workspace-sheet"))
        } else {
            list(Modifier.fillMaxSize())
        }
    }
}

@Composable
private fun GitDetailNavBar(
    title: String,
    stageActionLabel: String?,
    actionsEnabled: Boolean,
    onClose: () -> Unit,
    onStageAction: () -> Unit,
) {
    val palette = ShinTheme.palette
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 52.dp)
            .padding(horizontal = ShinSpacing.md.dp, vertical = 6.dp)
            .testTag("git-top-bar"),
    ) {
        Box(
            modifier = Modifier
                .align(Alignment.CenterStart)
                .defaultMinSize(minHeight = 40.dp)
                .clip(CircleShape)
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = NoRippleIndication(Color(palette.text)),
                    role = Role.Button,
                    onClick = onClose,
                )
                .padding(horizontal = 10.dp, vertical = 8.dp)
                .testTag("git-detail-close-button"),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = stringResource(ShinStrings.TerminalClose.resourceId),
                color = Color(palette.text),
                style = ShinTheme.typography.rowTitle,
            )
        }
        Text(
            text = title,
            color = Color(palette.text),
            style = ShinTheme.typography.headline,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier
                .align(Alignment.Center)
                .padding(horizontal = 88.dp)
                .testTag("git-detail-nav-bar"),
        )
        if (stageActionLabel != null) {
            Box(
                modifier = Modifier
                    .align(Alignment.CenterEnd)
                    .defaultMinSize(minHeight = 40.dp)
                    .clip(CircleShape)
                    .clickable(
                        enabled = actionsEnabled,
                        interactionSource = remember { MutableInteractionSource() },
                        indication = NoRippleIndication(Color(palette.text)),
                        role = Role.Button,
                        onClick = onStageAction,
                    )
                    .padding(horizontal = 10.dp, vertical = 8.dp)
                    .testTag("git-detail-stage-button"),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = stageActionLabel,
                    color = Color(if (actionsEnabled) palette.text else palette.tertiary),
                    style = ShinTheme.typography.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                )
            }
        }
    }
}

@Composable
private fun GitWorkspaceHeaderBar(
    repoRoot: String,
    canPickDirectory: Boolean,
    branchName: String,
    ahead: Int,
    behind: Int,
    actionsEnabled: Boolean,
    onRefresh: () -> Unit,
    onFetch: () -> Unit,
    onPull: () -> Unit,
    onPush: () -> Unit,
    onOpenDirectoryPicker: () -> Unit,
    onChangeRepoRoot: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    var repoMenuExpanded by remember { mutableStateOf(false) }
    var moreMenuExpanded by remember { mutableStateOf(false) }
    val normalizedRoot = remember(repoRoot) {
        try {
            RemotePath.normalize(repoRoot)
        } catch (_: Throwable) {
            repoRoot.ifBlank { "/" }
        }
    }
    val repoName = remember(normalizedRoot) {
        RemotePath.basename(normalizedRoot).ifEmpty { normalizedRoot }
    }
    val canGoParent = !RemotePath.isRootPath(normalizedRoot)

    val capsuleShape = RoundedCornerShape(ShinRadius.groupedCard.dp)
    Row(
        modifier = modifier
            .clip(capsuleShape)
            .background(Color(if (ShinTheme.dark) palette.raised else palette.groupedCard))
            .border(0.5.dp, Color(palette.border), capsuleShape)
            .padding(horizontal = 6.dp, vertical = 6.dp)
            .testTag("git-header-bar"),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // Leading: repoCapsule DropdownMenu
        Box {
            val repoDesc = FilesGitLabels.REPOSITORY
            ShinIconButton(
                icon = ShinIcons.Folder,
                contentDescription = repoDesc,
                onClick = { repoMenuExpanded = true },
                enabled = actionsEnabled,
                elevated = false,
                tint = Color(palette.secondary),
                iconSize = 19.dp,
                modifier = Modifier.testTag("git-repo-capsule"),
            )
            FilesGitDropdownMenu(
                expanded = repoMenuExpanded,
                onDismissRequest = { repoMenuExpanded = false },
                modifier = Modifier.testTag("git-repo-menu"),
            ) {
                FilesGitMenuSectionTitle(title = FilesGitLabels.REPOSITORY)
                FilesGitMenuItem(
                    label = repoName,
                    subtitle = normalizedRoot,
                    icon = ShinIcons.Folder,
                    checked = true,
                    onClick = { repoMenuExpanded = false },
                    modifier = Modifier.testTag("git-repo-menu-current"),
                )
                if (canGoParent) {
                    val parentPath = RemotePath.parent(normalizedRoot)
                    FilesGitMenuItem(
                        label = stringResource(ShinStrings.FilesOpenParent.resourceId),
                        subtitle = parentPath,
                        icon = ShinIcons.ArrowUp,
                        onClick = {
                            repoMenuExpanded = false
                            onChangeRepoRoot(parentPath)
                        },
                        modifier = Modifier.testTag("git-repo-menu-parent"),
                    )
                }
                if (canPickDirectory) {
                    ShinHairline()
                    FilesGitMenuItem(
                        label = stringResource(ShinStrings.GitPickDirectory.resourceId),
                        icon = ShinIcons.Folder,
                        onClick = {
                            repoMenuExpanded = false
                            onOpenDirectoryPicker()
                        },
                        modifier = Modifier.testTag("git-repo-menu-pick"),
                    )
                }
            }
        }

        // Center: strictly read-only branchCapsule (NO clickable, NO menu, matching iOS GitCapsuleView)
        Row(
            modifier = Modifier
                .weight(1f)
                .defaultMinSize(minHeight = 36.dp)
                .clip(CircleShape)
                .background(Color(palette.pillBackground))
                .padding(horizontal = 12.dp, vertical = 7.dp)
                .testTag("git-branch-capsule"),
            horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            ShinIcon(
                imageVector = ShinIcons.GitBranch,
                contentDescription = null,
                tint = Color(palette.secondary),
                size = 15.dp,
            )
            Text(
                text = branchName,
                color = Color(palette.text),
                style = ShinTheme.typography.monoMeta.copy(
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                ),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f, fill = false),
            )
            if (ahead > 0 || behind > 0) {
                AheadBehindPill(ahead = ahead, behind = behind)
            }
        }

        // Trailing: More DropdownMenu (Refresh, Fetch, Pull, Push)
        Box {
            val moreDesc = FilesGitLabels.MORE_ACTIONS
            ShinIconButton(
                icon = ShinIcons.More,
                contentDescription = moreDesc,
                onClick = { moreMenuExpanded = true },
                enabled = actionsEnabled,
                elevated = false,
                tint = Color(palette.text),
                iconSize = 20.dp,
                modifier = Modifier.testTag("git-more-button"),
            )
            FilesGitDropdownMenu(
                expanded = moreMenuExpanded,
                onDismissRequest = { moreMenuExpanded = false },
                modifier = Modifier.testTag("git-more-menu"),
            ) {
                FilesGitMenuSectionTitle(title = FilesGitLabels.REPOSITORY_ACTIONS)
                FilesGitMenuItem(
                    label = stringResource(ShinStrings.GitRefresh.resourceId),
                    icon = ShinIcons.Refresh,
                    enabled = actionsEnabled,
                    onClick = {
                        moreMenuExpanded = false
                        onRefresh()
                    },
                    modifier = Modifier.testTag("git-menu-refresh"),
                )
                ShinHairline()
                FilesGitMenuItem(
                    label = stringResource(ShinStrings.GitFetch.resourceId),
                    icon = ShinIcons.ArrowDown,
                    enabled = actionsEnabled,
                    onClick = {
                        moreMenuExpanded = false
                        onFetch()
                    },
                    modifier = Modifier.testTag("git-menu-fetch"),
                )
                FilesGitMenuItem(
                    label = stringResource(ShinStrings.GitPull.resourceId),
                    icon = ShinIcons.ArrowDown,
                    enabled = actionsEnabled,
                    onClick = {
                        moreMenuExpanded = false
                        onPull()
                    },
                    modifier = Modifier.testTag("git-menu-pull"),
                )
                FilesGitMenuItem(
                    label = stringResource(ShinStrings.GitPush.resourceId),
                    icon = ShinIcons.ArrowUp,
                    enabled = actionsEnabled,
                    onClick = {
                        moreMenuExpanded = false
                        onPush()
                    },
                    modifier = Modifier.testTag("git-menu-push"),
                )
            }
        }
    }
}

@Composable
private fun AheadBehindPill(ahead: Int, behind: Int) {
    val text = buildList {
        if (ahead > 0) add("↑$ahead")
        if (behind > 0) add("↓$behind")
    }.joinToString(" ")
    if (text.isEmpty()) return
    ShinBadge(
        text = text,
        tone = ShinBadgeTone.Neutral,
        modifier = Modifier.testTag("git-ahead-behind-pill"),
    )
}

@Composable
private fun GitChangesPane(
    status: GitStatusSummary?,
    selectedPath: String?,
    branchName: String,
    actionsEnabled: Boolean,
    onStage: (String) -> Unit,
    onUnstage: (String) -> Unit,
    onStageAll: () -> Unit,
    onUnstageAll: () -> Unit,
    onOpenDiff: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    if (status == null || status.isClean) {
        Box(
            modifier = modifier.testTag("git-clean-view"),
            contentAlignment = Alignment.Center,
        ) {
            ShinEmptyState(
                icon = ShinIcons.Check,
                title = stringResource(ShinStrings.GitCleanWorkingTree.resourceId),
                subtitle = branchName,
                compact = true,
            )
        }
        return
    }

    val staged = status.stagedFiles
    val unstagedCombined = remember(status.unstagedFiles, status.untrackedFiles) {
        status.unstagedFiles + status.untrackedFiles
    }
    val totalCount = staged.size + unstagedCombined.size

    LazyColumn(
        modifier = modifier.testTag("git-changes-list"),
        contentPadding = PaddingValues(
            start = ShinSpacing.lg.dp,
            end = ShinSpacing.lg.dp,
            top = ShinSpacing.xs.dp,
            bottom = ShinSpacing.xl.dp,
        ),
        verticalArrangement = Arrangement.spacedBy(0.dp),
    ) {
        if (staged.isNotEmpty()) {
            item(key = "hdr-staged") {
                GitChangesSectionHeader(
                    title = FilesGitLabels.STAGED,
                    actionLabel = FilesGitLabels.UNSTAGE_ALL,
                    actionTestTag = "git-unstage-all-button",
                    enabled = actionsEnabled,
                    onAction = onUnstageAll,
                )
            }
            itemsIndexed(staged, key = { _, it -> "staged-${it.path}" }) { idx, file ->
                GitChangeRow(
                    file = file,
                    selected = file.path == selectedPath,
                    staged = true,
                    badgeLetter = statusBadgeCode(file, staged = true),
                    shape = groupedItemShape(idx, staged.size),
                    showDivider = idx < staged.lastIndex,
                    enabled = actionsEnabled,
                    onToggleStage = { onUnstage(file.path) },
                    onOpenDiff = { onOpenDiff(file.path) },
                )
            }
        }
        if (unstagedCombined.isNotEmpty()) {
            item(key = "hdr-unstaged") {
                GitChangesSectionHeader(
                    title = stringResource(ShinStrings.GitTabChanges.resourceId),
                    actionLabel = FilesGitLabels.STAGE_ALL,
                    actionTestTag = "git-stage-all-button",
                    enabled = actionsEnabled,
                    onAction = onStageAll,
                    topPadding = if (staged.isNotEmpty()) 16.dp else 4.dp,
                )
            }
            itemsIndexed(unstagedCombined, key = { _, it -> "unstaged-${it.path}" }) { idx, file ->
                GitChangeRow(
                    file = file,
                    selected = file.path == selectedPath,
                    staged = false,
                    badgeLetter = statusBadgeCode(file, staged = false),
                    shape = groupedItemShape(idx, unstagedCombined.size),
                    showDivider = idx < unstagedCombined.lastIndex,
                    enabled = actionsEnabled,
                    onToggleStage = { onStage(file.path) },
                    onOpenDiff = { onOpenDiff(file.path) },
                )
            }
        }
        item(key = "footer-count") {
            val countFooter = FilesGitLabels.changedFilesCount(totalCount)
            Text(
                text = countFooter,
                color = Color(palette.secondary),
                style = ShinTheme.typography.footnote,
                modifier = Modifier
                    .padding(start = 4.dp, top = 14.dp)
                    .testTag("git-changes-footer-count"),
            )
        }
    }
}

private fun statusBadgeCode(file: GitFileChange, staged: Boolean): String {
    val raw = if (staged) file.index.trim() else file.worktree.trim()
    return when {
        raw == "?" || file.status == GitFileStatus.UNTRACKED -> "A"
        raw.isNotEmpty() -> raw.take(1)
        else -> file.displayStatus.take(1).ifEmpty { "M" }
    }
}

@Composable
private fun GitChangesSectionHeader(
    title: String,
    actionLabel: String,
    actionTestTag: String,
    enabled: Boolean,
    onAction: () -> Unit,
    topPadding: androidx.compose.ui.unit.Dp = 4.dp,
) {
    val palette = ShinTheme.palette
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 4.dp, end = 4.dp, top = topPadding, bottom = 8.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = title,
            color = Color(palette.secondary),
            style = ShinTheme.typography.subheadline,
        )
        Box(
            modifier = Modifier
                .clip(RoundedCornerShape(6.dp))
                .clickable(
                    enabled = enabled,
                    interactionSource = remember { MutableInteractionSource() },
                    indication = NoRippleIndication(Color(palette.text)),
                    role = Role.Button,
                    onClick = onAction,
                )
                .padding(horizontal = 6.dp, vertical = 4.dp)
                .testTag(actionTestTag),
        ) {
            Text(
                text = actionLabel,
                color = Color(if (enabled) palette.text else palette.tertiary),
                style = ShinTheme.typography.headline.copy(fontWeight = FontWeight.SemiBold),
            )
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun GitChangeRow(
    file: GitFileChange,
    selected: Boolean,
    staged: Boolean,
    badgeLetter: String,
    shape: androidx.compose.ui.graphics.Shape,
    showDivider: Boolean,
    enabled: Boolean,
    onToggleStage: () -> Unit,
    onOpenDiff: () -> Unit,
) {
    val palette = ShinTheme.palette
    val dark = ShinTheme.dark
    val haptics = LocalHapticFeedback.current
    @Suppress("DEPRECATION")
    val clipboard = LocalClipboardManager.current
    var menuExpanded by remember(file.path, staged) { mutableStateOf(false) }

    val (badgeBg, badgeFg) = when (badgeLetter) {
        "A" -> Color(palette.success).copy(alpha = if (dark) 0.18f else 0.12f) to Color(palette.success)
        "M" -> Color(palette.warning).copy(alpha = if (dark) 0.18f else 0.12f) to Color(palette.warning)
        "D" -> Color(palette.danger).copy(alpha = if (dark) 0.18f else 0.12f) to Color(palette.danger)
        "U" -> Color(palette.danger).copy(alpha = if (dark) 0.18f else 0.12f) to Color(palette.danger)
        else -> Color(palette.pillBackground) to Color(palette.text)
    }

    val additions = file.additions
    val deletions = file.deletions
    val hasStats = additions > 0 || deletions > 0

    val stageLabel = if (staged) {
        stringResource(ShinStrings.GitUnstage.resourceId)
    } else {
        stringResource(ShinStrings.GitStage.resourceId)
    }
    val copyPathLabel = FilesGitLabels.COPY_PATH
    val swipeTag = if (staged) "git-swipe-unstage-${file.path}" else "git-swipe-stage-${file.path}"

    val a11yActions = remember(file.path, staged, stageLabel, copyPathLabel) {
        listOf(
            CustomAccessibilityAction(stageLabel) { onToggleStage(); true },
            CustomAccessibilityAction(copyPathLabel) {
                clipboard.setText(AnnotatedString(file.path))
                true
            },
        )
    }

    val swipeActions = listOf(
        SwipeActionItem(
            label = stageLabel,
            backgroundColor = Color(palette.pillBackground),
            contentColor = Color(palette.text),
            testTag = swipeTag,
            onClick = onToggleStage,
        ),
    )

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(Color(palette.groupedCard)),
    ) {
        SwipeToRevealRow(actions = swipeActions, enabled = enabled) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(Color(if (selected) palette.raised else palette.groupedCard)),
            ) {
                // ZERO inline buttons on Changes rows (matches git-workspace-diff-rich.png)
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .defaultMinSize(minHeight = 56.dp)
                        .semantics { customActions = a11yActions; this.selected = selected }
                        .filesGitPointer { menuExpanded = true }
                        .combinedClickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = NoRippleIndication(Color(palette.text)),
                            role = Role.Button,
                            onClick = onOpenDiff,
                            onLongClick = {
                                haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                                menuExpanded = true
                            },
                        )
                        .padding(horizontal = ShinSpacing.lg.dp, vertical = 10.dp)
                        .testTag("git-change-row-${file.path}"),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(
                        modifier = Modifier
                            .size(28.dp)
                            .clip(RoundedCornerShape(ShinRadius.badge.dp))
                            .background(badgeBg)
                            .testTag("git-status-badge-$badgeLetter"),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = badgeLetter,
                            color = badgeFg,
                            style = ShinTheme.typography.monoMeta.copy(
                                fontWeight = FontWeight.Bold,
                                fontSize = 12.sp,
                            ),
                        )
                    }

                    Text(
                        text = file.path,
                        color = Color(palette.text),
                        style = ShinTheme.typography.monoMeta.copy(fontSize = 13.5.sp, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )

                    if (hasStats) {
                        Row(
                            modifier = Modifier.testTag("git-file-stats-${file.path}"),
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            if (additions > 0) {
                                val addText = "+$additions"
                                Text(
                                    text = addText,
                                    color = Color(palette.success),
                                    style = ShinTheme.typography.monoMeta.copy(
                                        fontWeight = FontWeight.SemiBold,
                                        fontFeatureSettings = "tnum",
                                    ),
                                    maxLines = 1,
                                )
                            }
                            if (deletions > 0) {
                                val delText = "−$deletions"
                                Text(
                                    text = delText,
                                    color = Color(palette.danger),
                                    style = ShinTheme.typography.monoMeta.copy(
                                        fontWeight = FontWeight.SemiBold,
                                        fontFeatureSettings = "tnum",
                                    ),
                                    maxLines = 1,
                                )
                            }
                        }
                    }
                }

                FilesGitDropdownMenu(
                    expanded = menuExpanded,
                    onDismissRequest = { menuExpanded = false },
                    modifier = Modifier.testTag("git-change-menu-${file.path}"),
                ) {
                    FilesGitMenuItem(
                        label = stageLabel,
                        icon = if (staged) ShinIcons.ArrowDown else ShinIcons.ArrowUp,
                        enabled = enabled,
                        onClick = {
                            menuExpanded = false
                            onToggleStage()
                        },
                        modifier = Modifier.testTag("git-context-toggle-stage-${file.path}"),
                    )
                    FilesGitMenuItem(
                        label = copyPathLabel,
                        icon = ShinIcons.Copy,
                        onClick = {
                            menuExpanded = false
                            clipboard.setText(AnnotatedString(file.path))
                        },
                        modifier = Modifier.testTag("git-context-copy-path-${file.path}"),
                    )
                }
            }
        }
        if (showDivider) {
            ShinHairline(startIndent = 56.dp)
        }
    }
}

@Composable
private fun GitDiffPane(
    document: GitDiffDocument,
    modifier: Modifier = Modifier,
) {
    if (document.isEmpty) {
        Box(
            modifier = modifier.testTag("git-diff-view"),
            contentAlignment = Alignment.Center,
        ) {
            ShinEmptyState(
                icon = ShinIcons.Code,
                title = stringResource(ShinStrings.GitDiffEmpty.resourceId),
                subtitle = stringResource(ShinStrings.GitTabDiff.resourceId),
                compact = true,
            )
        }
        return
    }

    LazyColumn(
        modifier = modifier.testTag("git-diff-view"),
        contentPadding = PaddingValues(
            start = ShinSpacing.lg.dp,
            end = ShinSpacing.lg.dp,
            top = ShinSpacing.xs.dp,
            bottom = ShinSpacing.xl.dp,
        ),
        verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
    ) {
        items(document.files, key = { "${it.oldPath}->${it.newPath}" }) { file ->
            GitDiffFileCard(file = file)
        }
    }
}

private fun formatHunkPatch(hunk: GitDiffHunk): String = buildString {
    appendLine(hunk.header)
    for (line in hunk.lines) {
        val prefix = when (line.kind) {
            GitDiffLineKind.ADDED -> "+"
            GitDiffLineKind.REMOVED -> "-"
            GitDiffLineKind.CONTEXT -> " "
            GitDiffLineKind.METADATA -> ""
        }
        append(prefix)
        appendLine(line.content)
    }
}.trimEnd()

private fun formatFileDiffPatch(file: GitDiffFile): String = buildString {
    appendLine("--- ${file.oldPath}")
    appendLine("+++ ${file.newPath}")
    for (hunk in file.hunks) {
        appendLine(formatHunkPatch(hunk))
    }
}.trimEnd()

@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun GitDiffFileCard(file: GitDiffFile) {
    val palette = ShinTheme.palette
    val dark = ShinTheme.dark
    val haptics = LocalHapticFeedback.current
    @Suppress("DEPRECATION")
    val clipboard = LocalClipboardManager.current

    val shape = RoundedCornerShape(ShinRadius.groupedCard.dp)
    val borderMod = if (dark) Modifier else Modifier.border(0.5.dp, Color(palette.hairline), shape)
    val addText = "+${file.additions}"
    val delText = "−${file.deletions}"
    var fileMenuExpanded by remember(file.displayPath) { mutableStateOf(false) }

    val copyPathLabel = FilesGitLabels.COPY_PATH
    val copyFileDiffLabel = FilesGitLabels.COPY_FILE_DIFF
    val fileHeaderActions = remember(file.displayPath, file.hunks.size, copyPathLabel, copyFileDiffLabel) {
        buildList {
            add(CustomAccessibilityAction(copyPathLabel) {
                clipboard.setText(AnnotatedString(file.displayPath))
                true
            })
            if (file.hunks.isNotEmpty()) {
                add(CustomAccessibilityAction(copyFileDiffLabel) {
                    clipboard.setText(AnnotatedString(formatFileDiffPatch(file)))
                    true
                })
            }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(Color(palette.groupedCard))
            .then(borderMod),
    ) {
        Box {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(Color(palette.pillBackground))
                    .semantics { customActions = fileHeaderActions }
                    .filesGitPointer { fileMenuExpanded = true }
                    .combinedClickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = NoRippleIndication(Color(palette.text)),
                        onClick = {},
                        onLongClick = {
                            haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                            fileMenuExpanded = true
                        },
                    )
                    .padding(horizontal = ShinSpacing.md.dp, vertical = 10.dp)
                    .testTag("git-diff-file-header-${file.displayPath}"),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                ShinIcon(
                    imageVector = ShinIcons.Code,
                    contentDescription = null,
                    tint = Color(palette.secondary),
                    size = 15.dp,
                )
                Text(
                    text = file.displayPath,
                    color = Color(palette.text),
                    style = ShinTheme.typography.monoMeta.copy(fontWeight = FontWeight.SemiBold),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    Text(
                        text = addText,
                        color = Color(palette.success),
                        style = ShinTheme.typography.monoMeta.copy(fontWeight = FontWeight.SemiBold),
                        maxLines = 1,
                    )
                    Text(
                        text = delText,
                        color = Color(palette.danger),
                        style = ShinTheme.typography.monoMeta.copy(fontWeight = FontWeight.SemiBold),
                        maxLines = 1,
                    )
                }
            }

            FilesGitDropdownMenu(
                expanded = fileMenuExpanded,
                onDismissRequest = { fileMenuExpanded = false },
                modifier = Modifier.testTag("git-diff-file-menu-${file.displayPath}"),
            ) {
                FilesGitMenuItem(
                    label = copyPathLabel,
                    icon = ShinIcons.Copy,
                    onClick = {
                        fileMenuExpanded = false
                        clipboard.setText(AnnotatedString(file.displayPath))
                    },
                    modifier = Modifier.testTag("git-diff-copy-path-${file.displayPath}"),
                )
                if (file.hunks.isNotEmpty()) {
                    FilesGitMenuItem(
                        label = copyFileDiffLabel,
                        icon = ShinIcons.Copy,
                        onClick = {
                            fileMenuExpanded = false
                            clipboard.setText(AnnotatedString(formatFileDiffPatch(file)))
                        },
                        modifier = Modifier.testTag("git-diff-copy-file-${file.displayPath}"),
                    )
                }
            }
        }
        ShinHairline()

        if (file.isBinary) {
            Text(
                text = stringResource(ShinStrings.GitBinaryDiff.resourceId),
                color = Color(palette.secondary),
                style = ShinTheme.typography.footnote,
                modifier = Modifier.padding(ShinSpacing.md.dp),
            )
        } else {
            val copyHunkLabel = FilesGitLabels.COPY_HUNK
            file.hunks.forEachIndexed { hunkIdx, hunk ->
                var hunkMenuExpanded by remember(file.displayPath, hunkIdx) { mutableStateOf(false) }
                val hunkA11yActions = remember(file.displayPath, hunkIdx, copyHunkLabel) {
                    listOf(
                        CustomAccessibilityAction(copyHunkLabel) {
                            clipboard.setText(AnnotatedString(formatHunkPatch(hunk)))
                            true
                        },
                    )
                }
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .semantics { customActions = hunkA11yActions }
                        .filesGitPointer { hunkMenuExpanded = true }
                        .combinedClickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = NoRippleIndication(Color(palette.text)),
                            onClick = {},
                            onLongClick = {
                                haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                                hunkMenuExpanded = true
                            },
                        )
                        .testTag("git-diff-hunk-$hunkIdx-${file.displayPath}"),
                ) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState())
                            .width(IntrinsicSize.Max),
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .background(Color(palette.pillBackground).copy(alpha = 0.55f))
                                .padding(horizontal = 12.dp, vertical = 5.dp),
                        ) {
                            Text(
                                text = hunk.header,
                                color = Color(palette.secondary),
                                style = ShinTheme.typography.monoMeta,
                                maxLines = 1,
                            )
                        }
                        for (line in hunk.lines) {
                            GitDiffLineRow(line = line)
                        }
                    }

                    FilesGitDropdownMenu(
                        expanded = hunkMenuExpanded,
                        onDismissRequest = { hunkMenuExpanded = false },
                        modifier = Modifier.testTag("git-diff-hunk-menu-$hunkIdx-${file.displayPath}"),
                    ) {
                        FilesGitMenuItem(
                            label = copyHunkLabel,
                            icon = ShinIcons.Copy,
                            onClick = {
                                hunkMenuExpanded = false
                                clipboard.setText(AnnotatedString(formatHunkPatch(hunk)))
                            },
                            modifier = Modifier.testTag("git-diff-copy-hunk-$hunkIdx-${file.displayPath}"),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun GitDiffLineRow(line: GitDiffLine) {
    val palette = ShinTheme.palette
    val dark = ShinTheme.dark
    val marker = when (line.kind) {
        GitDiffLineKind.ADDED -> "+"
        GitDiffLineKind.REMOVED -> "−"
        GitDiffLineKind.CONTEXT -> " "
        GitDiffLineKind.METADATA -> "\\"
    }
    val rowBg = when (line.kind) {
        GitDiffLineKind.ADDED -> Color(palette.success).copy(alpha = if (dark) 0.14f else 0.09f)
        GitDiffLineKind.REMOVED -> Color(palette.danger).copy(alpha = if (dark) 0.14f else 0.09f)
        GitDiffLineKind.CONTEXT, GitDiffLineKind.METADATA -> Color.Transparent
    }
    val markerColor = when (line.kind) {
        GitDiffLineKind.ADDED -> Color(palette.success)
        GitDiffLineKind.REMOVED -> Color(palette.danger)
        GitDiffLineKind.CONTEXT, GitDiffLineKind.METADATA -> Color(palette.tertiary)
    }
    val contentColor = when (line.kind) {
        GitDiffLineKind.ADDED -> Color(palette.text)
        GitDiffLineKind.REMOVED -> Color(palette.text).copy(alpha = 0.85f)
        GitDiffLineKind.CONTEXT -> Color(palette.text).copy(alpha = 0.82f)
        GitDiffLineKind.METADATA -> Color(palette.tertiary)
    }
    val oldNum = line.oldLine?.toString()?.padStart(3, ' ') ?: "   "
    val newNum = line.newLine?.toString()?.padStart(3, ' ') ?: "   "
    val gutterText = "$oldNum $newNum $marker"

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(rowBg)
            .padding(horizontal = 10.dp, vertical = 2.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = gutterText,
            color = markerColor,
            style = ShinTheme.typography.monoMeta.copy(
                fontSize = 11.5.sp,
                fontWeight = if (line.kind == GitDiffLineKind.ADDED || line.kind == GitDiffLineKind.REMOVED) {
                    FontWeight.Bold
                } else {
                    FontWeight.Normal
                },
            ),
            maxLines = 1,
        )
        Text(
            text = line.content,
            color = contentColor,
            style = ShinTheme.typography.monoMeta.copy(
                fontSize = 12.sp,
                fontFamily = FontFamily.Monospace,
            ),
            maxLines = 1,
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun GitHistoryPane(
    repoRoot: String,
    commits: List<GitCommit>,
    selectedHash: String?,
    onSelectCommit: (GitCommit) -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    @Suppress("DEPRECATION")
    val clipboard = LocalClipboardManager.current

    if (commits.isEmpty()) {
        Box(
            modifier = modifier.testTag("git-history-empty"),
            contentAlignment = Alignment.Center,
        ) {
            ShinEmptyState(
                icon = ShinIcons.GitBranch,
                title = stringResource(ShinStrings.GitCommitsSection.resourceId),
                subtitle = repoRoot,
                compact = true,
            )
        }
        return
    }

    LazyColumn(
        modifier = modifier.testTag("git-branches-commits-list"),
        contentPadding = PaddingValues(
            start = ShinSpacing.lg.dp,
            end = ShinSpacing.lg.dp,
            top = ShinSpacing.sm.dp,
            bottom = ShinSpacing.xl.dp,
        ),
        verticalArrangement = Arrangement.spacedBy(0.dp),
    ) {
        itemsIndexed(commits, key = { _, it -> "cm-${it.hash}" }) { idx, commit ->
            val shape = groupedItemShape(idx, commits.size)
            val selected = commit.hash == selectedHash
            var menuExpanded by remember(commit.hash) { mutableStateOf(false) }
            val authorDate = listOf(commit.author, commit.date)
                .filter { it.isNotBlank() }
                .joinToString(" · ")
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(shape)
                    .background(Color(if (selected) palette.raised else palette.groupedCard)),
            ) {
                Box {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .semantics { this.selected = selected }
                            .filesGitPointer { menuExpanded = true }
                            .combinedClickable(
                                interactionSource = remember { MutableInteractionSource() },
                                indication = NoRippleIndication(Color(palette.text)),
                                role = Role.Button,
                                onClick = { onSelectCommit(commit) },
                                onLongClick = { menuExpanded = true },
                            )
                            .padding(start = ShinSpacing.lg.dp, end = 6.dp, top = 12.dp, bottom = 12.dp)
                            .testTag("git-commit-${commit.shortHash}"),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            if (commit.refs.isNotEmpty()) {
                                Row(
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    modifier = Modifier.horizontalScroll(rememberScrollState()),
                                ) {
                                    commit.refs.take(2).forEach { refName ->
                                        ShinBadge(text = refName, tone = ShinBadgeTone.Neutral)
                                    }
                                }
                            }
                            Text(
                                text = commit.subject,
                                color = Color(palette.text),
                                style = ShinTheme.typography.headline,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Row(
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(
                                    text = commit.shortHash,
                                    color = Color(palette.tertiary),
                                    style = ShinTheme.typography.monoMeta,
                                    maxLines = 1,
                                )
                                if (authorDate.isNotEmpty()) {
                                    Text(
                                        text = authorDate,
                                        color = Color(palette.secondary),
                                        style = ShinTheme.typography.footnote,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                        }
                        // ONLY trailing inline icon on History rows: Copy hash (matching iOS GitCommitCell)
                        ShinIconButton(
                            icon = ShinIcons.Copy,
                            contentDescription = FilesGitLabels.COPY_HASH,
                            onClick = { clipboard.setText(AnnotatedString(commit.hash)) },
                            tint = Color(palette.secondary),
                            elevated = false,
                            iconSize = 18.dp,
                            modifier = Modifier.testTag("git-commit-copy-${commit.shortHash}"),
                        )
                    }
                    FilesGitDropdownMenu(
                        expanded = menuExpanded,
                        onDismissRequest = { menuExpanded = false },
                        modifier = Modifier.testTag("git-commit-menu-${commit.shortHash}"),
                    ) {
                        FilesGitMenuItem(
                            label = FilesGitLabels.COPY_HASH,
                            icon = ShinIcons.Copy,
                            onClick = {
                                menuExpanded = false
                                clipboard.setText(AnnotatedString(commit.hash))
                            },
                            modifier = Modifier.testTag("git-context-copy-hash-${commit.shortHash}"),
                        )
                    }
                }
                if (idx < commits.lastIndex) {
                    ShinHairline(startIndent = ShinSpacing.lg.dp)
                }
            }
        }

        if (repoRoot.isNotBlank()) {
            item(key = "footer-root") {
                val normalized = try {
                    RemotePath.normalize(repoRoot)
                } catch (_: Throwable) {
                    repoRoot
                }
                val footerText = FilesGitLabels.commitsLoadedAt(commits.size, normalized)
                Text(
                    text = footerText,
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.footnote,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(start = 4.dp, top = 14.dp),
                )
            }
        }
    }
}
