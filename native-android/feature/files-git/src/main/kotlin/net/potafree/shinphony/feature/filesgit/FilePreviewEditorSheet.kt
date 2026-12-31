package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import net.potafree.shinphony.core.files.RemotePath
import net.potafree.shinphony.core.markdown.CodeSyntaxHighlighter
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinActionPill
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.design.compose.ShinTopBar
import net.potafree.shinphony.l10n.ShinStrings

/**
 * iOS-parity Monochrome File Preview & Inline Code/Text Editor sheet (zero Dialog/Popup).
 * - Read mode: syntax-highlighted monospace lines with tabular line-number gutter and highlighted
 *   target line matching `files-preview-code-line-highlight.png`.
 * - Edit mode: crisp rounded surface monospace editor matching `files-editor.png`, dirty indicator,
 *   primary Save pill, and inline Discard confirmation banner if closing with unsaved edits.
 */
@Composable
fun FilePreviewEditorSheet(
    path: String,
    content: String,
    onSave: (String) -> Unit,
    onDismiss: () -> Unit,
    isSaving: Boolean = false,
    savedNoticeVisible: Boolean = false,
    errorMessage: String? = null,
    onClearError: () -> Unit = {},
    initialEditing: Boolean = false,
    isEditable: Boolean = true,
    isEditingOverride: Boolean? = null,
    draftOverride: String? = null,
    confirmingDiscardOverride: Boolean? = null,
    onStartEditing: (() -> Unit)? = null,
    onDraftChange: ((String) -> Unit)? = null,
    onRequestClose: (() -> Unit)? = null,
    onCancelDiscard: (() -> Unit)? = null,
    onConfirmDiscard: (() -> Unit)? = null,
    highlightLine: Int? = null,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val dark = ShinTheme.dark
    @Suppress("DEPRECATION")
    val clipboard = LocalClipboardManager.current
    val fileName = remember(path) { RemotePath.basename(path).ifEmpty { path } }
    val language = remember(fileName) { CodeSyntaxHighlighter.languageFromFileName(fileName) }

    var localEditing by remember(path, initialEditing) { mutableStateOf(initialEditing && isEditable) }
    var localDraft by remember(path, content) { mutableStateOf(content) }
    var localConfirmingDiscard by remember(path) { mutableStateOf(false) }

    val isEditing = (isEditingOverride ?: localEditing) && isEditable
    val draft = draftOverride ?: localDraft
    val confirmingDiscard = confirmingDiscardOverride ?: localConfirmingDiscard

    val isDirty = draft != content
    val headerTitle = if (isDirty) "$fileName *" else fileName
    val lines = remember(draft) { draft.replace("\r\n", "\n").replace('\r', '\n').split('\n') }
    val lineNumWidth = remember(lines.size) { lines.size.toString().length.coerceAtLeast(2) }
    val listState = rememberLazyListState()

    val metaLine = remember(path, language, highlightLine, content.length) {
        buildList {
            highlightLine?.takeIf { it > 0 }?.let { add("L$it") }
            language?.let { add(it.uppercase()) }
            add(RemotePath.formatByteSize(content.encodeToByteArray().size.toLong()))
        }.joinToString(" · ")
    }

    LaunchedEffect(path, highlightLine, isEditing) {
        if (!isEditing && highlightLine != null && highlightLine > 0 && lines.isNotEmpty()) {
            val targetIdx = (highlightLine - 1).coerceIn(0, lines.lastIndex)
            listState.scrollToItem((targetIdx - 4).coerceAtLeast(0))
        }
    }

    fun requestClose() {
        val externalClose = onRequestClose
        if (externalClose != null) {
            externalClose()
        } else if (isEditing && isDirty) {
            localConfirmingDiscard = true
        } else {
            onDismiss()
        }
    }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("file-preview-editor-sheet"),
    ) {
        ShinTopBar(
            title = headerTitle,
            subtitle = metaLine,
            leadingAction = {
                ShinIconButton(
                    icon = ShinIcons.Close,
                    contentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
                    onClick = ::requestClose,
                    elevated = true,
                    iconSize = 16.dp,
                    modifier = Modifier.testTag("file-editor-close-button"),
                )
            },
            trailingActions = {
                ShinIconButton(
                    icon = ShinIcons.Copy,
                    contentDescription = stringResource(ShinStrings.TerminalReadMessageCopy.resourceId),
                    onClick = { clipboard.setText(AnnotatedString(draft)) },
                    elevated = true,
                    iconSize = 16.dp,
                    modifier = Modifier.testTag("file-editor-copy-button"),
                )
                if (isEditing) {
                    ShinActionPill(
                        label = stringResource(ShinStrings.FilesSaveAction.resourceId),
                        onClick = {
                            if (onCancelDiscard != null) onCancelDiscard() else localConfirmingDiscard = false
                            onSave(draft)
                        },
                        enabled = isDirty && !isSaving,
                        selected = isDirty,
                        modifier = Modifier
                            .padding(end = 4.dp)
                            .testTag("file-editor-save-button"),
                    )
                } else if (isEditable) {
                    ShinActionPill(
                        label = stringResource(ShinStrings.FilesEditAction.resourceId),
                        icon = ShinIcons.Edit,
                        onClick = {
                            if (onStartEditing != null) onStartEditing() else localEditing = true
                        },
                        modifier = Modifier
                            .padding(end = 4.dp)
                            .testTag("file-editor-edit-button"),
                    )
                }
            },
            showBottomHairline = false,
            containerColor = Color(palette.groupedBackground),
            windowInsets = WindowInsets(0),
            modifier = Modifier.testTag("file-editor-top-bar"),
        )

        // Subtle monospace path line matching files-preview-code-line-highlight.png
        Text(
            text = path,
            color = Color(palette.secondary),
            style = ShinTheme.typography.monoMeta,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = ShinSpacing.lg.dp, vertical = 2.dp),
        )

        if (!isEditable) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = ShinSpacing.lg.dp, vertical = 4.dp)
                    .clip(RoundedCornerShape(ShinRadius.control.dp))
                    .background(Color(palette.groupedCard))
                    .border(0.5.dp, Color(palette.hairline), RoundedCornerShape(ShinRadius.control.dp))
                    .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.sm.dp)
                    .testTag("file-editor-readonly-non-utf8-banner"),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                ShinIcon(
                    imageVector = ShinIcons.Info,
                    contentDescription = null,
                    tint = Color(palette.secondary),
                    size = 15.dp,
                )
                Text(
                    text = stringResource(ShinStrings.FilesReadOnlyNonUtf8.resourceId),
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.footnote,
                )
            }
        }

        // Inline discard confirmation banner (ZERO Dialog/Popup)
        if (confirmingDiscard) {
            val discardPrompt = "${stringResource(ShinStrings.FilesDiscardTitle.resourceId)} ${stringResource(ShinStrings.FilesDiscardMessage.resourceId)}"
            FilesGitInlineConfirmBanner(
                promptText = discardPrompt,
                confirmLabel = stringResource(ShinStrings.FilesDiscardConfirm.resourceId),
                onCancel = {
                    if (onCancelDiscard != null) onCancelDiscard() else localConfirmingDiscard = false
                },
                onConfirm = {
                    if (onConfirmDiscard != null) {
                        onConfirmDiscard()
                    } else {
                        localConfirmingDiscard = false
                        localDraft = content
                        localEditing = false
                        onDismiss()
                    }
                },
                bannerTestTag = "file-editor-discard-banner",
                confirmTestTag = "file-editor-discard-confirm",
                cancelTestTag = "file-editor-discard-cancel",
                modifier = Modifier.padding(horizontal = ShinSpacing.lg.dp, vertical = 4.dp),
            )
        }

        if (savedNoticeVisible && !isDirty) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = ShinSpacing.lg.dp, vertical = 4.dp)
                    .clip(RoundedCornerShape(ShinRadius.control.dp))
                    .background(Color(palette.groupedCard))
                    .border(0.5.dp, Color(palette.success).copy(alpha = 0.35f), RoundedCornerShape(ShinRadius.control.dp))
                    .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.sm.dp)
                    .testTag("file-editor-saved-notice"),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                ShinIcon(
                    imageVector = ShinIcons.Check,
                    contentDescription = null,
                    tint = Color(palette.success),
                    size = 15.dp,
                )
                Text(
                    text = stringResource(ShinStrings.FilesSavedNotice.resourceId),
                    color = Color(palette.text),
                    style = ShinTheme.typography.footnote,
                )
            }
        }

        errorMessage?.let { err ->
            FilesGitInlineErrorBanner(
                message = err,
                onDismiss = onClearError,
                testTag = "file-editor-error-banner",
                modifier = Modifier.padding(horizontal = ShinSpacing.lg.dp, vertical = 4.dp),
            )
        }

        val cardShape = RoundedCornerShape(ShinRadius.groupedCard.dp)
        val cardBorder = if (dark) Modifier else Modifier.border(0.5.dp, Color(palette.hairline), cardShape)

        if (isEditing) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f)
                    .padding(
                        start = ShinSpacing.lg.dp,
                        end = ShinSpacing.lg.dp,
                        top = ShinSpacing.sm.dp,
                        bottom = ShinSpacing.lg.dp,
                    )
                    .clip(cardShape)
                    .background(Color(palette.groupedCard))
                    .then(cardBorder)
                    .verticalScroll(rememberScrollState())
                    .horizontalScroll(rememberScrollState())
                    .padding(ShinSpacing.lg.dp),
            ) {
                BasicTextField(
                    value = draft,
                    onValueChange = { next ->
                        if (onDraftChange != null) {
                            onDraftChange(next)
                        } else {
                            localDraft = next
                            if (localConfirmingDiscard) localConfirmingDiscard = false
                        }
                    },
                    enabled = !isSaving,
                    textStyle = ShinTheme.typography.monoMeta.copy(
                        color = Color(palette.text),
                        fontSize = 13.sp,
                        lineHeight = 20.sp,
                        fontFamily = FontFamily.Monospace,
                    ),
                    cursorBrush = SolidColor(Color(palette.accent)),
                    modifier = Modifier
                        .fillMaxSize()
                        .testTag("file-editor-input"),
                )
            }
        } else {
            LazyColumn(
                state = listState,
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f)
                    .padding(
                        start = ShinSpacing.lg.dp,
                        end = ShinSpacing.lg.dp,
                        top = ShinSpacing.sm.dp,
                        bottom = ShinSpacing.lg.dp,
                    )
                    .clip(cardShape)
                    .background(Color(palette.groupedCard))
                    .then(cardBorder)
                    .padding(vertical = ShinSpacing.md.dp)
                    .testTag("file-editor-readonly-list"),
                verticalArrangement = Arrangement.spacedBy(1.dp),
            ) {
                itemsIndexed(lines) { index, line ->
                    val lineNumber = index + 1
                    val isHighlighted = highlightLine != null && lineNumber == highlightLine
                    val gutter = lineNumber.toString().padStart(lineNumWidth, ' ')
                    val highlighted = remember(line, language, palette) {
                        buildSyntaxAnnotatedString(line, language, palette)
                    }
                    val rowBg = if (isHighlighted) {
                        Color(palette.text).copy(alpha = if (dark) 0.14f else 0.08f)
                    } else {
                        Color.Transparent
                    }
                    val rowTagMod = if (isHighlighted) {
                        Modifier.testTag("file-editor-highlighted-line-$lineNumber")
                    } else {
                        Modifier
                    }

                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(IntrinsicSize.Min)
                            .background(rowBg)
                            .then(rowTagMod),
                        verticalAlignment = Alignment.Top,
                    ) {
                        Box(
                            modifier = Modifier
                                .width(3.dp)
                                .fillMaxHeight()
                                .background(
                                    if (isHighlighted) Color(palette.accent) else Color.Transparent,
                                ),
                        )
                        Row(
                            modifier = Modifier
                                .weight(1f)
                                .padding(horizontal = 10.dp, vertical = 2.dp),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                            verticalAlignment = Alignment.Top,
                        ) {
                            Text(
                                text = gutter,
                                color = Color(if (isHighlighted) palette.text else palette.tertiary),
                                style = ShinTheme.typography.monoMeta.copy(
                                    fontSize = 12.sp,
                                    lineHeight = 19.sp,
                                    fontWeight = if (isHighlighted) FontWeight.SemiBold else FontWeight.Normal,
                                ),
                            )
                            Text(
                                text = highlighted,
                                style = ShinTheme.typography.monoMeta.copy(
                                    fontSize = 12.5.sp,
                                    lineHeight = 19.sp,
                                    fontFamily = FontFamily.Monospace,
                                ),
                                modifier = Modifier.weight(1f),
                            )
                        }
                    }
                }
            }
        }
    }
}
