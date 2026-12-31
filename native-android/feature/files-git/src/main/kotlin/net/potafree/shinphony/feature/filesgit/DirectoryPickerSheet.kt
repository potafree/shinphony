package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.launch
import net.potafree.shinphony.core.files.RemotePath
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinActionPill
import net.potafree.shinphony.design.compose.ShinEmptyState
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinSwitch
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

@Composable
fun DirectoryPickerSheet(
    controller: DirectoryPickerController,
    onSelectDirectory: (String) -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val state by controller.state.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()

    LaunchedEffect(controller) {
        controller.refresh()
    }

    DirectoryPickerSheet(
        state = state,
        onOpenDirectory = { path -> scope.launch { controller.openDirectory(path) } },
        onOpenParent = { scope.launch { controller.openParent() } },
        onToggleHidden = { include -> scope.launch { controller.setIncludeHidden(include) } },
        onSelectCurrent = { onSelectDirectory(state.currentPath) },
        onClearError = { controller.clearError() },
        onDismiss = onDismiss,
        modifier = modifier,
    )
}

/**
 * iOS-parity monochrome remote directory picker sheet (`ShinSheetHeader` + breadcrumb trail +
 * `ShinSwitch` hidden toggle + inset-grouped folder rows, zero Dialog/Popup).
 */
@Composable
fun DirectoryPickerSheet(
    state: DirectoryPickerUiState,
    onOpenDirectory: (String) -> Unit,
    onOpenParent: () -> Unit,
    onToggleHidden: (Boolean) -> Unit,
    onSelectCurrent: () -> Unit,
    onDismiss: () -> Unit,
    onClearError: () -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val folderHeading = remember(state.currentPath) {
        RemotePath.basename(state.currentPath).ifEmpty { "" }
    }.ifEmpty { stringResource(ShinStrings.GitPickDirectory.resourceId) }

    Box(modifier.fillMaxSize().background(Color(palette.groupedBackground)), contentAlignment = Alignment.Center) {
        Column(
            modifier = Modifier.widthIn(max = 560.dp)
                .fillMaxSize()
                .background(Color(palette.groupedBackground))
                .testTag("directory-picker-sheet"),
        ) {
            ShinSheetHeader(
                title = "",
                dismissLabel = stringResource(ShinStrings.TerminalCancel.resourceId),
                onDismiss = onDismiss,
                trailingAction = {
                    ShinActionPill(
                        label = stringResource(ShinStrings.GitPickDirectorySelect.resourceId),
                        onClick = onSelectCurrent,
                        enabled = !state.isLoading,
                        selected = !state.isLoading,
                        modifier = Modifier.testTag("directory-picker-select"),
                    )
                },
                showHandle = true,
                showBottomHairline = false,
                modifier = Modifier.testTag("directory-picker-sheet-header"),
            )

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = ShinSpacing.lg.dp),
                verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
            ) {
                Text(
                    text = folderHeading,
                    color = Color(palette.text),
                    style = ShinTheme.typography.title1,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )

                // Slash-delimited breadcrumb trail matching files-directory-picker.png
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    val sep = "/"
                    state.breadcrumbs.forEachIndexed { idx, crumb ->
                        if (idx > 0 && state.breadcrumbs[idx - 1].label != "/") {
                            Text(
                                text = sep,
                                color = Color(palette.tertiary),
                                style = ShinTheme.typography.subheadline,
                            )
                        }
                        val isCurrent = idx == state.breadcrumbs.lastIndex
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .clickable(
                                    interactionSource = remember { MutableInteractionSource() },
                                    indication = NoRippleIndication(Color(palette.text)),
                                    enabled = !isCurrent,
                                    role = Role.Button,
                                    onClick = { onOpenDirectory(crumb.path) },
                                )
                                .padding(horizontal = 4.dp, vertical = 4.dp),
                        ) {
                            Text(
                                text = crumb.label,
                                color = Color(if (isCurrent) palette.text else palette.secondary),
                                style = ShinTheme.typography.subheadline.copy(
                                    fontWeight = if (isCurrent) FontWeight.SemiBold else FontWeight.Normal,
                                ),
                                maxLines = 1,
                            )
                        }
                    }
                }

                ShinSwitch(
                    label = stringResource(ShinStrings.FilesShowHidden.resourceId),
                    checked = state.includeHidden,
                    onCheckedChange = onToggleHidden,
                    modifier = Modifier
                        .fillMaxWidth()
                        .testTag("directory-picker-hidden"),
                )

                state.errorMessage?.let { err ->
                    FilesGitInlineErrorBanner(
                        message = err,
                        onDismiss = onClearError,
                        testTag = "directory-picker-error",
                    )
                }

                Text(
                    text = state.currentPath,
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.monoMeta,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 4.dp),
                )
            }

            val totalRows = (if (state.canOpenParent) 1 else 0) + state.directories.size
            LazyColumn(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f)
                    .testTag("directory-picker-list"),
                contentPadding = PaddingValues(
                    start = ShinSpacing.lg.dp,
                    end = ShinSpacing.lg.dp,
                    top = 6.dp,
                    bottom = ShinSpacing.xl.dp,
                ),
                verticalArrangement = Arrangement.spacedBy(0.dp),
            ) {
                if (state.canOpenParent) {
                    item(key = "__parent__") {
                        val shape = groupedItemShape(0, totalRows.coerceAtLeast(1))
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(shape)
                                .background(Color(palette.groupedCard)),
                        ) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .defaultMinSize(minHeight = 52.dp)
                                    .clickable(
                                        interactionSource = remember { MutableInteractionSource() },
                                        indication = NoRippleIndication(Color(palette.text)),
                                        role = Role.Button,
                                        onClick = onOpenParent,
                                    )
                                    .padding(horizontal = ShinSpacing.lg.dp, vertical = 10.dp)
                                    .testTag("directory-picker-parent"),
                                horizontalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(28.dp)
                                        .clip(RoundedCornerShape(ShinRadius.badge.dp))
                                        .background(Color(palette.pillBackground)),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    ShinIcon(
                                        imageVector = ShinIcons.ArrowUp,
                                        contentDescription = null,
                                        tint = Color(palette.secondary),
                                        size = 16.dp,
                                    )
                                }
                                Text(
                                    text = stringResource(ShinStrings.FilesOpenParent.resourceId),
                                    color = Color(palette.secondary),
                                    style = ShinTheme.typography.rowTitle,
                                    modifier = Modifier.weight(1f),
                                )
                                ShinIcon(
                                    imageVector = ShinIcons.ChevronRight,
                                    contentDescription = null,
                                    tint = Color(palette.tertiary),
                                    size = 15.dp,
                                )
                            }
                            if (state.directories.isNotEmpty()) {
                                ShinHairline(startIndent = 56.dp)
                            }
                        }
                    }
                }
                if (state.directories.isEmpty()) {
                    item(key = "__empty__") {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = ShinSpacing.xl.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            ShinEmptyState(
                                icon = ShinIcons.Folder,
                                title = stringResource(ShinStrings.FilesEmptyFolder.resourceId),
                                subtitle = state.currentPath,
                                compact = true,
                            )
                        }
                    }
                } else {
                    itemsIndexed(state.directories, key = { _, dir -> dir.path }) { idx, dir ->
                        val rowIdx = idx + if (state.canOpenParent) 1 else 0
                        val shape = groupedItemShape(rowIdx, totalRows)
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(shape)
                                .background(Color(palette.groupedCard)),
                        ) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .defaultMinSize(minHeight = 52.dp)
                                    .clickable(
                                        interactionSource = remember { MutableInteractionSource() },
                                        indication = NoRippleIndication(Color(palette.text)),
                                        role = Role.Button,
                                        onClick = { onOpenDirectory(dir.path) },
                                    )
                                    .padding(horizontal = ShinSpacing.lg.dp, vertical = 10.dp)
                                    .testTag("directory-picker-entry-${dir.name}"),
                                horizontalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                ShinIcon(
                                    imageVector = ShinIcons.Folder,
                                    contentDescription = null,
                                    tint = Color(palette.secondary),
                                    size = 18.dp,
                                )
                                Text(
                                    text = dir.name,
                                    color = Color(palette.text),
                                    style = ShinTheme.typography.rowTitle,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                                ShinIcon(
                                    imageVector = ShinIcons.ChevronRight,
                                    contentDescription = null,
                                    tint = Color(palette.tertiary),
                                    size = 15.dp,
                                )
                            }
                            if (idx < state.directories.lastIndex) {
                                ShinHairline(startIndent = 46.dp)
                            }
                        }
                    }
                }
            }
        }
    }
}
