package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.unit.Dp
import androidx.compose.runtime.key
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
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.launch
import net.potafree.shinphony.core.files.FilePreviewCategory
import net.potafree.shinphony.core.files.RemoteFileEntry
import net.potafree.shinphony.core.files.RemotePath
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinActionPill
import net.potafree.shinphony.design.compose.ShinEmptyState
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinTextField
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

@Composable
fun FilesBrowserSheet(
    controller: FilesBrowserController,
    onUploadClick: () -> Unit,
    onDownloadEntry: (RemoteFileEntry) -> Unit,
    onSafeExternalLink: (String) -> Unit = {},
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val state by controller.state.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()

    FilesBrowserSheet(
        state = state,
        onOpenDirectory = { path -> scope.launch { controller.openDirectory(path) } },
        onOpenParent = { scope.launch { controller.openParent() } },
        onRefresh = { scope.launch { controller.refresh() } },
        onToggleHidden = { include -> scope.launch { controller.setIncludeHidden(include) } },
        onUploadClick = onUploadClick,
        onDownloadEntry = onDownloadEntry,
        onPreviewEntry = { entry -> scope.launch { controller.openPreview(entry) } },
        onOpenNewFolder = { controller.openNewFolderForm() },
        onNewFolderNameChange = { controller.updateNewFolderName(it) },
        onCancelNewFolder = { controller.cancelNewFolder() },
        onSubmitNewFolder = { scope.launch { controller.submitNewFolder() } },
        onOpenNewFile = { controller.openNewFileForm() },
        onNewFileNameChange = { controller.updateNewFileName(it) },
        onCancelNewFile = { controller.cancelNewFile() },
        onSubmitNewFile = { scope.launch { controller.submitNewFile() } },
        onSaveEditedFile = { content -> scope.launch { controller.saveEditedPreview(content) } },
        onStartEditing = { controller.startEditingPreview() },
        onEditorDraftChange = { controller.updateEditorDraft(it) },
        onRequestClosePreview = { controller.requestClosePreview() },
        onCancelDiscardEdit = { controller.cancelDiscardEdit() },
        onConfirmDiscardEdit = { controller.confirmDiscardEdit() },
        onOpenMermaidFullscreen = { controller.openFullscreenMermaid(it) },
        onDismissMermaidFullscreen = { controller.closeFullscreenMermaid() },
        onRequestDelete = { controller.requestDelete(it) },
        onCancelDelete = { controller.cancelDelete() },
        onConfirmDelete = { scope.launch { controller.confirmDelete() } },
        onClosePreview = { controller.closePreview() },
        onClearError = { controller.clearError() },
        onSafeExternalLink = onSafeExternalLink,
        onSearchQueryChange = { controller.setSearchQuery(it) },
        onSortOrderChange = { controller.setSortOrder(it) },
        onRequestRename = { controller.openRenameForm(it) },
        onRenameDraftChange = { controller.updateRenameDraft(it) },
        onCancelRename = { controller.cancelRename() },
        onSubmitRename = { scope.launch { controller.submitRename() } },
        onDismiss = onDismiss,
        modifier = modifier,
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
    )
}

/**
 * True 1:1 iOS-parity monochrome SFTP File Browser sheet matching `files-browser-rich.png`
 * and `FileBrowserViewController.swift`:
 * - Top close button + bold folder large title.
 * - Row 1 (`toolRow`): scrollable breadcrumb pills | Sort DropdownMenu (`↑↓`) | Add DropdownMenu (`+`).
 * - Row 2: compact rounded Search field (live filename filter).
 * - Inset-grouped list with ZERO inline row Download/Delete buttons:
 *   monochrome icon + name + tabular size/date + directory-only chevron.
 * - Long-press row opens monochrome Context Menu (`[Rename, Copy path, Download (files), Delete]`)
 *   and trailing swipe reveals `[Rename, Delete]`.
 */
@Composable
fun FilesBrowserSheet(
    state: FilesBrowserUiState,
    onOpenDirectory: (String) -> Unit,
    onOpenParent: () -> Unit,
    onRefresh: () -> Unit,
    onToggleHidden: (Boolean) -> Unit,
    onUploadClick: () -> Unit,
    onDownloadEntry: (RemoteFileEntry) -> Unit,
    onPreviewEntry: (RemoteFileEntry) -> Unit,
    onOpenNewFolder: () -> Unit,
    onNewFolderNameChange: (String) -> Unit,
    onCancelNewFolder: () -> Unit,
    onSubmitNewFolder: () -> Unit,
    onRequestDelete: (RemoteFileEntry) -> Unit,
    onCancelDelete: () -> Unit,
    onConfirmDelete: () -> Unit,
    onClosePreview: () -> Unit,
    onDismiss: () -> Unit,
    onClearError: () -> Unit = {},
    onSafeExternalLink: (String) -> Unit = {},
    onOpenNewFile: () -> Unit = {},
    onNewFileNameChange: (String) -> Unit = {},
    onCancelNewFile: () -> Unit = {},
    onSubmitNewFile: () -> Unit = {},
    onSaveEditedFile: (String) -> Unit = {},
    onStartEditing: (() -> Unit)? = null,
    onEditorDraftChange: ((String) -> Unit)? = null,
    onRequestClosePreview: (() -> Unit)? = null,
    onCancelDiscardEdit: (() -> Unit)? = null,
    onConfirmDiscardEdit: (() -> Unit)? = null,
    onOpenMermaidFullscreen: ((String) -> Unit)? = null,
    onDismissMermaidFullscreen: (() -> Unit)? = null,
    onSearchQueryChange: ((String) -> Unit)? = null,
    onSortOrderChange: ((FileSortOrder) -> Unit)? = null,
    onRequestRename: (RemoteFileEntry) -> Unit = {},
    onRenameDraftChange: (String) -> Unit = {},
    onCancelRename: () -> Unit = {},
    onSubmitRename: () -> Unit = {},
    onCopyPath: ((RemoteFileEntry) -> Unit)? = null,
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val previewPath = state.previewPath
    val preview: @Composable () -> Unit = {
        if (previewPath != null) key(previewPath) {
            val previewTitle = RemotePath.basename(previewPath).ifEmpty { previewPath }
            val category = state.previewCategory ?: when {
                state.isMarkdownPreview -> FilePreviewCategory.MARKDOWN
                state.previewText != null -> FilePreviewCategory.PLAIN_TEXT
                else -> FilePreviewCategory.BINARY_UNSUPPORTED
            }
            when (category) {
                FilePreviewCategory.MARKDOWN -> {
                    if (state.isEditingPreview && state.isPreviewEditable) {
                        FilePreviewEditorSheet(
                            path = previewPath,
                            content = state.previewText.orEmpty(),
                            onSave = onSaveEditedFile,
                            onDismiss = onClosePreview,
                            isSaving = state.isSavingFile,
                            savedNoticeVisible = state.savedNoticeVisible,
                            errorMessage = state.errorMessage,
                            onClearError = onClearError,
                            isEditable = state.isPreviewEditable,
                            isEditingOverride = state.isEditingPreview,
                            draftOverride = state.editorDraft,
                            confirmingDiscardOverride = state.confirmingDiscardEdit,
                            onStartEditing = onStartEditing,
                            onDraftChange = onEditorDraftChange,
                            onRequestClose = onRequestClosePreview,
                            onCancelDiscard = onCancelDiscardEdit,
                            onConfirmDiscard = onConfirmDiscardEdit,
                            highlightLine = state.previewTargetLine,
                            modifier = Modifier.fillMaxSize(),
                        )
                    } else {
                        MarkdownViewerSheet(
                            title = previewTitle,
                            markdown = state.previewText.orEmpty(),
                            onSafeExternalLink = onSafeExternalLink,
                            onEdit = if (state.isPreviewEditable) onStartEditing else null,
                            fullscreenMermaidSource = state.fullscreenMermaidSource,
                            onOpenMermaidFullscreen = onOpenMermaidFullscreen,
                            onDismissMermaidFullscreen = onDismissMermaidFullscreen,
                            onDismiss = onRequestClosePreview ?: onClosePreview,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                }
                FilePreviewCategory.CODE, FilePreviewCategory.PLAIN_TEXT -> {
                    FilePreviewEditorSheet(
                        path = previewPath,
                        content = state.previewText.orEmpty(),
                        onSave = onSaveEditedFile,
                        onDismiss = onClosePreview,
                        isSaving = state.isSavingFile,
                        savedNoticeVisible = state.savedNoticeVisible,
                        errorMessage = state.errorMessage,
                        onClearError = onClearError,
                        isEditable = state.isPreviewEditable,
                        isEditingOverride = if (onStartEditing != null) state.isEditingPreview else null,
                        draftOverride = if (onEditorDraftChange != null) state.editorDraft else null,
                        confirmingDiscardOverride = if (onCancelDiscardEdit != null) state.confirmingDiscardEdit else null,
                        onStartEditing = onStartEditing,
                        onDraftChange = onEditorDraftChange,
                        onRequestClose = onRequestClosePreview,
                        onCancelDiscard = onCancelDiscardEdit,
                        onConfirmDiscard = onConfirmDiscardEdit,
                        highlightLine = state.previewTargetLine,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
                FilePreviewCategory.IMAGE -> {
                    NativeImagePreviewSheet(
                        title = previewTitle,
                        bytes = state.previewBytes ?: ByteArray(0),
                        onDismiss = onClosePreview,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
                FilePreviewCategory.PDF -> {
                    NativePdfPreviewSheet(
                        title = previewTitle,
                        bytes = state.previewBytes ?: ByteArray(0),
                        onDismiss = onClosePreview,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
                FilePreviewCategory.BINARY_UNSUPPORTED -> {
                    BinaryUnsupportedPreviewPanel(
                        path = previewPath,
                        onDismiss = onClosePreview,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
            }
        }
    }

    val palette = ShinTheme.palette
    @Suppress("DEPRECATION")
    val clipboard = LocalClipboardManager.current

    var localSearchQuery by remember(state.currentPath) { mutableStateOf(state.searchQuery) }
    var localSortOrder by remember { mutableStateOf(state.sortOrder) }
    val activeSearch = if (onSearchQueryChange != null) state.searchQuery else localSearchQuery
    val activeSort = if (onSortOrderChange != null) state.sortOrder else localSortOrder

    val displayedEntries = remember(state.entries, activeSearch, activeSort) {
        state.copy(searchQuery = activeSearch, sortOrder = activeSort).visibleEntries
    }

    var sortMenuExpanded by remember { mutableStateOf(false) }
    var addMenuExpanded by remember { mutableStateOf(false) }

    val folderTitle = remember(state.currentPath) {
        RemotePath.basename(state.currentPath).ifEmpty { "" }
    }.ifEmpty { stringResource(ShinStrings.FilesTitle.resourceId) }

    val breadcrumbScroll = rememberScrollState()
    LaunchedEffect(state.currentPath) {
        breadcrumbScroll.scrollTo(breadcrumbScroll.maxValue)
    }

    val browser: @Composable (Modifier, Boolean) -> Unit = { paneModifier, inlineMetadata ->
        Column(
            modifier = paneModifier
                .fillMaxSize()
                .background(Color(palette.groupedBackground))
                .testTag("files-browser-sheet"),
        ) {
            // iOS modal close button + large bold folder title (matches files-browser-rich.png)
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = ShinSpacing.lg.dp, end = ShinSpacing.lg.dp, top = 8.dp, bottom = 6.dp)
                    .testTag("files-top-bar"),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    ShinIconButton(
                        icon = ShinIcons.Close,
                        contentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
                        onClick = onDismiss,
                        elevated = true,
                        iconSize = 16.dp,
                        modifier = Modifier.testTag("files-close-button"),
                    )
                }
                Text(
                    text = folderTitle,
                    color = Color(palette.text),
                    style = ShinTheme.typography.title1.copy(fontWeight = FontWeight.Bold),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            // Row 1 (toolRow): [scrollable breadcrumb pills | Sort DropdownMenu | + DropdownMenu]
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = ShinSpacing.lg.dp, end = ShinSpacing.sm.dp, top = 2.dp, bottom = 6.dp)
                    .testTag("files-tool-row"),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Row(
                    modifier = Modifier
                        .weight(1f)
                        .horizontalScroll(breadcrumbScroll)
                        .testTag("files-breadcrumbs"),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    state.breadcrumbs.forEachIndexed { index, crumb ->
                        val isCurrent = index == state.breadcrumbs.lastIndex
                        val pillBg = Color(
                            if (isCurrent) {
                                if (ShinTheme.dark) palette.raised else palette.surface
                            } else {
                                palette.pillBackground
                            },
                        )
                        val borderColor = if (isCurrent) Color(palette.border) else Color(palette.hairline)
                        Box(
                            modifier = Modifier
                                .defaultMinSize(minWidth = 44.dp, minHeight = 36.dp)
                                .clip(CircleShape)
                                .background(pillBg)
                                .border(0.5.dp, borderColor, CircleShape)
                                .clickable(
                                    interactionSource = remember { MutableInteractionSource() },
                                    indication = NoRippleIndication(Color(palette.text)),
                                    enabled = !isCurrent,
                                    role = Role.Button,
                                    onClick = { onOpenDirectory(crumb.path) },
                                )
                                .padding(horizontal = 14.dp, vertical = 7.dp),
                            contentAlignment = Alignment.Center,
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

                // Sort DropdownMenu button (Name/Size/Date + Show hidden + Refresh)
                Box {
                    val sortDesc = FilesGitLabels.SORT
                    ShinIconButton(
                        icon = FilesGitIcons.SortArrows,
                        contentDescription = sortDesc,
                        onClick = { sortMenuExpanded = true },
                        elevated = false,
                        tint = Color(palette.text),
                        iconSize = 20.dp,
                        modifier = Modifier.testTag("files-sort-button"),
                    )
                    FilesGitDropdownMenu(
                        expanded = sortMenuExpanded,
                        onDismissRequest = { sortMenuExpanded = false },
                        modifier = Modifier.testTag("files-sort-menu"),
                    ) {
                        FilesGitMenuSectionTitle(title = FilesGitLabels.SORT)
                        val sortOptions = listOf(
                            FileSortOrder.NAME_ASC to FilesGitLabels.SORT_NAME_ASC,
                            FileSortOrder.NAME_DESC to FilesGitLabels.SORT_NAME_DESC,
                            FileSortOrder.SIZE_ASC to FilesGitLabels.SORT_SIZE_ASC,
                            FileSortOrder.SIZE_DESC to FilesGitLabels.SORT_SIZE_DESC,
                            FileSortOrder.DATE_ASC to FilesGitLabels.SORT_DATE_ASC,
                            FileSortOrder.DATE_DESC to FilesGitLabels.SORT_DATE_DESC,
                        )
                        sortOptions.forEach { (order, label) ->
                            FilesGitMenuItem(
                                label = label,
                                checked = activeSort == order,
                                onClick = {
                                    sortMenuExpanded = false
                                    if (onSortOrderChange != null) {
                                        onSortOrderChange(order)
                                    } else {
                                        localSortOrder = order
                                    }
                                },
                                modifier = Modifier.testTag("files-sort-option-${order.name.lowercase()}"),
                            )
                        }
                        ShinHairline()
                        FilesGitMenuItem(
                            label = FilesGitLabels.SHOW_HIDDEN,
                            icon = ShinIcons.Eye,
                            checked = state.includeHidden,
                            onClick = {
                                sortMenuExpanded = false
                                onToggleHidden(!state.includeHidden)
                            },
                            modifier = Modifier.testTag("files-sort-show-hidden"),
                        )
                        FilesGitMenuItem(
                            label = stringResource(ShinStrings.FilesRefresh.resourceId),
                            icon = ShinIcons.Refresh,
                            enabled = !state.isLoading && !state.isBusyAction,
                            onClick = {
                                sortMenuExpanded = false
                                onRefresh()
                            },
                            modifier = Modifier.testTag("files-sort-refresh"),
                        )
                    }
                }

                // + DropdownMenu button (New Folder, New File, Upload from Files)
                Box {
                    val addDesc = FilesGitLabels.ADD_ITEM
                    ShinIconButton(
                        icon = ShinIcons.Plus,
                        contentDescription = addDesc,
                        onClick = { addMenuExpanded = true },
                        elevated = false,
                        tint = Color(palette.text),
                        iconSize = 20.dp,
                        modifier = Modifier.testTag("files-add-button"),
                    )
                    FilesGitDropdownMenu(
                        expanded = addMenuExpanded,
                        onDismissRequest = { addMenuExpanded = false },
                        modifier = Modifier.testTag("files-add-menu"),
                    ) {
                        FilesGitMenuItem(
                            label = stringResource(ShinStrings.FilesNewFolder.resourceId),
                            icon = ShinIcons.Folder,
                            onClick = {
                                addMenuExpanded = false
                                onOpenNewFolder()
                            },
                            modifier = Modifier.testTag("files-menu-new-folder"),
                        )
                        FilesGitMenuItem(
                            label = stringResource(ShinStrings.FilesNewFile.resourceId),
                            icon = ShinIcons.FileText,
                            onClick = {
                                addMenuExpanded = false
                                onOpenNewFile()
                            },
                            modifier = Modifier.testTag("files-menu-new-file"),
                        )
                        ShinHairline()
                        FilesGitMenuItem(
                            label = FilesGitLabels.UPLOAD_FROM_FILES,
                            icon = ShinIcons.ArrowUp,
                            onClick = {
                                addMenuExpanded = false
                                onUploadClick()
                            },
                            modifier = Modifier.testTag("files-menu-upload"),
                        )
                    }
                }
            }

            // Row 2: Compact rounded search field (live filename filter matching files-browser-rich.png)
            FilesSearchBar(
                query = activeSearch,
                onQueryChange = { next ->
                    if (onSearchQueryChange != null) {
                        onSearchQueryChange(next)
                    } else {
                        localSearchQuery = next
                    }
                },
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = ShinSpacing.lg.dp, vertical = 4.dp)
                    .testTag("files-search-field"),
            )

            // Inline Create File sheet card (ShinSheetHeader + ShinTextField)
            if (state.isCreatingFile) {
                InlineCreateSheetCard(
                    title = stringResource(ShinStrings.FilesNewFile.resourceId),
                    currentPath = state.currentPath,
                    name = state.newFileName,
                    placeholder = stringResource(ShinStrings.FilesCreateNameHint.resourceId),
                    submitLabel = stringResource(ShinStrings.FilesCreateConfirm.resourceId),
                    leadingIcon = ShinIcons.FileText,
                    onNameChange = onNewFileNameChange,
                    onCancel = onCancelNewFile,
                    onSubmit = onSubmitNewFile,
                    enabled = !state.isBusyAction,
                    formTag = "files-new-file-form",
                    inputTag = "files-new-file-input",
                    submitTag = "files-new-file-submit",
                    modifier = Modifier.align(Alignment.CenterHorizontally).widthIn(max = 560.dp).padding(horizontal = ShinSpacing.lg.dp, vertical = 6.dp),
                )
            }

            // Inline Create Folder sheet card (ShinSheetHeader + ShinTextField)
            if (state.isCreatingFolder) {
                InlineCreateSheetCard(
                    title = stringResource(ShinStrings.FilesNewFolder.resourceId),
                    currentPath = state.currentPath,
                    name = state.newFolderName,
                    placeholder = stringResource(ShinStrings.FilesNewFolderPlaceholder.resourceId),
                    submitLabel = stringResource(ShinStrings.CommonSave.resourceId),
                    leadingIcon = ShinIcons.Folder,
                    onNameChange = onNewFolderNameChange,
                    onCancel = onCancelNewFolder,
                    onSubmit = onSubmitNewFolder,
                    enabled = !state.isBusyAction,
                    formTag = "files-new-folder-form",
                    inputTag = "files-new-folder-input",
                    submitTag = "files-new-folder-submit",
                    modifier = Modifier.align(Alignment.CenterHorizontally).widthIn(max = 560.dp).padding(horizontal = ShinSpacing.lg.dp, vertical = 6.dp),
                )
            }

            // Inline Rename sheet card (matches iOS FileBrowserRenameViewController)
            state.pendingRenameEntry?.let {
                InlineCreateSheetCard(
                    title = stringResource(ShinStrings.SettingsSshKeyRename.resourceId),
                    currentPath = state.currentPath,
                    name = state.renameDraft,
                    placeholder = FilesGitLabels.RENAME_PLACEHOLDER,
                    submitLabel = stringResource(ShinStrings.SettingsSshKeyRename.resourceId),
                    leadingIcon = ShinIcons.Edit,
                    onNameChange = onRenameDraftChange,
                    onCancel = onCancelRename,
                    onSubmit = onSubmitRename,
                    enabled = !state.isBusyAction,
                    formTag = "files-rename-form",
                    inputTag = "files-rename-input",
                    submitTag = "files-rename-submit",
                    modifier = Modifier.align(Alignment.CenterHorizontally).widthIn(max = 560.dp).padding(horizontal = ShinSpacing.lg.dp, vertical = 6.dp),
                )
            }

            // Inline delete confirmation banner
            state.pendingDeleteEntry?.let { entry ->
                FilesGitInlineConfirmBanner(
                    promptText = stringResource(ShinStrings.FilesDeleteConfirm.resourceId, entry.name),
                    confirmLabel = stringResource(ShinStrings.CommonDelete.resourceId),
                    onCancel = onCancelDelete,
                    onConfirm = onConfirmDelete,
                    bannerTestTag = "files-delete-inline-banner",
                    confirmTestTag = "files-delete-confirm-button",
                    cancelTestTag = "files-delete-cancel-button",
                    modifier = Modifier.padding(horizontal = ShinSpacing.lg.dp, vertical = 4.dp),
                )
            }

            // Inline error banner
            state.errorMessage?.let { err ->
                FilesGitInlineErrorBanner(
                    message = err,
                    onDismiss = onClearError,
                    testTag = "files-error-banner",
                    modifier = Modifier.padding(horizontal = ShinSpacing.lg.dp, vertical = 4.dp),
                )
            }

            // Inset-grouped directory listing (preserves per-entry LazyColumn keys)
            if (displayedEntries.isEmpty()) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f),
                    contentAlignment = Alignment.Center,
                ) {
                    val emptyTitle = if (activeSearch.isNotBlank()) {
                        FilesGitLabels.NO_MATCHING_FILES
                    } else {
                        stringResource(ShinStrings.FilesEmptyFolder.resourceId)
                    }
                    ShinEmptyState(
                        icon = ShinIcons.Folder,
                        title = emptyTitle,
                        subtitle = state.currentPath,
                        compact = true,
                    )
                }
            } else {
                LazyColumn(
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f)
                        .testTag("files-entry-list"),
                    contentPadding = PaddingValues(
                        start = ShinSpacing.lg.dp,
                        end = ShinSpacing.lg.dp,
                        top = ShinSpacing.sm.dp,
                        bottom = ShinSpacing.lg.dp,
                    ),
                    verticalArrangement = Arrangement.spacedBy(0.dp),
                ) {
                    itemsIndexed(items = displayedEntries, key = { _, item -> item.path }) { idx, entry ->
                        RemoteFileEntryRow(
                            entry = entry,
                            selected = previewPath == entry.path,
                            inlineMetadata = inlineMetadata,
                            shape = groupedItemShape(idx, displayedEntries.size),
                            showDivider = idx < displayedEntries.lastIndex,
                            onOpen = {
                                if (entry.isDirectory) {
                                    onOpenDirectory(entry.path)
                                } else if (entry.path != previewPath && !state.isSavingFile && !state.isBusyAction) {
                                    if (state.isEditingPreview && state.editorDraft != state.previewText.orEmpty()) {
                                        onRequestClosePreview?.invoke()
                                    } else {
                                        onPreviewEntry(entry)
                                    }
                                }
                            },
                            onRename = { onRequestRename(entry) },
                            onCopyPath = {
                                if (onCopyPath != null) {
                                    onCopyPath(entry)
                                } else {
                                    clipboard.setText(AnnotatedString(entry.path))
                                }
                            },
                            onDownload = { onDownloadEntry(entry) },
                            onDelete = { onRequestDelete(entry) },
                        )
                    }
                }
            }
        }
    }
    BoxWithConstraints(modifier.fillMaxSize().background(Color(palette.groupedBackground))) {
        val book = hasBookHinge(maxWidth, bookHingeLeftDp, bookHingeWidthDp)
        val split = usesTwoPanes(maxWidth, LocalDensity.current.fontScale, book)
        val inlineMetadata = maxWidth >= 975.dp && LocalDensity.current.fontScale < 1.5f
        if (split) {
            val left = if (book) bookHingeLeftDp else (maxWidth * 0.40f).coerceIn(320.dp, 360.dp)
            Row(Modifier.fillMaxSize()) {
                browser(Modifier.width(left).fillMaxHeight().clipToBounds(), inlineMetadata)
                FilesGitPaneDivider(book, bookHingeWidthDp)
                Box(Modifier.weight(1f).fillMaxHeight().clipToBounds().testTag("files-detail-pane"), contentAlignment = Alignment.Center) {
                    if (previewPath != null) {
                        preview()
                    } else {
                        val folders = state.entries.count { it.isDirectory }
                        ShinEmptyState(
                            icon = ShinIcons.FileText,
                            title = FilesGitLabels.SELECT_FILE,
                            subtitle = FilesGitLabels.directorySummary(state.entries.size, folders, state.currentPath),
                            compact = true,
                        )
                    }
                }
            }
        } else if (previewPath != null) {
            preview()
        } else {
            browser(Modifier.fillMaxSize(), inlineMetadata)
        }
    }

}

@Composable
private fun FilesSearchBar(
    query: String,
    onQueryChange: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val searchPlaceholder = FilesGitLabels.SEARCH_PLACEHOLDER
    val clearDesc = FilesGitLabels.CLEAR_SEARCH
    val bg = Color(if (ShinTheme.dark) palette.pillBackground else palette.groupedCard)
    Row(
        modifier = modifier
            .defaultMinSize(minHeight = 44.dp)
            .clip(CircleShape)
            .background(bg)
            .border(0.5.dp, Color(palette.hairline), CircleShape)
            .padding(horizontal = 14.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        ShinIcon(
            imageVector = ShinIcons.Search,
            contentDescription = null,
            tint = Color(palette.tertiary),
            size = 17.dp,
        )
        Box(modifier = Modifier.weight(1f)) {
            if (query.isEmpty()) {
                Text(
                    text = searchPlaceholder,
                    color = Color(palette.tertiary),
                    style = ShinTheme.typography.rowTitle,
                    maxLines = 1,
                )
            }
            BasicTextField(
                value = query,
                onValueChange = onQueryChange,
                singleLine = true,
                textStyle = ShinTheme.typography.rowTitle.copy(color = Color(palette.text)),
                cursorBrush = SolidColor(Color(palette.text)),
                modifier = Modifier
                    .fillMaxWidth()
                    .testTag("files-search-input"),
            )
        }
        if (query.isNotEmpty()) {
            Box(
                modifier = Modifier
                    .size(22.dp)
                    .clip(CircleShape)
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = NoRippleIndication(Color(palette.secondary)),
                        role = Role.Button,
                        onClick = { onQueryChange("") },
                    )
                    .testTag("files-search-clear"),
                contentAlignment = Alignment.Center,
            ) {
                ShinIcon(
                    imageVector = ShinIcons.Close,
                    contentDescription = clearDesc,
                    tint = Color(palette.secondary),
                    size = 14.dp,
                )
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun RemoteFileEntryRow(
    entry: RemoteFileEntry,
    selected: Boolean,
    inlineMetadata: Boolean,
    shape: androidx.compose.ui.graphics.Shape,
    showDivider: Boolean,
    onOpen: () -> Unit,
    onRename: () -> Unit,
    onCopyPath: () -> Unit,
    onDownload: () -> Unit,
    onDelete: () -> Unit,
) {
    val palette = ShinTheme.palette
    val haptics = LocalHapticFeedback.current
    var menuExpanded by remember(entry.path) { mutableStateOf(false) }

    val badgeSpec = remember(entry.name, entry.kind) { fileIconBadgeSpec(entry) }
    val mtime = remember(entry.modifiedEpochSeconds) { formatEpochUtc(entry.modifiedEpochSeconds) }
    val metaLine = remember(entry.isDirectory, entry.sizeBytes, entry.permissions, mtime) {
        if (entry.isDirectory) {
            mtime ?: entry.formattedPermissions
        } else {
            val trailing = mtime ?: entry.formattedPermissions
            "${entry.formattedSize} · $trailing"
        }
    }

    val renameLabel = stringResource(ShinStrings.SettingsSshKeyRename.resourceId)
    val copyPathLabel = FilesGitLabels.COPY_PATH
    val downloadLabel = stringResource(ShinStrings.FilesDownload.resourceId)
    val deleteLabel = stringResource(ShinStrings.CommonDelete.resourceId)

    val a11yActions = remember(entry.path, entry.isDirectory, renameLabel, copyPathLabel, downloadLabel, deleteLabel) {
        buildList {
            add(CustomAccessibilityAction(renameLabel) { onRename(); true })
            add(CustomAccessibilityAction(copyPathLabel) { onCopyPath(); true })
            if (!entry.isDirectory) {
                add(CustomAccessibilityAction(downloadLabel) { onDownload(); true })
            }
            add(CustomAccessibilityAction(deleteLabel) { onDelete(); true })
        }
    }

    val swipeActions = listOf(
        SwipeActionItem(
            label = renameLabel,
            backgroundColor = Color(palette.pillBackground),
            contentColor = Color(palette.text),
            testTag = "files-swipe-rename-${entry.name}",
            onClick = onRename,
        ),
        SwipeActionItem(
            label = deleteLabel,
            backgroundColor = Color(palette.danger),
            contentColor = Color.White,
            testTag = "files-swipe-delete-${entry.name}",
            onClick = onDelete,
        ),
    )

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(Color(palette.groupedCard)),
    ) {
        SwipeToRevealRow(actions = swipeActions) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(Color(if (selected) palette.raised else palette.groupedCard)),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .defaultMinSize(minHeight = 58.dp)
                        .semantics { customActions = a11yActions; this.selected = selected }
                        .filesGitPointer { menuExpanded = true }
                        .combinedClickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = NoRippleIndication(Color(palette.text)),
                            role = Role.Button,
                            onClick = onOpen,
                            onLongClick = {
                                haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                                menuExpanded = true
                            },
                        )
                        .padding(horizontal = if (inlineMetadata) 10.dp else ShinSpacing.lg.dp, vertical = 10.dp)
                        .testTag("files-entry-${entry.name}"),
                    horizontalArrangement = Arrangement.spacedBy(if (inlineMetadata) 8.dp else 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    // Crisp bare monochrome file-type icon (matches files-browser-rich.png)
                    Box(
                        modifier = Modifier
                            .size(24.dp)
                            .testTag("files-icon-${badgeSpec.tagKind}-${entry.name}"),
                        contentAlignment = Alignment.Center,
                    ) {
                        ShinIcon(
                            imageVector = badgeSpec.icon,
                            contentDescription = null,
                            tint = Color(palette.secondary),
                            size = 20.dp,
                        )
                    }

                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        Text(
                            text = entry.name,
                            color = Color(palette.text),
                            style = ShinTheme.typography.rowTitle.copy(fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal),
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (!inlineMetadata) Text(
                            text = metaLine,
                            color = Color(palette.secondary),
                            style = ShinTheme.typography.monoMeta.copy(
                                fontSize = 11.5.sp,
                                fontFeatureSettings = "tnum",
                            ),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }

                    if (inlineMetadata) {
                        Text(
                            text = if (entry.isDirectory) "—" else entry.formattedSize,
                            color = Color(palette.secondary),
                            style = ShinTheme.typography.monoMeta.copy(fontSize = 11.5.sp),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.width(62.dp),
                        )
                        Text(
                            text = mtime?.substringBefore(" ") ?: entry.formattedPermissions,
                            color = Color(palette.secondary),
                            style = ShinTheme.typography.monoMeta.copy(fontSize = 11.5.sp),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.width(76.dp),
                        )
                    }

                    // Directory-only trailing chevron (ZERO chevron or buttons on files!)
                    if (entry.isDirectory) {
                        ShinIcon(
                            imageVector = ShinIcons.ChevronRight,
                            contentDescription = null,
                            tint = Color(palette.tertiary),
                            size = 15.dp,
                            modifier = Modifier.testTag("files-chevron-${entry.name}"),
                        )
                     } else if (inlineMetadata) {
                        Spacer(Modifier.size(15.dp))
                    }
                }

                // Long-press monochrome Context Menu matching iOS FileBrowserViewController
                FilesGitDropdownMenu(
                    expanded = menuExpanded,
                    onDismissRequest = { menuExpanded = false },
                    modifier = Modifier.testTag("files-row-menu-${entry.name}"),
                ) {
                    FilesGitMenuItem(
                        label = renameLabel,
                        icon = ShinIcons.Edit,
                        onClick = {
                            menuExpanded = false
                            onRename()
                        },
                        modifier = Modifier.testTag("files-context-rename-${entry.name}"),
                    )
                    FilesGitMenuItem(
                        label = copyPathLabel,
                        icon = ShinIcons.Copy,
                        onClick = {
                            menuExpanded = false
                            onCopyPath()
                        },
                        modifier = Modifier.testTag("files-context-copy-${entry.name}"),
                    )
                    if (!entry.isDirectory) {
                        FilesGitMenuItem(
                            label = downloadLabel,
                            icon = ShinIcons.ArrowDown,
                            onClick = {
                                menuExpanded = false
                                onDownload()
                            },
                            modifier = Modifier.testTag("files-context-download-${entry.name}"),
                        )
                    }
                    ShinHairline()
                    FilesGitMenuItem(
                        label = deleteLabel,
                        icon = ShinIcons.Trash,
                        destructive = true,
                        onClick = {
                            menuExpanded = false
                            onDelete()
                        },
                        modifier = Modifier.testTag("files-context-delete-${entry.name}"),
                    )
                }
            }
        }
        if (showDivider) {
            ShinHairline(startIndent = 54.dp)
        }
    }
}

@Composable
private fun InlineCreateSheetCard(
    title: String,
    currentPath: String,
    name: String,
    placeholder: String,
    submitLabel: String,
    leadingIcon: ImageVector,
    onNameChange: (String) -> Unit,
    onCancel: () -> Unit,
    onSubmit: () -> Unit,
    enabled: Boolean,
    formTag: String,
    inputTag: String,
    submitTag: String,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val shape = RoundedCornerShape(ShinRadius.sheet.dp)
    val canSubmit = enabled && name.isNotBlank()

    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(Color(palette.groupedCard))
            .border(0.5.dp, Color(palette.hairline), shape)
            .testTag(formTag),
    ) {
        ShinSheetHeader(
            title = title,
            dismissLabel = stringResource(ShinStrings.TerminalCancel.resourceId),
            onDismiss = onCancel,
            trailingAction = {
                ShinActionPill(
                    label = submitLabel,
                    onClick = onSubmit,
                    enabled = canSubmit,
                    selected = canSubmit,
                    modifier = Modifier.testTag(submitTag),
                )
            },
            showHandle = true,
            showBottomHairline = true,
            modifier = Modifier.testTag("files-create-sheet-header"),
        )
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(ShinSpacing.lg.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
        ) {
            ShinTextField(
                value = name,
                onValueChange = onNameChange,
                label = currentPath,
                placeholder = placeholder,
                enabled = enabled,
                leadingIcon = leadingIcon,
                inputTestTag = inputTag,
            )
        }
    }
}

@Composable
private fun BinaryUnsupportedPreviewPanel(
    path: String,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val fileName = remember(path) { RemotePath.basename(path).ifEmpty { path } }
    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("files-binary-preview-panel"),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = ShinSpacing.lg.dp, vertical = 10.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            ShinIconButton(
                icon = ShinIcons.Close,
                contentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
                onClick = onDismiss,
                elevated = true,
                iconSize = 16.dp,
                modifier = Modifier.testTag("files-binary-close-button"),
            )
            Text(
                text = fileName,
                color = Color(palette.text),
                style = ShinTheme.typography.headline,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
        }
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f),
            contentAlignment = Alignment.Center,
        ) {
            ShinEmptyState(
                icon = ShinIcons.FileText,
                title = fileName,
                subtitle = path,
                compact = true,
            )
        }
    }
}
