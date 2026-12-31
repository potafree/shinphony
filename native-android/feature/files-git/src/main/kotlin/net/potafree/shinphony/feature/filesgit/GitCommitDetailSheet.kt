package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.git.GitCommit
import net.potafree.shinphony.core.git.GitDiffDocument
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinBadge
import net.potafree.shinphony.design.compose.ShinBadgeTone
import net.potafree.shinphony.design.compose.ShinEmptyState
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/**
 * iOS-parity monochrome Git Commit Detail sheet (`ShinSheetHeader` + `ShinGroupedSection`
 * metadata card with long-press Copy message / Copy hash + monospace diff hunks with
 * long-press Copy path / Copy hunk).
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun GitCommitDetailSheet(
    commit: GitCommit,
    diffDocument: GitDiffDocument,
    isLoading: Boolean,
    onDismiss: () -> Unit,
    errorMessage: String? = null,
    onClearError: () -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val haptics = LocalHapticFeedback.current
    @Suppress("DEPRECATION")
    val clipboard = LocalClipboardManager.current
    var headMenuExpanded by remember(commit.hash) { mutableStateOf(false) }

    val copyMessageLabel = stringResource(ShinStrings.TerminalReadMessageCopy.resourceId)
    val copyHashLabel = FilesGitLabels.COPY_HASH
    val headA11yActions = remember(commit.hash, commit.subject, copyMessageLabel, copyHashLabel) {
        listOf(
            CustomAccessibilityAction(copyMessageLabel) {
                clipboard.setText(AnnotatedString(commit.subject))
                true
            },
            CustomAccessibilityAction(copyHashLabel) {
                clipboard.setText(AnnotatedString(commit.hash))
                true
            },
        )
    }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("git-commit-detail-sheet"),
    ) {
        ShinSheetHeader(
            title = stringResource(ShinStrings.GitCommitDetailTitle.resourceId),
            dismissLabel = stringResource(ShinStrings.TerminalClose.resourceId),
            onDismiss = onDismiss,
            trailingAction = {
                ShinIconButton(
                    icon = ShinIcons.Copy,
                    contentDescription = copyHashLabel,
                    onClick = { clipboard.setText(AnnotatedString(commit.hash)) },
                    elevated = true,
                    iconSize = 16.dp,
                    modifier = Modifier.testTag("git-commit-copy-hash"),
                )
            },
            showHandle = true,
            showBottomHairline = true,
            modifier = Modifier.testTag("git-commit-sheet-header"),
        )

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
        ) {
            Box {
                ShinGroupedSection(showBorder = !ShinTheme.dark) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .semantics { customActions = headA11yActions }
                            .combinedClickable(
                                interactionSource = remember { MutableInteractionSource() },
                                indication = NoRippleIndication(Color(palette.text)),
                                onClick = {},
                                onLongClick = {
                                    haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                                    headMenuExpanded = true
                                },
                            )
                            .padding(ShinSpacing.lg.dp)
                            .testTag("git-commit-head-card"),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Row(
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            ShinBadge(text = commit.shortHash, tone = ShinBadgeTone.Neutral)
                            commit.refs.take(2).forEach { refName ->
                                ShinBadge(text = refName, tone = ShinBadgeTone.Neutral)
                            }
                        }
                        Text(
                            text = commit.subject,
                            color = Color(palette.text),
                            style = ShinTheme.typography.title3,
                            maxLines = 3,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            val authorLine = "${stringResource(ShinStrings.GitCommitAuthor.resourceId)}: ${commit.author}"
                            Text(
                                text = authorLine,
                                color = Color(palette.secondary),
                                style = ShinTheme.typography.footnote,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            Text(
                                text = commit.date,
                                color = Color(palette.tertiary),
                                style = ShinTheme.typography.monoMeta,
                                maxLines = 1,
                            )
                        }
                    }
                }

                FilesGitDropdownMenu(
                    expanded = headMenuExpanded,
                    onDismissRequest = { headMenuExpanded = false },
                    modifier = Modifier.testTag("git-commit-head-menu"),
                ) {
                    FilesGitMenuItem(
                        label = copyMessageLabel,
                        icon = ShinIcons.Copy,
                        onClick = {
                            headMenuExpanded = false
                            clipboard.setText(AnnotatedString(commit.subject))
                        },
                        modifier = Modifier.testTag("git-commit-copy-message"),
                    )
                    FilesGitMenuItem(
                        label = copyHashLabel,
                        icon = ShinIcons.Copy,
                        onClick = {
                            headMenuExpanded = false
                            clipboard.setText(AnnotatedString(commit.hash))
                        },
                        modifier = Modifier.testTag("git-commit-context-copy-hash"),
                    )
                }
            }

            errorMessage?.let { err ->
                FilesGitInlineErrorBanner(
                    message = err,
                    onDismiss = onClearError,
                    testTag = "git-commit-detail-error",
                )
            }
        }

        if (isLoading) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = commit.shortHash,
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.monoMeta,
                )
            }
        } else if (diffDocument.isEmpty) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f)
                    .testTag("git-commit-empty-patch"),
                contentAlignment = Alignment.Center,
            ) {
                ShinEmptyState(
                    icon = ShinIcons.GitBranch,
                    title = stringResource(ShinStrings.GitCommitEmptyPatch.resourceId),
                    subtitle = commit.shortHash,
                    compact = true,
                )
            }
        } else {
            LazyColumn(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f)
                    .testTag("git-commit-diff-list"),
                contentPadding = PaddingValues(
                    start = ShinSpacing.lg.dp,
                    end = ShinSpacing.lg.dp,
                    bottom = ShinSpacing.xl.dp,
                ),
                verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
            ) {
                items(diffDocument.files, key = { "${it.oldPath}->${it.newPath}" }) { file ->
                    GitDiffFileCard(file = file)
                }
            }
        }
    }
}
